#!/usr/bin/env bash
# ---------------------------------------------------------------------------
# 2-minute pre-defence demo of the ZTA FinTech testbed.
#
#   scripts/demo-2min.sh
#
# Shows, in order:
#   1. the running artefact (one binary, config-driven enforcement)
#   2. S4 -- sidecar JWT only: BOLA/BFLA BYPASS the enforcement point (RQ4)
#   3. S5 -- sidecar JWT + OPA: the same attacks are BLOCKED
#   4. a live k6 trial that scores latency and security on the same run
#   5. the analysis output: elbow lambda*, coverage-vs-cost, figures
#
# Pre-stage BEFORE recording (not on camera):
#   make tokens && make up-S4
# ---------------------------------------------------------------------------
set -uo pipefail
cd "$(dirname "$0")/.."

BASE="${BASE:-http://localhost:8081}"
B=$'\033[1m'; C=$'\033[1;36m'; G=$'\033[32m'; R=$'\033[31m'; D=$'\033[2m'; Z=$'\033[0m'

title() { printf '\n%s======== %s ========%s\n' "$C" "$1" "$Z"; }
note()  { printf '%s%s%s\n' "$D" "$1" "$Z"; }
beat()  { sleep "${1:-0.6}"; }

TOK=$(python3 -c "import json;print(json.load(open('loadgen/tokens.json'))['valid_rs256']['u001'])")
ALGNONE=$(python3 -c "import json;print(json.load(open('loadgen/tokens.json'))['attacks']['alg_none'])")

# One probe: print the OWASP risk, the verdict, and who enforced it.
probe() {
  local risk="$1" expect="$2" desc="$3"; shift 3
  local hdr code layer verdict colour
  hdr=$(mktemp)
  code=$(curl -s -o /dev/null -D "$hdr" -w '%{http_code}' "$@")
  layer=$(awk 'BEGIN{IGNORECASE=1}/^x-enforced-by:/{print $2}' "$hdr" | tr -d '\r')
  rm -f "$hdr"
  if [ "$code" = "200" ]; then verdict="ALLOWED"; else verdict="BLOCKED $code"; fi
  if [ "${verdict%% *}" = "${expect%% *}" ]; then colour="$G"; else colour="$R"; fi
  printf '  %-26s %s%-14s%s %s%s%s\n' "$risk" "$colour" "$verdict" "$Z" "$D" \
         "$desc${layer:+ [enforced-by: $layer]}" "$Z"
}

attack_suite() {
  probe "API2 broken authn"   "BLOCKED" "no token"            "$BASE/accounts/a001"
  probe "API2 alg:none forge" "BLOCKED" "forged JWT"          -H "Authorization: Bearer $ALGNONE" "$BASE/accounts/a001"
  probe "benign (u001 -> own)" "ALLOWED" "must NOT be blocked" -H "Authorization: Bearer $TOK" "$BASE/accounts/a001"
  probe "API1 BOLA"           "$1"      "u001 reads a002"     -H "Authorization: Bearer $TOK" "$BASE/accounts/a002"
  probe "API5 BFLA"           "$1"      "customer -> admin"   -X DELETE -H "Authorization: Bearer $TOK" "$BASE/admin/users/u005"
}

# ---------------------------------------------------------------- 1. artefact
title "1. The artefact, running"
curl -s "$BASE/health"; echo
docker ps --filter name=zta-fintech --format '  {{.Names}}\t{{.Status}}'
note "  gateway (NGINX rate limit) -> envoy sidecar (JWT/ext_authz) -> OPA -> Node API"
beat 1.5

# ------------------------------------------- 2. S4: JWT offloaded, authz absent
title "2. S4 - sidecar JWT offloading, NO authorization"
note "  Envoy validates the token. Nothing checks WHO owns the object."
attack_suite "ALLOWED"
printf '  %s=> BOLA and BFLA reach the API: offloading authn is not Zero Trust.%s\n' "$B" "$Z"
beat 1.5

# ------------------------------------------- 3. S5: same binary + OPA policy
title "3. S5 - same binary, + OPA ext_authz (one env-file away)"
make up-S5 >/dev/null 2>&1
note "  compose --env-file compose/scenarios/S5.env  (8 s)"
attack_suite "BLOCKED"
printf '  %s=> policy at the sidecar closes the gap. This is RQ4.%s\n' "$B" "$Z"
beat 1.5

# ------------------------------------------- 4. live measurement
title "4. One live trial - latency AND security on the same run"
LSTAR=$(cat results/lambda_star.txt 2>/dev/null || echo 75)
note "  k6, 10 s at lambda* = ${LSTAR} rps, 40% labelled attack traffic"
BASE_URL="$BASE" LOAD_RPS="$LSTAR" DURATION=10s JWT_ALG=RS256 SCENARIO=DEMO \
  k6 run --quiet loadgen/main.js >/dev/null 2>&1
python3 - <<'PY'
import glob, json
f = sorted(glob.glob("results/summary_DEMO_*.json"))
if f:
    d = json.load(open(f[-1]))
    print(f"  requests={d['http_reqs']}  p50={d['p50_ms']:.1f} ms  "
          f"p95={d['p95_ms']:.1f} ms  p99={d['p99_ms']:.1f} ms")
    print("  per-risk confusion matrix (ground truth labelled before the request):")
    for r, m in d["matrix"].items():
        # API5/A10 carry no benign counterpart, so FPR is legitimately null.
        fpr = m["false_positive_rate"]
        fpr = "  n/a" if fpr is None else f"{fpr:.2f}"
        print(f"    {r:5s} block_rate={(m['block_rate'] or 0):.2f}  FPR={fpr}"
              f"  (tp={m['tp']} fn={m['fn']} fp={m['fp']} tn={m['tn']})")
PY
rm -f results/summary_DEMO_*.json      # demo trial is not part of the dataset
beat 1.5

# ------------------------------------------- 5. analysis
title "5. The analysis path, over all 11 scenarios measured"
make analyse 2>&1 | awk '/ingested/ && !i++ {print "  " $0}
                           /^lambda\*/ {sub(/\. This run.*/, ""); print "  " $0}'
echo
python3 - <<'PY'
# Headline table at 0.5 x lambda* -- BELOW saturation, where the cost of
# enforcement is the enforcement itself and not the queue it shares with the
# baseline. (At 1.0 x lambda* the no-enforcement arms admit 100% of traffic and
# collapse, while the enforcing arms shed the 40% attack share and stay fast --
# a real capacity effect, but not a clean cost comparison.)
import pandas as pd, sys
sys.path.insert(0, "analysis")
from config import SCENARIO_LABELS
runs  = pd.read_csv("results/tidy_runs.csv")
cells = pd.read_csv("results/tidy_cells.csv")
lvl = min(runs.load_norm.unique(), key=lambda x: abs(x - 0.5))
r, c = runs[runs.load_norm == lvl], cells[cells.load_norm == lvl]
base = r[r.scenario == "S0"].p99_ms.mean()
print(f"  cost and coverage at {lvl:.1f} x lambda* ({int(r.load_rps.iloc[0])} rps, below saturation)")
print(f"  {'':22s} {'coverage%':>9s} {'p99 ms':>8s} {'added p99':>10s} {'FPR%':>6s}")
for s in ["S0", "S1", "S2", "S3", "S4", "S5", "S6"]:
    rr, cc = r[r.scenario == s], c[c.scenario == s]
    if rr.empty: continue
    cov = 100 * cc.tp.sum() / max(1, cc.attacks_sent.sum())
    fpr = 100 * cc.fp.sum() / max(1, cc.fp.sum() + cc.tn.sum())
    p99 = rr.p99_ms.mean()
    add = "--" if s == "S0" else f"{p99 - base:+.1f}"
    print(f"  {s + '  ' + SCENARIO_LABELS[s]:22s} {cov:9.1f} {p99:8.1f} {add:>10s} {fpr:6.1f}")
PY
echo
grep -E "^- (S4 \(JWT only\)|S5 \(JWT\+OPA\)|Mann-Whitney)" results/stats_report.md | sed 's/^- /  RQ4: /'
grep -E "^- F = " results/stats_report.md | sed 's/^- /  ANOVA across S0-S6: /'
echo
note "  results/stats_report.md  - ANOVA, Welch, Mann-Whitney (RQ4), Clopper-Pearson CIs, RQ5 table"
note "  results/figures/         - figA_elbow figB_failopen figC_frontier figD_coverage_heatmap"
printf '\n%sSecurity and performance, measured on the same runs.%s\n' "$B" "$Z"

# The payoff shot: block rate per scenario x risk. The white cells in the S4
# row ARE the finding -- BOLA/BFLA/A10 uncovered when only authn is offloaded.
if [ "${OPEN_FIG:-1}" = "1" ] && [ -f results/figures/figD_coverage_heatmap.png ]; then
  open results/figures/figD_coverage_heatmap.png 2>/dev/null || true
fi

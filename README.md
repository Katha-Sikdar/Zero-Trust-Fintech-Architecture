# ZTA FinTech Testbed

A complete, runnable implementation of the MSc study
**"Adaptive Zero Trust for FinTech APIs: Measuring the Security–Performance
Frontier of Policy Enforcement Placement in Event-Driven Runtimes."**

It builds the artefact, generates OWASP-aligned adversarial load, measures both
**latency and security efficacy on the same runs**, and reduces the output to the
tables and figures the dissertation reports.

The central question: **if you move authentication and authorization out of the
application and into the service mesh, what does it cost in latency, and what
does it actually buy in attack coverage?**

---

## Contents

| Layer | Path | What it is |
|---|---|---|
| Target API | `app/` | Node.js FinTech service; enforcement is **config-driven**, so one binary is all eleven scenarios |
| Enforcement | `envoy/`, `policy/`, `gateway/` | Envoy sidecar (JWT + ext_authz), OPA policy (BOLA/BFLA), NGINX gateway (rate limit) |
| Attack corpus | `loadgen/` | k6 scripts for five OWASP risks + benign traffic, labelled for a per-risk confusion matrix |
| Testbed A | `compose/` | Docker Compose — the deterministic control (Apple M4) |
| Testbed B | `k8s/` | Kubernetes + Istio — the variable/cloud environment (AWS EKS) |
| Analysis | `analysis/` | Ingest → elbow fit (Kingman G/G/1) → stats (ANOVA / Welch / Mann-Whitney / Clopper-Pearson) → tables + figures |
| Synthetic data | `analysis/synth/` | Stamped-synthetic results so the analysis runs before any infra exists |
| Demo | `scripts/demo-2min.sh` | 45-second scripted walkthrough of the whole study |

## The scenario ladder

Each scenario is one `--env-file`. The application binary never changes.

| ID | Configuration | Answers |
|---|---|---|
| S0 | Baseline (HTTPS only) | control |
| S0rl | Baseline + the same rate limiter S3–S6 carry | control for the limiter |
| S1 | Edge TLS | RQ1 |
| S2 | Full mesh mTLS (STRICT) | RQ1, API8 |
| S3 | Application-layer JWT + in-process authz | RQ1, RQ4 |
| S4 | Sidecar JWT offloading (Envoy) | RQ1, RQ4 |
| S5 | Sidecar JWT + OPA authorization | RQ4 |
| S6 | S5 + model-driven adaptive rate limit | RQ3, RQ4, RQ5 |
| S6fo | S6 but Envoy **fail-open** | RQ5 (the A10 contrast) |
| S4es | S4 with **ES256** instead of RS256 | RQ2 |
| S3off | S3 with **worker_threads** offload | RQ1 |

---

## Prerequisites

| Path | Needs |
|---|---|
| Analysis only | Python 3.10+, `pip install -r analysis/requirements.txt` |
| Compose testbed | Docker Desktop, [k6](https://k6.io/docs/get-started/installation/), Node.js 20+ |
| Istio testbed | `kubectl`, `istioctl` ≥1.20, a cluster, a container registry |

---

## How to run

### A. The 45-second demo — the fastest way to see the whole study

```bash
make up-S4               # 8 s, do this first
scripts/demo-2min.sh
```

Walks through, live: the running stack → S4 letting BOLA/BFLA through → the same
binary with OPA blocking them → one measured k6 trial → the full analysis, and
opens the coverage heatmap. Safe to re-run.

### B. Analysis only — no Docker, ~30 seconds

Proves the measurement and analysis path works without any infrastructure.

```bash
pip install -r analysis/requirements.txt
make demo                       # generates SYNTHETIC data, then analyses it
```

> **Important:** `make demo` writes `"synthetic": true` files into `results/`.
> `ingest.py` refuses to run on a directory holding both synthetic and measured
> files. Archive one kind before switching:
> `mkdir -p results/synthetic-archive && mv results/summary_*.json results/synthetic-archive/`

### C. Real measurement on Docker Compose

Run these **in order**. The order is the point: λ\* must be measured before it can
set the rate limits, and the limits must be set before the sweep, or the sweep
inherits whatever λ\* was lying around.

```bash
make tokens                # 1. mint keypairs, JWKS, and the attack-token corpus
make calibrate             # 2. measure lambda* from real S0 data
make rate-limits           # 3. derive NGINX_RATE/NGINX_BURST from that lambda*
make all-compose N=30      # 4. the graded sweep over every scenario (hours)
make check                 # 5. one-screen PASS/FAIL on provenance, FPR, block pattern
```

Single scenarios, once calibrated:

```bash
make run-S5 N=30           # up → sweep → down
make sweep-S5 N=30         # sweep an already-running stack
make up-S5 / make down     # just the stack
make analyse               # rebuild tables + figures from results/
```

Shorten a run for a rehearsal with `DURATION=10s make run-S5 N=3`
(the default measurement window is 60 s).

### D. Kubernetes + Istio

```bash
make k8s-setup             # install Istio (+OPA ext_authz), namespace, keys
make k8s-S5 N=30
make analyse
```

---

## What comes out

Every run writes one `results/summary_<scenario>_rps<N>_<alg>_t<trial>.json`
holding the latency percentiles **and** the per-risk confusion matrix for that
trial. `make analyse` reduces all of them to:

| Output | What it tells you |
|---|---|
| `results/tidy_runs.csv` | one row per trial: p50/p95/p99, offered load, load ÷ λ\* |
| `results/tidy_cells.csv` | one row per trial × OWASP risk: tp / fp / tn / fn, block rate, FPR |
| `results/elbow_table.csv` | per scenario: the saturation elbow λ\*, fitted service rate μ̂, baseline p99 |
| `results/tables.md` | coverage-vs-cost per scenario, and the summed confusion matrix |
| `results/stats_report.md` | ANOVA, Welch contrasts, Mann-Whitney (RQ4), Clopper-Pearson CIs, the RQ5 fail-open table — all Holm-Bonferroni corrected |
| `results/block_rates.csv` | block rate with CIs per scenario × risk |
| `results/figures/figA_elbow.png` | p99 vs offered load — where each scenario saturates |
| `results/figures/figB_failopen.png` | fail-closed vs fail-open coverage (RQ5) |
| `results/figures/figC_frontier.png` | the security–performance frontier: Δp99 against coverage |
| `results/figures/figD_coverage_heatmap.png` | block rate per scenario × risk — the coverage gaps, at a glance |
| `paper/generated/*.tex` | the same tables as LaTeX macros, for the dissertation |

### How to read the numbers

**Every request is labelled before it is sent.** `benign` or `attack:<risk>`. The
response decides the cell: `attack → 2xx` is a **bypass** (false negative),
`attack → non-2xx` is a **block** (true positive), `benign → non-2xx` is a **false
positive**. So one execution yields both axes — cost and benefit — under identical
load, which is the methodological point of the study.

**λ\* is the saturation elbow**, fitted from the p99-vs-load curve. The sweep runs
at 0.5, 0.9, 1.0, 1.2 and 1.5 × λ\*. Compare *cost* below the elbow (0.5 × λ\*),
where the number reflects the enforcement itself; at and above the elbow the
no-enforcement arms admit 100% of traffic and collapse, while enforcing arms shed
the hostile share and stay fast — a real capacity effect, but not a clean
like-for-like latency comparison.

**Provenance is enforced.** Tables are stamped `measured` or `SYNTHETIC`;
`analysis/check.py` fails the run if synthetic data reaches a reported table.

---

## Measured results currently in `results/`

165 trials · 11 scenarios · 5 load levels · 3 trials each · 138,292 requests
(52,006 labelled attacks). λ\* = 75 rps, measured. Demo-grade: 10-second windows,
n = 3 — the dissertation run is `make all-compose N=30` at 60 s.

Cost and coverage at 0.5 × λ\* (38 rps, below saturation):

| scenario | coverage % | p99 ms | added p99 | FPR % |
|---|---|---|---|---|
| S0 Baseline | 0.0 | 14.0 | — | 0.0 |
| S1 Edge TLS | 0.0 | 13.9 | −0.1 | 0.0 |
| S2 Full mTLS | 0.0 | 13.6 | −0.4 | 0.0 |
| S3 App-layer JWT | 81.2 | 14.7 | **+0.7** | 0.0 |
| S4 Sidecar JWT | 31.0 | 13.8 | −0.2 | 0.0 |
| S5 Sidecar + OPA | 81.2 | 17.0 | **+3.0** | 0.0 |
| S6 S6 adaptive RL | 81.2 | 17.7 | +3.7 | 0.0 |

The headline: **offloading authentication to the sidecar (S4) covers only 31% of
the risk corpus** — BOLA, BFLA and the fail-open probe all pass — **while adding
OPA authorization (S5) reaches 81.2% for about 3 ms of p99.** Authorization has
to move with authentication, or the enforcement point is not a Zero Trust
boundary.

Capacity, from `elbow_table.csv`: the baseline saturates at μ̂ = 68 rps, the
enforcing scenarios at 90 rps. Rejecting a hostile request is far cheaper than
serving it, so enforcement *raises* effective capacity under adversarial load.

Known gaps in this dataset, honestly: API4 blocks at 0.00 everywhere because
`NGINX_RATE=120` sits above the sweep's 112 rps ceiling, so the limiter never
fires; and the RQ5 fail-open collapse does not appear, because OPA stayed healthy
at every tested load — the OPA-outage arms (`S6oc`, `S6fooc`) are named in
`analysis/config.py` but have no `compose/scenarios/*.env` yet.

---

## Troubleshooting

| Symptom | Cause and fix |
|---|---|
| `REFUSING: sweep pid N is using this stack` | A sweep is running. Wait, or stop it. The guard prevents a second run tearing the stack out from under it. |
| k6 `connection refused` | Stack is down. `make up-S5`, wait for `wait-healthy.sh`. |
| Tables stamped SYNTHETIC | A `"synthetic": true` file is still in `results/`. Archive it (see B). |
| All attacks bypassed in S4 | Expected. S4 offloads authentication only; BOLA/BFLA/A10 are covered from S5 on. |
| `elbow_table.csv` says "no elbow in tested range" | The scenario never saturated. Raise `APP_BUSINESS_CPU_MS` or extend the load grid. |
| `no p99 recorded` | A summary written before `summaryTrendStats` included `p(99)`. Re-run that trial. |

See `docs/RUNBOOK.md` for the full step-by-step, `docs/ARCHITECTURE.md` for how
the pieces fit, and `docs/OWASP-MAPPING.md` for the risk-to-control mapping.

---

## Ethics & safety

All attack traffic runs against **your own** isolated deployment. No real
financial data, PII, or third-party endpoint is involved. The corpus contains no
working exploit against any external system — only the malformed tokens and
unauthorised requests needed to test the testbed's own enforcement. Account data
is deterministic and synthetic (`app/src/data.js`).

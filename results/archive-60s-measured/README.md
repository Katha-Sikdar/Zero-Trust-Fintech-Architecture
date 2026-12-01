# 60-second measured calibration dataset

11 trials, **measured** (no `"synthetic": true` stamp), 60-second measurement
windows — the run that established **λ\* = 75 rps**, the value in
`results/lambda_star.measured.txt` that drives every sweep's load levels and the
rate limits in `compose/scenarios/*.env`.

| | |
|---|---|
| Scenarios | S0 (8 trials), S0rl (3 trials) |
| Load levels | 38, 68, 75 rps |
| Window | 60 s per trial |
| Algorithm | RS256 |

Committed with `git add -f` because `.gitignore` excludes `results/summary_*.json`
by convention; this is the exception, as it is the only copy of the calibration
measurement λ\* was derived from.

**Not ingested.** `analysis/ingest.py` globs only the top level of `results/`, so
files here never enter a sweep's analysis. To re-analyse this dataset instead of
whatever is in `results/`, move the current summaries aside first — `ingest.py`
refuses a directory holding two provenances, and pooling 60 s trials with 10 s
trials would mix measurement windows within a scenario:

```bash
mkdir -p results/demo-10s && mv results/summary_*.json results/demo-10s/
cp results/archive-60s-measured/summary_*.json results/ && make analyse
```

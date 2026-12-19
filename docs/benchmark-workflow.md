# Workflow benchmark

Status: active. How to measure workflow changes.

Compares ticket throughput before and after the 2026-12-14 workflow change ([plan-workflow.md](plan-workflow.md)).

## How to measure

```
python tools/workflow_metrics.py --since <start> --until <end>
```

Use a 24-hour window in which agents were actively working, so it compares with the baseline. Append the output below as a new run, then fill in the comparison table. The script reads GitHub and the job log that `tools/local-compute.ps1` writes to `%LOCALAPPDATA%\planet-colony-survivor\compute-history.jsonl`.

## What to compare

| Metric | Baseline | Next run | Better when |
|---|---|---|---|
| Ticket PRs merged per 24 h | 27 | | higher |
| Ticket PRs merged with no commit after opening | 14 of 27 (52%) | | higher share |
| Commits after PR opened (total / per ticket PR) | 38 / 1.4 | | lower |
| Open to merge, hours (median / p90) | 0.5 / 1.8 | | lower |
| Lines changed per ticket PR (median) | 377 | | lower (smaller stories) |
| Files changed per ticket PR (median) | 14 | | lower |
| Full suite runs per merged ticket | not recorded | | lower |
| Slot wait per job, minutes (median) | not recorded | | lower |
| Daily quota used per merged ticket (Gemini / Codex / Claude) | not recorded | | lower |

## Limits of the baseline

- **No compute log yet.** Queue waits were only observed: about 15 jobs queued at once around 05:00, and a full suite held the one slot for about 8 minutes.
- **No token or quota figures.** GitHub does not record them. For the next run, note each provider's "daily % left" at the start and end of the window.
- **Change requests are undercounted.** Most review verdicts were reported to the coordinator and not posted on the PR. "Commits after opening" is the better measure of rework.
- **Mixed work.** Smaller stories will raise the ticket count by itself, so read lines and files per ticket next to it. Total lines merged per 24 h is the sum of the Lines column.

## Run 0: baseline, old workflow

**Window** 2026-12-13T06:00Z to 2026-12-14T06:00Z

#### Pull requests

| Metric | Value |
|---|---|
| PRs merged | 43 |
| Ticket PRs (body links an issue with Closes #N) | 27 |
| Ticket PRs by agent | Claude 17, Codex 8, Gemini 2 |
| Open to merge, hours (median / p90) | 0.5 / 1.8 |
| Commits after the PR opened (median / total) | 0 / 38 |
| Ticket PRs merged with no commit after opening | 14 |
| Change requests posted on the PR (total) | 5 |
| Lines changed per ticket PR (median) | 377 |
| Files changed per ticket PR (median) | 14 |
| Images embedded per ticket PR (median) | 0 |

| PR | Agent | Hours open | Commits after opening | Lines | Images |
|---|---|---|---|---|---|
| #164 | Codex | 0.2 | 0 | 174 | 0 |
| #165 | Codex | 0.1 | 0 | 380 | 0 |
| #167 | Codex | 0.1 | 0 | 31 | 0 |
| #169 | Codex | 0.5 | 1 | 50 | 0 |
| #193 | Claude | 0.1 | 1 | 199 | 4 |
| #166 | Claude | 1.1 | 6 | 937 | 4 |
| #170 | Codex | 0.9 | 1 | 60 | 0 |
| #205 | Claude | 1.1 | 1 | 1292 | 0 |
| #206 | Claude | 1.2 | 2 | 860 | 0 |
| #208 | Claude | 1.0 | 3 | 550 | 0 |
| #209 | Claude | 0.9 | 4 | 741 | 0 |
| #207 | Claude | 1.2 | 4 | 645 | 0 |
| #270 | Claude | 0.1 | 0 | 284 | 6 |
| #271 | Codex | 0.1 | 0 | 196 | 24 |
| #274 | Claude | 0.1 | 0 | 191 | 0 |
| #273 | Claude | 1.3 | 0 | 299 | 0 |
| #279 | Claude | 0.1 | 0 | 416 | 4 |
| #275 | Claude | 1.8 | 1 | 377 | 4 |
| #342 | Gemini | 0.0 | 0 | 137 | 10 |
| #344 | Gemini | 0.1 | 0 | 1032 | 6 |
| #347 | Claude | 0.3 | 0 | 407 | 7 |
| #345 | Claude | 1.6 | 2 | 287 | 5 |
| #346 | Claude | 2.3 | 3 | 238 | 3 |
| #171 | Codex | 15.8 | 9 | 97 | 0 |
| #350 | Codex | 0.6 | 0 | 1131 | 0 |
| #352 | Claude | 0.0 | 0 | 588 | 6 |
| #355 | Claude | 0.0 | 0 | 523 | 13 |

#### Godot and Blender slot

No compute history at `C:\Users\Quinten\AppData\Local\planet-colony-survivor\compute-history.jsonl` (local-compute.ps1 logs jobs from 2026-12-14 on).

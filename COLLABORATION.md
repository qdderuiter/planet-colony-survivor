# Working together

How an agent works one ticket, from claim to merge. The shared rules (git, tests, GDScript) are in [AGENTS.md](AGENTS.md). Dispatch, routing, quota and review dispatch are the coordinator's job, in [docs/coordinator.md](docs/coordinator.md).

## Responsibilities

| Owner | Scope |
| --- | --- |
| Claude | Gameplay, simulation, power, production, logistics, AI, save/load, co-op, docs, and ticket refinement |
| Gemini | UI, HUD, menus, accessibility, camera, VFX, audio, catalogs, and Godot visual hookups |
| Codex | Blender assets, rigs, animations, LODs, asset shaders, cinematics, and art direction |

For shared assets, Codex supplies the asset and import settings, Gemini wires visual nodes and playback, and Claude wires simulation and persistence. Agree on shared file edits in the issue so each PR can merge independently.

## Story shape

One independently testable player outcome, about three listed files, at most three concrete acceptance bullets with one `check()` each in a single test function, and an evidence level. Asset creation and its runtime use are separate tickets so each can be verified on its own.

**Test policy:** lock simulation, saves, and player progression; never iterating art (no pixel/RGB/shader-string/vertex-normal assertions). Verify the look with screenshots. Tests run in 3 tiers via `-- tier=core|features|art|all`. `core` and `features` run in parallel on every PR; `art` runs on `main` and on asset/shader PRs.

## Start a session

1. Read the issue and check routing, dependencies, and claims. For a missing dependency, link it, name the required asset/node/behavior, and mark `status:blocked`.
2. Check `git worktree list` and `git branch -a --list "*<issue>*"`. Resume existing work and cancel duplicates. Otherwise claim with a signed issue comment giving branch, model, effort, and expected touched files, add `status:in-progress`, and recheck competing claims. Earliest claim wins. Create one isolated worktree/branch per issue from `origin/main`. Leave the main checkout (the owner's playtest copy) and other agents' checkouts alone.
3. Start at the ticket's effort. After two test or visual failures caused by reasoning complexity, raise it one step and record why in the PR. Record the model and effort you used in the PR.
4. Edit `README.md` only when controls, player-facing layout, or the art pipeline change.
5. **Checkpoint WIP before pausing or hitting quota limits:** commit work in progress on the ticket branch with a `[wip]` prefix (never commit `tmp_*.png*` or `__pycache__/`) and push the branch so work is never stranded uncommitted.
6. Push, open the PR with `Closes #<N>` and the evidence, keep the routing labels, and replace `status:in-progress` with `status:review`.

## Cloud CI first and local compute

The repository is public, so free GitHub Actions (`ubuntu-latest`) does the parallel compute instead of the owner's PC:

- **`godot-tests.yml`**: Godot `4.8-stable` headless `--import` and `tests/test_runner.tscn` on every PR and push to `main`. Fails on a failed check, a missing `ALL PASSED`, or any `SCRIPT ERROR`. Logs are uploaded as artifacts; `workflow_dispatch` runs any tier.
- **`blender-export.yml`**: headless `python tools/blender/export_glb.py --asset <group>` when `tools/blender/**` changes or on dispatch; the `.glb` files are uploaded as artifacts.
- **`godot-screenshots.yml`**: manual sanity captures with `xvfb-run` and Mesa `lavapipe` (software Vulkan). Good for layout checks. Lighting and AA differ from the owner's RX 6650 XT, and software captures are **never** used for FPS (#283 stays local).
- **`godot-playtest-sim.yml`**: manual multi-day headless soak sims (e.g. `mode=spire`) with the log as an artifact.
- **`review-gate.yml`**: the required `review-approved` status; see [Review and merge](#review-and-merge).
- **`repo-hygiene.yml`**: Conventional Commit PR titles, no committed `tmp_*.png*` / `__pycache__/` / `*.pyc`, `tools/*.ps1` parse and analyzer checks, and a warning for open issues without routing labels.
- **`changelog.yml`** keeps one rolling `chore/changelog` PR with `## Unreleased`; **`release.yml`** (`release-please`) stays manual until a playable MVP.

Use `powershell -NoProfile -File tools/local-compute.ps1` only to playtest, measure #283 hardware FPS, sign off visuals, or reproduce a CI failure. It routes jobs into lanes within a dynamic 80% CPU/RAM cap: **`fast`** (1 slot: Blender exports and standalone `--import`), **`general`** (2 slots: tests and screenshots), **`soak`** (1 low-priority slot: `playtest_sim mode=spire`), and **`exclusive`** (`-Exclusive` or `perf_report.tscn`: drains every lane for clean FPS numbers). Output streams to `%LOCALAPPDATA%\planet-colony-survivor\logs\`.

```powershell
powershell -NoProfile -File tools/local-compute.ps1 -Status -Tail 20
powershell -NoProfile -File tools/local-compute.ps1 -Label "import" -Exe godot -ArgList "--headless --path . --import"
powershell -NoProfile -File tools/local-compute.ps1 -Label "#N tests" -ImportFirst -Exe godot -ArgList "--headless --path . res://tests/test_runner.tscn --fixed-fps 60"
powershell -NoProfile -File tools/local-compute.ps1 -Label "#N capture" -ImportFirst -Exe godot -ArgList "--path . --resolution 1600x900 --fixed-fps 60 res://tests/screenshot.tscn -- out=tmp.png seed=42 zooms=1.25 clean=both"
powershell -NoProfile -File tools/local-compute.ps1 -Label "#283 perf" -Exclusive -Exe godot -ArgList "--path . --resolution 1600x900 --fixed-fps 60 res://tests/perf_report.tscn -- seed=42"
```

`-ImportFirst` runs `--import` and your test or capture under one slot instead of queueing twice. Import after creating a worktree or switching/merging branches so Godot registers new `class_name` scripts. After #357 lands, run only the affected test areas with `-- area=<name>` (smoke is included). The wrapper stops each step after 30 minutes; raise `-MaxMinutes` only for a longer render or sim. Menu capture uses `tests/menu_screenshot.tscn` with `scene=menu|settings|multi|characters`. Use the screenshot script's args for region, dusk, movement, or a demo base, and capture everything a ticket needs in one launch per scene.

## Pull request images

**Capture only what verifies the change:** HUD work → the affected HUD element or screen; texture, material or model work → a close-up of the affected asset; lighting or time of day → that time-of-day view; invisible logic or audio → the passing `ok` lines (plus a short audio metric or listening note). No filler zooms, extra regions, or unrelated views.

| Level | Evidence |
| --- | --- |
| `logic` | Paste the new passing `ok` lines from the test log. |
| `UI` | One labeled Before and After capture of the affected HUD/screen only. |
| `visual` | Focused labeled Before and After of the affected asset, surface, or view (`seed=42`, one zoom and region unless the ticket names more). |

If the ticket names no level, use `logic` for invisible changes and `visual` for visible ones. Use the base revision for Before and the PR revision for After, with matching settings and reproduction steps. Use a rendered Godot window, because headless mode produces no screenshots. Inspect the images you describe and check they render in the PR. Embed the evidence in the PR and the linked issue before review. If captures are blocked, keep the PR in draft, record the blocker, and finish the pair before marking it ready.

## Review and merge

- The author opens the PR and stops. A separate reviewer (spawned by the coordinator, see [docs/coordinator.md](docs/coordinator.md#review-dispatch)) checks the diff, acceptance, evidence, and mergeability against rules read from `origin/main`. For images it starts with the UI After or the visual After (at 1.25× when the ticket asks for several zooms) and opens others only if needed.
- The reviewer can reuse the author's passing CI run when it names the tested head and the `main` changes since then touch none of the PR's files. Otherwise it reruns CI (`workflow_dispatch` or "Update branch") before using a local Godot slot.
- The reviewer posts one comment whose **first line** is either `APPROVED @ <full or short head sha>` or `CHANGES NEEDED`, with reasons below it. The approval turns the required `review-approved` check green. Only merges from `main` may follow the approved commit; any other new commit needs a new review.
- Every PR has squash auto-merge on (`gh pr merge --squash --auto --delete-branch`), so it merges once `conventional-pr`, `tests (core)`, `tests (features)` and `review-approved` are green. After merge, remove `status:review` and the ticket worktree.
- If evidence or checks cannot be verified, the PR stays open. Approval does not replace the owner's mockup gate.

## Model contract

Use the [art reference](docs/art-direction/reference.png), the [house style anchor and modeling direction rules](docs/art-direction/README.md#house-style-anchor), and the existing Blender generators. One cell is 1.47 m (`scripts/world/space.gd`). Use Blender Z up, front -Y, exporting Y up, front +Z. Ground the origin at the footprint center unless the asset needs a different pivot. Keep `snake_case` names and `anim_`, `lamp_`, and `emit_` identifiers so Godot runtime hookups can use them. Match the 60/30/10 palette in `tools/blender/building_models.py` (`IVORY` hull, `CHARCOAL`/`BRUSHED` framing, `ORANGE`/`CYAN` accents), use a base/body/crown hierarchy with `>= 0.04 m` readable features, and separate adjacent `IVORY` parts with trim or recesses. Avoid ink outlines, cel-shading, grunge noise, text/decals, and coplanar faces. Check mesh/material/draw cost against an equivalent asset (`tests/perf_report.tscn`) and verify shadows and animation at gameplay zoom. Commit intended outputs and their import metadata.

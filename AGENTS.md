# Planet Colony Survivor

Rules for every agent: Claude, Gemini and Codex. Claude loads this file through [CLAUDE.md](CLAUDE.md).

## Where to start

- **Working one ticket?** Read your issue and [COLLABORATION.md](COLLABORATION.md); all of it applies to you. Start with the issue's listed files, search for symbols with `rg`, and open only the ranges you need. Find the relevant `_test_*` function before opening `tests/test_runner.gd`. Narrow reads save quota and keep unrelated logic out of context.
- **Coordinating?** Also read [docs/coordinator.md](docs/coordinator.md): dispatch order, routing, quota, the open-PR cap and review dispatch.
- [README.md](README.md) holds the game design scope and controls. Each plan under `docs/` starts with a `Status:` line, and only `active` plans describe work still to do.

## Git and pull requests

- Never push to `main`. Branch from `origin/main` as `<type>/<slug>` (`feat/`, `fix/`, `chore/`, `docs/`, `test/`, `refactor/`, `perf/`, `ci/`), one worktree per ticket. Use Conventional Commits for commits and PR titles (`feat(power): ...`, `fix(save): ...`).
- Open a PR with `Closes #<N>` and the ticket's [evidence](COLLABORATION.md#pull-request-images), then stop. A separate reviewer approves it by commenting `APPROVED @ <head sha>`. That turns the required `review-approved` check green, and squash auto-merge does the rest.
- `main` requires up-to-date branches. To catch up, merge `main` into your branch (GitHub's "Update branch"); don't rebase. An approval survives a merge from `main` but not a rebase or a new commit of yours.

## Tests and compute

- "Run the tests" means: push the branch and read the GitHub Actions result, `tests (core)` and `tests (features)`, plus `tests (art)` on asset or shader PRs. This replaces any personal or global instruction to run tests locally before finishing.
- A green run counts only if your new `ok` lines are in the log. Any `SCRIPT ERROR` fails the run.
- There is no lint or type-check command. Report them as "not available" and don't add tooling.
- Run Godot or Blender on the owner's PC only to playtest, measure hardware FPS (#283), sign off visuals or reproduce a CI failure, and always through `tools/local-compute.ps1`. See [COLLABORATION.md](COLLABORATION.md#cloud-ci-first-and-local-compute).

## Godot and GDScript

- Windows and Godot 4.8.0 are the current target. `scenes/main.tscn` renders in 3D while gameplay runs in a hidden `Logic` Node2D. Keep pixel-to-metre conversion in `scripts/world/space.gd` so simulation and visuals agree. See [the 3D port plan](docs/plan-3d-port.md).
- Use typed variables, parameters, returns and signals. Use tabs, `PascalCase` class names, `snake_case` files and members, `_` for private helpers, and `UPPER_SNAKE` constants. Start scripts with class/extends and a `##` purpose comment. Use explicit types for values read from untyped Dictionaries because `:=` cannot infer them.
- Use shared sheet-size constants. If the sheet layout changes, check `Items`, `World`, `ColonistSprite`, `resource_sprite.gdshader`, `hud.gd`, and the sheet-size tests together so UVs and frames agree.
- Commit source `.uid` and `.import` metadata so Godot resolves resources consistently. Keep generated caches, exports, and raw Blender frames out of git. Preserve intended `project.godot` changes because the owner's editor can rewrite it.
- Use original art with smooth filtering. When reviewing captures, check grounding, scale, shadows, missing textures, and HUD readability. Update the README when controls, layout, or the art pipeline changes.

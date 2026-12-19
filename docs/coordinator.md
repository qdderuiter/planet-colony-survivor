# Coordinator guide

Status: active. For the session that dispatches tickets, spends quota, and starts reviewers. Agents working one ticket don't need this page; they follow [COLLABORATION.md](../COLLABORATION.md). The reasons behind these rules are in [plan-workflow.md](plan-workflow.md).

## Dispatch order

Work through **active milestone tickets first** (currently `MVP — Playable Colony & Mood`), then the remaining ready tickets in P1, P2, P3 order and numeric sequence. Skip trackers, blocked tickets, and existing claims. The owner can override routing or priority.

## Open-PR cap

Keep **at most 8 open PRs**, not counting the bot's `chore/changelog`. At 8, start nothing new: review, fix, or merge first. `main` requires up-to-date branches, so every merge puts the other open PRs behind, and each needs "Update branch" plus a new CI run. Fewer open PRs means fewer of those rounds and fewer hot-file conflicts.

## Routing and delegation (T3 Code)

- **GitHub milestone and labels (`agent:*`, `model:*`, `effort:*`) are the single source of truth for dispatch.** The issue's `## Routing` block repeats them. Model names live in the labels and the [issue templates](../.github/ISSUE_TEMPLATE); this page names only defaults.
- **Gemini default for the playable MVP:** every Gemini ticket runs on `antigravity` / `gemini-helium` with `thought_level` and label `model:gemini-helium`, keeping the ticket's effort.
- **Claude quota pooling:** `claude-sonnet-5-5` tickets may run on `antigravity` or `claudeAgent`. Prefer the provider named on the ticket and fall back to the other when rolling or weekly quota runs low.
- **Codex assets: the cheapest model that meets the reference.** Use `gpt-6.1-terra` for single meshes and shaders, and `gpt-6.3-astra` only for rigs, multi-clip animation, or cinematics. The first version matches silhouette, palette, and scale; detail passes are separate tickets.
- Execute directly when the current session matches the routing. Otherwise call `orchestrator_capabilities` before the first `delegate_task`, use `isolation: "worktree"`, and pass only the issue, files, acceptance checks, and evidence level. Use `thought_level` on Antigravity, `effort` on Direct Claude, and `reasoningEffort` on Codex. Changing the coordinator's model replays its history and costs quota.
- Run **up to two active delegates per provider** (`antigravity`, `claudeAgent`, `codex`); the owner can raise that to three. A fix round sent to a finished author takes a slot too. As rolling or weekly quota runs low, finish open PRs first, and resume the same model after reset.
- **Hot-file serialization (across all providers):** run tickets that touch the same hot file one at a time: `scripts/ui/hud.gd` (so two Gemini slots mean at most one `hud.gd` ticket plus one non-HUD ticket), `scripts/main.gd`, `tests/test_runner.gd` (until #357 lands), `tests/screenshot.gd`, and shared core files when they overlap (`items.gd`, `recipes.gd`, `player.gd`, `stopgap_views.gd`). Authors list expected touched files in their claim comment.
- **Codex mockup gate (active milestone only):** if the highest-priority ready Codex ticket in the active milestone has `needs:mockup` or an unchecked Nano Banana box, start its gate immediately. Run stages 1 and 2 of the [mockup flow](art-direction/mockup-flow.md): write `spec.md`, get the five views from one `image-generator` (Nano Banana) conversation using the [brief template](art-direction/README.md#nano-banana-mockup-brief-template) with the [art reference](art-direction/reference.png) attached, check each view before the next, show the owner the set, save it under `docs/art-direction/mockups/<issue>/`, switch to `mockup:approved`, then dispatch.

## Coordinator model choices

- Coordinate on Direct Claude Sonnet 5.5 at medium. Use Opus for planning or workflow changes. Tickets carry their own routing, so no separate Gemini orchestrator is needed.
- Use Direct Claude Haiku 5.5 at medium for summaries, routine drafts and ticket refinement, with context below 100k. If confidence is below 4/5, scope exceeds three files or touches a shared contract or save schema, or context approaches 100k, ask for a compact second opinion: Antigravity Sonnet 5.5 at low for gameplay or architecture, Helium at low for UI or scenes, and Antigravity Opus 5.5 at medium only when Sonnet finds a cross-cutting design gap.
- Direct Claude covers small gameplay loops and Claude quota spillover when ticket routing allows it. Check both rolling and weekly limits.
- Hand off at a clean checkpoint around 180k–250k context. Record issue, branch, SHA, routing, passing commands, remaining checks, next step and gotchas in `docs/handoffs/<issue>-<slug>.md`, resume from that file and the ticket in a fresh session, and remove the handoff after merge.

## Review dispatch

- Start one reviewer per ready PR: `claudeAgent` / `claude-haiku-5-5` at medium, `isolation: "worktree"`. Tell it to `git fetch` and read the rules from `origin/main`, to check the PR head with `gh pr view <N> --json headRefOid` (not the author's report), and to post its verdict as a PR comment whose first line is `APPROVED @ <head sha>` or `CHANGES NEEDED`. A push after the review starts needs a fresh reviewer at the new head.
- Fix small findings yourself (a comment, a string, an unnamed number, a README typo) and request a fresh review. Larger fixes go back to the author.
- Run the full suite on `main` (`workflow_dispatch`, tier `all`) every five merges. If it fails, bisect those five merges.

## Backlog

- When an owner question implies a nontrivial change, offer to draft a ticket from the matching [issue template](../.github/ISSUE_TEMPLATE). Draft with Haiku first, then have Antigravity Sonnet at low check priority, dependencies and routing. Opus can assess major dependency shifts.
- **Oversized stories:** have Haiku draft small children from the issue text, check that each stands alone, post each with `Split from #N`, then close the parent with the links.
- Keep issue titles, routing labels and trackers #97 and #183 in sync. For a routing overview, run `python tools/routing_manifest.py` (prints a Markdown table from live issues); it is not committed, so it can't go stale.

## Housekeeping

- After merges, run `powershell -NoProfile -File tools/prune-worktrees.ps1` to list removable worktrees (clean and merged or closed), then add `-Apply` to remove them. Each worktree keeps its own `.godot` import cache, so stale ones cost disk space and slow searches.
- Keep the owner's main checkout on `main` for playtesting; don't run agent work there.

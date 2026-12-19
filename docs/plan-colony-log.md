# Plan: F2 Colony log (goals and gentle onboarding)

Status: done (issue #65).

Written by Opus on 2026-12-12. Quinten picked "F1 3D look, then F2 colony log"; F1 is mostly covered by the visual-fidelity thread, so F2 goes first (see `docs/plan-next-features.md`). Implemented by Sonnet in one PR. Issue #65, tracker #71.

## 1. Player-facing
- A **next goal line** in the HUD, top left under nothing else (left of the clock area, not over the hotbar): a small badge planet (reuse `BadgeIcon` from the menu style) + the goal title + a faint progress like `2 / 5` when a goal counts. When a goal completes: a warm chime-free toast "Goal done: Make your first iron plate" for 3 s (amber pill, the Sunrise style), and the line slides to the next goal.
- **L opens the Colony log**: a GlassPanel (menu style) on the right side, does not pause (like the build menu). It shows the current chapter's goals with ticks, each with a one-line hint, finished chapters collapsed to a single line "Chapter 1 · Landfall: done on day 1", and the next chapter as a locked line. Esc or L closes it. While open, the player's movement keys don't move the colonist (same pattern as the build panel).
- **Rewards**: some goals drop a small bundle at the crash pod ("+6 iron plate"), shown in the toast. Rewards go into the crash pod storage if it has one, else spawn as pickups next to it.
- Hints point to the right key ("Press B, Processing tab, Smelter").
- A setting to hide the goal line is out of scope; L toggles the panel only.

## 2. Goals (const table, `scripts/core/goals.gd`, `class_name Goals`)
Each row: `id`, `chapter`, `title`, `hint`, `check` (a kind + parameters, see 3), optional `count`, optional `reward` `{item: n}`. Chapters unlock when every goal of the previous one is done. About 20 goals:

**Chapter 1 · Landfall**
1. `mine_regolith`: Mine 10 regolith. Hint: face a red rock and hold Space. (`collect regolith 10`)
2. `mine_iron`: Mine 6 iron ore. (`collect iron_ore 6`)
3. `build_smelter`: Build a smelter. (`build smelter`) reward 4 regolith
4. `first_plate`: Make your first iron plate. (`make iron_plate 1`) reward 4 iron_plate
5. ~~`stay_alive`: Refill oxygen at the crash pod.~~ Obsolete: removed with the oxygen mechanic, see `docs/plan-remove-oxygen.md`.

**Chapter 2 · Hands off**
6. `build_drill`: Build a drill on a deposit. (`build drill`)
7. `build_hub`: Build a drone hub. (`build drone_hub`)
8. `auto_plates`: Have drones carry 20 items. (`event drone_delivery`, count 20) reward 6 iron_plate
9. `build_crate`: Build a crate or silo to store things. (`build_any [crate, silo]`)

**Chapter 3 · Lights on**
10. `build_solar`: Build 2 solar panels. (`build solar`, count 2)
11. `build_battery`: Build a crystal battery. (`build battery`)
12. `night_power`: Keep power above half through a night. (`event night_powered`: at 05:00 the grid ratio never dropped below 0.5 since 20:00)
13. `zones`: Open the zone view with Z. (`event zones_opened`)

**Chapter 4 · Industry**
14. `build_refinery`: Build a refinery. (`build refinery`)
15. `first_glass`: Make glass. (`make glass 1`)
16. `build_fabricator`: Build a fabricator. (`build fabricator`)
17. `first_circuit`: Make a circuit. (`make circuit 1`) reward 2 circuit
18. `build_extractor`: Build a vein extractor in a vein zone. (`build vein_extractor`)

**Chapter 5 · Neighbours**
19. `build_dome`: Grow biomass in a grow dome. (`make biomass 5` from a dome; simplest: `build grow_dome`)
20. `build_habitat`: Build a habitat dome. (`build habitat`)
21. `first_settler`: Welcome your first settler. (`event settler_arrived`)
22. `three_settlers`: Grow the colony to 3 settlers. (`settlers 3`)

**Chapter 6 · The signal**
23. `build_spire`: Build the Signal spire. (`build signal_spire`)
24. `send_signal`: Send the signal. (`event signal_sent`) The final toast uses `show_big`.

Check item and building ids against `Items.ITEMS`, `Buildings.DEFS` and `Recipes` and fix any that differ (e.g. if glass or circuit come from another machine, keep the goal but correct the hint). Add a test that every id in the table exists.

## 3. Checks (`scripts/core/goal_tracker.gd`, `class_name GoalTracker extends Node`, owned by `main.gd`)
- Kinds: `collect <item> <n>` (from `World.deposit_mined`, counts items mined by hand or drill), `make <item> <n>` (a new `World.item_made(item, n)` signal emitted by `Machine` when it outputs), `build <id> [count]` (from `World.building_placed`; count = buildings of that id existing now, so it also works after a load), `build_any [ids]`, `settlers <n>` (colony size), `event <name>` (a `GoalTracker.note(event)` call from the right place: player oxygen refill start, drone drop-off, Z overlay on, colony settler_added, spire signal_sent; a night check in the tracker using `GameClock`).
- Progress counters per goal in a Dictionary; `done: Dictionary` goal id -> day finished. `current_chapter()`, `active_goals()`, `next_goal()`.
- Already-true checks are evaluated when a chapter opens (e.g. you built a drill before chapter 2), so goals tick at once.
- Save: `to_save()`/`from_save()` with `done` and counters, stored in `World.snapshot()` under `"goals"` (keep `SAVE_VERSION` 2: a missing key means a fresh log). Old saves load with an empty log and then auto-tick the build/settler goals that are already true.
- Pacing log: when a goal completes, keep `done[id] = GameClock.day_number() + time fraction` (float). `tests/production_sim.gd` is not changed; a playtest can read the days from the log panel ("done on day 3").

## 4. Code touch points
`scripts/core/goals.gd` (new, data), `scripts/core/goal_tracker.gd` (new), `scripts/ui/colony_log.gd` (new panel), `scripts/ui/hud.gd` (goal line + toast; keep its draw style), `scripts/main.gd` (create tracker, wire signals, save/restore through the world snapshot or main's save_data), `scripts/buildings/machine.gd` (emit `item_made`), `scripts/world/world.gd` (signal + snapshot key), `scripts/player/player.gd` (L toggles the log, oxygen refill event, block movement while open), `scripts/core/input_setup.gd` (`toggle_log` on L), drone/logistics drop-off event, `TerrainView` zone toggle event, HUD help text and README controls.

## 5. Tests (`check` each)
Every goal's ids exist; chapter 1 is active at start; mining 10 regolith ticks goal 1; building a smelter ticks goal 3 and gives the reward to the crash pod; a machine output emits `item_made`; chapter 2 opens only after chapter 1 is done; already-built drill ticks at chapter open; save/restore keeps done goals and counters; an old snapshot without `goals` loads; L opens and closes the panel and blocks movement; the toast appears on completion.

## 6. Screenshots
`tests/screenshot.gd` gains `log=1` (panel open) and `goals=<n>` (mark the first n goals done). Shots at seed 42 zoom 1.25: start of game (goal line), `demo=1 goals=9 log=1`, and a toast frame. Check: readable over the terrain, matches the Sunrise menu style, does not cover the hotbar, clock or build panel.

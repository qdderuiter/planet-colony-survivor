# Plan: save and load

Status: done.

Written by Opus on 2026-12-12 for Quinten's ask "Save/load menu can be added". Implemented by Sonnet on one branch, one merge-commit PR. Builds on the save-ready state from PR 62 (`World.snapshot()` / `World.restore()`, `to_save`/`from_save` on buildings, inventory, colony and settlers).

## 1. Player-facing behaviour
- **Pause menu (Esc).** In a run, Esc opens a frosted-glass pause menu (same look as the main menu panels, `MenuTheme` + `NeonButton`) when nothing else is open. Esc keeps its old job first: it cancels build placement, the build panel and a machine recipe panel; only when none of those are open does it open the pause menu. Opening it pauses game time (`GameClock` speed 0) and blocks player input; closing restores the previous speed.
  Buttons: **Resume**, **Save game**, **Load game**, **Settings** (reuse the main menu settings panel if easy, otherwise skip), **Quit to menu**, **Quit to desktop**.
- **Save slots.** 3 manual slots plus 1 autosave slot. Save game shows the 3 slots with a summary line each ("Day 4, 14:20 · 23 buildings · 3 settlers · saved 12 Dec 10:41" or "Empty"); choosing one writes it (confirm before overwriting a used slot). Load game shows all 4 slots; choosing a used one loads it.
- **Autosave** every in-game dawn (day rollover in `GameClock`) and on Quit to menu / Quit to desktop, into the autosave slot. A short HUD message "Saved" via `hud.show_message`.
- **Main menu.** A **Continue** button above Single player when any save exists: loads the newest slot (by saved time). **Load game** button under it opens the same slot list as a menu panel. Single player stays "new game" (then character select).
- **Quick keys:** F5 quicksave to the autosave slot, F9 quickload it. Add both to the HUD help text.

## 2. What a save contains
File `user://saves/slot_<n>.json` (`autosave.json` for the autosave), JSON text:
```
{ "format": 1, "game_version": <ProjectSettings application/config/version or "">,
  "saved_at": <unix time>, "summary": {...}, "world": World.snapshot(), "players": [...] }
```
- `world`: `World.snapshot()` as today, plus two additions in `World`:
  - **Changed deposits**: depleted cells and cells with reduced `hits` (diff against a fresh `WorldGen` for the seed). Store as `"deposits": [[x, y, hits], ...]` with hits 0 for depleted. On restore, apply after generating: erase depleted cells (and call the same view updates `hit_deposit` uses), set `hits` on the rest. Bump `World.SAVE_VERSION` to 2 and keep reading version 1 (no deposits key).
  - **Ground pickups** (`scripts/world/pickup.gd`): item, count, position. Restore spawns them again.
- `players`: per player index: character id (`GameSession.character_ids`), position (px), facing, inventory (oxygen was saved too until it was removed; old saves with it still load) (`Inventory.to_save`). Build state, panels and mine progress are not saved.
- `GameClock.speed_index` is not saved; a loaded game starts at 1x.

## 3. Code layout
- **New `scripts/core/save_system.gd`** (`class_name SaveSystem`, static functions, no autoload needed): `slot_path(slot: int) -> String` (slot 0 = autosave), `write(slot, data) -> Error`, `read(slot) -> Dictionary` (empty on missing/corrupt; never crash on bad JSON), `summary(slot) -> Dictionary`, `newest_slot() -> int` (-1 if none), `has_any() -> bool`, `delete(slot)`. Writes go to a `.tmp` file first then rename, so a crash mid-write never breaks a slot. Constants `SLOTS := 3`, `AUTOSAVE := 0`, `DIR := "user://saves"`.
- **`scripts/core/game_session.gd`**: add `static var pending_load: Dictionary = {}`. The main menu (Continue/Load) fills it and changes scene to `main.tscn`.
- **`scripts/main.gd`**: split `_ready` into setup steps. If `GameSession.pending_load` is set: use its seed, generate, `world.build(gen)`, **don't** place a fresh crash pod (it is in the saved buildings), `world.restore(save.world)`, spawn players and apply their saved state, set character ids from the save; then clear `pending_load`. Add `func save_data() -> Dictionary` and `func load_data(d: Dictionary) -> void` (in-run quickload: reload the scene via `pending_load` + `get_tree().reload_current_scene()`; simplest and safe).
- **New `scripts/ui/pause_menu.gd`** (CanvasLayer + Control, built in code like `main_menu.gd`), added by `main.gd`. Reuse `MenuTheme`, `NeonButton`, the `_open_panel` pattern. Slot list as a small reusable `scripts/ui/menu/save_slot_list.gd` (VBox of NeonButtons with summaries) used by both pause menu and main menu.
- **`scripts/player/player.gd`**: when `cancel` is pressed with no build state and no panel open, call the pause menu (via a signal or the HUD) instead of nothing. Player input ignored while `get_tree().paused`-equivalent flag is set (use a `World`/`GameSession` flag `menu_open`, not `SceneTree.paused`, so the menu UI and tweens still run; or set the pause menu `process_mode = PROCESS_MODE_ALWAYS` and use `SceneTree.paused`, whichever is simpler and keeps tests green).
- **`scripts/core/input_setup.gd`**: shared actions `quick_save` (F5), `quick_load` (F9).
- **Autosave on dawn**: `GameClock` emits a new typed signal `day_started(day: int)`; `main.gd` connects it to an autosave.

## 4. Tests (`tests/test_runner.gd`, one `check` each)
1. `SaveSystem` write/read round trip to a test dir (override `DIR` via a static var so tests don't touch real saves); summary text; `newest_slot`; corrupt file reads as empty; tmp-then-rename leaves no `.tmp`.
2. Deposit diff: mine a deposit to empty and hit another once, snapshot, rebuild a fresh world from the seed, restore: same deposit dictionary for both cells; version 1 snapshot (no deposits key) still restores.
3. Pickups round trip.
4. Player state round trip: position, inventory, character id.
5. Full main-scene load: instance `main.tscn` with `pending_load` set from a save made in another instance; same building count, same elapsed, player at the saved cell, no extra crash pod.
6. Pause menu: Esc with nothing open opens it and sets speed 0; Esc again closes and restores speed; Esc while placing cancels placement and does not open it.
7. Main menu shows Continue only when a save exists.

## 5. Screenshots (PR)
- `tests/menu_screenshot.tscn` gains `scene=pause` and `scene=load` (slot list with 1-2 fake saves) and the main menu with Continue. `zoom=1.25` in-game shot with the pause menu open over the base (`demo=1 pause=1`).
- Check: readable, glass style matches the main menu, nothing pure black.

## 6. Out of scope
Cloud saves, multiple save profiles, co-op player 2 join on load (save the array; load spawns as many players as saved), save thumbnails (later: a small viewport capture next to each slot).

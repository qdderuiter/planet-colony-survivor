# Plan: remove the oxygen mechanic

Status: done (PR #90).

Quinten (2026-12-12): remove O2 altogether, top priority. Players no longer have a tank, nothing drains,
nobody passes out, and the oxygen generator building is gone. Old saves must still load.

## Changes

1. **Player** (`scripts/player/player.gd`): drop `TANK`, `TANK_SECONDS`, `REFILL_RATE`, the pass-out
   timer consts, `oxygen`, `refilling`, `_process_oxygen`, `pass_out` and the 0.4 speed penalty.
   `to_save` stops writing `"oxygen"`; `from_save` ignores it if present.
2. **Buildings**: delete `scripts/buildings/oxygen_gen.gd` (+ `.uid`) and its `Buildings.DEFS` entry.
   Remove `refills_oxygen_at`/`draw_oxygen` from `building.gd` and `crash_pod.gd` (and the pod's oxygen
   ring in `_draw`). Pod info: "Home. Stores items and makes 6 power." Grow dome info: "...biomass for food...".
   Remove `oxygen_gen` from `tests/model_sheet.gd`, `tests/screenshot.gd` demo base, `tools/blender/export_glb.py`
   and `building_models.py` BUILDINGS lists; delete `assets/models/buildings/oxygen_gen.glb` (+ `.import`).
3. **Habitat / settlers**: no air need. Remove `is_aired`, `POD_AIR_CELLS`, the "No air" tag and
   "aired" text; callers in `scripts/npc/colony.gd` and `settler.gd` drop the air condition.
4. **Build ghost**: remove the oxygen range circle and the preload.
5. **HUD**: remove the O2 bar over players (`_draw_o2_bar`, `O2_BAR_H`, "refilling"). Keep name tags
   where they are or move them down to sit where the bar was if they were offset for it.
6. **Colony log**: remove goal `stay_alive` (chapter 1 keeps four goals; a biomass goal would force a
   jungle trip before chapter 2). Make sure an old save that lists `stay_alive` still loads (unknown goal ids ignored).
   Remove the `oxygen_refill` goal event.
7. **Save compatibility**: `World` load skips buildings whose id is no longer in `Buildings.DEFS`
   (old `oxygen_gen`) instead of crashing. Player load ignores `oxygen`. Add tests for both.
8. **Tests**: remove the oxygen drain/refill/pass-out and oxygen-gen tests; adjust habitat/settler
   tests to the no-air rule; add checks: Player has no `oxygen` property, `oxygen_gen` not in DEFS,
   loading a snapshot with an `oxygen_gen` building and a player `oxygen` field works.
9. **Docs**: README (remove the Oxygen bullet, habitat air text, build list), CLAUDE.md project line,
   mark oxygen lines in `docs/plan-next-features.md` (dust storm O2 drain, rover, revive) as obsolete.

# Plan: production, build menu, zones, drones and settlers

Status: done. Section 10's pacing targets are still checked by `tests/production_sim.gd`.

Written by Opus (planner) on 2026-12-12 for Quinten's ask: "an interactive build menu on B, and buildings like a refinery, machines, a water pump, a house, a silo and an extractor; play should feel like a factory game, but tempered and our own." Implemented by Sonnet, one issue per branch, one merge-commit PR per milestone (or per issue when an issue is large). Tracking issue: #19.

## 1. Vision
You crash-land, mine by hand, then slowly hand the work to machines: a drill or extractor digs, drones carry, a smelter, refinery and fabricator turn twelve minerals into parts, and a few settlers move into domes next to your base. The fun is watching a small, tidy base run itself while you explore and plan the next link of the chain. The end goal is a **Signal spire**: a tall beacon that calls more settlers. The game continues after it.

### Tempered-scope principles
1. **No belts, no pipes, no wires.** Drones are the only logistics. Power stays one shared grid (`PowerGrid`). Water is an item that drones carry.
2. **Small catalogue.** 16 buildings in the menu (7 existing + 9 new), 3 machine types with recipes, about 13 new items, 3 tiers. Adding content means adding rows to const Dictionaries (`Buildings.DEFS`, `Recipes.RECIPES`, `Items.ITEMS`), never new systems.
3. **One cell grid.** Footprints are 1x1, 2x1, 2x2 or 3x3 cells of 64 px. Rotation is 90 degree steps.
4. **Cozy failure.** Machines pause when short of input or power. Settlers never die; unmet needs make them stay home.
5. **Original.** Our own names, art (Blender scripts in `tools/blender/`), UI and recipes. Nothing copied from another game; genre ideas only.
6. **Logic stays 2D, views are 3D** (`docs/plan-3d-port.md`). Every rule is tested headless in `tests/test_runner.gd`.

## 2. What already exists (2026-12-12, main at 7d79158)
- `Buildings.DEFS` (scripts/core/buildings.gd): crate, smelter, drill, drone_hub, solar, battery, oxygen_gen, plus crash_pod (not in the menu). Fields: name, cost, script, model, color, power, info, needs_deposit. `ORDER` lists the menu cycle; `cost_text`, `can_afford`, `pay`.
- Buildings (scripts/buildings/): `Building` base (StaticBody2D, `storage: Inventory`, `power_use`, `power_output`, `interact`, `has_output`, `take_output`, `accepts_delivery`, `deliver`, `is_storage`). Smelter makes iron plates from iron ore only. Drill mines one deposit forever. Drone hub owns 2 drones (radius 8 tiles, carry 10, speed 150 px/s) that move drill/smelter output to the smelter first, then the nearest crate.
- Items (scripts/core/items.gd): 12 minerals from deposits (regolith from rock, iron_ore, copper_ore, titanium_ore, coal, bauxite, sulfur, gold_ore, uranium_ore, salt, lithium_ore, crystal) plus water, biomass, wood and iron_plate. Regions: red plains (iron, copper, titanium), jungle (coal, bauxite, plants), highlands (crystal, sulfur, gold, uranium), shore (salt, lithium).
- World (scripts/world/world.gd): `buildings` is a cell -> Building dictionary (every building is 1x1), `placement_error`, `place_building`, `remove_building`, `PowerGrid`. `WorldGen` already has per-ore vein noise (`_veins`) that makes ore provinces.
- Build mode today (scripts/player/player.gd `_process_build`): B toggles, Q/R cycle `Buildings.ORDER`, Space places at the facing target cell, X demolishes with a full refund. HUD shows one line "BUILD name (n/N) Cost". The ghost is a 2D tint square in `target_marker.gd` (hidden Logic layer, so invisible in 3D). `hud.gd` already has `_mouse_cell` (camera ray to map cell).
- 3D views: `StopgapViews._on_building_placed` loads `Buildings.DEFS[id].model`. Drones have no 3D view yet. 3D port phases D to H are still open; phase F planned "ghost, picking"; this plan's ghost issue replaces that part of phase F.
- Models: `tools/blender/building_models.py` (Kit with box/cyl, `anim_*`, `lamp_*`, `emit_*` naming, palette HULL/SLATE/STEEL/... with `_lin`) and `export_glb.py` (`BUILDINGS` list, `--asset name`), output `assets/models/buildings/*.glb`. No save system exists.

## 3. Build menu UX
- **B toggles the build panel** for that player. The panel docks on the left side (P1) or right side (P2) so split co-op later works; it is a frosted-glass panel like the help box (`hud.gd _glass`).
- **Category tabs** along the top: Extraction, Processing, Logistics, Power, Life, Colony. Keyboard: Q/E (or 1-6) switch tabs; mouse click on a tab. Controller later: LB/RB.
- **Building cards** in a grid (3 per row): icon preview (the glb rendered to a thumbnail at runtime), name, cost lines `Iron plate 6/4` with the have count green when enough and red when short (counts from the player's inventory; later also the base), power `-3` or `+8`, footprint `2x2`. Locked cards are dimmed with the unlock hint ("Make glass to unlock"). Arrow keys / WASD move the focus; hover focuses with the mouse.
- **Info pane** under the grid for the focused card: the `info` text, recipes it runs (inputs -> outputs, seconds), placement rule ("on a deposit", "at the water edge", "in a vein zone"), zone bonus.
- **Choosing** a card (Space/Enter/click) closes the panel and starts **placement**: a translucent copy of the model (the ghost) snaps to cells, green tint when valid and affordable, red with the reason as a tag ("Clear the deposit first", "Need 2 more glass"). The footprint cells are outlined on the ground. Range rings show for drone hub (logistics radius) and oxygen generator (refill radius).
- **Cursor**: P1 with a mouse uses the cell under the mouse if it is within `BUILD_RANGE` (8 cells) of the colonist; otherwise (or with keyboard only) the facing target cell, like today. R rotates 90 degrees. Space or left click places; placement stays active for the same building until cancelled (B, Esc or right click), so rows of solar panels are quick. X in placement or with the panel closed demolishes (unchanged refund rule).
- **Pause decision:** the panel does **not** pause the game. Time is shared between co-op players and the game already has P to pause and speed controls. While the panel is open that player's movement and use keys drive the panel only; placement works while paused (planning on pause is cozy). Recorded in the HUD help text.
- **Controller (later, not in this plan's issues):** Y opens, LB/RB tabs, d-pad cards, A choose, B cancel, right stick nudges the cursor.

## 4. Data model changes
`Buildings.DEFS` gains these fields (defaults keep old entries valid):

| Field | Type | Default | Meaning |
|---|---|---|---|
| `category` | String | "" | Tab id from `Buildings.CATEGORIES`; "" = not in the menu (crash pod) |
| `size` | Vector2i | (1, 1) | Footprint in cells before rotation |
| `place` | String | "land" (or "deposit" when `needs_deposit`) | `land`, `deposit`, `water_edge`, `zone_vein` |
| `machine` | String | "" | Recipe group the building runs (`smelter`, `refinery`, `fabricator`, `grow_dome`) |
| `unlock` | Dictionary | {} | `{"item": "glass"}`: unlocked once the colony has seen that item; {} = from the start |
| `rotatable` | bool | true when size is not square | R allowed in placement |
| `zone_bonus` | Dictionary | {} | `{"zone": "sunny", "mult": 1.25}` |

New consts: `Buildings.CATEGORIES := ["extraction", "processing", "logistics", "power", "life", "colony"]` with display names; `Buildings.ORDER` is replaced by `Buildings.in_category(cat) -> Array[String]` (menu order = key order in DEFS). Helpers: `size_of(id, rot)`, `footprint(id, anchor, rot) -> Array[Vector2i]`.

New autoload `Recipes` (scripts/core/recipes.gd): `const RECIPES := {"iron_plate": {"machine": "smelter", "in": {"iron_ore": 1}, "out": {"iron_plate": 1}, "time": 3.0, "unlock": {}}, ...}` with `for_machine(machine) -> Array[String]`.

World: `buildings` stays anchor cell -> Building (unique values, so `buildings.values()` loops keep working); new `_occupied: Dictionary` cell -> Building for every footprint cell; `building_at` reads `_occupied`. Building gets `rot: int` (0..3) and `size: Vector2i`; its position is the footprint centre. `World.seen_items` (Dictionary used as a set) feeds unlocks.

## 5. Building catalogue (16 in the menu)
Costs are first guesses; the balance issue (#57) tunes them. Power: negative = draws, positive = makes.

| Id | Name | Tab | Size | Power | Cost | Role | Unlock |
|---|---|---|---|---|---|---|---|
| drill | Drill (existing) | Extraction | 1x1 | -3 | regolith 10, iron_plate 4 | Mines one deposit forever | start |
| shore_pump | Shore pump | Extraction | 1x1 | -2 | regolith 6, iron_plate 4 | Water, 1 per 2 s, on a land cell touching water | start |
| vein_extractor | Vein extractor | Extraction | 2x2 | -6 | iron_plate 10, aluminium 4, copper_wire 6 | Zone ore, 1 per 1.5 s, never runs out, only in a vein zone | aluminium |
| smelter | Smelter (existing, gets recipes) | Processing | 1x1 | -3 | regolith 15, iron_ore 5 | Heat recipes | start |
| refinery | Refinery | Processing | 2x2 | -6 | iron_plate 12, glass 4, copper_wire 6 | Wet chemistry recipes | glass |
| fabricator | Fabricator | Processing | 2x2 | -5 | iron_plate 10, copper_wire 10, glass 2 | Parts recipes | copper_wire |
| crate | Storage crate (existing) | Logistics | 1x1 | 0 | regolith 8 | 16 slots | start |
| silo | Silo | Logistics | 2x2 | 0 | regolith 20, iron_plate 10 | 24 slots, optional item filter, drones prefer it | start |
| drone_hub | Drone hub (existing, reworked) | Logistics | 1x1 | -2 | regolith 12, iron_plate 8 | 3 drones, radius 10 | start |
| solar | Solar panel (existing) | Power | 1x1 | +8 day | regolith 4, iron_plate 6 | +25% in a sunny flat | start |
| battery | Crystal battery (existing) | Power | 1x1 | stores 600 | crystal 4, iron_plate 4 | Night buffer | start |
| burner_gen | Burner generator | Power | 2x1 | +10 while fuelled | regolith 10, iron_plate 6 | Burns coal (30 s), wood (15 s) or biofuel (60 s) | start |
| ~~oxygen_gen~~ | ~~Oxygen generator~~ (obsolete: removed, see `docs/plan-remove-oxygen.md`) | Life | 1x1 | -4 | regolith 6, iron_plate 6 | Water + biomass -> oxygen | start |
| grow_dome | Grow dome | Life | 2x2 | -3 | glass 8, iron_plate 4, regolith 6 | Water 1 -> biomass 2 per 8 s, +50% in fertile ground | glass |
| habitat | Habitat dome | Colony | 2x2 | -1 | wood 12, regolith 12, glass 4, frame 2 | 2 beds and a small pantry for settlers | frame |
| signal_spire | Signal spire | Colony | 3x3 | -20 while charging | frame 6, titanium_bar 6 | Goal: fill with parts, charge, send the signal | circuit |

### Model briefs (all made by `tools/blender/building_models.py`, exported with `export_glb.py --asset <id>`)
Shared rules: 1 cell = 1.47 m, footprint fills about 85% of its cells, front faces -Y in Blender (+Z in glb), palette HULL/SLATE/STEEL plus one accent per machine, colours through `_lin()`, parts named `anim_*`, `lamp_*`, `emit_*`. Height relative to the colonist (about 1.7 m) and trees.
- **Shore pump** (1x1, ~1.2 m): squat slate housing on four short legs, intake pipe angled down out of the front into the water, teal glass sight tube (`emit_level`), side flywheel `anim_wheel`.
- **Silo** (2x2, ~3.2 m): ribbed hull cylinder with a shallow conical cap, one green accent band, ladder and side hatch, round drone pad on top with `lamp_pad`, small fill window `emit_fill`.
- **Burner generator** (2x1, ~1.6 m): firebox block with an amber grate `emit_fire`, short stack with a spinning heat cap `anim_cap`, fuel hopper on the side, cable reel.
- **Refinery** (2x2, ~2.6 m): two upright tanks (one with a sulfur-yellow band), a thin column, pipe bridges and valve wheels, open stirring vat with `anim_paddle`, sight glass `emit_glass`.
- **Fabricator** (2x2, ~1.8 m): low workshop with a glass roof strip, a gantry arm `anim_gantry` over a work bed, work light `lamp_work`, blue status strip `emit_status`.
- **Vein extractor** (2x2, ~2.8 m): open frame tower over a bore with a big rotating head `anim_head`, ore chute into a side bin, hazard stripes, beacon `emit_beacon`.
- **Grow dome** (2x2, ~2.0 m): glass half dome (alpha) over planter beds with stylised plants, water tank at the side, warm grow light `lamp_grow`.
- **Habitat dome** (2x2, ~2.2 m): rounded hull dome with a front door, two round windows `emit_window` (warm at night), porch light `lamp_porch`, small antenna, planter by the door.
- **Signal spire** (3x3, ~6 m): four buttress feet, tapering lattice tower, rotating ring `anim_ring`, crystal lens at the top `emit_lens` that glows brighter with charge.

## 6. Items and production chains
New items (add to `Items.ITEMS` with a colour): copper_wire, glass, gold_bar, aluminium, titanium_bar, acid, lithium, isotope_pellet, biofuel, frame, circuit, power_cell, focus_lens, hull_panel.

| Recipe | Machine | Inputs | Output | Seconds | Tier |
|---|---|---|---|---|---|
| iron_plate | Smelter | iron_ore 1 | iron_plate 1 | 3 | 1 |
| copper_wire | Smelter | copper_ore 1 | copper_wire 2 | 3 | 1 |
| glass | Smelter | regolith 2, salt 1 | glass 1 | 4 | 1 |
| gold_bar | Smelter | gold_ore 2 | gold_bar 1 | 5 | 2 |
| aluminium | Smelter | bauxite 2, coal 1 | aluminium 1 | 5 | 2 |
| titanium_bar | Smelter | titanium_ore 2, coal 1 | titanium_bar 1 | 6 | 2 |
| acid | Refinery | sulfur 1, water 2 | acid 1 | 4 | 2 |
| biofuel | Refinery | biomass 3, water 1 | biofuel 1 | 5 | 2 |
| lithium | Refinery | lithium_ore 2, acid 1 | lithium 1 | 6 | 3 |
| isotope_pellet | Refinery | uranium_ore 2, acid 1, water 1 | isotope_pellet 1 | 10 | 3 |
| frame | Fabricator | iron_plate 2, aluminium 1 | frame 1 | 6 | 2 |
| circuit | Fabricator | copper_wire 3, gold_bar 1, glass 1 | circuit 1 | 8 | 2 |
| hull_panel | Fabricator | titanium_bar 2, glass 1 | hull_panel 1 | 8 | 3 |
| power_cell | Fabricator | lithium 1, copper_wire 2, aluminium 1 | power_cell 1 | 8 | 3 |
| focus_lens | Fabricator | crystal 2, glass 1 | focus_lens 1 | 6 | 3 |
| biomass | Grow dome | water 1 | biomass 2 | 8 | 1 |

Every one of the 12 minerals is used: regolith (glass, costs), iron_ore, copper_ore, titanium_ore, coal (aluminium, titanium, fuel), bauxite, sulfur, gold_ore, uranium_ore, salt (glass), lithium_ore, crystal (lens, battery). Water from the pump feeds acid, biofuel, isotope, biomass and oxygen; biomass also feeds settlers.

**Signal spire:** after it is built, drones (or the player) deliver frame 10, circuit 6, hull_panel 8, power_cell 4, focus_lens 2, isotope_pellet 3; then it charges for 2 game days at 20 power. Then "Signal sent": a celebration message, the lens stays lit, settler arrivals double (more beds become useful). Play continues.

## 7. Zones
- **Types** (`WorldGen.ZONES` const): `vein` (one per ore: rich ore province; extractors only here; extra deposits of that ore inside), `spring` (land within 2 cells of lake water: shore pump +50%), `fertile` (jungle cells with high moisture noise: grow dome +50%), `sunny` (open red plains or highlands with high heat noise and no trees within 2 cells: solar +25%).
- **Generation:** `WorldGen._make_zones()` after regions and before clusters. Vein zones are connected land cells where `_veins[ore]` is above `ZONE_VEIN` (about 0.45) in a region that has that ore; keep components of at least `ZONE_MIN_CELLS` (30), at most `ZONE_MAX_PER_ORE` per ore. Guarantee one iron and one copper vein within `START_VEIN_DIST` (40) cells of spawn, like `_seed_start_clusters`. Priority when types overlap: vein > spring > fertile > sunny. Data: `zone_id: PackedInt32Array` per cell (-1 none) and `zones: Array[Dictionary]` `{id, type, ore, centre, cells, name}`; `zone_at(cell) -> Dictionary`. Names are generated ("Copper vein 2", "North spring") from type and direction.
- **Overlay:** TerrainView gets a `zone_tex` (like `deposit_tex`) and `terrain3d.gdshader` gets a `zone_overlay` uniform (0..1) that tints zone cells with a soft colour per type and draws a soft edge line. Z toggles the overlay; placement of a zone-aware building fades it in automatically. Zone name tags float at each zone centre while the overlay is on (hud.gd tag code).
- **Rules and UI:** `place: "zone_vein"` fails outside a vein ("Needs a vein zone"); the ghost tag shows the bonus ("+25% sunny flat"); info text on placed buildings shows the bonus.

## 8. Drone logistics
- **Job system** (`scripts/world/logistics.gd`, `class_name Logistics`, RefCounted owned by World, like PowerGrid). Every `TICK` (0.5 game s) it collects **offers** (producer output via `take_output`, storage contents) and **requests** (`Building.wants() -> Dictionary` item -> count: machine inputs below their buffer target, burner fuel, habitat pantry, spire deliveries). Drones ask their hub for a job; the hub asks Logistics for the best job whose two ends are both inside that hub's radius.
- **Priorities:** (1) producer output -> a request, (2) storage -> a request, (3) producer output -> a silo whose filter matches, (4) producer output -> nearest silo/crate, (5) hub's own storage. Never storage -> storage, never back to the source. Distance breaks ties.
- **Reservations:** a job reserves its units at both ends so two drones never take the same units or overfill a machine; reservations clear when the drone delivers or the building is removed.
- **Hub rework:** `RADIUS` 10, `DRONES` 3, drones keep `CARRY` 10 and `SPEED` 150; several hubs work side by side. Drones get a 3D view (`Buildings.DRONE_MODEL`) and show their cargo colour.
- **Silo:** 24 slots; use with empty hands cycles its filter through the items it holds (or "any"); use with items stores them.
- **Feedback:** status tags over machines ("No input", "Output full", "Low power"), hub range ring when placing or targeting a hub.

## 9. Settlers and houses (light)
- **Habitat dome** gives 2 beds and a 10-slot pantry (biomass requested from drones).
- **Arrival:** at 07:00 each game day, if a bed is free, the habitat is aired (an oxygen generator with oxygen inside its radius of the habitat, or the crash pod within `POD_AIR_CELLS`) and the pantry has at least 3 biomass, one settler walks in from the crash pod (max 1 per day; 2 after the signal).
- **Schedule:** 07:00-19:00 work, then walk home and sleep (hidden). Path finding with `AStarGrid2D` over a window around the home (walkable land, buildings solid), rebuilt on `building_placed`/`building_removed`.
- **One job, technician:** walks to the nearest powered machine within `WORK_RANGE` (12 cells) of home that nobody tends and stands next to it; that machine runs 25% faster (`Building.tend_mult`).
- **Needs:** air (habitat aired) and food (eats 1 biomass from the pantry at 19:00). Unmet need -> the settler stays home with a tag ("Hungry", "No air"); no death, no leaving.
- **View:** reuse the colonist glb with a tint from a small palette, name tag from an original name list in `Characters`. Use on a settler shows name, job and needs. Settlers do not block the player.

## 10. Power and water balance (targets for the balance issue)
| Source | Power | | Consumer | Power |
|---|---|---|---|---|
| Crash pod | +6 | | Smelter / drill | -3 each |
| Solar (day, +25% sunny) | +8 (10) | | Drone hub | -2 |
| Burner generator | +10 while fuelled | | Oxygen gen | -4 |
| Crystal battery | stores 600 | | Pump / grow dome / habitat | -2 / -3 / -1 |
| | | | Refinery / fabricator / extractor | -6 / -5 / -6 |
| | | | Signal spire charging | -20 |
Water: one pump makes 0.5/s (0.75 in a spring). A refinery on acid uses 0.5/s; a grow dome 0.125/s; an oxygen gen about 0.05/s. Target: one pump feeds one refinery and one grow dome. Coal: one burner uses 1 coal per 30 s; one drill on coal (1 per 2.5 s) feeds many burners. Night: day 600 s, night about 1/3, a mid base (~30 demand) needs 2 batteries plus 1-2 burners.

### Balance pass results (M5, `tests/production_sim.gd`)
Run `godot --headless --path . res://tests/production_sim.tscn --fixed-fps 60` (about 40 s); a 2-minute line run is part of the main test runner. Seed 42, 5x.
| Target | Result |
|---|---|
| First iron plate by hand < 2 game min | about 75 s (6 ore, 15 regolith, 60 s walking allowance, 3 s smelt) |
| Drill + hub + smelter affordable by day 1 evening (12 game hours = 300 s) | about 170 s |
| Automated iron line | 18 plates/min (smelter limit 20/min, drone trips included) |
| Mid base (2 drills, pump, 2 smelters, refinery, fabricator, 2 hubs = 29 power) through 20:00-05:00 on 4 solar, 2 batteries and 1 burner | night ratio average 0.77, lowest 0.55, spare power at noon 19 |
| Signal spire in about 6-10 game days | about 6.4 days (13 raw kinds x 0.25 day to find and tap, slowest machine kind at 50% duty, 2 charging days) |
| Logistics lookups with 150 buildings < 1 ms | about 0.35 ms (hub source + destination lookup and a power update) |
The one number changed by the pass: the crystal battery stores 600 (was 300), because 2 x 300 could not carry the 13 missing power over a 225 s night. Machine time for one spire is only 216 s (fabricator), 359 s (smelter) and 82 s (refinery), so the pacing comes from finding and tapping the 13 raw resources and from the 2 charging days, not from recipe times. The by-hand and spire figures are estimates from the data tables (walking and exploring are assumptions named in the script); the line, night and logistics figures are measured in the running game.

## 11. Save considerations
There is no save system yet. Everything in this plan must be save-ready: buildings keep their state in plain fields (no node references that cannot be rebuilt), each building gets `to_save() -> Dictionary` and `from_save(d)` (id, cell, rot, recipe, buffers, storage, filter, charge), zones are rebuilt from the seed (not saved), logistics jobs and reservations are not saved (rebuilt on load), settlers save name, tint, home cell, needs. Issue #56 adds the methods and a round-trip test; the actual save/load menu is a later plan.

## 12. Tests to add (`check(...)` in tests/test_runner.gd, headless)
- Data: every menu building has a valid category, size, model path that exists, cost items that exist; every recipe's machine has a building and all its items exist.
- Footprint: 2x2 placement blocks all 4 cells, `building_at` returns the same building for each, rotation swaps a 2x1 footprint, removal frees all cells, placement fails when any cell is water/deposit/occupied.
- Menu: B opens the panel, tab switch changes cards, choosing a card enters placement, placement places and pays, Esc cancels, game time is not paused by the panel.
- Ghost: valid/invalid flag matches `placement_error` + `can_afford`; mouse cell beyond `BUILD_RANGE` falls back to the facing cell.
- Machines: each recipe produces the right output in the right game time at full power, half speed at half power, stops when output full, recipe switch returns buffered inputs.
- Pump only on water edge; burner adds power only while fuelled; silo filter.
- Zones: deterministic per seed, a start iron and copper vein near spawn on seeds 1..3, extractor only in a vein, bonuses applied.
- Logistics: producer -> machine before storage; storage -> machine supply; no storage ping-pong; reservations stop double pickup; out of range ignored; paused game freezes drones.
- Settlers: arrival needs bed + air + food; goes home at night; technician speeds a machine by 25%; hunger keeps them home.
- Spire: deliveries counted, charge completes, signal flag set.
- Save: `to_save`/`from_save` round-trip for every building type.

## 13. Art tasks
One issue per model (#26, #28, #30, #35, #37, #42, #45, #50, #55). Each: add a `_<id>(k)` builder to `tools/blender/building_models.py` and register it in `BUILDERS`, add the id to `BUILDINGS` in `export_glb.py`, run `python export_glb.py --asset <id>` headless in the container (bpy venv, see the asset-pipeline skill) or via Blender MCP on Quinten's PC (keep to about 70% of his CPU), `godot --headless --path . --import`, commit glb + `.import`, check `tests/model_sheet.tscn` and a `demo=1` screenshot at zoom 1.25 and 2.0. Until a model lands, the building uses a placeholder (the logic issue may point `model` at an existing glb scaled to the footprint).

## 14. Risks
- **3D port overlap:** phases D-H are open. The ghost issue (#24) owns the 3D ghost and mouse picking; phase F should drop that part. Merge conflicts in `stopgap_views.gd` and `main.gd`: keep PRs small and rebase often.
- **Multi-cell refactor** touches every `building_at` caller and the drill/deposit restore. Mitigation: `buildings` keeps unique values; tests for every footprint path.
- **Logistics performance** with many buildings: offers/requests rebuilt every 0.5 s, O(buildings x hubs). Fine below ~300 buildings; profile in the balance issue.
- **Scope creep** (belts, pipes, research trees, combat): say no; add rows, not systems.
- **UI in Compatibility renderer** and icon rendering in headless tests (no GPU): icons must fall back to the building colour swatch when rendering is unavailable.
- **Art throughput:** 9 models at a few minutes each; batch exports with `nohup`; one review screenshot per model.
- **Balance:** recipes are guesses; the balance issue adds a headless production simulation.

## 15. Milestones (each a PR, or a few PRs, merged with merge commits)
Before each merge: the CLAUDE.md checklist (tests, screenshots at seed 42 zoom 1.25 and 2.0, `demo=1`, before/after in the PR, self-diff, README).

### M1: build menu, ghost and first new buildings
Issues: #20 #21 #22 #23 #24 #25 #26 #27 #28 #29 #30.
Acceptance: B opens a tabbed panel with icon cards and have/need costs; choosing a card gives a green/red 3D ghost with footprint and rotate; Shore pump, Silo and Burner generator are placeable with their own models; 2x2 and 2x1 footprints work; tests pass. Screenshots: menu open (`build_menu=1`), ghost valid and invalid (`ghost=silo`), `demo=1` with the new buildings, zoom 1.25 and 2.0.

### M2: production chains
Issues: #31 #32 #33 #34 #35 #36 #37 #38.
Acceptance: Smelter, Refinery and Fabricator run the recipe table; using a machine opens a recipe panel; locked cards unlock when the item is first seen; tests per recipe. Screenshots: machine panel, `demo=1` with refinery and fabricator, menu with locked cards.

### M3: zones and automatic extraction
Issues: #39 #40 #41 #42 #43 #44 #45.
Acceptance: zones generated per seed with a start iron and copper vein; Z overlay with names; Vein extractor only in veins; solar/pump/grow dome bonuses; Grow dome works. Screenshots: overlay on in plains and jungle, extractor ghost in and out of a vein, zoom 1.25 and 2.0, one `elapsed=` dusk shot with the overlay.

### M4: drone logistics
Issues: #46 #47 #48.
Acceptance: job system with priorities and reservations; silo filters; drones supply machines from storage; drones visible in 3D with cargo; status tags. Screenshots: `demo=1` with drones in flight and status tags.

### M5: settlers, the Signal spire and polish
Issues: #49 #50 #51 #52 #53 #54 #55 #56 #57.
Acceptance: habitats house settlers who arrive, work as technicians, eat and sleep; the spire can be completed; buildings save-ready; balance sim passes. Screenshots: settlers at work (day) and windows lit (dusk, `elapsed=`), spire charged.

## 16. Issue index
| Milestone | Issue | Title |
|---|---|---|
| **M1** | Build menu, ghost and first new buildings | |
| M1 | #20 | M1: Building data model: categories, footprints, placement rules |
| M1 | #21 | M1: Multi-cell footprints and rotation in World |
| M1 | #22 | M1: Build menu panel (B) with tabs, cards and costs |
| M1 | #23 | M1: Building icon thumbnails rendered from the models |
| M1 | #24 | M1: 3D placement ghost, mouse picking, rotate and build-mode input |
| M1 | #25 | M1: Shore pump building (logic) |
| M1 | #26 | Art: Shore pump model |
| M1 | #27 | M1: Silo building (2x2 bulk storage) |
| M1 | #28 | Art: Silo model |
| M1 | #29 | M1: Burner generator (fuel to power) |
| M1 | #30 | Art: Burner generator model |
| **M2** | Production chains | |
| M2 | #31 | M2: New items and the Recipes autoload |
| M2 | #32 | M2: Machine base class and Smelter on recipes |
| M2 | #33 | M2: Machine panel UI (pick recipe, see buffers) |
| M2 | #34 | M2: Refinery building (logic) |
| M2 | #35 | Art: Refinery model |
| M2 | #36 | M2: Fabricator building (logic) |
| M2 | #37 | Art: Fabricator model |
| M2 | #38 | M2: Unlock progression in the build menu and recipes |
| **M3** | Zones and automatic extraction | |
| M3 | #39 | M3: Zone generation in WorldGen |
| M3 | #40 | M3: Zone overlay on the terrain and zone names |
| M3 | #41 | M3: Vein extractor building (logic) |
| M3 | #42 | Art: Vein extractor model |
| M3 | #43 | M3: Zone bonuses and ghost hints |
| M3 | #44 | M3: Grow dome building (logic) |
| M3 | #45 | Art: Grow dome model |
| **M4** | Drone logistics | |
| M4 | #46 | M4: Logistics job system and drone hub rework |
| M4 | #47 | M4: Silo filters and supply runs |
| M4 | #48 | M4: Drone 3D views, status tags and range rings |
| **M5** | Settlers, the Signal spire and polish | |
| M5 | #49 | M5: Habitat dome building (beds and pantry) |
| M5 | #50 | Art: Habitat dome model |
| M5 | #51 | M5: Settler NPCs: arrival, schedule, path finding and view |
| M5 | #52 | M5: Technician job: settlers tend machines |
| M5 | #53 | M5: Settler needs: air and food, mood tags |
| M5 | #54 | M5: Signal spire goal building (logic) |
| M5 | #55 | Art: Signal spire model |
| M5 | #56 | M5: Save-ready building and settler state (to_save / from_save) |
| M5 | #57 | M5: Balance pass and headless production simulation |

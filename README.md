# Planet Colony Survivor

A cozy colony sim prototype (game logic in 2D, being ported to a 3D view, see `docs/plan-3d-port.md`) made with **Godot 4.8**. You crash-land on a lush alien planet, mine resources and build a colony.

Design doc: https://claude.ai/artifact/M5513nLdChUeEf4Zft76mi

## Play it

1. Open Godot 4.8.
2. Click **Import**, pick `project.godot` in this folder, then **Import & Edit**.
3. Press **F5** (or the play button) to run. The game opens on the main menu: pick **Single player**, choose a colonist, then **Launch**.

## Controls

| Action | Player 1 | Player 2 (later) |
| --- | --- | --- |
| Move | WASD or gamepad 1 stick | Arrow keys or gamepad 2 stick |
| Mine / collect water / use building | Space or E, or gamepad A (hold) | Enter, or gamepad A (hold) |
| Pick a wild plant (moss berry, sun herb, glow petal; grows back after 3 days): face a twinkling one | Hold Space or E, or gamepad A | Hold Enter, or gamepad A |
| Fishing: smelt a rod (3 wood + 1 iron plate), face water at the shore and tap to cast; press again within 1 s of the bite (walking away stops) | Tap Space or E, or gamepad A | Tap Enter, or gamepad A |
| Waypoint beacon: travel to the chosen beacon / pick the next one | Space or E, Q / gamepad A, LB | Enter, Page Up / gamepad A, LB |
| Machine recipe panel | Use a smelter, refinery or fabricator with nothing to load; Q/E or up/down, Space to choose | same, with the second player's keys |
| Build menu on/off (does not pause the game) | B, or gamepad Y | Numpad 0, or gamepad Y |
| Quick-build hotbar: place one of the last 5 buildings you placed again (or click it beside your inventory) | Ctrl+1 to Ctrl+5 | none |
| Wear gear (pick, backpack, boots): craft it at the fabricator, then click it in your inventory bar. One per slot, only upgrades | Left click | the same mouse |
| Menu: switch tab | Q / E or 1-6, or gamepad bumpers; mouse click | Page Up / Page Down |
| Menu: move focus, pick a building | WASD or arrows, Space or Enter; mouse hover and click | Arrow keys, Enter |
| Cancel the menu, placement or recipe panel; with none open, the pause menu (resume, save, load, quit) | Esc | Backspace (cancel only) |
| Quick save / quick load (the autosave slot; the game also autosaves every dawn and when you quit) | F5 / F9 | same |
| Place building / rotate if supported | Left click, Space, E or gamepad A / R | Enter or gamepad A / End |
| Remove building (refund limited by inventory space) | X (with the menu closed or while placing), or gamepad X | Delete or gamepad X |
| Drone logistics on a crate, silo or the pod you face: E adds the next stored item to its filter (up to 4, then clears), Q steps priority low / normal / high; on any of those or a machine, Shift+E steps the request (item and target count) | E / Q / Shift+E | Page Down / Page Up / Shift+Page Down |
| Upgrade a home you face (Habitat to Cottage to Lodge), then furnish the Lodge | Q | Page Up |
| Build from storage: what you don't carry is taken from crates and silos within 10 cells of the building (all or nothing). Undo and removal send it back, or to you when the storage is full | automatic | same |
| Buddy bot: craft its kit (1 circuit + 2 iron plates) in a fabricator and carry it. Face it: use takes its 4-slot bag (or fills an empty one), E switches follow-and-fetch / hold, Q empties it into crates within 6 cells | Space / E / Q, or gamepad A / RB / LB | Enter / Page Down / Page Up |
| Adjacent hand-off: drills, extractors, pumps and machines push one item a second into a crate, silo or machine touching them, trying neighbours clockwise from north and respecting filters. An arrow on the build ghost shows where. Turn it off in Settings | automatic | same |
| Pause (the world freezes; building still works) / slower / faster | P / [ or - / ] or = | same keys |
| Zoom | Mouse wheel | same |
| Fullscreen on/off (starts fullscreen) | F11 or Alt+Enter | same |
| Show or hide the help text (hidden by default) | H | same |
| Show or hide the zone overlay (veins, springs, fertile and sunny ground) | Z | same |
| Open or close the colony log (goals, hints and rewards; the next goal shows top left) | L | same |
| Alerts column under the top left hint (full drills, idle machines, empty pantry ...): hover for the text, click to centre the camera, right click to mute a type (restore in Settings) | Mouse | same |
| Open or close the colony stats (items made and used per minute, power and settler graphs; does not pause) | G | same |
| Upgrade a drill you face (Drill to Mk2 to Mk3) | Q | Page Up |

## Project layout

| Path | What it is |
| --- | --- |
| `scenes/menu/` | Main menu (start screen) and character select |
| `scenes/main.tscn` | The game scene |
| `scripts/audio/`, `assets/audio/` | Ambient soundscape (with rain droplets), footsteps and rising pickup chime (`pickup_chime.gd`); ambient/step WAVs synthesised by `tools/audio/make_sounds.py` |
| `scripts/core/` | Building definitions, unlocks and costs in `buildings.gd`. Stack transfers in `inventory.gd`. Save slots in `save_system.gd`. |
| `scripts/world/` | `world_gen.gd` generates maps. `world.gd` handles collision, placement, snapshots and spawning from building script paths. `logistics.gd` assigns drone jobs. |
| 3D view | `space.gd` maps logic pixels to metres. `terrain_view.gd` draws terrain. `stopgap_views.gd` follows entities, `juice.gd` batches mining chunks, 3D pickups and floating pickup numbers, and `build_ghost.gd` draws placement previews. |
| `scripts/player/` | Controls, survival and camera. Preview and construction both use `Player.ghost_error()` for placement and cost checks. |
| `assets/characters/` | Rendered colonist sprite sheets (color + recolor mask) |
| `assets/resources/` | Rendered ore, mineral and tree sprite sheets |
| `tools/blender/` | Blender scripts that model and render the colonist, ores and trees, and export them as 3D models |
| `assets/models/` | glTF models for the 3D port: `trees/`, `deposits/`, `buildings/`, `characters/` (see 3D models below) |
| `scripts/buildings/` | Shared behavior in `building.gd`, recipe processing in `machine.gd`, individual building scripts for special rules. |
| `scripts/npc/` | Settlers (`settler.gd`) and the `Colony` that brings them in, feeds them and plans their paths |
| `scripts/ui/` | HUD, build menu (`build_menu.gd`, `model_icons.gd` renders the card pictures from the glb models), and `menu/` for the menu screens (theme, animated space background) |
| `tests/` | Automated checks and a screenshot tool |

Search from the project root with `rg -g '*.gd' -g '*.gdshader' -g '*.tscn' -g '*.godot' -g '*.py' 'pattern' scripts scenes tests tools project.godot`.
Check autoloads, dynamic script paths, signals and Blender entry points before removing code.

## Survival basics

- **Power:** the pod makes 6, solar panels up to 8 each in daylight. Batteries store the surplus for the night. Machines slow down when power runs short. Power is a network: buildings that touch, buildings within 6 cells of the pod, and buildings within 3 cells of a **power pole** (poles link to each other within 6 cells) share power. A machine with no link idles and shows "No power link". Old saves keep one shared grid until you place your first pole.
- **Day and night:** a day lasts 10 minutes at 1x.
- **Settlers:** a Habitat dome (Colony tab, unlocks with your first frame) has 2 beds and a pantry for 10 biomass. From day 2, with a free bed and at least 1 biomass in a pantry, a visitor walks in about every 1 to 2 days and waits in the yard: use them (or click them) to open the settler card, then Accept (gives them a bed) or Ask to wait (they ask again after a day and never leave). Every settler has a name, two traits (for example Green thumb: +25% on grow domes), a liked item and a small portrait; E on a habitat shows its residents' cards, Esc closes the card. Settlers work 07:00 to 19:00 at one job each (Night owls work until 22:00 and Early birds start at 05:00), eat 1 biomass each at 19:00 and sleep indoors at night. Without food they stay home with a "Hungry" tag. Use a settler to see its name and needs.
- **Settler jobs:** a **technician** stands next to a linked machine, which then runs 25% faster (plus any trait bonus); a **farmer** does the same for a grow dome; a **hauler** carries items by hand, 5 at a time, from full machines to the best storage or along a From / To route you pick; a **prospector** walks out up to 60 cells and marks deposits, listed at the top right of the HUD with their distance and direction. "Let settlers choose" (on by default) puts a technician on each machine, a farmer on each dome and spreads the rest; picking a job yourself turns it off. Open the Work panel with the **Work** button on the colony card of the pause menu; Esc closes it. Old saves keep technicians.
- **Home upgrades:** face a habitat and press Q to grow it in place: **Cottage** (3 beds; 6 glass, 10 iron plate), then **Lodge** (4 beds; 6 frames, 4 circuits), which is 3x2 and needs the column to its right free. Residents and pantry stay; the tag over the home shows the next cost or why it is blocked. A Lodge has one furniture slot: Q again places a bed upgrade (+2 comfort; 6 wood, 2 glass). Costs come from you and then nearby crates and silos, and removing the home returns all of them.
- **Waypoint beacons:** unlocked once you have made a power cell and a focus lens (Base tab; 6 iron plate, 2 glass, 4 copper wire), up to 8. Use a beacon to travel to the chosen one (Q picks it). A trip takes 1.5 s, costs 1 power cell per 40 cells from your inventory and has a 20 s cooldown. The destination needs a power link.
- **Bonfire and festival:** the Bonfire (Base tab, unlocks with your first iron plate) costs 8 wood and 6 rock. With a bonfire and at least 3 settlers, a festival starts at 18:00 on every 10th day and lasts 3 game hours: settlers leave their machines and gather round the fire. Each one who got there earns a +3 mood thought for 2 days and leaves you a crystal in the crash pod. Use the bonfire during a festival to send everyone back to their routine (no rewards).
- **Signal spire:** the goal building (Colony tab, unlocks with your first circuit; only one). Feed it frames, circuits, hull panels, power cells, lenses and isotope pellets; it then charges for 2 game days at 20 power and sends the signal, which makes a visitor arrive every day. Play continues.
- **Balance check:** `godot --headless --path . res://tests/production_sim.tscn --fixed-fps 60` runs the production simulation (see `docs/plan-production.md`, section 10).

The colonist, ores and trees are rendered in Blender; terrain and buildings are still placeholder, painted in code.

## 3D models

See the [meadow kit](docs/art-direction/meadow/) for ground-cover dimensions, triangle counts and previews.

The game is moving to 3D (`docs/plan-3d-port.md`). `tools/blender/export_glb.py` turns the same generators
into glTF models under `assets/models/`, headless, with no Blender install:

```
python -m venv /tmp/venv && /tmp/venv/bin/pip install bpy pillow numpy
/tmp/venv/bin/python tools/blender/export_glb.py --asset meadow          # five ground-cover models
/tmp/venv/bin/python tools/blender/export_glb.py --asset copper          # one asset
/tmp/venv/bin/python tools/blender/export_glb.py --asset deposits        # or trees, buildings, colonist, all
```

- Run the exporter with `--asset minerals` for the 12 [faceted deposits](docs/art-direction/deposits/).
  Each uses one vertex-coloured mesh. Keep its `.glb.import` so Godot runs `import_mineral.gd`.
- Plants and trees: Cycles bakes colour + normal (and ambient occlusion for plants) into one atlas per
  model and decimates it (about 3 minutes per asset). Tree crowns are alpha leaf cards (`foliage.py`); every tree
  also has a `_lod` model. The sprite scene's soil mound and grass are not exported: the terrain draws soil rings.
- Rebuild far meshes from the current near GLBs with `powershell -NoProfile -File tools/local-compute.ps1 -Label lods -Exe blender -ArgList "-b -P tools/blender/export_glb.py -- --asset lods"`.
  For wind-driven palms use `-ArgList "-b -P tools/blender/meadow_palms.py -- --lod-only"` instead.
  Compare `tests/perf_report.tscn` with `-- seed=42 meadow=1 frames=90` and the same options plus `far=1`.
- Buildings and the drone (`building_models.py`) are original low-poly models. Part names carry hints: `anim_*`
  nodes are rotated by the game, `lamp_*` empties get an OmniLight3D, `emit_*` materials glow.
  See the [machine palette](docs/art-direction/machines/) for shared finishes and bevel sizes.
- The colonist has `idle`, `walk` and `mine` animations, the pick as nodes `pick_*`, and recolour slots named
  `tint_suit__*`, `tint_visor__*`, `tint_accent__*` that `ModelLoader.tint_colonist` multiplies per preset.
- Model paths: `Items.model_path()`, `Buildings.DEFS[id].model`, `Buildings.DRONE_MODEL`, `Characters.MODEL`.
  Load with `ModelLoader.instance(path)` (fixes leaf alpha). Contact sheets:
  `xvfb-run -a godot --rendering-driver opengl3 --path . res://tests/model_sheet.tscn -- out=/tmp/s.png group=deposits|trees|buildings|colonist`. Screenshot args for the colony: `demo=1 settlers=2` (a habitat with two settlers; `elapsed=330` for the evening with lit windows; add `home=cottage|lodge`, `bed=1`, `face=1` for the home tiers), `demo=1 settlers=4 work=1` (the Work panel) and `demo=1 spire=0.6` (the Signal spire charged 60%, `spire=1` for signal sent).

## Colonist art

`tools/blender/colonist_sprites.py` builds the space-suited colonist from primitives and renders it
from the game camera: 8 directions, an idle frame and an 8-frame walk cycle. Suit, visor and trim are
rendered in grey and recolored in game from a mask sheet, so every preset (and later custom colors)
uses the same art. To re-render, open Blender and in the Python console run:

```
g = {}; exec(open(r"<repo>/tools/blender/colonist_sprites.py").read(), g)
g["build"]()
for d in range(8): g["render_direction"](d, r"<out>/frames")
```

then pack the frames into `assets/characters/colonist_color.png` and `colonist_mask.png`
(9 columns x 8 rows of 256 px cells, rows = directions) with `tools/blender/pack_sheets.py`.

The pickaxe swing works the same way: `g["render_mine_direction"](d, ...)` for d in 0, 2, 4, 6,
then `pack_mine` builds `colonist_mine_color.png` / `colonist_mine_mask.png` (8 frames x 4 directions,
256 x 320 px cells for headroom). In game the swing is timed so the pick lands when a hit completes.

## Resources

Each region has its own deposits (3 rendered variants each):

| Region | Deposits (item) |
|---|---|
| Red plains | rock, iron, copper, titanium (further out) |
| Jungle | coal, bauxite, jungle plant (biomass), jungle tree (wood) |
| Golden highlands | crystal, sulfur, gold, uranium (far out, glows), golden tree (wood) |
| Shores | salt, lithium, palm tree (wood) |

Every deposit except a tree is **poor**, **normal** or **rich** (about 25 / 55 / 20%, fixed by the
world seed): a drill on it works at 0.5x, 1x or 2x. Vein zones have their own purity, which the vein
extractor uses. Rich finds are commoner in the highlands and in veins, and iron near the crash pod is
never poor. The name tag, zone tag and building card show it. Saves from before purity stay normal.

**Drill tiers:** face a drill and press Q. **Mk2** (2 circuits, 1 frame) mines 50% faster and draws 4
power; **Mk3** (4 circuits, 2 frames, 1 power cell) mines twice as fast as a Drill and draws 6. The
upgrade keeps the stored ore, takes parts from you and then nearby storage, and removing the drill
returns them.

`tools/blender/resource_sprites.py` builds them procedurally (fractured boulders, mineral crusts,
crystal clusters, leaf-by-leaf trees) and renders them with the colonist's camera and lights:

```
g = {}; exec(open(r"<repo>/tools/blender/resource_sprites.py").read(), g)
g["setup"]()
for v in range(3):
    for k in g["DEPOSIT_TYPES"] + g["TREE_TYPES"]: g["render_one"](k, v, r"<out>/frames")
```

then `python tools/blender/pack_resources.py <out>/frames assets/resources` (needs Pillow and NumPy) writes
`deposits.png` (13 x 3 cells of 448x512, rendered at 2x with a baked soil and grass mound) and
`trees.png` (3 x 3 cells of 448x640). In game deposits are drawn at 0.2x and trees at 0.4x, so both
match the colonist's scale and stay crisp when zoomed in. Resources are placed in organic clusters
(see `docs/plan-organic-map.md`).

## Tests

Import once with `godot --headless --path . --import` on a fresh checkout. The runner uses a separate test save directory.

```
godot --headless --path . res://tests/test_runner.tscn --fixed-fps 60
```

## Windows build

`export_presets.cfg` has a "Windows Desktop" preset (Forward+, pck embedded, starts fullscreen). With the 4.8.0 export
templates installed: `godot --headless --path . --export-release "Windows Desktop" export/PlanetColonySurvivor.exe`.

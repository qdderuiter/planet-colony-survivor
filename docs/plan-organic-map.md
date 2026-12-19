# Plan: organic map (natural deposit placement + varied ground)

Status: done (PR #14 and follow-ups). Kept for the ground and placement rationale the README links to.

Written 2026-12-11 after owner feedback ("still looks uncanny / RPG Maker").
Two PRs, in order: **A** (placement, `feature/organic-placement`), then **B** (ground, `feature/organic-ground`).

## Diagnosis (from `screenshots/minerals/checkin-*.png` and the code)
1. **Grid alignment.** Every deposit is drawn at its cell centre (`World._add_sheet`, one origin per tile), so any two deposits on the same row line up exactly: pairs and rows read as placed by hand.
2. **Per-cell dice rolls.** `WorldGen._place_deposits` rolls `randf()` per cell inside a vein-noise threshold. That gives an even "salt shaker" density inside a vein and nothing outside: no big/small hierarchy, no gaps, no outliers. Vein noise at 0.06-0.1 makes many small blobs of the same size everywhere.
3. **Variant is `hash(c) % 3`**, unrelated to cluster role, so a big boulder can sit at the edge and a pebble in the middle.
4. **Polka dots.** In `terrain.gdshader` `micro_detail`, `tufts()` at `cell*3.2` and `cell*5.5` fills ~80% of a square lattice with same-size round blobs, plus `pebbles()` and the blossom dots on fixed lattices with uniform density. Everything is one hash grid with constant probability, so it repeats everywhere and is aligned to the axes.
5. **Flat ground.** `macro_height` only comes from blurred biome weights, so relief appears only at biome borders. Inside a biome the ground has colour noise but no slopes, hollows or ridges.

Current counts (seed 42, for tuning): total 4094; rock 922, iron 490, copper 265, titanium 89, coal 182, bauxite 144, plant 491, tree_jungle 399, crystal 311, sulfur 214, gold 93, uranium 85, tree_golden 175, salt 96, lithium 41, tree_palm 97.
Target after A: total 2900-3800 (more open meadow), every type within 0.6x-1.2x of today, test minimums still met.

---

## Part A: organic placement

### A1. Data shape (`scripts/world/world_gen.gd`)
Deposit entries become `{"type": String, "hits": int, "size": int, "jitter": int}`.
- `size`: 0 small, 1 medium, 2 big (cluster role). World maps it to a sheet variant (A4).
- `jitter`: index into `World.JITTERS` (sub-cell offset table, A4). WorldGen stays pure data: it only stores the index.
- Add `func _add(c: Vector2i, type: String, size: int) -> bool` as the single writer: checks `_can_place(c)`, picks `jitter := _rng.randi_range(0, JITTER_COUNT - 1)`, writes the dict. `JITTER_COUNT := 8` lives in WorldGen; `World.JITTERS.size()` must equal it (test).
- Keep `_rng` seeded once; all sampling through `_rng` so generation stays deterministic.

### A2. Algorithm: replace `_place_deposits` with four passes
All parameters live in one const Dictionary `REGION_STYLE` keyed by Region (data in one place):

| region | spacing (cells) | open threshold | recipes (weight) | ore weights | singles (per open cell) |
|---|---|---|---|---|---|
| RED_PLAINS | 10.0 | -0.05 | boulders 0.4, outcrop 0.6 | iron 0.5, copper 0.32, titanium 0.18 (far > 0.3) | rock 0.004 |
| JUNGLE | 7.0 | -0.25 | grove 0.6, outcrop 0.4 | coal 0.55, bauxite 0.45 | plant 0.02, rock 0.002 |
| HIGHLANDS | 8.5 | -0.1 | outcrop 0.7, boulders 0.2, grove 0.1 | crystal 0.38, sulfur 0.3, gold 0.17, uranium 0.15 (far > 0.45) | rock 0.004, tree_golden 0.003 |
| SHORE | 9.0 | -0.15 | grove 0.5 (palm), salt_flat 0.35, outcrop 0.15 | lithium 1.0 | tree_palm 0.012 |

**Pass 1: cluster centres (Poisson-disc dart throwing).** Generate `int(SIZE*SIZE / 16.0)` random float points with `_rng` (sub-cell precision, `Vector2(randf()*SIZE, ...)`). For each, in order: skip if water or `distance_to(spawn) < 6`; `spacing = REGION_STYLE[region].spacing * lerp(0.8, 1.25, _rng.randf())`; accept if no accepted centre within `spacing` (spatial hash, bucket size 10 cells, check 3x3 buckets). Result: evenly spread but never gridded centres.

**Pass 2: meadow gaps and cluster size.** `cluster_field := _noise(20, 0.022, 3)`. Skip centre if `f < open_threshold` (whole regions of empty meadow). Size factor `k = remap(f, open_threshold, 0.6, 0.7, 1.35)`, clamped.

**Pass 3: grow each cluster** with `_grow_cluster(centre: Vector2, recipe: String, main: String, k: float)`:
- Shape: ellipse radius `r` (per recipe, times k), aspect `a` and angle `θ`. For each cell c in the bounding box: `q = rotate(Vector2(c) + Vector2(0.5, 0.5) - centre, -θ)`; `e = length(q / Vector2(r, r*a)) + edge_noise.get_noise_2d(c.x, c.y) * 0.35` with `edge_noise := _noise(21, 0.35, 2)`.
- Accept probability `p = density * pow(clamp(1 - e, 0, 1), 0.8)`; place if `_rng.randf() < p` and `_can_place(c)`.
- Size: the cell nearest the centre is forced and gets `size 2` (anchor). Others: `e < 0.45` -> size 1 with chance 0.5 else 0; `e >= 0.45` -> size 0.
- Fringe: when `e > 0.55`, with chance `fringe_ratio` the type becomes the fringe type.
- Outliers: after the body, place `randi_range(o_min, o_max)` single satellites at distance `r*1.3 + randf()*3.0` in random directions (size 0), so clusters end in loose stragglers instead of a hard edge.

Recipes (const `RECIPES`):

| recipe | r | aspect a | θ | density | fringe (ratio) | outliers | notes |
|---|---|---|---|---|---|---|---|
| boulders | 1.6-3.2 | 0.55-1.0 | random | 0.5 | none | 1-3 | type rock; one big + satellites + gaps |
| outcrop | 1.3-2.6 | 0.45-0.9 | random (highlands: ±0.35 rad around 0, follows strata) | 0.6 | rock (0.3) | 0-2 | main = weighted ore pick (below) |
| grove | 2.5-5.0 | 0.6-1.0 | random | 0.42 | jungle: plant (0.45); golden: none; palm: none | 2-4 | trees; jungle groves also scatter plant at `e` 0.8-1.3 with p 0.25 |
| salt_flat | 2.0-3.5 | 0.3-0.5 | along the coast (tangent = perpendicular to the direction to the nearest water cell within 4) | 0.55 | none | 0-1 | type salt |

Ore pick for outcrops: weight_i = `REGION_STYLE.ore_weight[i] * (0.4 + max(vein_i(centre), 0) * 2.0)`, using the existing vein noises but at **lower frequency** (0.025-0.035) so ores form provinces; drop titanium/uranium if the far gate fails. Grove tree type by region (jungle, golden, palm).

**Pass 4: singles.** For every land cell farther than 2 from any deposit, place the region's single types with the given per-cell chance (size 0 or 1). Keeps open meadow from being sterile without making it busy.

`_can_place(c)` rejects: out of bounds, water, occupied, `distance_to(spawn) < 3.0`, and **pattern breakers** for non-tree types:
- three in a straight line: `c-d` and `c+d` both deposits, or `c+d` and `c+2d`, for d in (1,0), (0,1), (1,1), (1,-1) (diagonals too);
- completing a full 2x2 block.
Trees skip the line rule (groves may be dense) but keep the 2x2 rule.

### A3. Start guarantees (`_ensure_start_resources` rewrite)
- Before Pass 1: pick angle `α = randf()*TAU`. Grow a `boulders` cluster at `spawn + polar(randf_range(6, 9), α)` and an `outcrop` forced to iron at `spawn + polar(randf_range(6, 9), α + PI*randf_range(0.6, 1.4))` (k = 1.1). Mark both centres as accepted Poisson centres.
- Then count as today within 12 cells; top up missing rock/iron with `_grow_cluster(..., k=0.7)` at new random spots 6-10 away (max 20 tries), and only as last resort single `_add` calls.
- Afterwards `_ensure_minimums()`: for any type below `MIN_COUNT` (20 for rock, iron, plant, crystal, tree_jungle, tree_palm; 3 for the rest; same numbers as the test, as a const) grow extra clusters of it at random cells of its home region (max 50 tries). Uses `REGION_OF_TYPE` const derived from `REGION_STYLE`.

### A4. Rendering and collision (`scripts/world/world.gd`)
- `const JITTERS: Array[Vector2] = [...]` 8 offsets in **world px**, hand-picked, non-symmetric, |x| <= 11, |y| <= 8, including one near zero. E.g. `(0,0), (9,-4), (-10,3), (5,7), (-6,-7), (11,5), (-3,8), (7,-8)`.
- In `_add_sheet`, for every atlas tile create alternatives with `src.create_alternative_tile(coords)` so alt id `j` (0..7; alt 0 is the base tile with `JITTERS[0]`). For each: `texture_origin = base_origin - Vector2i(JITTERS[j] / layer_scale)` (render px; check the sign once in a screenshot), `y_sort_origin = ground_drop + int(JITTERS[j].y / layer_scale)`, collision polygon = base shape shifted by `JITTERS[j] * 0.5 / layer_scale` (half shift keeps the blob mostly in its own cell; it may overlap a neighbour by a few px, which is fine because that cell is blocked or walkable either way).
- `_set_deposit_tile`: `variant := _variant_for(type, size)`, `set_cell(c, source, Vector2i(col, variant), jitter)`.
- `_variant_for`: at `build()` compute `_variant_rank[type] = [small, mid, big]` once by area of `DEPOSIT_SHEET.get_image().get_region(cell_rect).get_used_rect()` (sheets are lossless, `compress/mode=0`). size 2 -> biggest; size 1 -> middle; size 0 -> smallest or middle (`posmod(hash(c), 2)`) for variety. Trees: same with `TREE_SHEET`.
- Mining and targeting stay cell-based (`cell_of`, `deposit_at`, `hit_deposit` unchanged). Jitter <= 11 px keeps the sprite mostly over its own 64 px cell, so the target highlight still matches.
- `place_building` / `remove_building`: store the erased dict in `_drilled := {}` (Vector2i -> Dictionary, duplicate) and restore it on removal so size and jitter come back unchanged; fallback `{size 1, jitter 0}`.

### A5. Ground patch follows the jitter (`terrain_view.gd`, `terrain.gdshader`)
- New `_deposit_off_img` (RGBA8, 256x256) -> `deposit_off_tex`: R,G = `JITTERS[j] / TILE + 0.5`, B = `size / 2.0`. Painted in `_paint_deposit`, updated in `update_deposit`.
- Shader `deposit_ground`: `ctr = vec2(n) + vec2(0.5, 0.6) + (off.rg - 0.5)`; `radius *= mix(0.75, 1.2, off.b)`, so big boulders get a bigger soil patch.

---

## Part B: ground detail and relief (`terrain.gdshader`, `terrain_view.gd`)

### B1. Remove the lattice look
- Delete the `tufts()` lawn layers, the meadow blossom dots in `land_color`, and the uniform `pebbles()` scatter in `micro_detail`. Keep `blades()` only as a very faint (0.04) sheen, sampled through a rotated, non-integer-scaled domain.
- New helper `scatter(vec2 p, float density_bias, float seed) -> vec4` (Voronoi-style): look at the 3x3 neighbouring lattice cells, each holds a feature at a random position (full 0..1 range, not 0.2-0.8), random radius and rotation; return nearest feature's (local coord, radius, id hash). Features can cross cell borders. Always sample in a domain rotated by a per-layer angle (0.37, 1.1, 2.3 rad) and scaled by non-integers (e.g. 2.73, 4.19) so no layer aligns with the map axes or with another layer.
- Presence of a feature = `hash(id) < density(feature_world_pos)`, where density comes from low-frequency masks (B2). That makes decals come in drifts and patches, with empty stretches between.

### B2. Ground zones (low-frequency variation)
Per pixel compute masks (values in cells):
- `lush = smoothstep(0.5, 0.75, fbm(cell*0.06 + 5.0, 3))`, `dry = smoothstep(0.55, 0.8, fbm(cell*0.05 + 21.0, 3))` with `lush *= 1 - dry`.
- `shade = tree proximity` from `deposit_tex` (alpha 0.33 within 2 cells; reuse the 3x3 loop or a 5x5 at low cost via one blurred `shade_tex` baked in `TerrainView`, see B4) -> leaf litter and moss.
- `hollow = 1 - height` from B3 -> damper, darker, lusher; `ridge` -> drier, stonier.
- Base colour: add one more very-low-frequency tint `fbm(cell*0.015, 3)` that shifts hue ±6% (yellow-green <-> blue-green), so screens 2-3 apart look different.

### B3. Fake height
- Bake `height_tex` (R8, 256x256, linear) in `TerrainView`: `h = 0.55*fbm_noise(freq 0.035, 4 oct) + 0.25*ridged(freq 0.07) + 0.45*highlands_weight + 0.15*jungle_weight - 0.4*water_mask`, normalised 0..1, one `_blur` pass. Ridged = `1 - abs(n)` from FastNoiseLite.
- Shader: replace `macro_height` lookups with `height_tex` (same finite-difference normal, `e = 0.8 / map_cells`) and raise `relief` strength from 0.9 to 1.6, clamp ±0.22; add a soft ambient term: `ground *= mix(0.92, 1.04, smoothstep(0.2, 0.8, h))` (hollows slightly darker and cooler: `mix(c, c*vec3(0.92, 0.98, 1.0), hollow*0.3)`).
- Highlands only: strata follow height (`sin((h*18.0 + mid*2.0)*PI)`) instead of `cell.y`, so bands wrap around hills; cliffs lines (`smoothstep(0.85, 1.0, strata) * slope`) get a thin dark under-edge.
- Optional for A (only if cheap): WorldGen reads the same noise (same seed offset) so boulder clusters prefer slopes (`k *= 1 + slope`). Keep it out if it complicates tests.

### B4. Decal layers (per biome weight; numbers are per-cell densities before masks)
| decal | look | where (weights) | scatter scale | density |
|---|---|---|---|---|
| tall grass patch | clump of 6-10 thin dark-rooted, light-tipped strokes leaning one way, wind-bent | meadow 1, jungle 0.5, highlands 0.3; x (lush + hollow) | 1.6 | 0.35 |
| flower drift | 2-level: drift centre (scale 0.6, density 0.15), 4-9 florets within 0.4 cell; per-drift colour from [pale blue, cream, soft violet, warm yellow] | meadow 1, highlands 0.6 (yellow/cream only); x lush, not near rocks | 5.0 within drift | inside drift 0.7 |
| fern | 5-7 lobed frond star (`sin(angle*6)` lobes, pinnate edge noise), darker centre | jungle 1, meadow 0.3 x shade | 1.2 | 0.25 |
| leaf litter | small warm brown/olive ellipses, random rotation, 2-tone | near trees (shade) 1, jungle 0.6 | 7.0 | 0.5 x shade |
| moss patch | soft teal-green blotch, fbm-edged, slight sheen | jungle 0.7, around rocks (rock proximity 1.5 cells), hollows | 0.5 | 0.3 |
| dry / cracked | paler straw tint + Voronoi F2-F1 crack lines (width 0.03) | meadow 0.5, highlands 1 x dry x ridge | crack scale 3.0 | mask only |
| stone cluster | 2-level: cluster (scale 0.45, density 0.08) with 3-6 stones, radius 0.025-0.08 cell, lit top-left, shadow down-right (reuse pebble lighting) | highlands 1, shore 0.7, meadow 0.25 x ridge | 6.0 within cluster | inside 0.8 |
| shell/pebble line | small pale pebbles along wet sand | shore x wet | 8.0 | 0.3 |

Colours stay within the existing palette (sage, moss, teal, gold, sand); flowers desaturated (S <= 0.35) so the warm calm green/blue holds.

### B5. Performance
- Each `scatter` call = 9 hash lookups; budget <= 8 scatter calls per land pixel. Skip a layer when its biome/mask weight < 0.02 (`if` on uniform-ish masks is fine).
- Fade fine decals by on-screen size: `float px = 1.0 / length(fwidth(cell))` (screen px per cell); multiply small decals by `smoothstep(18.0, 30.0, px)` so zoomed-out views don't shimmer or cost more than needed.
- Baked textures (`height_tex`, `shade_tex`) are built once in `TerrainView.setup` (256x256, two blur passes, < 300 ms in GDScript; measure and print once during development, not in the final code).
- Shader-only decals for this package. Sprite2D/MultiMesh decals (fallen logs, bushes) need new Blender art and are a later step; note it in the PR.

---

## File-by-file change list
- `scripts/world/world_gen.gd`: `REGION_STYLE`, `RECIPES`, `MIN_COUNT`, `JITTER_COUNT` consts; new `_place_clusters`, `_poisson_centres`, `_grow_cluster`, `_pick_ore`, `_place_singles`, `_can_place`, `_add`, `_ensure_minimums`; rewritten `_ensure_start_resources`; remove `_place_deposits`. Update the `##` doc comment.
- `scripts/world/world.gd`: `JITTERS`, alternative tiles in `_add_sheet` (pass layer scale), `_variant_rank` + `_variant_for`, `_set_deposit_tile` with alt id, `_drilled` restore.
- `scripts/world/terrain_view.gd`: `deposit_off_tex`, `height_tex`, `shade_tex` baking + `update_deposit` keeps both deposit images in sync (shade only needs refresh within 2 cells of a felled tree; acceptable to rebake that 5x5 region).
- `scripts/world/terrain.gdshader`: B1-B5; new uniforms `deposit_off_tex`, `height_tex`, `shade_tex`.
- `scripts/world/resource_sprite.gdshader`: no change expected (alternatives use the same atlas cells, so `cell_h` math still holds; verify).
- `tests/test_runner.gd`, `tests/screenshot.gd`: below.
- No sheet or `Items` changes.

## Test changes (`tests/test_runner.gd`, "World generation" block, all 5 seeds)
- Keep existing checks (spawn open, edge ocean, rock>=6 and iron>=4 within 12, all types present with 20/3 minimums, regions exist). Read the minimums from `WorldGen.MIN_COUNT` instead of the inline list.
- `generate(s)` twice -> identical `deposits` (determinism).
- Every deposit has `size` in 0..2 and `jitter` in `0..WorldGen.JITTER_COUNT-1`; `World.JITTERS.size() == WorldGen.JITTER_COUNT`.
- Clustering (Clark-Evans): over non-tree deposits, `R = mean nearest-neighbour distance / (0.5 / sqrt(n / land_cells))`; check `R < 0.8` (random is 1.0; today's map should be printed once for reference).
- No rows: count straight triples of non-tree deposits (4 directions); check `triples <= deposits * 0.005`.
- Open meadow: share of RED_PLAINS cells with no deposit within Chebyshev radius 3 is `>= 0.35`.
- Total deposits between 2500 and 4500.
- Each cluster anchor exists: at least 30% of rock deposits within 2 cells of a `size 2` rock.
- Real scene: the tile at a deposit cell has alternative id == its `jitter` (`deposit_layer.get_cell_alternative_tile(c)`); after drill removal, `size`/`jitter` equal the originals; mining test unchanged and still passes.
- Terrain: `deposit_off_tex`, `height_tex` uniforms are set (non-null).

## Screenshot acceptance checklist
Commands per CLAUDE.md, `seed=42`; before shots from main first. Regions plains, jungle, highlands, shore at `zoom=1.25` and `2.0`; plus overview `zoom=0.5` (plains and jungle) for cluster layout; `elapsed=420` (dusk) once for relief; `mine=right` and `demo=1` once.
- [ ] No two deposits share an exact row or column line at a glance; no evenly spaced pairs or rows.
- [ ] Clusters read as: one big piece + smaller satellites + loose stragglers; clear meadow between clusters; ore clusters have a rock fringe.
- [ ] Jungle has dense groves with plants at the edges and clearings; highlands outcrops stretch along the strata; palms in loose groups by the water; salt in elongated flats.
- [ ] Ground: no repeating round dots; decals come in patches (flower drifts, fern beds, stone clusters, dry cracked patches, moss near rocks, leaf litter under trees) and differ by biome.
- [ ] Neighbouring screens look different (low-frequency tint); gentle hills and hollows visible, strongest at dusk; nothing pure black or blown out; palette stays warm calm green/blue.
- [ ] Soil patch sits under each jittered sprite (no offset halo); sprites y-sort correctly against the colonist when walking around a cluster (`walk=` shot).
- [ ] Mining highlight and swing still target the visible deposit (`mine=right`).
- [ ] zoom=0.5: no shimmer/moire from fine decals.
- [ ] Before/after pairs in the PR; FPS not visibly lower (note the FPS from the in-game monitor or `Engine.get_frames_per_second()` printed once).

## Risks and mitigations
- **texture_origin sign / y-sort offsets** for alternative tiles are easy to get backwards: verify with one jitter value and a `walk=` shot before doing all eight.
- **Collision overlap** into neighbour cells could make narrow gaps impassable: half-shifted collision + max 11 px jitter; the line/2x2 rules avoid long walls. If players snag, reduce collision shift to 0.
- **Count tests on some seeds**: `_ensure_minimums` guarantees them; tune `REGION_STYLE` so the fallback rarely fires (print how many it adds while tuning, remove the print).
- **Generation time** (GDScript, 64k cells + ~500 clusters): expected < 1 s; Poisson uses a spatial hash; avoid per-cell noise objects in loops.
- **Shader cost** on the owner's Windows GPU: budget in B5, zoom fade, skip masks. If slow, drop fern and leaf litter to one scatter call each.
- **Variant ranking by alpha area** can mis-rank if a sheet cell has a wide soil mound: compare by `used_rect` of pixels with alpha > 0.5, or hard-code a `VARIANT_RANK` const after looking at the contact sheet.
- **Save/load**: none exists yet; when added, it must store `size` and `jitter`.

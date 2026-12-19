# Plan: realistic, map-matching rocks and minerals

Status: superseded. This was the sprite-era rework; deposits are now 3D models (#281, [art direction](art-direction/README.md)).

Written 2026-12-10 after Quinten's review of PR 10 (grounded resources).

## Feedback this plan answers
- Water and trees are great. Keep them as the quality bar.
- The soil patches, contact shade and shader tweaks (PR 10) helped.
- The rock and mineral textures themselves are not good enough: they must become **a lot prettier and realistic**, and they must **fit the map** (soft, painterly-realistic, warm sun, green/teal world), not look like separate pasted-in renders.

## Diagnosis (why they look off today)
1. **Materials are too clean and uniform.** One two-tone noise plus a dust layer per rock (`mat_rock` in `tools/blender/resource_sprites.py`). Real rock has layered detail: large colour variation, mid-scale strata/veins, fine grain, lichen/moss, wet darkening, chipped edges.
2. **Geometry is too smooth and blobby.** Rocks are noisy ellipsoids with a few planar cuts (`rock_mesh`). They need a believable silhouette: stacked slabs, broken faces, undercuts, chips, and a clear "top lit / side dark" volume.
3. **Scale is tiny.** Each deposit is about 90 px wide in game (render x 0.4), so fine texture detail is lost to downsampling and the silhouette dominates. Detail has to read at that size.
4. **Lighting mismatch.** Sprites are lit by a studio sun/rim/fill (same as the colonist) and then graded in Godot; the ground is lit by shader "relief" and cloud shadows. Colours of the sprites are more saturated and contrasty than the soft ground.
5. **Only a thin ground blend.** PR 10 adds soil and shade, but the sprite bottom is still a clean cut-out silhouette on top of a drawn patch.
6. **Plain minerals and gems look like props.** Crystals, salt, sulfur and lithium need believable crystal habit, translucency, inclusions and internal colour, plus a host rock they grow out of.

## Target look
"Painterly realism", the same family as the existing trees and water: soft global illumination, warm sunlight from the upper left, cool blue-green shadows and bounce light from the surrounding vegetation, slightly desaturated natural rock colours with a few saturated mineral accents (copper green, sulfur yellow, citrine orange, uranium green, gold). Believable at 100% and still attractive at 2x zoom. Original art: use real-world geology as reference, not any game's art.

## Work packages (in order)

### 0. Preparation (about 30 min)
- Create a branch from main. Sync the play folder first (see "Pending items" below) so Quinten can compare against his own build.
- Take reference screenshots of the current state (jungle, plains, shore, highlands, seed 42) into `screenshots/minerals/before-*.png`.
- Make a **contact sheet tool**: a Blender or Pillow script that renders all 12 minerals x 3 variants on the real ground colour (sampled from the terrain shader palette, not a white/transparent background) at 1x and 2x, into one PNG. Every iteration below is judged on that sheet plus 3 in-game shots.
- Keep render cost in check: Cycles on at most 6 of 12 threads. Use a fast preview (64 samples, denoise on, 1 variant) while iterating and the full 160+ samples only for the final pack.

### 1. Render pipeline changes (`resource_sprites.py`, `pack_resources.py`)
1. **Higher render resolution, same world scale.** Render deposits at 2x (cells 448x512, anchor doubled) and draw at `RES_SCALE` 0.2 instead of 0.4. Update `World.DEPOSIT_CELL`, `DEPOSIT_ANCHOR`, `RES_SCALE`, `GROUND_DROP`, the tileset collision shapes and the `resource_sprite.gdshader` cell constants (`ground`, `cell_h`). Check texture memory: 13 columns x 3 rows x 448x512 is about 17 MB; fine. Mipmaps stay on (linear with mipmaps) so downscaling is smooth.
2. **Lighting that matches the ground.**
   - Sun colour and angle copied from the terrain/atmosphere look: warm key from the upper left (matches `sun_dir` in `terrain.gdshader`), lower strength, softer shadows (larger sun angle).
   - Add a **sky/ground bounce**: world colour is a light blue-green from above and a green-gold bounce from below, so rocks pick up the surrounding vegetation colour instead of being neutral grey.
   - Lower exposure and contrast slightly; target mid-tones, no pure black.
3. **Bake ground contact into the render.** Instead of a white shadow catcher only, render the object **sunk into a small soil/grass mound** (a displaced disc with grass tufts and pebbles, same colours as the terrain shader's `SOIL`) so the base of every sprite already intersects ground geometry. Keep this mound on its own render layer so the game can still use a clean version, and output two passes:
   - `color` (object + mound) with soft alpha at the mound edge,
   - `ao` (ambient occlusion and shadow only) for the shader to use.
4. **Extra passes for lighting in Godot (needed by the normal-map item below).** Render a tangent-space **normal pass** and a **roughness/metal pass** with the same framing. Pack into separate sheets (`deposits_n.png`, `deposits_m.png`). Cheap in Cycles via AOVs/Compositor.
5. **Packing.** Extend `pack_resources.py` to pack colour, normal and AO sheets, keep the shadow veil clean-up, and add an assertion on cell sizes. Keep the sheets in `assets/resources/`.
6. Keep one deposit per MCP call (about 8 s each at today's quality; budget 20 to 40 s at the new one). Trees are not re-rendered.

### 2. Shared rock toolkit (the biggest quality win)
Rebuild the base rock first; every mineral builds on it.

**Geometry** (`rock_mesh`, new `rock_stack`):
- Build from 2 to 4 **overlapping chunky pieces** instead of one blob, with one dominant piece and smaller satellites. Silhouette rule: wider at the base, a flatter top plane, one or two clear undercuts.
- Use Blender's displace with a **ridged multifractal** (large) plus **Voronoi cell edges** (fracture faces) instead of only noise. Bevel all hard edges slightly (0.01 to 0.02 m) so highlights catch edges.
- Add **chips and rubble**: 8 to 20 small pieces and gravel scattered around the base, partly buried.
- Sink every rock 20 to 40% into the ground (increase `sink` from 0.12 to about 0.3) so it reads as embedded.
- Add a **moss/grass fringe**: small grass blade and moss clump geometry (cards or short curves) along the contact line and in the top crevices, tinted like the surrounding ground. This single detail does a lot for "belongs on this map".

**Material** (`mat_rock`, rewrite as 4 layers):
1. Base colour from 3 noises at different scales (large patches, medium streaks, fine grain), not a single ramp.
2. **Strata or veining** per rock type (see per-mineral table), warped so lines are not ruled.
3. **Weathering**: lighter worn edges (pointiness), darker cavities (AO), rain streaks running down faces (gradient on world Z with noise), dust on top faces, **moss and lichen** in upward-facing crevices (colour from the map palette: sage green, pale grey-green, a little orange lichen).
4. **Micro relief**: layered bump and a real **displacement** pass for the nearest-to-camera detail (Cycles adaptive subdivision or a high-res bake), plus subtle specular variation (rough dry areas, slightly glossy wet or polished mineral faces).
- Colour grade target: slightly desaturated naturals (S about 0.35 to 0.55 for host rock), a **warm tint on the lit side, cool blue-green on the shaded side** (comes from the lighting setup in step 1, not painted).

### 3. Per-mineral design (12 minerals)
For each: reference look in words, geometry, material, and the one detail that makes it recognisable at 90 px. Give each 3 variants that differ in silhouette and vein layout, not only noise seed.

| Mineral | Look reference (real-world) | Geometry | Material / shader notes | Signature detail |
|---|---|---|---|---|
| **Rock** (regolith) | Weathered red sandstone / laterite boulders with lichen | Stacked slab pieces, rounded edges, gravel apron | Red-brown base, horizontal bedding bands, ochre dust on tops, cream and green lichen | Layered bedding and rounded weathered corners |
| **Iron** | Banded iron formation and rusty hematite boulders | Angular, blocky faces, a few flat fracture planes | Dark grey base with red-orange oxide staining running down faces, metallic grey specular patches on fracture faces | Rust streaks plus bright metallic chips |
| **Copper** | Malachite and azurite on dark host rock | Lumpy host with botryoidal (grape-like) green crust bulges | Dark brown-grey host, **malachite**: concentric green banding (Wave texture, distorted), glossy bumps; small azurite blue pockets; native copper orange flecks | Concentric green banded crust |
| **Coal** | Black bituminous coal, layered | Stacked plates with sharp conchoidal fracture, some cube-like blocks | Very dark base, high gloss on fresh faces, dull dusty on weathered ones, fine horizontal banding, tiny silver pyrite flecks | Glossy black facets with dull weathered top |
| **Bauxite** | Pisolitic red-brown bauxite, rough and pebbly | Rough rounded mass with a pebbled surface | Orange-red to cream mottling, **hundreds of small pea-like nodules** (real geometry or displacement), matte | Pebbly nodule surface |
| **Sulfur** | Native sulfur around fumaroles, yellow crust and crystals | Low crust mound with a small vent crater and needle crystal clusters | Bright but slightly dirty lemon yellow, waxy subsurface scattering, translucent crystal needles, darker burnt edges, pale mineral stain on soil | Yellow crystal crust around a dark vent |
| **Crystal** | Citrine / amber quartz cluster on a rock | Cluster of 8 to 15 hexagonal prisms, varied lengths, one large main crystal | Real glass shader: transmission, volume absorption (amber core, paler tips), internal fractures and clouds, sharp specular edge highlights, tiny sparkle; **small emissive glow only subtle** | Translucent amber prisms with bright edges |
| **Gold** | Quartz vein with native gold | White-grey quartz host with a gold vein and a few nuggets | Milky quartz (some translucency, grey streaks), **thin metallic gold veins** following cracks (Voronoi edge mask), 2 to 5 small nuggets with strong specular | Gold veins through pale quartz |
| **Titanium** | Dark ilmenite / rutile with silver-blue sheen | Tall angular blocks, sharper than other rocks | Very dark blue-grey, brushed metallic sheen (anisotropic), silvery edges, faint blue-violet reflection | Dark blocks with a cool metallic sheen |
| **Salt** | Halite crust and cubic crystals, some pink | Low crust base with clusters of cubic and stepped crystals | Crust: off-white, rough, speckled; crystals: clear to milky glass with pink variants, sharp bevelled edges, wet-looking base ring | Glassy cubes in a white crust |
| **Lithium** | Pegmatite with lilac lepidolite / spodumene | Pale granite host with long slender lilac crystals and mica books | Coarse-grained speckled granite (black, white, pink grains), lilac translucent crystals with cloudiness, silvery mica sheen flecks | Lilac crystals in speckled granite |
| **Uranium** | Pitchblende with yellow-green autunite crust | Dark dense rock with bright green-yellow crust patches | Near-black glossy base, **yellow-green flaking crust** (thin plates), very soft emissive glow limited to crust, faint green bounce light on nearby ground | Green crust glowing softly on black rock |

Also adjust the **plant** (biomass) so its soil blend matches and it shares the new lighting; it is not part of the 12 but must not look out of place next to them.

### 4. In-game integration (Godot)
1. Update sheet constants and `RES_SCALE` for the 2x render (see step 1.1). Collision shapes must stay the same size in world pixels.
2. **Per-mineral soil patch**: replace the single soil colour with a per-type palette in `Items.DEPOSITS` (patch colour, rubble colour, patch size). Example: coal gets black dust, sulfur yellow stain, salt white crust, copper green stain, gold none. Feed the colour through `deposit_tex` (already RGB tint) and add a second texture or channel for patch size.
3. **Shader grading** (`resource_sprite.gdshader`): sample the terrain colour under the sprite base so the lowest 10 to 15% of the sprite blends toward the actual ground colour (use the sheet's AO pass as the blend mask). Remove the current flat soil mix once the mound is baked into the render.
4. **Lighting match**: drive the sprite shader with the same `sun` value as the terrain (daylight), so shade, tint and the warm/cool balance shift with time of day. Expose a single `sun_color` and `ambient_color` shared uniform (global shader parameters) used by terrain, atmosphere and resource sprites.
5. Keep cast shadows from the sprite render, but fade them out with `sun` at dusk and rotate the direction a little over the day if cheap.
6. Add a **mined-out scar** (small dug-out patch) where a deposit was removed, replacing the plain ground tile (extend `TerrainView.update_deposit`).

### 5. Acceptance criteria
Each criterion is checked with screenshots committed under `screenshots/minerals/` and linked in the PR.
1. **Contact sheet**: all 12 minerals x 3 variants on real ground at 2x; each mineral is identifiable by silhouette and colour at 1x without a label.
2. **In-game shots** (seed 42): plains, jungle, highlands, shore at zoom 1.25 and 2.0, daytime and dusk. Rocks look like they belong to the same scene as the water and trees: no visible cut-out edge, no flat/uniform colour, no pure-black or blown-out areas.
3. **Quinten's test**: side by side with the current build, he rates each mineral as clearly better. Anything he marks as "not yet" gets another iteration before merge (one extra round is budgeted).
4. **Embedding**: every deposit has a soft contact line (mound, grass fringe or rubble) and no hard bottom edge when zoomed to 2x.
5. **Performance**: frame time with 300 deposits on screen does not get worse than +0.5 ms against current main (headless test or `Performance.get_monitor` log in the screenshot scene).
6. **Tests**: headless runner passes (`godot --headless --path . res://tests/test_runner.tscn --fixed-fps 60`); update the sprite-sheet size checks in `tests/test_runner.gd` for the new cells.

### 6. Order of work and rough effort
| Step | What | Effort |
|---|---|---|
| 0 | Branch, reference shots, contact sheet tool | 0.5 h |
| 1 | Pipeline: 2x render, new lighting, baked mound, AO/normal passes, packer | 2 to 3 h |
| 2 | Rock toolkit: geometry + 4-layer material + moss fringe | 2 to 3 h |
| 3a | Rock, iron, coal, bauxite (host-rock family) | 1.5 h |
| 3b | Copper, gold, titanium, lithium (metallic/vein family) | 2 h |
| 3c | Crystal, salt, sulfur, uranium (crystal/translucent family) | 2 to 3 h |
| 4 | Godot integration: constants, per-type soil, grading, shared light uniforms, scar | 1.5 h |
| 5 | Screenshots, review with Quinten, one iteration round, PR and merge | 1.5 h |

Do 3a first and show Quinten a mid-point screenshot (rock + iron + coal in game) before spending the rest, so the direction is confirmed early.

### 7. Risks and notes
- Blender MCP times out at about 140 s per call: render one variant per call, or one tree-equivalent at a time. The MCP add-on must be started by Quinten (see dev-setup memory).
- Keep CPU use to about 50% (6 of 12 threads). Final renders can run at 160+ samples with denoise.
- Sheet colours: scripts write sRGB and convert with `_lin()`.
- `/mnt/project-files` lags about 10 s after writes: wait before `device_commit_files`.
- Normal maps only pay off once Godot 2D lights are used; do the packing now (cheap) and the lighting in the "Normal-mapped lighting" item below.

## Other pending items (also for tomorrow)
1. **Sync the play folder.** PR 10 is merged to main but `C:\Users\Quinten\Desktop\Projects\planet-colony-survivor` still has the old build. Needs the computer linked to a thread (folder access). Copy all tracked files from main, keeping Quinten's local `project.godot` changes merged in.
2. **Detailed colonist re-render.** The colonist is still low detail next to the world (now drawn at 0.5 x of 256 px cells). Plan: render at 512 px cells (drawn at 0.25), add suit panel detail, fabric/rubber/metal materials, a backpack with hoses, a visor with reflection and a boot/glove detail pass; keep the 8-direction walk and the 4-direction pickaxe swing and the recolour mask (R suit, G visor, B accent). Re-pack sheets and update `colonist_sprite.gd` cell constants.
3. **Normal-mapped lighting.** Use the normal and roughness passes from step 1.4 and Godot 2D `PointLight2D` / `DirectionalLight2D` with `CanvasTexture` normal maps so sprites react to the day/night sun and to building lights (drills, solar, oxygen generators glow at night). Match the existing `CanvasModulate` day/night tint.
4. Optional polish after the above: buildings art pass, water/shore decals around the lake edge, animated grass sway on trees' feet and plants.

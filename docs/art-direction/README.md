# Art direction

`reference.png` is the target look for the game, chosen by the owner (2026-12-12). Every visual issue
should move the game toward it:

- Bright, soft green meadow with broad darker and lighter patches and soft cloud-like shade.
- Dense low-poly leafy grass clumps and small pebbles scattered over the meadow.
- Worn dirt paths and a packed-dirt base area under the colony.
- Faceted low-poly rocks in grey, blue-teal and warm brown, sitting in the grass.
- Clean white and orange machines with dark trim, soft daylight shadows, no harsh black.
- Low-poly palms and plants at the edges.

The image is a mood target, not an asset: never copy pixels from it.

## House style anchor

Use this canonical direction in every Nano Banana mockup brief and every Codex (`bpy`) asset ticket so new models read consistently alongside `reference.png`:

- **Look & finish:** Clean stylized low-poly sci-fi colony assets built from crisp, bevelled hard-surface primitives (or clean faceted organic volumes for rocks and flora). Matte-to-satin painted finishes, soft daylight shadows, no harsh black.
- **Scale & readability:** Built for an elevated isometric 3/4 camera at `zooms=1.25,2.0` (`1 cell = 1.47 m`, `scripts/world/space.gd`). Prioritize bold primary silhouettes and chunky secondary forms over micro-details that alias at distance. Minimum readable feature thickness: `>= 0.04 m`.
- **Palette discipline (60 / 30 / 10)** — mapped directly to `Kit.finish()` constants in `tools/blender/building_models.py`:
  - **60%** `IVORY` — matte warm hull and primary body mass.
  - **30%** `CHARCOAL` / `BRUSHED` — slate structural frames, base plinths, collars, struts, and metal fittings.
  - **10%** `ORANGE` + `CYAN` — safety-orange industrial bands/accents and small recessed glowing cyan indicators.
- **Avoid:** black ink outlines, cel-shading, rust/grime/weathering noise, photorealistic textures, floating or disconnected geometry, readable text or decals, and unreadable micro-greebles.

## Nano Banana mockup brief template

Mockups act as **buildable 3D blueprints** for Codex—not comic illustrations. When a ticket has `needs:mockup`, follow the [mockup flow](mockup-flow.md): write `spec.md`, then send `image-generator` (Nano Banana) this brief with `reference.png` attached, and ask for the other views in the same conversation:

> Stylized 3D Blender-style game asset concept of a **`<asset name>`**, matching the attached `reference.png` art direction: clean bevelled low-poly sci-fi colony aesthetic, soft matte daylight lighting, no black ink outlines, no cel-shading, no rust or grime.
> **Footprint & proportions:** `<W×D>` cells, height `<H>` m (`1 cell = 1.47 m`).
> **Silhouette (base / body / crown):** Base is `<anchored dark-slate plinth/skids/roots>`. Body is `<primary ivory mass + main recessed bay/tank/louver>`. Crown is `<top cap, collar, beacon, vent, or anim_* part>`.
> **Materials & colors:** 60% matte warm ivory (`IVORY`), 30% dark slate-charcoal (`CHARCOAL`) & brushed grey metal (`BRUSHED`), 10% safety orange (`ORANGE`) stripes + small cyan (`CYAN`) emissive accents.
> **Layout:** One asset only, on a plain flat light-grey background, no ground plane, labels or text; a soft contact shadow is fine. Orthographic camera 48° down with the front facing the viewer, as in the game. All parts chunky (`>= 0.04 m` equivalent) and clearly readable at zoomed-out distance—no tiny bolts, text, or decals.

Follow-up turns, same conversation, with the approved `game.png` attached ("the same object as the attached image, unchanged, ..."):

| File | Request |
| --- | --- |
| `elevations.png` | "... shown as four orthographic level views in one row, left to right: front, right side, back, left side. Same scale, one shared ground line, each view centred in an equal-width slot." |
| `three-quarter.png` | "... shown twice in one row, orthographic 48° down: from the front-right corner, then from the back-left corner. Same scale, equal-width slots." |
| `top.png` | "... seen straight down, orthographic, front at the bottom of the image." |
| `scale.png` | "... at the game camera, standing beside the attached colonist and silo, all at true scale." |

Check each view against `spec.md` before asking for the next one ([why and how](mockup-flow.md#1-mockup-views-one-nano-banana-session)). Save the owner-approved set and `spec.md` under `docs/art-direction/mockups/<issue>/` and switch the ticket label from `needs:mockup` to `mockup:approved`. Older tickets keep their single `mockups/<issue>.png`.

## Codex (`bpy`) modeling direction rules

When implementing a model in `tools/blender/`, treat the ticket scope as an engineering + visual-hierarchy spec:

1. **Dimensions & anchoring:** State footprint (`X × Y` m from `1.47 m` cells) and height (`Z` m). Ground contact at `Z = 0`; front faces `-Y` in Blender (exports as `+Z` Y-up in `.glb`).
2. **Three-tier part hierarchy** (avoid flat boxes stacked on boxes):
   - **Primary mass:** silhouette driver via bevelled `Kit.box` / `Kit.cyl` / `Kit.dome`.
   - **Secondary framing:** base plinth, corner pillars, flanged collars, overhanging lips, and recessed bays to create crisp shadow lines.
   - **Tertiary readable accents:** chunky louver slats, grab bars, ladder rungs, tank bands, cable conduits, or beacon housings (`>= 0.04 m` minimum thickness).
3. **Explicit material mapping:** Assign parts via `Kit.finish()` using `IVORY`, `CHARCOAL`, `BRUSHED`, `ORANGE`, and `CYAN` (document any exception using `GLASS`, `AMBER`, `RUBBER`, or `WOOD`).
4. **Bevel & shading discipline:** Wider bevels on primary housings (`segments = 3`) to catch daylight highlights; crisp structural rails/trim (`segments = 2`) without muddy smooth shading across 90° corners. No zero-thickness planes or coplanar z-fighting faces.
5. **Value separation:** Never stack two identical `IVORY` parts flush—separate adjacent panels or tiers with a `CHARCOAL`/`BRUSHED` collar, recess, or seam.
6. **Runtime hookups & budget:** Preserve exact `anim_*`, `lamp_*`, and `emit_*` names (`snake_case`) and compare triangles, materials, and draw calls against a sibling asset via `tests/perf_report.tscn`.

### Asset-type quick rules

- **Buildings & machinery:** Seat onto a slightly wider `CHARCOAL` base plinth so they ground naturally on dirt. Give every roof a readable top feature (collar, hatch, vent, beacon, or solar frame) since players view primarily from above.
- **Characters & colonists:** Exaggerate readability slightly (clear helmet visor, chunky backpack, distinct shoulder pads) and separate `IVORY` suit sections with `CHARCOAL` joints/boots so animations read at `1.25×`.
- **Rocks, minerals & deposits:** Crisp flat facets, asymmetric clusters (one hero chunk + 2–3 flanking chunks), flat shading, and clear value contrast against the green meadow.
- **Trees & foliage:** Layered silhouette clusters/cards with distinct light and shadow canopy tiers—avoid uniform lollipop spheres.

## Comparison captures

`tests/capture_colony.sh <outdir> [key=value ...]` renders the reference colony (`colony=1` in
`tests/screenshot.gd`: silo near 57% width, player left of it, two solar panels and a battery in front, drone
hub behind, crash pod right) at seed 42, noon, paused, 1600x900, through Forward+ on lavapipe. It writes four
PNGs (`colony_z1.25_hud.png`, `colony_z1.25_clean.png`, `colony_z2.0_hud.png`, `colony_z2.0_clean.png`) and
`meta.json` (git SHA, Godot version, renderer, seed, elapsed, zoom, frames, resolution). `clean` hides every
CanvasLayer (HUD, name tags) and the build ghost; the scene is otherwise identical. Extra `key=value` args pass
through to `screenshot.gd` (for example `elapsed=` for dusk). Each visual story should capture before and after
with this script and link both sets in its PR.

`captures/<short-sha>/` archives the shots of untouched main at that commit (`demo=1` at both zooms plus the
colony set). Needs `godot` 4.7.2, `xvfb-run` and lavapipe (`VK_ICD_FILENAMES` defaults to
`/usr/share/vulkan/icd.d/lvp_icd.json`); about 40 to 80 s per shot.

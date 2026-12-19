# Mockup flow: from reference views to a matching model in Blender and Godot

Status: active. Owner: coordinator (stages 1 and 2), Codex author (stages 3 to 5), reviewer (stage 6).

A `needs:mockup` ticket goes through six stages. Each stage has a done condition and a round cap. A capped
stage goes to the owner; it never loops forever. Every rule below has a **Why** so a later agent can tell
which rules it may bend and which it may not.

| Stage | Who | Output | Done when |
| --- | --- | --- | --- |
| 1. Mockup views | coordinator + Nano Banana | `docs/art-direction/mockups/<issue>/` (5 PNGs) | every view passes the [consistency check](#1-mockup-views-one-nano-banana-session) |
| 2. Owner gate | owner | `spec.md` approved, label `mockup:approved` | the owner says so in the ticket |
| 3. Model | Codex author | generator in `tools/blender/`, exported `.glb` | `check()` passes |
| 4. Model vs mockup | Codex author | side-by-sides + round log in the PR | [loop A](#4-loop-a-blender-model-vs-mockup) passes, cap 5 rounds |
| 5. Blender vs Godot | Codex author | side-by-side + metrics in the PR | [loop B](#5-loop-b-godot-vs-blender) passes, cap 3 rounds |
| 6. Review | reviewer | `APPROVED @ <sha>` | evidence matches the rules below |

**Why two loops:** "1:1" means two different things. Loop A asks *did we build what was drawn?* An AI image
is not a measured blueprint, so this is a checklist plus proportion and palette numbers, never pixels.
Loop B asks *does the game show what Blender shows?* Both sides load the same `.glb` in the same frame and
light, so this one is pixel-measurable, and a difference always means an export or material problem.

## Canonical views

Every stage uses the same views, named the same way, so a mockup view, a Blender render and a Godot render
can be paired without guessing.

| View | Camera | Sheet column (`headings=1`) | Mockup file |
| --- | --- | --- | --- |
| game | orthographic, 48° down, front toward the camera | 0 at pitch 48 | `game.png` |
| front, right, back, left | orthographic, level (0°) | 0, 2, 4, 6 at pitch 0 | `elevations.png` (4 views, left to right) |
| front-right 3/4, back-left 3/4 | orthographic, 48° down | 1, 5 at pitch 48 | `three-quarter.png` (2 views) |
| top | straight down, front at the bottom | 0 at pitch 90 | `top.png` |
| scale | game camera, beside the colonist and the silo | n/a | `scale.png` |

- **Front** is the face toward Blender `-Y` (glTF/Godot `+Z`), the side with the door, ladder or main bay.
  **Right** is the asset's own right-hand side: in the sheet, heading 2 turns the front to screen right
  and shows that side. **Why:** modeling rule 1 in the [README](README.md#codex-bpy-modeling-direction-rules)
  already fixes the front; naming the sides from the asset, not the viewer, stops left/right swaps.
- Multi-view mockup files put their views in one row, evenly spaced, each centred in an equal-width slot, at
  one shared scale on one shared ground line. **Why:** `compare_views.py` cuts the file into equal cells and
  measures each view's height/width; uneven slots or per-view zoom make that number meaningless.
- `tests/model_sheet.tscn -- names=<asset> headings=1 pitch=<0|48|90> ground=0` and
  `tools/blender/view_sheet.py --glb <asset>.glb --pitch <0|48|90> --ground 0` render all eight headings
  in one row, in the same frame.

## 1. Mockup views (one Nano Banana session)

Run all five views and every revision in **one** `image-generator` (Nano Banana) conversation. Attach
`reference.png` and, from turn 2 on, the approved `game.png`.
**Why:** Nano Banana keeps an object consistent inside one conversation and when it can see the earlier
image; a fresh session redesigns it, and the views would describe different objects.

1. Write `spec.md` first, from the ticket (template below): the part table with one row per part, its tier
   (primary, secondary, accent), palette constant, rough size in metres, and the views that show it.
   **Why:** the part table is what loop A checks against. Images drift; a table does not.
2. Turn 1: `game.png` from the [brief template](README.md#nano-banana-mockup-brief-template).
3. Turns 2 to 5: `elevations.png`, `three-quarter.png`, `top.png`, `scale.png`, each with the view request
   from the template: "the same object as the attached image, unchanged, shown as ...".
4. After each image, check it against `spec.md` and the earlier views before asking for the next one:
   - every part in the table that this view should show is there, with the same count (legs, bands, vents);
   - each part has the same palette colour and the same position (an orange band at the base stays at the base);
   - the outline proportions match `game.png` by eye (height against width);
   - plain flat light-grey background, nothing else in the frame, no labels, no text, no ground plane except
     a soft contact shadow.
5. On a failed check, ask for a correction in the same session that names the one difference, for example
   "the orange band is at mid-height in the front view but at the base in game.png; put it at the base and
   change nothing else". At most 3 attempts per view. If a view still disagrees, keep the best one and write
   the remaining difference under *Known mockup differences* in `spec.md`.
   **Why:** one named difference per request converges; "make it consistent" makes the model redraw
   everything. The cap stops spending image quota on a view the owner may not care about.

`spec.md` template:

```markdown
# <asset> (#<issue>)
Footprint <W×D> cells (<x × y> m), height <h> m. Front: <what is on the front>.

| Part | Tier | Colour | Size (m) | Views |
| --- | --- | --- | --- | --- |
| hull | primary | IVORY | 2.0 Ø × 2.6 | all |
| base plinth | secondary | CHARCOAL | 2.4 Ø × 0.15 | all |
| orange bands ×2, 0.25 high, at 0.3 m and 1.9 m | accent | ORANGE | | game, elevations, three-quarter |

## Known mockup differences
## Accepted deviations (owner)
```

## 2. Owner gate

Show the owner the five views and `spec.md` together. On approval, commit them under
`docs/art-direction/mockups/<issue>/` and switch the label from `needs:mockup` to `mockup:approved`.
Older tickets keep their single `mockups/<issue>.png`.

- When views disagree, `spec.md` wins, then `game.png`, then the other views.
  **Why:** the owner approves the table and the hero view most carefully, and the game camera is what players see.
- No Blender work before approval. **Why:** a rejected mockup after modeling wastes a full Codex run.

## 3. Model

Follow the [`bpy` modeling rules](README.md#codex-bpy-modeling-direction-rules) and the
[model contract](../../COLLABORATION.md#model-contract). Build parts in the order of the `spec.md` table and
keep its part names in the object names where they fit (`hull`, `base_plinth`, `band_low`). **Why:** a
reviewer can then match the generator, the table and the render line by line.

## 4. Loop A: Blender model vs mockup

Render studio-lit sheets of the exported `.glb`. Use `--light studio` because the mockups are neutrally lit on
light grey; the blue game ambient would turn ivory into slate and fail the palette check for the wrong reason.
Run renders through [local compute](../../COLLABORATION.md#cloud-ci-first-and-local-compute):

```powershell
powershell -NoProfile -File tools/local-compute.ps1 -Label "#<issue> views p0" -Exe blender -ArgList "-b -P tools/blender/view_sheet.py -- --glb assets/models/buildings/<asset>.glb --out tmp_<asset>_p0.png --pitch 0 --ground 0 --light studio"
# repeat with --pitch 48 (tmp_<asset>_p48.png) and --pitch 90 (tmp_<asset>_p90.png)
```

Then compare each mockup file with its columns:

```powershell
$m = "docs/art-direction/mockups/<issue>"
python tools/blender/compare_views.py $m/game.png          tmp_<asset>_p48.png --grid 1x1 --grid-b 8x1 --pick-b 0       --out tmp_<asset>_A_game.png
python tools/blender/compare_views.py $m/elevations.png    tmp_<asset>_p0.png  --grid 4x1 --grid-b 8x1 --pick-b 0,2,4,6 --out tmp_<asset>_A_elevations.png
python tools/blender/compare_views.py $m/three-quarter.png tmp_<asset>_p48.png --grid 2x1 --grid-b 8x1 --pick-b 1,5     --out tmp_<asset>_A_three_quarter.png
python tools/blender/compare_views.py $m/top.png           tmp_<asset>_p90.png --grid 1x1 --grid-b 8x1 --pick-b 0       --out tmp_<asset>_A_top.png
```

**Pass** when all of these hold:

1. Every `spec.md` row is visible in the views it lists, with the same count, colour and position. Check each
   row against the `--out` side-by-sides and tick it in the PR's round log.
2. `compare_views.py` exits 0: the height/width of each view is within 10% of the mockup, and each house-palette
   share (ivory, slate, orange, cyan) of all views together is within 10 points.

Each round: render, compare, write one round-log line in the PR, then make **one** change aimed at the
largest failure. **Why:** one change per round tells you what fixed what; several at once hide regressions.

```markdown
| Round | Failing | Change |
| --- | --- | --- |
| 1 | elevations: proportions 17% (1.19 vs 1.44); band count 1 vs 2 | add the second band at 1.9 m |
```

**Cap:** 5 rounds. Then stop, post the side-by-sides, and ask the owner to accept the deviation (recorded
under *Accepted deviations* in `spec.md`) or to revise the mockup. **Why:** some mockup details cannot be
built at game scale (the `>= 0.04 m` rule), and only the owner can trade looks for readability.

The proportion and palette bars are provisional. They were checked on a render against a rescaled copy of
itself (passes), but not yet on a real flat-background mockup: every mockup so far sits on grass. Record
each ticket's numbers in its PR; after three tickets, tighten or loosen the bars in `compare_views.py` and
here, and note why.

## 5. Loop B: Godot vs Blender

Same `.glb`, same frame, same light (`--light game` is the default and mirrors `model_sheet.gd`):

```powershell
powershell -NoProfile -File tools/local-compute.ps1 -Label "#<issue> godot p48" -ImportFirst -Exe godot -ArgList "--path . --resolution 1600x900 res://tests/model_sheet.tscn -- names=<asset> headings=1 pitch=48 ground=0 out=tmp_<asset>_godot_p48.png"
powershell -NoProfile -File tools/local-compute.ps1 -Label "#<issue> blender p48" -Exe blender -ArgList "-b -P tools/blender/view_sheet.py -- --glb assets/models/buildings/<asset>.glb --out tmp_<asset>_blender_p48.png --pitch 48 --ground 0"
python tools/blender/compare_views.py tmp_<asset>_godot_p48.png tmp_<asset>_blender_p48.png --grid 8x1 --out tmp_<asset>_B_p48.png
# repeat at pitch 0
```

**Pass:** `compare_views.py` exits 0 at pitch 48 and pitch 0: every heading has silhouette IoU ≥ 0.95, mean
brightness within 15% and mean saturation within 30%.

Calibration (2026-12-19, silo, crate and smelter at pitch 48; silo and smelter at pitch 0 and 90): known-good
assets score IoU 0.96 or higher, brightness within 10.5% and saturation within 26% (worst at pitch 0, where
shaded walls fill the view). The remaining gap is the renderers: Cycles occludes ambient light, Godot's flat
ambient does not, so Godot is always a little brighter and bluer. Saturation is therefore the weakest signal. A simulated colour-space error (colours decoded from sRGB twice) fails
with a 35% brightness gap. **Why the bars sit above the baseline:** a bar at the baseline would fail good
assets; the defects the loop is for are far larger.

When it fails, find the cause in this table, fix it in the generator or exporter (never by editing the
imported material in Godot), re-export and rerun. **Cap:** 3 rounds, then post both sheets and the metrics in
the PR and ask the coordinator. **Why:** a Godot-side fix is lost on the next re-import, and a failure that
survives three rounds is usually an importer or renderer limit, which is a ticket of its own.

| Symptom | Check first |
| --- | --- |
| IoU low on every heading | object transforms not applied before export; origin not at the footprint centre on the ground; modifiers not applied |
| IoU low on a few headings | one part parented or posed differently (`anim_*` rest pose), or a part culled from one side (backface culling, single-sided plane) |
| Brightness off on everything | colour space: palette values must go through `_lin()` once; sun or ambient constants out of step with `model_sheet.gd` |
| One colour wrong or white | vertex colours (`COLOR_0`) not used as albedo on import; material slot lost on a joined mesh |
| Emissive parts dull or blown out | emission strength: check the exported emissive factor and strength against the imported `emission_energy_multiplier` |
| Too shiny or too matte | roughness and metallic values in the exported glTF material |
| Holes or see-through faces | alpha mode (`OPAQUE` expected), double-sided flag, flipped normals |
| Faceted where it should be smooth, or the reverse | custom normals or auto-smooth not exported; bevel `segments` |
| Normal-mapped detail inverted or missing | normal map in tangent space, green channel convention, `compress/normal_map` in the `.import` file |

## 6. Review and PR evidence

The PR shows, in [focused images](../../COLLABORATION.md#pull-request-images): `tmp_<asset>_A_game.png` and
`tmp_<asset>_A_elevations.png` (mockup | model), `tmp_<asset>_B_p48.png` (Godot | Blender | silhouette
difference), the `compare_views.py` output for each run, and the round logs. The reviewer checks that the
numbers in the PR come from the committed `.glb`, re-runs any single comparison it doubts, and reads every
`spec.md` row against the side-by-sides.
**Why:** the author's "it matches" is not evidence; the images and numbers are, and they let the reviewer
check without re-rendering everything.

## Lessons behind these rules

- Mockup #282 shows the silo with two thick orange bands on an ivory body. The shipped model has thin bands,
  and in game light the body reads grey-blue. A single front-3/4 image and no part table let that through.
  The rows of `spec.md` and the studio-light check exist for this.
- Every mockup so far is on a meadow background with several assets in one frame. That looks nice, but no
  tool can cut the asset out of the grass, so nothing could be measured. Hence the plain-background rule.

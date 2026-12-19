---
name: asset-pipeline
description: Build or change 3D game assets (deposits, trees, meadow kit, buildings, drone, colonist) with the committed Blender generators, export them to .glb, import them into Godot and verify them with tests, contact sheets and focused captures. Use when adding or reworking an asset, its LOD, its import settings, or the legacy sprite sheets.
---

# Asset pipeline

Flow: generator script in `tools/blender/` → `export_glb.py` → `assets/models/**.glb` + `.import` → Godot import → tests → contact sheet / focused capture → PR evidence.

Read current numbers (dimensions, triangle budgets, palette, names) from the generators and docs below, never from copies in tickets or old plans. Follow the [model contract](../../../COLLABORATION.md#model-contract) and the [art direction](../../../docs/art-direction/README.md) (house style anchor, `bpy` modeling rules, per-type quick rules). A ticket labelled `needs:mockup` starts only after the owner-approved views and `spec.md` are in `docs/art-direction/mockups/<issue>/` (older tickets: `<issue>.png`). Then run loops A and B of the [mockup flow](../../../docs/art-direction/mockup-flow.md) before opening the PR.

## Where the truth lives

- Generators: `building_models.py` (buildings and drone), `minerals.py` (faceted deposits), `foliage.py` / `meadow_palms.py` (trees and palms), `meadow_stones.py`, `colonist_model.py` / `colonist_motion.py` (colonist and its `idle`, `walk`, `mine` clips), `model_lods.py`.
- Exporter: `tools/blender/export_glb.py`. Its docstring lists the asset names and groups (`minerals`, `deposits`, `trees`, `buildings`, `colonist`, `meadow`, `lods`, `all`).
- Game side: `Items.model_path()`, `Buildings.DEFS[id].model`, `Buildings.DRONE_MODEL`, `Characters.MODEL`; load with `ModelLoader.instance(path)`. Runtime hooks rely on the names `anim_*` (rotated by the game), `lamp_*` (get an OmniLight3D), `emit_*` (glowing materials), `pick_*` and `tint_suit__*` / `tint_visor__*` / `tint_accent__*` (colonist recolour).
- Scale: one cell is 1.47 m (`scripts/world/space.gd`). Blender is Z up, front -Y; the glb is Y up, front +Z.

## 1. Model in the generator

- Every change lives in a committed generator, never in a hand-edited `.blend` or `.glb`. Fix colour in the generator (or `DEPOSIT_TUNE` for baked deposits), not in Godot.
- Write colours in sRGB and convert them with the generator's `_lin()` helper; never paste sRGB straight into Blender inputs.
- Use the 60/30/10 palette constants in `building_models.py` and keep readable features `>= 0.04 m`.

## 2. Export

- **CI first:** push the branch. `blender-export.yml` runs on any `tools/blender/**` change (and on `workflow_dispatch` with an `asset` input) and uploads the `.glb` files as artifacts. Download them and commit the ones you changed.
- **Locally**, only when you must iterate fast, and always through the compute wrapper (`fast` lane):
  `powershell -NoProfile -File tools/local-compute.ps1 -Label "#N export" -Exe blender -ArgList "-b -P tools/blender/export_glb.py -- --asset <name>"`
- Baked vegetation takes about 3 minutes per asset (Cycles bakes colour and normal into one atlas, then decimates). Minerals are flat-faceted vertex colours and export in seconds; keep their `.glb.import` so Godot runs `import_mineral.gd`.
- Rebuild LODs from the current near models with `--asset lods` (palms: `meadow_palms.py -- --lod-only`). Every tree has a `_lod` model.

## 3. Import into Godot

- Replace the `.glb` and keep its `.import` file so the uid and import settings stay. New files need `godot --headless --path . --import` (wrapper: `-ImportFirst`, or the `fast` lane) and the new `.import` committed with them.
- A fresh import must not change other `.import` files. If it does, don't commit that churn in an asset PR.

## 4. Verify

- Tests: push and read CI. Changes under `assets/` or `tools/blender/` also run `tests (art)` (models load with their named nodes, LOD checks). Your new `ok` lines must be in the log.
- Contact sheet: `tests/model_sheet.tscn -- out=tmp_sheet.png group=deposits|trees|buildings|colonist` (needs a rendered window: local wrapper or `godot-screenshots.yml`).
- Cost: compare `tests/perf_report.tscn -- seed=42` (meadow assets: add `meadow=1 frames=90`, and `far=1` for LODs) against an equivalent asset, and put triangles, materials and draw calls in the PR.
- Evidence: a focused Before and After close-up of the asset at `seed=42`, one zoom, one region where it appears ([PR images](../../../COLLABORATION.md#pull-request-images)). Read every image you describe. Check grounding, scale against the colonist, shadows, missing textures, and silhouette at gameplay zoom.

## Legacy sprite sheets

The hidden 2D `Logic` layer still reads sprite sheets made by `colonist_sprites.py`, `resource_sprites.py` and the packers (`pack_resources.py`, `pack_sheets.py`). If you change a sheet's layout, update `Items` sheet order and `VARIANTS`, the `World` cell/anchor/scale constants, `ColonistSprite`, `resource_sprite.gdshader`, the icon regions in `hud.gd`, and the sheet-size tests in one PR. Keep each `.png.import` so its uid stays.

## Acceptance checklist

- [ ] Made by a committed generator; palette, scale and names follow the model contract.
- [ ] `.glb` and `.import` committed (uid unchanged for replaced files); no raw frames, `tmp_*` captures or `__pycache__/`.
- [ ] CI green including `tests (art)`, with the new `ok` lines in the log.
- [ ] Cost table in the PR, compared against an equivalent asset.
- [ ] Focused Before and After reviewed: grounded, right scale, clean shadows, readable at gameplay zoom.

## Troubleshooting

- Sinks, floats or faces the wrong way: check the pivot (footprint centre, ground at 0) and the front axis (+Z in the glb).
- Washed-out or oversaturated colour: a colour skipped `_lin()`, or the bake exposure changed.
- Leaves render opaque or black: load through `ModelLoader.instance()`, which fixes leaf alpha.
- Export job hits the 30-minute step limit: export one asset or group per job.

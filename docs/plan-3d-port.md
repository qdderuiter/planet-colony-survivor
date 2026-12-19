# Plan: port the game to 3D (orthographic Camera3D, 42 degrees from vertical)

Status: done (issue #64). Kept as the reference for the 2D-logic / 3D-view split.

Approved by Quinten after the spike (`spike3d/`, 2026-12-11). Written by Opus, implemented by Sonnet. One branch and one merge-commit PR per phase.

## Principles
- Game logic stays 2D: `WorldGen`, `Items`, `Buildings`, `Inventory`, `PowerGrid`, `GameClock`, cells and px positions (`World.TILE = 64`). Only presentation becomes 3D.
- One mapping in `scripts/world/space.gd` (`Space`): `CELL_M = 1.47`, `to_3d(px, h)`, `to_2d(v)`. Map +y (down) is +Z (toward camera). No other file converts.
- Logic nodes (`Player`, `Building`, pickups) stay 2D bodies inside a hidden `Logic` Node2D; each owns a 3D view node under `Objects`, synced every frame. Collision stays 2D. Tests stay headless and logic-only.
- Mining and building use facing + `REACH`, not the mouse. Mouse ray picking is only for the build ghost.
- Renderer: Forward+ default with Compatibility fallback. Container shots use Compatibility (`--rendering-driver opengl3`), so every look check must pass there; SSAO is a bonus. Merge `project.godot` changes, never overwrite.

## Phase A: art quality (gate, game stays 2D)
1. Leaves: own alpha-clipped surface with original card UVs, trunk-only decimation, `alpha_scissor` + cull disabled, crown-sphere normals, vertex AO, small foliage shader.
2. Rocks: bake AO into albedo, clamp small saturated features (azurite), match stone hue to the 2D sprite.
3. Palette: Filmic or ACES, exposure ~1.1, saturation ~1.15, ambient 0.3, no fog; one shared `world_env.tres`.
4. Port `deposit_ground()` and `tufts()` into `terrain3d.gdshader` (fed by `deposit_tex`).
5. Re-export the colonist with recolour slots (suit, visor, accent).
Acceptance on seed 42 pairs (jungle, shore, plains, highlands; day and dusk): crowns read as leaf clumps, mean luminance/saturation within 10% of 2D (`tools/compare_palette.py`), rock/iron/copper/coal recognisable, soil rings and tufts present, nothing pure black or blown out, Quinten says "at least as nice as 2D" for trees and water. One iteration allowed; if it still fails, fall back to fixing 2D. Also stress=1 on Quinten's PC: p95 <= 16.7 ms at 1080p.

## Architecture
- `main.tscn` becomes Node3D: World, Objects, Sun (DirectionalLight3D), WorldEnvironment, CameraRig (ortho, pitch -48, size from zoom, follows player 1, clamped), HUD CanvasLayer unchanged.
- Terrain: 32x32-cell chunk ArrayMeshes sharing one material; `TerrainView.update_deposit` keeps updating `deposit_tex`.
- Deposits and trees: MultiMesh per chunk and type, jitter seeded per cell; mining scales an instance to 0; tree LOD via `visibility_range`.
- Buildings: `_make_view()` loads `Buildings.DEFS[id].model` glb; animated parts (drill bit, smelter glow, solar) are Node3D transforms; lamps are OmniLight3D tied to power and night.
- Player: `ColonistView` glb with idle/walk/mine, tinted per preset; target marker becomes a decal; progress bar billboard.
- Day/night: rotate the Sun from `GameClock`; delete atmosphere shader and CanvasModulate; moonlight fill at night.
- HUD icons: thumbnails rendered by the exporter into `assets/icons/items.png`.

## Phases (each a PR; `tests/test_runner.gd` passes headless)
| # | Contents | Sessions |
|---|---|---|
| A1 | Leaves, palette, soil rings, compare script | 2-3 |
| A2 | Rocks, colonist tint; Quinten review gate | 1-2 |
| B | `tools/blender/export_glb.py` (+bake), `assets/models/` layout: 3 trees + LODs, 12 minerals + plant x3 variants, colonist anims, buildings; model paths in `Items`/`Buildings` | 2-3 |
| C | `Space`, 3D `main.tscn`, camera rig, sun, env, hidden Logic layer, terrain chunks, sprites as billboard stop-gap | 2 |
| D | MultiMesh deposits/trees, mining updates, water banks | 2 |
| E | Player view, animations, target decal; delete `ColonistSprite` | 2 |
| F | 8 building models + drone, ghost, picking, lights, pickups | 3-4 |
| G | Sun rotation, lamps, delete atmosphere | 1 |
| H | Delete 2D-only code/assets and `spike3d/`, update README, CLAUDE.md, asset-pipeline skill | 1-2 |
About 17-23 sessions. From phase C on, Quinten checks Forward+ on Windows each PR.

## Risks
Art gate fails (fallback is fixing 2D); Compatibility vs Forward+ drift; shadows dominate cost (2 splits, 40 m, LOD trees skip shadows); Y/Z orientation (lock with `Space` tests); co-op split screen later needs a SubViewport per player; baking is slow (one asset per run).

# Plan: visual target "stylized indie UE5" on Godot

Status: active. Tickets come from it (tracker #97).

Owner goal (2026-12-13): the best graphics this project can reach, using a light or low-budget UE5 indie game as the bar, with solid gameplay and great frame rate. This plan sets the target, the budgets and who does what. Tickets come from it; it is not itself a ticket.

## Is it reasonable?

Yes, with one caveat. You can't get Nanite/Lumen-style photoreal, open-world UE5 graphics in Godot, and that look also doesn't suit a cozy colony sim. You can get the polished, stylized indie-UE5 look (soft GI-like bounce light, rich atmosphere, dense swaying vegetation, crisp materials, juicy VFX, filmic grading) in Godot 4.7 Forward+, because the camera is fixed:

- An angled 3/4 orthographic camera at a known zoom range means a small, predictable view. We can spend per pixel what an open-world game spends on draw distance.
- No horizon or far LODs, and shadows only need a short distance (2 splits already).
- Most "expensive" effects (bounce light, fog, AO) only have to hold up from one angle.

Godot won't make it fast for free. Frame rate stays great only if every visual feature lands with a measured cost and a quality-preset switch (see Budgets).

## Where we are (main @ 862b011)

- Forward+ with ACES tonemap, glow, SSAO, SSIL, saturation adjustment and a 2-split directional sun shadow (`scripts/world/world_light.gd`).
- The background is a flat colour, ambient light is a flat colour (`AMBIENT_SOURCE_COLOR`), and there is no sky or reflection source.
- Terrain shader, water and trees are good. Rocks are being reworked (`docs/plan-realistic-minerals.md`), and buildings are partly 3D (`assets/models/buildings`).
- No anti-aliasing setting, no fog, no decals, no colour-grading LUT, no graphics presets yet.

## Target look, in five pillars

| Pillar | What "done" looks like at zoom 1.25, seed 42 | Key Godot features |
| --- | --- | --- |
| 1. Light | Soft sky-tinted ambient, warm sun, cool shade, visible bounce under machines, no pure black | Procedural sky as ambient and reflection source, SSIL tuned, AgX or tuned ACES, per-time-of-day grading LUT |
| 2. Atmosphere | Morning mist in hollows, dusty dusk, rain haze, soft light shafts at dawn | Volumetric fog (preset-gated), height fog, fog volumes per weather |
| 3. Surfaces | Materials read clearly up close: painted metal with edge wear, mossy rock, wet shore | Stylized PBR (albedo, ORM, normal), consistent texel density, decals for paths, wear and scorch |
| 4. Life | Everything moves a little: grass and palms sway, machines spin and steam, footprints, birds and insects | Vertex wind (#237), GPU particles, `anim_`/`emit_` hookups (#215), MultiMesh scatter |
| 5. Finish | Clean edges, no shimmer, gentle tilt-shift depth, crisp UI over the scene | TAA or SMAA (+ FSR2 option), subtle DOF, colour grading (#260) |

## Budgets (frame-time gate)

Reference machines: **mid** = GTX 1660 / RX 5600-class at 1080p, **high** = RTX 3060-class at 1440p.

| Preset | Target | GPU frame budget | Features on |
| --- | --- | --- | --- |
| Low | 60 fps on integrated (Iris Xe) at 1080p, 0.75 scale | 16 ms | Sun shadow 1 split, no SSIL or volumetrics, FXAA |
| Medium | 60 fps on mid at 1080p | 12 ms | + SSAO, SSIL half-res, height fog, SMAA |
| High (default on high) | 120 fps on high at 1440p | 7 ms | + volumetric fog, TAA, DOF, full-res SSIL |

Each visual ticket states its cost in `tests/perf_report.tscn` and may not push its preset over budget. The CPU side (simulation, pathing, logistics) gets its own 4 ms budget at 500 buildings and 30 settlers.

## Who does what

| Agent | Owns in this plan |
| --- | --- |
| **Codex** (3D) | Material standard (texel density, ORM, edge-wear masks), all models and LODs, wind-ready vertex colours, grading LUTs (#260), night sky (#257), shoreline life (#258), final reference audits (#120) |
| **Gemini** (runtime visuals) | Environment and sky setup, fog and weather visuals, AA, DOF and graphics presets (#229), VFX and particles (#211, #215), scatter and wind hookup, footprints (#256) |
| **Claude** (gameplay and glue) | Weather and time-of-day state that drives the visuals (#218), perf harness and budget checks in tests, save-safe preset settings, keeping gameplay ahead of polish |

The mockup gate (`needs:mockup`) stays in front of every Codex model ticket, so the look is approved before 3D work starts.

## Milestones

1. **V1: Light and finish (biggest visual jump, cheapest).** Sky-driven ambient and reflections, AgX or ACES re-tune, AA option, grading LUT hook. New Gemini ticket plus #260. Gate: before/after at noon, dusk and night; within the Medium budget.
2. **V2: Living world.** #237 wind, #215 machine animation, #211 juice, #256 footprints, #147 meadow density. Gate: short capture; scatter draw calls flat.
3. **V3: Materials pass.** Codex material standard applied to buildings, rocks and terrain detail, plus a decal set for paths and wear. New Codex ticket plus `plan-realistic-minerals`. Gate: zoom 2.0 close-ups against the reference.
4. **V4: Atmosphere and weather.** Volumetric and height fog, rain visuals tied to #218, night sky #257, shoreline #258. Gate: High preset holds 120 fps on high.
5. **V5: Characters and polish.** #116 colonist, #259 settler animations, #121 LODs, #229 presets, #120 final audit.

Gameplay tickets (P1/P2 Claude work) keep running alongside. Visual milestones never block them.

## New tickets to draft (not yet filed)

- [Gemini] Sky-driven ambient, reflections and tonemap re-tune (V1)
- [Gemini] Anti-aliasing and render-scale options, folded into #229 if it is still open (V1)
- [Claude] Perf budget harness: per-preset frame-time checks in `tests/perf_report.tscn` (V1, gates all later work)
- [Codex] Material standard and decal set: paths, wear, scorch (V3, `needs:mockup`)
- [Gemini] Volumetric and height fog driven by weather and time of day (V4)

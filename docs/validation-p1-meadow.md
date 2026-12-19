# Validation of the integrated P1 meadow (issue #119)

Status: done (issue #119). A record of that validation.

Main at 76465aa (all P1 visual stories, build menu, weather, cloud shade, trails and stones, x-ray outline).
Baseline for cost: d188f23 (before any P1 story). All renders 1600x900, Forward+ through lavapipe (software
Vulkan, llvmpipe). **Frame times on lavapipe are only a relative comparison** between runs on the same machine;
draw calls, primitives, objects and memory are renderer figures and carry over. Evidence images and the
per-shot `perf=1` JSON files are on branch `pr-evidence` under `issue-119/`.

## Tools added

- `tests/perf_report.gd` / `.tscn`: headless counts per seed (nodes, MeshInstance3D, MultiMeshes and instances,
  plants, stones, blossoms, yard tiles, CPU triangles). The dummy renderer reports 0 for draw calls and memory.
  `godot --headless --path . res://tests/perf_report.tscn -- seed=42 out=/tmp/perf.json`
- `tests/screenshot.gd` `perf=1`: writes `<out>.json` next to the PNG with the Performance monitors (draw calls,
  primitives, objects, video, texture, buffer, static memory), the mean frame time over the second half of the
  frames, and the same scene counts.
- `_test_p1_validation()` in `tests/test_runner.gd` (see below).

## Cost: baseline vs main (seed 42, demo=1, zoom 1.25, lavapipe)

| Metric | d188f23 | main | Change |
| --- | ---: | ---: | ---: |
| Draw calls per frame | 611 | 827 | +35% |
| Primitives per frame | 94,166 | 234,823 | x2.5 |
| Objects in frame | 955 | 1,340 | +40% |
| Scene nodes | 3,486 | 6,348 | x1.8 |
| MeshInstance3D | 583 | 2,523 | x4.3 |
| MultiMesh instances (plants, stones, blossoms) | 0 | 55,265 in 919 MultiMeshes | new |
| Video memory | 420 MB | 491 MB | +71 MB |
| Texture memory | 286 MB | 347 MB | +61 MB |
| Static memory | 145 MB | 163 MB | +18 MB |
| Frame time (lavapipe, relative) | 425 / 433 ms (two runs) | 668 / 677 ms | +56% |

Headless counts per seed (`perf_report`):

| Seed | Nodes d188f23 -> main | MeshInstance3D | Plants | Plant cells | Stones | Blossoms | Deposits |
| --- | --- | --- | ---: | ---: | ---: | ---: | ---: |
| 42 | 3,197 -> 6,061 | 358 -> 2,299 | 53,381 | 10,777 | 1,053 | 774 | 2,764 |
| 7 | 3,181 -> 6,061 | 365 -> 2,344 | 43,751 | 9,597 | 1,108 | 776 | 2,741 |

Main, colony=1 (the baseline places no colony, so only main is shown): seed 42 noon 784 draw calls, 227,656
primitives; seed 7 noon 746 and 175,669. Night halves the draw calls (419 / 428: sun shadows off). Region shots
(no buildings) 567 to 576 draw calls, highlands 382. The deposit models (one MeshInstance3D each) and the
55k plant instances are where the cost comes from. Colony frame times were measured while other jobs shared
the 4 cores, so only the demo pair (run alone, repeated) is quoted for time. Follow-up: #144.

## Shots taken (14 on main, 3 on d188f23 for cost; all read with the image viewer)

| Shot | Args | Looked at |
| --- | --- | --- |
| Colony seed 42 noon z1.25, z2.0 | colony=1 | yes |
| Colony seed 42 dusk 19:12 and 20:09 | elapsed=306 / 330 | yes |
| Colony seed 42 night 23:45 | elapsed=420 | yes |
| Colony seed 7 noon, dusk 19:12, night | elapsed=126 / 306 / 420 | yes |
| Plains, jungle, shore z1.25; highlands z2.0 | region=..., seed 42 | yes |
| Demo seed 42 z1.25 and z2.0, d188f23 and main | demo=1 | yes |
| Colony z2.0 with xray=0 | xray=0 | yes (isolates #147) |

## Gameplay checks (headless, `_test_p1_validation`, seeds 42 and 7, about 30 checks in total)

| Action | Result |
| --- | --- |
| Place 6 buildings (crate, solar, rotated burner, silo, battery, drone hub) | yard, plants and edge cover all change: pass |
| Remove them all | yard, plant buffers and edge cover hash identical to the empty start: pass |
| 4 random placement orders (some flushing between placements) | identical yard image, edge cover and plant transforms every time: pass |
| Full rebuild (yard `rebuild_all`, every scatter chunk) vs incremental | identical: pass |
| Rotate a building (remove, place rotated, and back) | cover changes, rotating back restores it exactly: pass |
| Mine a deposit to depletion | deposit gone, cell not blocked: pass |
| Save, load into a fresh scene | mined deposit stays gone, buildings back, yard, edge cover and plants identical: pass |

No order dependence was found in the yard or the edge cover. Only quirk: `Main.save_data()` collects the whole
`players` group, so players left in unreleased scenes by earlier tests end up in a save; the new test frees them first.

## Test result

`godot --headless --path . res://tests/test_runner.tscn --fixed-fps 60` exits 0 (ALL PASSED).

## Regressions and follow-ups

| Issue | Problem |
| --- | --- |
| #144 | Draw calls, primitives, nodes and memory up sharply (table above) |
| #145 | Night is nearly black; dusk looks like noon at 19:12 and brick red at 20:09 |
| #146 | Player drawn as a cyan ghost when nothing covers them |
| #147 | Meadow pale and sparse against the reference (list below) |

Issue titles use P2 numbers 29 to 32 (#144 = 29, #145 = 30, #146 = 31, #147 = 32). #146 was seen on lavapipe only
so far: with `xray=0` the suit is white, so the overlay shader does not hide itself when nothing covers the
colonist. It needs a check on the owner's GPU.

## What is wrong visually against the reference (list for Codex, #120)

1. **Colour is pale.** The plains grass reads yellow-lime and washed out. The reference is a deeper, more saturated
   green with broad blue-green cloud shade. Cloud shade is hard to see at noon in the colony shots.
2. **Plants too sparse.** The reference has dense leafy clumps with fine grass blades between them everywhere. In
   the colony shots clumps are evenly spaced with large empty lime areas between; seed 7 is the sparsest. There is
   no fine grass layer, so the ground between clumps reads flat.
3. **Yard too big and too light on seed 7.** A wide light-tan blob with a straight-ish rim and large grey boulders
   inside it (each about half the colonist's height). Reference: a smaller, darker, packed brown base. Seed 42
   is closer, but the trails read wide and equally pale.
4. **Yard colour shifts at dusk.** At 20:09 it turns saturated brick red against olive grass.
5. **Deposits have dark contact blobs.** Red rocks on seed 42 sit on dark ovals; at night they are black.
6. **Machines.** Solar panels and battery show as dark navy slabs from this angle, without the white and orange
   of the reference; the silo reads grey, not ivory. Drone hub overlaps the silo in the demo layout.
7. **Highlands.** Bleached cream ground, glossy bead-like pebbles at regular spacing, almost no plants.
8. **Jungle / plains edge.** Saturated teal jungle floor meets the lime plains in a hard cloud-shaped edge; plains
   plants (teal rosettes) look odd on lime, the reference mixes teal with olive.
9. **Night.** Everything is dark navy; no warm light spill from the machines on the ground (#145).
10. **Colonist.** Translucent cyan ghost in the open (#146).

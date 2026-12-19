# Plan: the next features (after production and save/load)

Status: done (tracker #71 closed). Open follow-ups live in GitHub issues.

Written by Opus on 2026-12-12 for Quinten's ask "Let's start planning for the next few features". Implemented by Sonnet, one branch and one merge-commit PR per issue (or per milestone when small). Tracking issue: #71 (features #64 to #70).


## 1. Where the game stands (main at b8da7d1)
- Full loop exists: crash, mine by hand, B build menu with 16 buildings, smelter/refinery/fabricator recipes, zones and vein extractor, grow dome, drone logistics with silo filters, habitat domes with settlers (technician job), Signal spire goal (about 6.4 game days by the balance sim, an estimate), save/load with autosave.
- Still stop-gap: deposits and trees are billboard sprites, the colonist uses a sprite view, the sun does not move, no lamps (3D port phases D to H in `docs/plan-3d-port.md`).
- Missing for a first "real" playtest: guidance (a new player does not know what to do next), anything that changes from day to day, and a reason to keep playing after the spire.

## 2. Principles (unchanged from `docs/plan-production.md`)
No belts, pipes or wires. Add rows to const Dictionaries, not new systems, unless a feature below says so. Cozy failure: nothing dies, things pause. Original names, art and rules. Logic stays 2D and is tested headless; views are 3D.

## 3. Proposed features (recommended order)

### F1. Finish the 3D look (3D port phases D, E, G, H)
**Why:** every later screenshot and the first playtest look half-finished while rocks and trees are flat sprites.
- D: deposits and trees as MultiMesh 3D models (glbs exist from phase B), shrink/remove on mining, water banks.
- E: colonist and settlers as the animated glb with tint; delete `ColonistSprite` and the sprite sheets.
- G: sun rotates with the day, lamps on buildings at dusk (`lamp_*` nodes), delete the old 2D atmosphere.
- H: delete 2D-only code and assets, update README, CLAUDE.md and the asset-pipeline skill.
**Size:** 4 PRs, about 5-7 sessions. Mostly art and views, little new logic.

### F2. Colony log: goals and gentle onboarding
**Why:** the loop is deep now, but nothing tells you the next step. A short goal list is cheaper and cozier than a tutorial.
- A **Colony log** panel (L key, and a small "next goal" line in the HUD) with about 20 goals in a const table: "Make your first iron plate", "Build a drill on a deposit", "Keep the lights on through a night", "House your first settler", ... up to "Light the Signal spire".
- Each goal has a check (a function name or event), a short hint, and an optional small reward (a few parts dropped at the crash pod). Goals unlock in chapters so the list never shows more than 3-4 at once.
- Saved in the snapshot. Doubles as the playtest checklist for the 6-10 day spire figure: log the game day each goal is done.
**Size:** 1-2 PRs.

### F3. Planet weather and events
**Why:** gives each day a small story and a reason to build batteries, domes and spare stock. Uses the existing clock, zones and power grid.
- **Dust storm** (red plains, about every 3-4 days, half a day): solar output drops 70%, ~~outside oxygen drains 2x~~ (obsolete: oxygen was removed, see `docs/plan-remove-oxygen.md`), visibility haze. Warned half a day ahead on the HUD.
- **Meteor shower** (night, rare): a few glowing craters with a rare-mineral deposit (crystal, gold, uranium) appear near the base; nothing is damaged.
- **Bloom season** (jungle): grow domes +50% and wild biomass regrows for 2 days.
- **Aurora night** (calm, cozy): batteries charge a little from the sky; purely a mood and photo moment.
- Events are rows in a `Weather.EVENTS` table (cycle, start, duration, effects as multipliers on existing hooks). Saved with the run.
- **Done (#134):** `scripts/core/weather.gd` has the dust storm and the aurora night (one day picked per cycle from the world seed, so a save needs only the seed plus the small `weather.seen` tally; `SAVE_VERSION` 3). Hooks: solar output, battery trickle in `PowerGrid`, `WorldLight.set_haze`, HUD warning line. Colony log goals `storm_survived` and `aurora_charge`. Meteor shower and bloom season are still open.
- **Done (#153):** meteor shower (22:00, 3 h, one rare crystal/gold/uranium deposit 5 to 9 cells from the pod, saved in `weather.meteors`) and jungle bloom (48 h, grow domes x1.5), both warned on the HUD; `SAVE_VERSION` 4. Colony log chapters 7 "Beyond the signal" and 8 "Open skies" (8 goals), and the drone-delivery goal now counts only fresh machine/drill output.
**Size:** 2 PRs (logic + views/VFX).

### F4. Outposts: rover, roads and haul trucks
**Why:** the next logistics tier Quinten liked (2026-12-10: "trucks on roads after the prototype"). Drones cover about 8 cells per hub, so rich far-away zones are hard to use today.
- **Rover** the player can drive (faster travel, carries 40 items, ~~no oxygen drain inside~~ (obsolete: oxygen was removed)). One per colony, built at a new Garage.
- **Road** tiles (cheap, regolith) placed in lines in build mode; vehicles move 3x faster on them.
- **Haul truck** + **Depot** pair: a depot at an outpost and one at home; a truck shuttles along the road between them on a simple route (A to B, item filter like silos). Drones feed and empty depots, so it plugs into the existing job system.
- Outpost needs: a small **Relay mast** that extends power to a remote grid cluster (power stays one shared grid, the mast just counts as connected).
**Size:** 3-4 PRs, plus 4 models (rover, truck, depot, garage) and road tiles in the terrain shader.

### F5. Settlers 2.0: jobs, comfort and homes that grow
**Why:** settlers exist but only one job. Makes the colony feel alive and gives the mid-game a social layer.
- Jobs: **technician** (exists), **hauler** (carries between two storages without drones, slow), **farmer** (tends grow domes +25%), **prospector** (walks out and marks unseen deposits on the map). The habitat UI picks a job per settler.
- **Comfort** from decor placed near homes (lamps, planters, a bench, a small fountain from the pump): a mood value, high mood gives +10% work speed. Low mood only means slower, never leaving.
- **Habitat upgrade**: habitat to habitat ring (4 beds) using fabricated parts.
- After the spire: up to 2 arrivals a day and named arrival events ("The Okoro family lands").
**Size:** 2-3 PRs, 3-4 small decor models.

### F6. After the spire: trade with the orbit
**Why:** a reason to keep going after the Signal spire.
- The spire unlocks a **Landing pad**. Every 2 game days a trade ship lands for half a day with 3-4 random offers from a table ("6 glass for 10 copper plate", "a solar blueprint upgrade for 20 circuits").
- Some offers are **upgrades** (drone speed, battery size, extractor yield) instead of items, giving a light tech path without a research tree.
**Size:** 2 PRs, 2 models.

### F7. Local co-op (two players, one screen)
**Why:** the long-standing goal (design doc step 4) before online. Much already supports it (player 2 inputs, `players` group, per-player HUD, panel docking).
- Shared camera that frames both players (zoom out up to a limit), or split screen with a SubViewport per player when they are far apart.
- Player 2 joins from the pause menu or by pressing a key on the second keyboard half / controller; controller support for both players (the "controller pass" TODO in `input_setup.gd`).
- ~~**Revive**: a passed-out player is revived by the other sharing oxygen (design doc rule).~~ Obsolete: oxygen and passing out were removed (`docs/plan-remove-oxygen.md`).
- Saves already store a players array.
**Size:** 3 PRs. Best after F1, because the camera and views change in F1.

## 4. Recommendation
Build **F1 then F2** next: together they turn the current loop into something Quinten can hand to a playtester, and F2 measures the spire pacing. Then **F3** (cheap, high charm) and **F4** (the logistics tier already chosen). F5, F6 and F7 after a playtest, in the order the playtest suggests. Everything here is a proposal until Quinten picks.

## 5. Not proposed (scope guard)
Belts, pipes, power wires, combat or hostile creatures, a research tree, hunger/thirst for the player, permadeath. Any of these would be a separate decision by Quinten.

## 6. Process
Each chosen feature gets its own detailed section or `docs/plan-<feature>.md` written by Opus before work starts, then issues under the tracker with a pickup order (same as #19), then Sonnet builds them. Before each merge: the CLAUDE.md screenshot and self-review checklist.

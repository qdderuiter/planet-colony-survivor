# Audio Credits & Licences

All audio in **Planet Colony Survivor** is **100% original procedural synthesis** created for this project—no external sample packs or third-party recordings are used. Every committed `.wav` asset is dedicated to the public domain under **CC0 1.0 Universal (CC0-1.0)**.

## Imported Audio Assets (`assets/audio/`)

Generated deterministically by [`tools/audio/make_sounds.py`](../tools/audio/make_sounds.py) (`22050 Hz`, 16-bit mono PCM WAV):

| File(s) | Bus | Licence | Source / Synthesis |
| --- | --- | --- | --- |
| `assets/audio/wind.wav` | `Ambience` | CC0-1.0 | Procedural low-passed Gaussian noise with dual slow gust LFOs (`tools/audio/make_sounds.py`, `wind()`) |
| `assets/audio/birds.wav` | `Ambience` | CC0-1.0 | Procedural canopy ambience loop with frequency-swept vibrato chirps (`tools/audio/make_sounds.py`, `birds_loop()`) |
| `assets/audio/crickets.wav` | `Ambience` | CC0-1.0 | Procedural night cricket chorus with dual pulsed high-frequency carriers (`tools/audio/make_sounds.py`, `crickets_loop()`) |
| `assets/audio/water.wav` | `Ambience` | CC0-1.0 | Procedural band-passed noise modulated by a 5 s shore-lapping envelope (`tools/audio/make_sounds.py`, `water()`) |
| `assets/audio/storm.wav` | `Ambience` | CC0-1.0 | Procedural storm gusts and distant low-frequency thunder rumble (`tools/audio/make_sounds.py`, `storm_loop()`) |
| `assets/audio/rain.wav` | `Ambience` | CC0-1.0 | Procedural rain droplets loop (`tools/audio/make_sounds.py`, `rain()`) |
| `assets/audio/insects.wav`, `assets/audio/bird_0.wav`..`bird_2.wav` | `Ambience` | CC0-1.0 | Procedural insect hum and individual bird calls (`tools/audio/make_sounds.py`, `insects()`, `bird()`) |
| `assets/audio/step_dust_0..2.wav`, `step_grass_0..2.wav`, `step_rock_0..2.wav`, `step_sand_0..2.wav` | `SFX` | CC0-1.0 | Procedural filtered-noise + low-thump surface footsteps (`tools/audio/make_sounds.py`, `step()`) |
| `assets/audio/ui_hover.wav`, `ui_click.wav`, `ui_back.wav` | `SFX` | CC0-1.0 | Procedural UI button/card hover, click, and back cues (`tools/audio/make_sounds.py`, `ui_hover()`, `ui_click()`, `ui_back()`) |
| `assets/audio/build_open.wav`, `build_close.wav`, `build_focus.wav`, `build_pick.wav`, `build_place.wav`, `build_remove.wav`, `build_error.wav` | `SFX` | CC0-1.0 | Procedural build dock, placement thunk, removal whoosh, and error thud cues (`tools/audio/make_sounds.py`, `build_*()`) |
| `assets/audio/goal_chime.wav`, `alert_chime.wav` | `SFX` | CC0-1.0 | Procedural rising major-triad goal chime and distinct two-tone alert chime (`tools/audio/make_sounds.py`, `goal_chime()`, `alert_chime()`) |
| `assets/audio/loop_smelter.wav`, `loop_drill.wav`, `loop_extractor.wav`, `loop_solar.wav`, `loop_pole.wav` | `SFX` | CC0-1.0 | Procedural 4 s seamless positional machine hum/buzz loops (`tools/audio/make_sounds.py`, `loop_*()`) |

## Runtime GDScript Synthesis

| Script | Bus | Licence | Description |
| --- | --- | --- | --- |
| `scripts/audio/sfx.gd` | `SFX` | CC0-1.0 (project code) | `SOUNDS` table, 0.95..1.05 pitch jitter, signal spy, and nearest-first 6-voice positional machine loop mixer |
| `scripts/audio/music.gd` | `Music` | CC0-1.0 (project code) | Three warm integer-cycle pad chords (`Fmaj7sus`, `Cadd9`, `Am7`) crossfaded across day phases plus a pentatonic plucked note every 8–20 s |
| `scripts/audio/pickup_chime.gd` | `SFX` | CC0-1.0 (project code) | Rising two-harmonic D5 bell chime on item collection |
| `scripts/ui/alert_strip.gd` | `SFX` | CC0-1.0 (project code) | Optional soft alert notification tone |

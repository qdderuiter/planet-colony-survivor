# Plan: a new menu style ("Sunrise orbit")

Status: done (PR #72).

Written by Opus on 2026-12-12. Quinten: "The style of the menu looks very bland and generic. Needs to be more unique and eye catching. Make it 50% different." Implemented by Sonnet in one PR. Applies to every menu screen: main menu, settings, multiplayer panel, load list, pause menu, save/overwrite pages, character select (back button and header only).

## 1. What stays (the other 50%)
The animated planet background (`SpaceBackground`), the title words and their position, the corner frame, the telemetry block, keyboard/gamepad/mouse navigation, every button's action, the class names `MenuTheme`, `NeonButton`, `SaveSlotList`, `PauseMenu` and their public fields (`buttons`, `infos`, `tag`, `disabled`, `index_text`, `focus_first`, `slot_chosen`) so tests keep working.

## 2. What changes
Today: slanted cyan outline bars, a flat dark box panel, a plain list of slots. Generic sci-fi.
New idea: **the menu is a little orbit around the planet.** Each choice is a small world on a curved orbit line; the warm sunrise colours of the planet's golden highlands and coral plains replace the cold cyan.

### 2.1 Palette (`MenuTheme`)
- Add `SUN := Color(1.0, 0.72, 0.38)` (amber), `CORAL := Color(1.0, 0.48, 0.42)`, `TEAL := Color(0.32, 0.86, 0.78)`, `INDIGO := Color(0.06, 0.07, 0.16)`. Keep `CYAN`/`GOLD`/`TEXT`/`DIM` for other callers, but menu focus/accents now use SUN to CORAL, with TEAL as the second accent.
- Fonts: keep the fallback font but the button label uses less spacing (3) and normal case words for the subtitle.

### 2.2 Buttons (`NeonButton._draw` and theme styleboxes)
- Theme button styleboxes become empty (no boxes, no borders): the button draws itself.
- **Badge**: a 34 px circle on the left: a tiny planet with a terminator shading (two arcs) in the button's own tint (`badge_color`, new field, default chosen from a const list by index: teal, amber, coral, lilac, leaf green, sky blue) and a thin tilted ellipse ring around it. On focus the ring rotates slowly (one turn per 6 s) and the badge glows (soft circle, alpha 0.35).
- **Pill**: on focus a rounded pill (radius = height / 2) fades in behind the label: horizontal gradient from `Color(SUN, 0.28)` to transparent (draw as a few stacked `draw_rect`/`draw_circle` or a cached `GradientTexture2D` drawn with `draw_texture_rect`), with a 1.5 px SUN rim on the left half only.
- **Label** in TEXT; focused label in white and slides 10 px right (tween with the existing `_glow`).
- **Subtitle** (new field `subtitle`): a short sentence under the label, 14 px, DIM, that fades in only on focus (e.g. Continue "Back to Day 6, 08:05", Single player "Land on a new world", Load game "Pick a saved colony", Multiplayer "Soon: bring a friend", Settings "Sound and screen", Quit "See you in orbit"; pause: Resume "Back to work", Save "Keep this moment", Load "Return to another day", Quit to menu "Autosaves first", Quit to desktop "Autosaves first"). Button height grows to 64 to fit.
- Index number `01` stays, right aligned, in SUN at low alpha. `tag` ("SOON", "EMPTY") becomes a small rounded pill in CORAL outline.
- Disabled: badge grey, label at 40% alpha, no pill.

### 2.3 Main menu layout: the orbit (`main_menu.gd`)
- Buttons sit on a gentle arc: x offset per row `ARC_DEPTH * (1 - cos(angle))` so the middle rows sit about 46 px further right than the top and bottom, like stations on an orbit bending around the planet.
- Draw the **orbit line** behind them (a new small Control, `OrbitPath`, in `scripts/ui/menu/`): an arc through the badge centres, 1.5 px, SUN at 0.35 alpha, dashed outside the focused badge, solid near it; a small bright **satellite dot** travels along the arc (one pass per 8 s) with a short fading trail. When focus changes, a soft light pulse runs along the arc to the new badge (0.3 s).
- The thin straight underline under the title becomes a short sunrise gradient bar (SUN to CORAL, 4 px, rounded).

### 2.4 Panels (theme `PanelContainer` stylebox + new `scripts/ui/menu/glass_panel.gd`)
- Rounded corners 22 px, background a vertical gradient INDIGO 0.92 at the top to deep teal-indigo `Color(0.04, 0.12, 0.16, 0.9)` at the bottom (StyleBoxFlat can't gradient: draw it in a `GlassPanel extends PanelContainer` `_draw`, with the stylebox only for margins), a **warm rim light** along the top edge (SUN line fading out to both sides), and a slow light **sweep** (a soft diagonal band, alpha 0.06, crossing every 7 s). No hard left border bar any more.
- Panel titles get a small badge planet in front of the text and use SUN.

### 2.5 Save slots as postcards (`SaveSlotList`)
- Slots become a **row of cards** (HBox; wrap to 2 rows if more than 4) instead of a column. Each card is 230 x 250, focusable (the `buttons` dict still holds a `NeonButton` per slot; make it the card itself by drawing the card in a `SlotCard extends NeonButton` subclass, or keep a NeonButton and draw the card around it, whichever keeps tests simpler).
- Card art drawn in code, unique per save: a little **sky** gradient whose colour follows the saved time of day (night indigo, dawn coral, noon teal-blue, dusk amber, from `summary.minutes`), the curve of the planet's horizon, and one small **dome silhouette per 5 buildings** (max 6) plus a tiny dot per settler. Under the art: "DAY 6" big, "08:05" and "31 buildings · 4 settlers" small, "saved 12 Dec 10:40" in DIM. AUTOSAVE / SLOT 1 as a small label at the top.
- Empty card: dashed rounded outline, a "+" in the middle when saving, "Empty" when loading (disabled).
- Focus: card lifts 6 px, SUN rim, slight scale 1.03.
- The overwrite confirm page shows the chosen card next to the two buttons.

### 2.6 Pause menu (`PauseMenu`)
- Backdrop: replace the flat dim rect with a **blur + warm vignette** of the live game: a ColorRect with a canvas_item shader (`scripts/ui/menu/pause_blur.gdshader`, `hint_screen_texture`, `textureLod` with mipmaps, lod 2.5, then darken to 55% and tint slightly INDIGO, vignette at the edges). Must work in the Compatibility renderer (the container uses opengl3); if `textureLod` blur is too weak there, use a 9-tap box blur.
- Layout: two columns centred: left the buttons in a GlassPanel; right a **colony card** (GlassPanel) with "DAY 1 · 06:57", the time-of-day sky strip from 2.5, and three stats with badge icons: buildings, settlers, power `26 / 12`. Read them from `main.world` when present, hide the card when `main` is null (the menu screenshot scene).
- Title "PAUSED" becomes "COLONY ON HOLD" with a small badge.

## 3. Out of scope
Character select cards (only its header and back button get the new theme automatically), the in-game HUD and build panel, new fonts (no font files; if a font file is wanted later it must be free-licensed and committed with its licence).

## 4. Tests and screenshots
- `tests/test_runner.gd` passes headless; existing menu, pause and save checks unchanged. Add checks: every main menu button has a non-empty `subtitle`; `SaveSlotList` lays slots out in one row for 4 slots (cards' y equal); `GlassPanel` is used by the pause menu; the pause blur material compiles (shader not null).
- Screenshots with xvfb (`tests/menu_screenshot.tscn`): `scene=menu saves=1`, `scene=menu` (no saves), `scene=load`, `scene=settings`, `scene=pause`, plus in-game `tests/screenshot.tscn seed=42 zoom=1.25 demo=1 pause=1`. Before shots exist in `/mnt/project-files/screenshots/save-load/`. Look at each: readable, warm palette, nothing cut off or overlapping the footer, no pure black.

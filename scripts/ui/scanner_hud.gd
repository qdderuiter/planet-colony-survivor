class_name ScannerHud
extends RefCounted
## Draws the scanner's 2D HUD elements: 20 s floating deposit icons over revealed finds, a faint
## directional arrow around the player toward the nearest unseen mineral, and the inventory slot glyph.

const PING_HEIGHT_M := 1.45  # world height (m) above ground where each deposit ping icon floats
const SCREEN_MARGIN := 24.0  # px margin inside the viewport within which ping icons are drawn
const BADGE_R := 14.0  # radius (px) of a deposit ping medallion
const RARE_SCALE := 1.12  # scale boost for rare mineral ping medallions
const RARE_RING_PAD := 3.2  # outer double-ring spacing (px) on rare mineral pings
const HALO_PAD := 4.0  # outer glow halo padding (px) around each medallion
const STEM_HALF_W := 4.0  # half-width (px) of the pointer stem under each medallion
const STEM_OVERLAP := 1.5  # overlap (px) joining the stem into the medallion circle
const STEM_TIP_PAD := 6.0  # pointer tip length (px) below the medallion rim
const MOTIF_SCALE := 0.58  # mineral vector icon size as a share of medallion radius
const POP_MIN_SCALE := 0.75  # starting scale when a ping pops in
const FADE_IN_S := 0.22  # seconds at the start of the 20 s window over which a ping pops in
const FADE_OUT_S := 2.0  # seconds at the end of the 20 s window over which a ping fades out
const BOB_AMP_PX := 2.2  # gentle vertical bob (px) driven by GameClock.anim_time
const BOB_RATE := 3.2  # bob speed (rad/s)
const BOB_PHASE_X := 7  # prime cell-x phase multiplier so adjacent icons do not bob in lockstep
const BOB_PHASE_Y := 13  # prime cell-y phase multiplier
const ARC_SEGMENTS := 24  # circle arc segment count for smooth anti-aliased rims
const RIM_WIDTH_PX := 1.8  # stroke width (px) of the deposit medallion rim
const RARE_RIM_WIDTH_PX := 1.1  # stroke width (px) of the outer rare ring
const BG_COLOR := Color(0.07, 0.12, 0.16)  # dark glass background of each ping medallion
const BG_ALPHA := 0.90  # medallion fill opacity
const STEM_ALPHA := 0.86  # pointer stem opacity
const HALO_ALPHA := 0.18  # standard halo opacity
const RARE_HALO_ALPHA := 0.28  # rare mineral halo opacity
const RIM_ALPHA := 0.92  # medallion rim opacity
const RARE_RING_COLOR := Color(0.75, 0.98, 0.96, 0.45)  # faint outer cyan ring on rare finds
const LIGHTEN_BADGE := 0.12  # colour lift applied to deposit item colour
const LIGHTEN_FACET := 0.42  # highlight facet lift
const DARKEN_FACET := 0.28  # shaded facet darken

const PLAYER_ARROW_H_M := 0.65  # world height (m) above ground for projecting the player's arrow pivot
const ARROW_ORBIT_PX := 68.0  # distance (px) from the player's projected centre to the faint arrow
const ARROW_LEN_PX := 16.0  # length (px) of the chevron arrow head
const ARROW_WING_PX := 9.0  # half-width (px) of the chevron wings
const ARROW_BACK_PX := 3.0  # wing sweep-back offset (px) behind the arrow base
const ARROW_NOTCH_PX := 3.5  # inner chevron notch depth (px)
const ARROW_ARC_RAD := 0.42  # half-angle (radians) of the faint guide arc behind the arrow
const ARROW_ARC_SEGMENTS := 18  # arc subdivisions for the guide arc
const ARROW_ALPHA := 0.56  # peak opacity of the faint mineral hint arrow
const ARROW_ARC_ALPHA := 0.55  # guide arc share of ARROW_ALPHA
const ARROW_EDGE_ALPHA := 0.75  # crisp leading-edge highlight share of ARROW_ALPHA
const ARROW_EDGE_W := 1.3  # stroke width (px) of the chevron leading edge
const ARROW_STEP_M := 2.0  # world offset (m) projected through Camera3D to match camera perspective
const ARROW_CYAN_TINT := Color(0.45, 0.96, 0.92)  # calm cyan blended into mineral colour for readability
const ARROW_TINT_MIX := 0.40  # share of ARROW_CYAN_TINT mixed into the mineral colour
const MIN_DIR_SQ := 0.001  # minimum squared vector length before normalizing

const SLOT_BODY_COLOR := Color(0.20, 0.30, 0.36)  # inventory icon housing colour
const SLOT_SCREEN_BG := Color(0.08, 0.22, 0.25)  # inventory icon screen background
const SLOT_TRIM_BASE := Color(0.32, 0.90, 0.85)  # base scanner cyan trim
const SLOT_TRIM_LENS := Color(0.55, 0.92, 1.00)  # upgraded focus-lens sky-blue trim
const SLOT_LENS_GEM := Color(0.68, 0.90, 1.00)  # lens gem dot colour
const SLOT_PING_DOT := Color(0.88, 1.00, 0.98)  # centre dot on the mini sonar screen
const SLOT_BOX_HALF := 10.0  # half-width (px) of the 20x20 slot device body
const SLOT_BOX_TOP := 8.0  # top offset (px) above slot icon centre
const SLOT_CORNER_R := 4  # corner radius (px) of the slot device body
const SLOT_SCREEN_RECT := Rect2(-7.0, -5.0, 14.0, 9.0)  # sonar screen rect relative to icon centre
const SLOT_PRONG_BASE := Vector2(6.0, -7.0)  # sensor prong base offset
const SLOT_PRONG_TIP := Vector2(9.0, -14.0)  # sensor prong tip offset
const SLOT_PRONG_W := 2.0  # prong stroke width and tip radius (px)
const SLOT_WAVE_Y := 2.0  # vertical offset (px) of the mini sonar arc centre
const SLOT_WAVE_R := 4.5  # radius (px) of the mini sonar arc
const SLOT_DOT_R := 1.6  # radius (px) of the mini sonar dot
const SLOT_GEM_Y := -10.5  # vertical offset (px) of the upgraded lens gem
const SLOT_GEM_R := 2.8  # radius (px) of the upgraded lens gem
const SLOT_BAR_Y := 14.0  # vertical offset (px) of the cooldown progress bar
const SLOT_BAR_H := 2.5  # height (px) of the cooldown progress bar
const MIN_COOLDOWN_SHOW := 0.001  # minimum cooldown ratio that draws the recharge bar

const CRYSTAL_TYPES: Array[String] = ["crystal", "uranium", "lithium"]
const SEAM_TYPES: Array[String] = ["coal", "salt", "sulfur"]


## Draws all active deposit ping icons and unseen-mineral hint arrows onto `canvas`.
static func draw_overlays(canvas: Control, cam: Camera3D, players: Array[Player]) -> void:
	if canvas == null or cam == null or players.is_empty():
		return
	var world: World = players[0].world
	if world == null or world.terrain_view == null:
		return
	var view := canvas.get_viewport_rect().grow(-SCREEN_MARGIN)
	var merged_pings := {}  # Vector2i -> Dictionary (brightest remaining entry across players)
	for p in players:
		if p == null:
			continue
		for c: Vector2i in p.scanner.pings:
			if not p.scanner.is_ping_lit(c):
				continue
			var entry: Dictionary = p.scanner.pings[c]
			if not merged_pings.has(c) or float(entry.time_left) > float(merged_pings[c].time_left):
				merged_pings[c] = entry
	for c: Vector2i in merged_pings:
		if world.deposit_at(c).is_empty():
			continue
		var px := world.center_of(c)
		var pos3 := Space.to_3d(px, world.terrain_view.height_at_px(px) + PING_HEIGHT_M)
		if cam.is_position_behind(pos3):
			continue
		var at := cam.unproject_position(pos3)
		if not view.has_point(at):
			continue
		var entry: Dictionary = merged_pings[c]
		var time_left := float(entry.time_left)
		var age := Scanner.PING_DURATION - time_left
		var pop := clampf(age / FADE_IN_S, 0.0, 1.0)
		var fade := clampf(time_left / FADE_OUT_S, 0.0, 1.0)
		var bob := sin(GameClock.anim_time * BOB_RATE + float(c.x * BOB_PHASE_X + c.y * BOB_PHASE_Y)) * BOB_AMP_PX
		_draw_ping_badge(canvas, at + Vector2(0.0, bob), str(entry.type), fade, lerpf(POP_MIN_SCALE, 1.0, pop))
	for p in players:
		if p != null and p.scanner.arrow_target != Scanner.NO_CELL and p.scanner.arrow_time_left > 0.0:
			_draw_mineral_arrow(canvas, cam, world, p)


## Screen-space direction unit vector pointing from `p` toward `p.scanner.arrow_target` under `cam`.
static func screen_arrow_dir(cam: Camera3D, world: World, p: Player) -> Vector2:
	var dir2 := p.scanner.arrow_direction(p.global_position, world)
	if dir2 == Vector2.ZERO:
		return Vector2.ZERO
	var h := world.terrain_view.height_at_px(p.global_position) + PLAYER_ARROW_H_M
	var p3 := Space.to_3d(p.global_position, h)
	var step_px := dir2 * (ARROW_STEP_M / Space.PX_TO_M)
	var q3 := Space.to_3d(p.global_position + step_px, h)
	var diff := cam.unproject_position(q3) - cam.unproject_position(p3)
	return diff.normalized() if diff.length_squared() > MIN_DIR_SQ else Vector2(dir2.x, dir2.y).normalized()


static func _draw_ping_badge(canvas: Control, at: Vector2, dtype: String, alpha: float, scale_f: float) -> void:
	var item_id: String = Items.DEPOSITS.get(dtype, {}).get("item", "regolith")
	var col := Items.item_color(item_id).lightened(LIGHTEN_BADGE)
	var rare := Scanner.is_rare_mineral(dtype)
	var r := BADGE_R * scale_f * (RARE_SCALE if rare else 1.0)
	var tip := at + Vector2(0.0, r + STEM_TIP_PAD * scale_f)
	var stem := PackedVector2Array([
		at + Vector2(-STEM_HALF_W * scale_f, r - STEM_OVERLAP),
		at + Vector2(STEM_HALF_W * scale_f, r - STEM_OVERLAP),
		tip,
	])
	canvas.draw_colored_polygon(stem, Color(BG_COLOR, STEM_ALPHA * alpha))
	canvas.draw_circle(at, r + HALO_PAD * scale_f, Color(col.r, col.g, col.b, (RARE_HALO_ALPHA if rare else HALO_ALPHA) * alpha))
	canvas.draw_circle(at, r, Color(BG_COLOR, BG_ALPHA * alpha))
	canvas.draw_arc(at, r, 0.0, TAU, ARC_SEGMENTS, Color(col.r, col.g, col.b, RIM_ALPHA * alpha), RIM_WIDTH_PX)
	if rare:
		canvas.draw_arc(at, r + RARE_RING_PAD * scale_f, 0.0, TAU, ARC_SEGMENTS, Color(RARE_RING_COLOR.r, RARE_RING_COLOR.g, RARE_RING_COLOR.b, RARE_RING_COLOR.a * alpha), RARE_RIM_WIDTH_PX)
	_draw_mineral_motif(canvas, at, dtype, col, r * MOTIF_SCALE, alpha)


static func _draw_mineral_motif(canvas: Control, c: Vector2, dtype: String, col: Color, s: float, alpha: float) -> void:
	var main_c := Color(col.r, col.g, col.b, alpha)
	var hi_c := Color(col.lightened(LIGHTEN_FACET), alpha)
	var sh_c := Color(col.darkened(DARKEN_FACET), alpha)
	if dtype in CRYSTAL_TYPES:
		var left := PackedVector2Array([c + Vector2(0.0, -s * 1.15), c + Vector2(-s * 0.72, s * 0.15), c + Vector2(0.0, s * 0.95)])
		var right := PackedVector2Array([c + Vector2(0.0, -s * 1.15), c + Vector2(0.0, s * 0.95), c + Vector2(s * 0.72, s * 0.15)])
		canvas.draw_colored_polygon(left, hi_c)
		canvas.draw_colored_polygon(right, main_c)
	elif dtype in SEAM_TYPES:
		var top := PackedVector2Array([c + Vector2(0.0, -s * 0.95), c + Vector2(s * 0.9, -s * 0.35), c + Vector2(0.0, s * 0.15), c + Vector2(-s * 0.9, -s * 0.35)])
		var left := PackedVector2Array([c + Vector2(-s * 0.9, -s * 0.35), c + Vector2(0.0, s * 0.15), c + Vector2(0.0, s * 0.95), c + Vector2(-s * 0.9, s * 0.4)])
		var right := PackedVector2Array([c + Vector2(0.0, s * 0.15), c + Vector2(s * 0.9, -s * 0.35), c + Vector2(s * 0.9, s * 0.4), c + Vector2(0.0, s * 0.95)])
		canvas.draw_colored_polygon(top, hi_c)
		canvas.draw_colored_polygon(left, main_c)
		canvas.draw_colored_polygon(right, sh_c)
	elif dtype == "plant":
		var leaf := PackedVector2Array([c + Vector2(0.0, -s), c + Vector2(s * 0.75, -s * 0.1), c + Vector2(0.0, s), c + Vector2(-s * 0.75, -s * 0.1)])
		canvas.draw_colored_polygon(leaf, main_c)
		canvas.draw_line(c + Vector2(0.0, -s * 0.75), c + Vector2(0.0, s * 0.8), hi_c, RIM_WIDTH_PX)
	else:
		var nugget := PackedVector2Array([
			c + Vector2(-s * 0.3, -s * 0.92),
			c + Vector2(s * 0.72, -s * 0.55),
			c + Vector2(s * 0.92, s * 0.25),
			c + Vector2(s * 0.2, s * 0.88),
			c + Vector2(-s * 0.78, s * 0.58),
			c + Vector2(-s * 0.9, -s * 0.25),
		])
		var facet := PackedVector2Array([
			c + Vector2(-s * 0.3, -s * 0.92),
			c + Vector2(s * 0.72, -s * 0.55),
			c + Vector2(s * 0.05, s * 0.1),
			c + Vector2(-s * 0.9, -s * 0.25),
		])
		canvas.draw_colored_polygon(nugget, main_c)
		canvas.draw_colored_polygon(facet, hi_c)


static func _draw_mineral_arrow(canvas: Control, cam: Camera3D, world: World, p: Player) -> void:
	var target := p.scanner.arrow_target
	var dep := world.deposit_at(target)
	if dep.is_empty():
		return
	var p3 := Space.to_3d(p.global_position, world.terrain_view.height_at_px(p.global_position) + PLAYER_ARROW_H_M)
	if cam.is_position_behind(p3):
		return
	var dir := screen_arrow_dir(cam, world, p)
	if dir == Vector2.ZERO:
		return
	var origin := cam.unproject_position(p3)
	var fade := clampf(p.scanner.arrow_time_left / FADE_OUT_S, 0.0, 1.0) * ARROW_ALPHA
	var dtype: String = dep.type
	var item_id: String = Items.DEPOSITS.get(dtype, {}).get("item", "crystal")
	var tint := Items.item_color(item_id).lightened(LIGHTEN_BADGE).lerp(ARROW_CYAN_TINT, ARROW_TINT_MIX)
	var angle := dir.angle()
	var perp := Vector2(-dir.y, dir.x)
	var base := origin + dir * ARROW_ORBIT_PX
	var tip := base + dir * ARROW_LEN_PX
	canvas.draw_arc(origin, ARROW_ORBIT_PX, angle - ARROW_ARC_RAD, angle + ARROW_ARC_RAD, ARROW_ARC_SEGMENTS, Color(tint, fade * ARROW_ARC_ALPHA), RIM_WIDTH_PX)
	var head := PackedVector2Array([
		tip,
		base - dir * ARROW_BACK_PX + perp * ARROW_WING_PX,
		base + dir * ARROW_NOTCH_PX,
		base - dir * ARROW_BACK_PX - perp * ARROW_WING_PX,
	])
	canvas.draw_colored_polygon(head, Color(tint, fade))
	canvas.draw_polyline(PackedVector2Array([head[1], tip, head[3]]), Color(1.0, 1.0, 1.0, fade * ARROW_EDGE_ALPHA), ARROW_EDGE_W, true)


## Draws the handheld scanner glyph inside an inventory slot, plus lens badge and cooldown bar.
static func draw_slot_icon(canvas: Control, c: Vector2, upgraded: bool, cooldown_ratio: float) -> void:
	var trim_col := SLOT_TRIM_LENS if upgraded else SLOT_TRIM_BASE
	canvas.draw_line(c + Vector2(-SLOT_PRONG_BASE.x, SLOT_PRONG_BASE.y), c + Vector2(-SLOT_PRONG_TIP.x, SLOT_PRONG_TIP.y), trim_col, SLOT_PRONG_W)
	canvas.draw_line(c + SLOT_PRONG_BASE, c + SLOT_PRONG_TIP, trim_col, SLOT_PRONG_W)
	canvas.draw_circle(c + Vector2(-SLOT_PRONG_TIP.x, SLOT_PRONG_TIP.y), SLOT_PRONG_W, trim_col.lightened(LIGHTEN_BADGE))
	canvas.draw_circle(c + SLOT_PRONG_TIP, SLOT_PRONG_W, trim_col.lightened(LIGHTEN_BADGE))
	var box := StyleBoxFlat.new()
	box.bg_color = SLOT_BODY_COLOR
	box.set_corner_radius_all(SLOT_CORNER_R)
	box.border_color = trim_col.darkened(DARKEN_FACET)
	box.set_border_width_all(1)
	box.anti_aliasing = true
	canvas.draw_style_box(box, Rect2(c - Vector2(SLOT_BOX_HALF, SLOT_BOX_TOP), Vector2(SLOT_BOX_HALF * 2.0, SLOT_BOX_HALF * 2.0)))
	canvas.draw_rect(Rect2(c + SLOT_SCREEN_RECT.position, SLOT_SCREEN_RECT.size), SLOT_SCREEN_BG)
	canvas.draw_arc(c + Vector2(0.0, SLOT_WAVE_Y), SLOT_WAVE_R, -PI * 0.85, -PI * 0.15, 10, trim_col.lightened(LIGHTEN_BADGE), RIM_WIDTH_PX)
	canvas.draw_circle(c + Vector2(0.0, SLOT_WAVE_Y), SLOT_DOT_R, SLOT_PING_DOT)
	if upgraded:
		canvas.draw_circle(c + Vector2(0.0, SLOT_GEM_Y), SLOT_GEM_R, SLOT_LENS_GEM)
	if cooldown_ratio > MIN_COOLDOWN_SHOW:
		var bar_w := (SLOT_BOX_HALF * 2.0) * clampf(cooldown_ratio, 0.0, 1.0)
		canvas.draw_rect(Rect2(c + Vector2(-SLOT_BOX_HALF, SLOT_BAR_Y), Vector2(bar_w, SLOT_BAR_H)), Color(trim_col, BG_ALPHA))

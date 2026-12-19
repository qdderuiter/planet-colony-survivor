class_name CameraRig
extends Camera3D
## Follow camera for one player: an orthographic camera tilted 48 degrees below the horizon
## (42 degrees from straight down), 90-degree step yaw rotation, smooth follow, scroll-wheel zoom,
## optional edge pan, and a slight push-in while mining. Zoom 1 shows VIEW_PX logic pixels of height.

const ZOOM_MIN := GameSettings.CAMERA_ZOOM_MIN
const ZOOM_MAX := GameSettings.CAMERA_ZOOM_MAX
const ZOOM_STEP := 1.1  # multiplier per wheel notch
const ZOOM_SMOOTH_TIME := 0.12  # seconds time constant for smooth zoom interpolation
const MINE_ZOOM := 1.08  # extra zoom factor while mining
const FOLLOW_SPEED := 8.0
const PITCH_DEG := 48.0
const YAW_STEP_DEG := 90.0
const YAW_EASE_TIME := 0.35  # seconds to ease a 90-degree step rotation
const DISTANCE := 60.0  # metres from the focus point; orthographic, so only clipping matters
const NEAR := 1.0
const FAR := 200.0
const VIEW_PX := 900.0  # screen height in logic pixels at zoom 1 (the project's base height)
const FOCUS_HEIGHT := 0.8  # metres above the ground the camera looks at (chest height)

const PAN_HOLD := 4.0  # seconds the view stays on a spot sent by `centre_on` before it returns to the player
const EDGE_PAN_MARGIN := 24.0  # pixels from viewport edge that trigger edge panning
const EDGE_PAN_SPEED := 14.0  # metres per second at zoom 1
const EDGE_PAN_RETURN_DELAY := 3.0  # seconds of player movement before edge pan returns

const NO_CELL := Vector2i(-1, -1)

var base_zoom := 1.25
var player: Player
var terrain: TerrainView  # optional: the focus point follows the ground height
## Map rectangle (metres, x/z) the view stays inside.
var limit := Rect2(0.0, 0.0, 1.0e6, 1.0e6)
var zoom := 1.25
var yaw_deg := 0.0
var target_yaw_deg := 0.0
var _yaw_from_deg := 0.0
var _yaw_anim_t := 1.0
var _focus := Vector3.ZERO
var _pan_px := Vector2.ZERO  # logic position `centre_on` asked for
var _pan_left := 0.0  # seconds of the hold that remain
var _edge_offset := Vector3.ZERO  # world XZ offset from edge pan
var _edge_move_timer := 0.0  # seconds player has been moving while edge-panned


func _ready() -> void:
	projection = Camera3D.PROJECTION_ORTHOGONAL
	keep_aspect = Camera3D.KEEP_HEIGHT
	near = NEAR
	far = FAR
	base_zoom = clampf(GameSettings.camera_zoom, ZOOM_MIN, ZOOM_MAX)
	zoom = base_zoom
	snap_to_target()
	current = true


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.pressed:
		if event.button_index == MOUSE_BUTTON_WHEEL_UP:
			zoom_by(ZOOM_STEP, true)
		elif event.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			zoom_by(1.0 / ZOOM_STEP, true)
	elif event.is_action_pressed("camera_rotate_left") and _can_rotate():
		rotate_step(-1)
	elif event.is_action_pressed("camera_rotate_right") and _can_rotate():
		rotate_step(1)


func _can_rotate() -> bool:
	if GameSession.menu_open:
		return false
	if player != null and (player.panel_machine != null or player.log_open or player.build_state == Player.BuildState.MENU):
		return false
	return true


func zoom_by(factor: float, persist := false) -> void:
	base_zoom = clampf(base_zoom * factor, ZOOM_MIN, ZOOM_MAX)
	if persist:
		GameSettings.camera_zoom = base_zoom
		GameSettings.save()


## Queues `steps` 90-degree yaw steps eased over YAW_EASE_TIME seconds.
func rotate_step(steps: int) -> void:
	if steps == 0:
		return
	_yaw_from_deg = yaw_deg
	target_yaw_deg += float(steps) * YAW_STEP_DEG
	_yaw_anim_t = 0.0


## Maps raw 2D movement input (x = right, y = down) according to yaw and screen-relative flag.
static func map_move_input_for_yaw(input: Vector2, yaw_degrees: float, screen_relative: bool) -> Vector2:
	if not screen_relative or input.is_zero_approx():
		return input
	return input.rotated(-deg_to_rad(yaw_degrees))


## Maps raw 2D movement input using this camera's current yaw and the player setting.
func map_move_input(input: Vector2) -> Vector2:
	return map_move_input_for_yaw(input, yaw_deg, GameSettings.camera_screen_relative_move)


## Normalised screen-space pan direction when `mouse` is within `margin` px of `rect` edges.
static func edge_pan_dir(mouse: Vector2, rect: Rect2, margin := EDGE_PAN_MARGIN) -> Vector2:
	if not rect.has_point(mouse):
		return Vector2.ZERO
	var d := Vector2.ZERO
	if mouse.x < rect.position.x + margin:
		d.x -= 1.0
	elif mouse.x > rect.end.x - margin:
		d.x += 1.0
	if mouse.y < rect.position.y + margin:
		d.y -= 1.0
	elif mouse.y > rect.end.y - margin:
		d.y += 1.0
	return d.normalized() if d.length_squared() > 0.0 else d


## Applies a screen-space edge pan step in world XZ coordinates, scaled by current yaw and zoom.
func pan_by_screen(dir: Vector2, delta: float) -> void:
	if dir.is_zero_approx():
		return
	var world_dir := map_move_input_for_yaw(dir, yaw_deg, true)
	var step := (EDGE_PAN_SPEED / maxf(zoom, ZOOM_MIN)) * delta
	_edge_offset += Vector3(world_dir.x, 0.0, world_dir.y) * step
	_edge_move_timer = 0.0


## Jumps to the player at the current zoom and target yaw (start of a run, screenshots).
func snap_to_target() -> void:
	zoom = base_zoom
	yaw_deg = fposmod(target_yaw_deg, 360.0)
	target_yaw_deg = yaw_deg
	_yaw_anim_t = 1.0
	_edge_offset = Vector3.ZERO
	_edge_move_timer = 0.0
	_focus = _target()
	_apply()


## Looks at a logic position (px) for PAN_HOLD seconds, then goes back to the player. Alert clicks use it.
func centre_on(px: Vector2) -> void:
	_pan_px = px
	_pan_left = PAN_HOLD


## Where the camera is looking, as a logic position (px).
func focus_px() -> Vector2:
	return Space.to_2d(_focus)


func _process(delta: float) -> void:
	_pan_left = maxf(_pan_left - delta, 0.0)
	if _yaw_anim_t < 1.0:
		_yaw_anim_t = minf(_yaw_anim_t + delta / YAW_EASE_TIME, 1.0)
		var eased := _yaw_anim_t * _yaw_anim_t * (3.0 - 2.0 * _yaw_anim_t)
		yaw_deg = lerpf(_yaw_from_deg, target_yaw_deg, eased)
		if _yaw_anim_t >= 1.0:
			yaw_deg = fposmod(target_yaw_deg, 360.0)
			target_yaw_deg = yaw_deg
	_update_edge_pan(delta)
	var want := base_zoom * (MINE_ZOOM if player != null and player.is_swinging() else 1.0)
	zoom = lerpf(zoom, want, 1.0 - exp(-delta / ZOOM_SMOOTH_TIME))
	_focus = _focus.lerp(_target(), 1.0 - exp(-FOLLOW_SPEED * delta))
	_apply()


func _update_edge_pan(delta: float) -> void:
	if not GameSettings.camera_edge_pan:
		_edge_offset = Vector3.ZERO
		_edge_move_timer = 0.0
		return
	if is_inside_tree() and _can_rotate():
		var dir := edge_pan_dir(get_viewport().get_mouse_position(), get_viewport().get_visible_rect())
		if not dir.is_zero_approx():
			pan_by_screen(dir, delta)
			return
	if not _edge_offset.is_zero_approx():
		if player != null and player.velocity.length() > 1.0:
			_edge_move_timer += delta
			if _edge_move_timer >= EDGE_PAN_RETURN_DELAY:
				_edge_offset = Vector3.ZERO
				_edge_move_timer = 0.0
		else:
			_edge_move_timer = 0.0


## Where the camera wants to look: the player (plus optional edge-pan offset), kept inside `limit`.
func _target() -> Vector3:
	if _pan_left > 0.0:
		var h := terrain.height_at_px(_pan_px) if terrain != null else 0.0
		return clamp_focus(Space.to_3d(_pan_px, h + FOCUS_HEIGHT))
	if player == null or not player.is_inside_tree():
		return _focus
	var px := player.global_position
	var h := terrain.height_at_px(px) if terrain != null else 0.0
	return clamp_focus(Space.to_3d(px, h + FOCUS_HEIGHT) + _edge_offset)


func clamp_focus(f: Vector3) -> Vector3:
	var half := _half_extent()
	f.x = _clamp_axis(f.x, limit.position.x + half.x, limit.end.x - half.x, limit.get_center().x)
	f.z = _clamp_axis(f.z, limit.position.y + half.y, limit.end.y - half.y, limit.get_center().y)
	return f


func _clamp_axis(v: float, lo: float, hi: float, mid: float) -> float:
	return mid if lo > hi else clampf(v, lo, hi)


## Half the visible ground area (metres): width, and depth along the map's y axis.
func _half_extent() -> Vector2:
	var height := _view_size()
	var aspect := 16.0 / 9.0
	if is_inside_tree():
		var vs := get_viewport().get_visible_rect().size
		aspect = vs.x / maxf(vs.y, 1.0)
	var w := height * aspect * 0.5
	var d := height / sin(deg_to_rad(PITCH_DEG)) * 0.5
	var c := absf(cos(deg_to_rad(yaw_deg)))
	var s := absf(sin(deg_to_rad(yaw_deg)))
	return Vector2(w * c + d * s, w * s + d * c)


func _view_size() -> float:
	return VIEW_PX * Space.PX_TO_M / zoom


func _apply() -> void:
	rotation_degrees = Vector3(-PITCH_DEG, yaw_deg, 0.0)
	size = _view_size()
	var yaw_rad := deg_to_rad(yaw_deg)
	var pitch_rad := deg_to_rad(PITCH_DEG)
	var back := Vector3(sin(yaw_rad) * cos(pitch_rad), sin(pitch_rad), cos(yaw_rad) * cos(pitch_rad))
	position = _focus + back * DISTANCE


## The map cell under a screen position (the mouse), or NO_CELL when it is off the screen or off the map.
## `ref_px` is a logic position (usually the colonist) whose ground height seeds the ray hit.
static func mouse_cell(cam: Camera3D, world: World, mouse: Vector2, ref_px: Vector2) -> Vector2i:
	if not cam.get_viewport().get_visible_rect().has_point(mouse):
		return NO_CELL
	var origin := cam.project_ray_origin(mouse)
	var dir := cam.project_ray_normal(mouse)
	if absf(dir.y) < 0.01:
		return NO_CELL
	var h := world.terrain_view.height_at_px(ref_px)
	var hit := origin
	for i in 2:  # one refinement with the ground height at the first hit
		hit = origin + dir * ((h - origin.y) / dir.y)
		h = world.terrain_view.height_at_px(Space.to_2d(hit))
	var c := world.cell_of(Space.to_2d(hit))
	return c if world.map_rect().has_point(world.center_of(c)) else NO_CELL

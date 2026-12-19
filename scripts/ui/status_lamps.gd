class_name StatusLamps
extends Node3D
## Draws one batched billboard status lamp above each nearby machine using a single
## MultiMeshInstance3D (+1 draw call total, zero per-frame node allocations).
## Colour and shape both differ per Building.State so states remain readable at zoom 1.25.

const MAX_RADIUS_CELLS := 18.0
const MAX_RADIUS_PX := MAX_RADIUS_CELLS * float(World.TILE)
const MAX_RADIUS_SQ := MAX_RADIUS_PX * MAX_RADIUS_PX
const REFRESH_INTERVAL := 0.25  # game seconds (updates well within 1 game second)
const LAMP_HEIGHT_M := 2.65
const LAMP_SIZE_M := 0.58
const INITIAL_POOL := 64
const STATE_COUNT := 5
const ATLAS_TILE_PX := 64

const STATE_COLORS := {
	Building.State.RUNNING: Color(0.22, 0.86, 0.40),
	Building.State.NO_INPUT: Color(0.96, 0.68, 0.16),
	Building.State.OUTPUT_FULL: Color(0.20, 0.58, 0.98),  # blue (not red)
	Building.State.NO_POWER: Color(0.68, 0.72, 0.78),
	Building.State.IDLE: Color(0.56, 0.65, 0.72),
}

const STATE_SHAPES := {
	Building.State.RUNNING: "dot",
	Building.State.NO_INPUT: "ring",
	Building.State.OUTPUT_FULL: "square",
	Building.State.NO_POWER: "plug",
	Building.State.IDLE: "dash",
}

const STATE_TILES := {
	Building.State.RUNNING: 0,
	Building.State.NO_INPUT: 1,
	Building.State.OUTPUT_FULL: 2,
	Building.State.NO_POWER: 3,
	Building.State.IDLE: 4,
}

const RIM_COLOR := Color(0.08, 0.12, 0.16, 0.95)
const LAMP_SHADER := """
shader_type spatial;
render_mode unshaded, cull_disabled;

uniform sampler2D atlas_tex : source_color, filter_linear_mipmap, repeat_disable;
uniform float tile_count = 5.0;
varying float v_tile;

void vertex() {
	v_tile = floor(INSTANCE_CUSTOM.r + 0.5);
	float sx = length(MODEL_MATRIX[0].xyz);
	float sy = length(MODEL_MATRIX[1].xyz);
	float sz = length(MODEL_MATRIX[2].xyz);
	MODELVIEW_MATRIX = VIEW_MATRIX * mat4(
		vec4(INV_VIEW_MATRIX[0].xyz * sx, 0.0),
		vec4(INV_VIEW_MATRIX[1].xyz * sy, 0.0),
		vec4(INV_VIEW_MATRIX[2].xyz * sz, 0.0),
		MODEL_MATRIX[3]
	);
}

void fragment() {
	float safe_u = clamp(UV.x, 0.015, 0.985);
	float u = (safe_u + v_tile) / tile_count;
	vec4 tex = texture(atlas_tex, vec2(u, UV.y));
	if (tex.a < 0.05) {
		discard;
	}
	ALBEDO = tex.rgb;
	ALPHA = tex.a;
}
"""

var world: World
var terrain: TerrainView
var camera: CameraRig
var enabled := true

var _mmi: MultiMeshInstance3D
var _mm: MultiMesh
var _refresh_age := REFRESH_INTERVAL
var _last_states := {}  # machine instance_id -> Building.State
var _focus_fallback := Vector2.ZERO


func setup(p_world: World, p_terrain: TerrainView, p_camera: CameraRig = null) -> void:
	world = p_world
	terrain = p_terrain
	camera = p_camera
	if _mmi == null:
		_build_multimesh()
	_refresh_age = REFRESH_INTERVAL
	refresh()


func set_lamps_enabled(on: bool) -> void:
	enabled = on
	if _mmi != null:
		_mmi.visible = _lamps_active() and _mm.visible_instance_count > 0
	if _lamps_active():
		_refresh_age = REFRESH_INTERVAL
		refresh()
	else:
		if _mm != null:
			_mm.visible_instance_count = 0
		_last_states.clear()
		_refresh_age = REFRESH_INTERVAL


func _lamps_active() -> bool:
	return enabled and GameSettings.machine_lamps


func visible_lamp_count() -> int:
	return _mm.visible_instance_count if _mm != null else 0


## The on-screen square of every drawn lamp, so HUD tags can be laid out around them.
func screen_rects(cam: Camera3D) -> Array[Rect2]:
	var out: Array[Rect2] = []
	if _mmi == null or not _mmi.visible:
		return out
	for i in _mm.visible_instance_count:
		var centre := _mm.get_instance_transform(i).origin
		if cam.is_position_behind(centre):
			continue
		var on_screen := cam.unproject_position(centre)
		# the billboard faces the camera, so its half width along the camera's right axis is its screen radius
		var half := on_screen.distance_to(cam.unproject_position(centre + cam.global_basis.x * LAMP_SIZE_M * 0.5))
		out.append(Rect2(on_screen, Vector2.ZERO).grow(half))
	return out


func lamp_state_for(m: Machine) -> int:
	if m == null:
		return -1
	return int(_last_states.get(m.get_instance_id(), -1))


func batch_node() -> MultiMeshInstance3D:
	return _mmi


func _process(delta: float) -> void:
	if world == null or _mm == null:
		return
	if not _lamps_active():
		if _mmi.visible or _mm.visible_instance_count > 0:
			_mm.visible_instance_count = 0
			_last_states.clear()
			_mmi.visible = false
		_refresh_age = REFRESH_INTERVAL
		return
	_refresh_age += GameClock.scaled(delta)
	if _refresh_age >= REFRESH_INTERVAL:
		_refresh_age = 0.0
		refresh()


## Rebuilds the MultiMesh instance buffer in place (no Node allocations).
func refresh() -> void:
	if world == null or _mm == null:
		return
	if not _lamps_active():
		_mm.visible_instance_count = 0
		_last_states.clear()
		_mmi.visible = false
		_refresh_age = REFRESH_INTERVAL
		return

	var focus := _focus_px()
	var count := 0
	_last_states.clear()

	for b: Building in world.buildings.values():
		if not is_instance_valid(b) or not (b is Machine):
			continue
		var m := b as Machine
		if m.global_position.distance_squared_to(focus) > MAX_RADIUS_SQ:
			continue
		if count >= _mm.instance_count:
			_grow_pool(_mm.instance_count * 2)
		var state := m.status_state()
		_last_states[m.get_instance_id()] = state
		var h := terrain.height_at_px(m.global_position) if terrain != null else 0.0
		var pos3 := Space.to_3d(m.global_position, h + LAMP_HEIGHT_M)
		_mm.set_instance_transform(count, Transform3D(Basis.IDENTITY, pos3))
		_mm.set_instance_custom_data(count, Color(float(state_tile(state)), 0.0, 0.0, 1.0))
		_mm.set_instance_color(count, state_color(state))
		count += 1

	_mm.visible_instance_count = count
	_mmi.visible = count > 0


func _focus_px() -> Vector2:
	if camera != null and is_instance_valid(camera):
		return camera.focus_px()
	var players := get_tree().get_nodes_in_group("players") if is_inside_tree() else []
	if not players.is_empty() and is_instance_valid(players[0]):
		return (players[0] as Node2D).global_position
	return _focus_fallback


func _grow_pool(new_size: int) -> void:
	var old_count := _mm.instance_count
	var transforms: Array[Transform3D] = []
	var customs: Array[Color] = []
	var colors: Array[Color] = []
	transforms.resize(old_count)
	customs.resize(old_count)
	colors.resize(old_count)
	for i in old_count:
		transforms[i] = _mm.get_instance_transform(i)
		customs[i] = _mm.get_instance_custom_data(i)
		colors[i] = _mm.get_instance_color(i)
	_mm.instance_count = new_size
	for i in old_count:
		_mm.set_instance_transform(i, transforms[i])
		_mm.set_instance_custom_data(i, customs[i])
		_mm.set_instance_color(i, colors[i])


func _build_multimesh() -> void:
	var quad := QuadMesh.new()
	quad.size = Vector2(LAMP_SIZE_M, LAMP_SIZE_M)

	_mm = MultiMesh.new()
	_mm.transform_format = MultiMesh.TRANSFORM_3D
	_mm.use_colors = true
	_mm.use_custom_data = true
	_mm.mesh = quad
	_mm.instance_count = INITIAL_POOL
	_mm.visible_instance_count = 0

	var shader := Shader.new()
	shader.code = LAMP_SHADER
	var mat := ShaderMaterial.new()
	mat.shader = shader
	mat.set_shader_parameter("atlas_tex", ImageTexture.create_from_image(build_atlas_image()))
	mat.set_shader_parameter("tile_count", float(STATE_COUNT))

	_mmi = MultiMeshInstance3D.new()
	_mmi.name = "StatusLampBatch"
	_mmi.multimesh = _mm
	_mmi.material_override = mat
	_mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_mmi.custom_aabb = AABB(Vector3(-512.0, -64.0, -512.0), Vector3(1024.0, 192.0, 1024.0))
	_mmi.visible = false
	add_child(_mmi)


static func state_color(state: Building.State) -> Color:
	return STATE_COLORS.get(state, STATE_COLORS[Building.State.IDLE])


static func state_shape(state: Building.State) -> String:
	return STATE_SHAPES.get(state, "dash")


static func state_tile(state: Building.State) -> int:
	return int(STATE_TILES.get(state, 4))


## Builds the 5-tile RGBA8 sprite atlas (320x64) with one distinct shape per Building.State:
## 0 RUNNING (filled dot), 1 NO_INPUT (hollow ring), 2 OUTPUT_FULL (blue square),
## 3 NO_POWER (plug), 4 IDLE (horizontal dash).
static func build_atlas_image() -> Image:
	var w := ATLAS_TILE_PX * STATE_COUNT
	var h := ATLAS_TILE_PX
	var img := Image.create(w, h, false, Image.FORMAT_RGBA8)
	img.fill(Color(0, 0, 0, 0))
	var states := [
		Building.State.RUNNING,
		Building.State.NO_INPUT,
		Building.State.OUTPUT_FULL,
		Building.State.NO_POWER,
		Building.State.IDLE,
	]
	for idx in states.size():
		var st: Building.State = states[idx]
		var col: Color = state_color(st)
		var ox := idx * ATLAS_TILE_PX
		for y in h:
			for x in ATLAS_TILE_PX:
				var p := (Vector2(x + 0.5, y + 0.5) / float(ATLAS_TILE_PX)) * 2.0 - Vector2.ONE
				var px_col := _sample_shape(st, p, col)
				if px_col.a > 0.0:
					img.set_pixel(ox + x, y, px_col)
	return img


static func _sample_shape(state: Building.State, p: Vector2, fill: Color) -> Color:
	var aa := 0.06
	var rim := 0.11
	var d := _shape_sdf(state, p)
	var outer_a := clampf((rim - d) / aa, 0.0, 1.0)
	if outer_a <= 0.0:
		return Color(0, 0, 0, 0)
	var fill_a := clampf((-d) / aa, 0.0, 1.0)
	var rgb := RIM_COLOR.lerp(fill, fill_a)
	return Color(rgb.r, rgb.g, rgb.b, outer_a)


static func _shape_sdf(state: Building.State, p: Vector2) -> float:
	match state:
		Building.State.RUNNING:
			# Filled dot
			return p.length() - 0.56
		Building.State.NO_INPUT:
			# Hollow ring
			return absf(p.length() - 0.50) - 0.16
		Building.State.OUTPUT_FULL:
			# Rounded square
			var q := Vector2(absf(p.x), absf(p.y)) - Vector2(0.42, 0.42)
			return Vector2(maxf(q.x, 0.0), maxf(q.y, 0.0)).length() + minf(maxf(q.x, q.y), 0.0) - 0.10
		Building.State.NO_POWER:
			# Unplugged power plug silhouette (two prongs, body bar, cord stub)
			var body := _box_sdf(p - Vector2(0.0, 0.06), Vector2(0.40, 0.24))
			var prong_l := _box_sdf(p - Vector2(-0.20, -0.34), Vector2(0.09, 0.24))
			var prong_r := _box_sdf(p - Vector2(0.20, -0.34), Vector2(0.09, 0.24))
			var stem := _box_sdf(p - Vector2(0.0, 0.42), Vector2(0.11, 0.20))
			return minf(minf(body, stem), minf(prong_l, prong_r))
		_:
			# IDLE: horizontal dash / capsule
			return _box_sdf(p, Vector2(0.50, 0.17)) - 0.08


static func _box_sdf(p: Vector2, half: Vector2) -> float:
	var q := Vector2(absf(p.x), absf(p.y)) - half
	return Vector2(maxf(q.x, 0.0), maxf(q.y, 0.0)).length() + minf(maxf(q.x, q.y), 0.0)

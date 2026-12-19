class_name StopgapViews
extends Node3D
## Temporary 3D stand-ins so the game is playable while the real views are ported (phases D to F):
## deposits as lit glTF models, trees as upright sprites, buildings and colonists as their glTF models.
## Everything here reads the 2D logic and never changes it. Deleted piece by piece.

const SPRITE_SHADE := Color(0.18, 0.2, 0.34)  # sprite tint at night (they are pre-lit, so we dim them by hand)
const TINT_STEP := 0.02  # daylight change that triggers a sprite re-tint
const MOVE_SPEED_MIN := 5.0  # px/s above which the colonist plays the walk cycle
const XRAY_SHADER := preload("res://scripts/player/xray_outline.gdshader")
const XRAY_SETTLER_STRENGTH := 0.6  # settlers' see-through silhouette is fainter than the players'
const FACE_TURN := 14.0  # how fast the colonist model turns toward its facing
const PICK_PREFIX := "pick_"
const EMIT_PREFIX := "emit_"
const FOG_LAMP_BOOST := 1.5  # extra share of emission lamps get in full fog, so they glow through it
const ANIM_PREFIX := "anim_"
const FLOAT_R_M := 0.09  # radius (m) of the fishing float
const FLOAT_Y_M := 0.08  # float centre height (m) above the water while it waits
const FLOAT_BOB_M := 0.025  # how far (m) it bobs up and down
const FLOAT_BOB_RATE := 3.0  # bob speed (radians per second)
const FLOAT_DIP_M := 0.09  # how far (m) it drops while a fish bites
const FLOAT_COLOR := Color(0.93, 0.36, 0.24)
const SCANNER_POS := Vector3(-0.26, 0.78, 0.34)  # handheld stopgap scanner offset in colonist local space
const SCANNER_TILT := -0.32  # radians tilted slightly upward so the glowing screen reads from the camera
const SCANNER_BODY_SIZE := Vector3(0.14, 0.055, 0.19)  # housing dimensions (m)
const SCANNER_BODY_ROUGHNESS := 0.45  # housing surface roughness
const SCANNER_SCREEN_SIZE := Vector3(0.10, 0.015, 0.11)  # sonar screen dimensions (m)
const SCANNER_SCREEN_OFFSET := Vector3(0.0, 0.026, -0.01)  # screen offset on top of housing (m)
const SCANNER_LENS_R_M := 0.042  # front sensor / focus lens ring radius (m)
const SCANNER_LENS_H_M := 0.03  # front sensor ring thickness (m)
const SCANNER_LENS_OFFSET := Vector3(0.0, 0.005, 0.105)  # front lens offset (m)
const SCANNER_PRONG_SIZE := Vector3(0.018, 0.018, 0.08)  # twin sensor prong dimensions (m)
const SCANNER_PRONG_OFFSET := Vector3(0.055, 0.01, 0.11)  # prong offset from centreline (m)
const SCANNER_PRONG_YAW := 0.22  # outward prong splay angle (radians)
const SCANNER_EMIT_ACTIVE := 2.6  # screen emission while a pulse ring is sweeping
const SCANNER_EMIT_IDLE := 1.1  # screen emission at rest
const SCANNER_LENS_EMIT_ACTIVE := 2.4  # front lens emission during a sweep
const SCANNER_LENS_EMIT_UPGRADED := 1.5  # front lens emission at rest once upgraded
const SCANNER_LENS_EMIT_BASE := 0.9  # front lens emission at rest before upgrade
const SCANNER_BODY_COLOR := Color(0.18, 0.27, 0.33)
const SCANNER_SCREEN_COLOR := Color(0.28, 0.94, 0.88)
const SCANNER_LENS_COLOR := Color(0.60, 0.90, 1.00)
const DRONE_ALT_M := 2.4  # height (m) drones fly above the ground
const DRONE_ROTOR_SPEED := 2.5 * TAU  # radians per game second, slow enough to read at 5x
const CARGO_R_M := 0.12  # radius (m) of the cargo ball under a drone
const RING_Y_M := 0.15  # height (m) of the hub range outline above the ground
const RING_W_M := 0.1  # line width (m) of the range outline
const TURBINE_HEIGHT_M := 1.6 * Space.CELL_M  # stand-in wind turbine: tower height (m)
const TURBINE_TOWER_R_M := 0.12 * Space.CELL_M  # tower radius at the foot (m)
const TURBINE_BLADES := 3  # blades on the stand-in rotor
const TURBINE_BLADE_M := 0.9 * Space.CELL_M  # blade length from the hub (m)
const TURBINE_BLADE_W_M := 0.22 * Space.CELL_M  # blade width (m)
const TURBINE_BLADE_T_M := 0.04 * Space.CELL_M  # blade thickness (m)
const TURBINE_GREY := Color(0.82, 0.84, 0.86)  # stopgap colour until the model (#238) lands
const ALPHA_CUT := 0.4  # sprite pixels more transparent than this are cut away
const CLUMP_TYPE := "rock"  # the only deposit that gets a grass clump beside it
const CLUMP_REGION := WorldGen.Region.RED_PLAINS  # and only in the meadow
const CLUMP_OUTER_LEAVES := Vector2i(5, 7)  # outer leaves in the shared clump mesh (min, max)
const CLUMP_INNER_LEAVES := 2  # short upright leaves in the centre, for volume
const CLUMP_LEAF_LEN_M := Vector2(0.25, 0.38)  # outer leaf length range (m)
const CLUMP_INNER_LEN_M := Vector2(0.2, 0.28)  # inner leaf length range (m)
const CLUMP_LEAF_W_M := Vector2(0.14, 0.18)  # leaf width at its widest (m)
const CLUMP_LEAF_PITCH := Vector2(58.0, 74.0)  # degrees above the ground the outer leaves rise
const CLUMP_INNER_PITCH := Vector2(78.0, 86.0)  # degrees above the ground the inner leaves rise
const CLUMP_TIP_BEND := Vector2(14.0, 32.0)  # degrees the last part of a leaf bends outward
const CLUMP_LEAF_SPLIT := 0.62  # fraction of the leaf length where the widest point and the bend sit
const CLUMP_LEAF_FOLD := 0.22  # how far the leaf edges sit below the centre vein, as a fraction of the width
const CLUMP_BASE_W := 0.55  # leaf width at the root, as a fraction of the widest width
const CLUMP_ROOT_M := 0.04  # distance (m) of the outer leaf roots from the clump centre
const CLUMP_YAW_JITTER := 0.3  # random leaf angle offset, as a fraction of the gap between leaves
const CLUMP_SEED := 81  # fixed seed so the shared mesh is always the same
const CLUMP_SHADE_ROOT := 0.7  # brightness of a leaf at its root (the inner and lower faces are darker)
const CLUMP_SHADE_TIP := 1.0  # brightness of a leaf at its tip
const CLUMP_SHADE_VAR := 0.12  # per-leaf brightness variation (+/-)
const CLUMP_COLORS: Array[Color] = [Color(0.5, 0.66, 0.22), Color(0.12, 0.44, 0.38)]  # lit leaf colour: yellow-green, teal
const CLUMP_TEAL_SHARE := 30  # percent of clumps that use the teal material
const CLUMP_SIDES: Array[Vector2] = [Vector2(-1, 0), Vector2(1, 0), Vector2(-0.7, 0.7), Vector2(0.7, 0.7)]  # left, right, front-left, front-right
const CLUMP_ROCK_R_PX := 30.0  # rock model half width (px, the model is 1.37 m wide at unit scale)
const CLUMP_GAP_PX := 26.0  # px between the rock silhouette and the clump centre (leaves reach about 22 px)
const FOOT_R_PX := 22.0  # px from the deposit centre to the extra ground samples under its footprint
const FOOT_POINTS: Array[Vector2] = [Vector2(1, 0), Vector2(-1, 0), Vector2(0, 1), Vector2(0, -1),
	Vector2(0.7, 0.7), Vector2(-0.7, 0.7), Vector2(0.7, -0.7), Vector2(-0.7, -0.7)]
const MODEL_SINK_M := 0.04  # how far (m) a deposit model sinks into the lowest ground point, so no gap shows
const MODEL_SIZE_SCALE: Array[float] = [0.75, 0.9, 1.05]  # model scale for small, medium, big deposits
const MODEL_SCALE_JITTER := 0.08  # random scale variation per cell (+/-, fraction)
const CLUMP_JITTER_PX := 6.0  # extra random distance (px) so clumps are not on a ring
const CLUMP_SCALE := Vector2(1.5, 1.9)  # clump size variation (the mesh is about 0.5 m wide, so this reads at game zoom)
const HASH_X := 73856093  # large primes for the cell hash
const HASH_Y := 19349663
const HASH_MASK := 0xFFFFFF  # keeps the hash small and positive
const PROP_CHUNK := 64  # cells per side of a batch: the deposit models and clumps of one chunk share MultiMeshes (few per model, so big batches cost little)

var world: World
var terrain: TerrainView
var _props: Dictionary = {}  # Vector2i -> Sprite3D: deposits without a model (trees)
var _models := {}  # Vector2i -> {path, xf}: deposits drawn as models, batched per chunk in _batches
var _clumps := {}  # Vector2i -> {xf, mat}: grass clump beside a plains rock, batched per chunk too
var _batches := {}  # Vector2i chunk -> Array of MultiMeshInstance3D (one per model path / clump material)
var _batch_cells := {}  # Vector2i chunk -> {cell: true} for the cells in that chunk with a model or clump
var _dirty_chunks := {}  # Vector2i chunk -> true, rebuilt by _flush_chunks
var _bulk := false  # true while setup runs: chunks are built once at the end
var _prop_meshes := {}  # model path -> Mesh (the one mesh of a deposit model, shared by every instance)
var _clump_mesh: ArrayMesh  # shared by every clump, built on first use
var _clump_mats: Array[StandardMaterial3D] = []  # one shared material per colour variant
var _buildings := {}  # Building -> Node3D
var _glows := {}  # Building -> Array of {mat, base, name, last}: emit_* materials this building drives
var _spinners := {}  # Building -> Array of {node, name}: anim_* nodes this building turns
var _settlers := {}  # Settler -> {model, anim}
var _players := {}  # Player -> {model, picks, anim}
var _floats := {}  # Player -> MeshInstance3D: the fishing float
var yard: ColonyYard  # the shared soil under all buildings
var _tint := -1.0
var _drones := {}  # Drone -> {node, rotors, ball, cargo_id}
var _rings := {}  # hub Building -> Node3D (range outline)


func setup(p_world: World, p_terrain: TerrainView) -> void:
	world = p_world
	terrain = p_terrain
	name = "StopgapViews"
	_bulk = true
	for c: Vector2i in world.gen.deposits:
		refresh_prop(c)
	_bulk = false
	_flush_chunks()
	yard = ColonyYard.new()
	add_child(yard)
	yard.setup(world, terrain)
	for b: Building in world.buildings.values():
		_on_building_placed(b)
	world.colony.settler_added.connect(add_settler)
	world.colony.visitor_arrived.connect(add_settler)
	world.colony.settler_removed.connect(_remove_settler)
	for s in world.colony.settlers:
		add_settler(s)
	world.deposit_depleted.connect(refresh_prop)
	world.deposit_restored.connect(refresh_prop)
	world.building_placed.connect(_on_building_placed)
	world.building_removed.connect(_on_building_removed)
	world.building_upgrading.connect(_on_building_removed)  # drop the old tier's model,
	world.building_upgraded.connect(_on_building_placed)  # then add the new one


## Creates, moves or removes the prop for one cell to match the logic. Deposits are lit glTF models
## (real shadows, grounded on the terrain) drawn as MultiMeshes per chunk; types without a model keep the old
## billboard sprite.
func refresh_prop(cell: Vector2i) -> void:
	var info := world.sprite_info(cell)
	_refresh_clump(cell, info)
	if info.is_empty() or world.building_at(cell) != null:  # mined out, or built over: nothing stays behind
		_free_prop(cell)
		return
	var type: String = world.gen.deposits[cell].type
	var path := _model_path_for(cell, type)
	if path != "":
		_free_sprite(cell)
		_set_model(cell, path)
	else:
		_set_model(cell, "")
		_refresh_sprite_prop(cell, info)


func _free_prop(cell: Vector2i) -> void:
	_free_sprite(cell)
	_set_model(cell, "")


func _free_sprite(cell: Vector2i) -> void:
	var old: Node3D = _props.get(cell)
	if old != null:
		old.queue_free()
		_props.erase(cell)


## True if `cell` shows a deposit, as a model or a sprite.
func has_prop(cell: Vector2i) -> bool:
	return _models.has(cell) or _props.has(cell)


## True if `cell` shows its deposit as a glTF model (batched), not a sprite.
func has_model_prop(cell: Vector2i) -> bool:
	return _models.has(cell)


## World transform of a deposit model (identity if the cell has none), for tests.
func model_transform(cell: Vector2i) -> Transform3D:
	return (_models[cell].xf as Transform3D) if _models.has(cell) else Transform3D.IDENTITY


## Number of deposit models and clumps currently drawn, summed over the batches (for tests and perf checks).
func batched_count(clumps_only := false) -> int:
	var total := 0
	for chunk: Vector2i in _batches:
		for mmi: MultiMeshInstance3D in _batches[chunk]:
			if not clumps_only or mmi.material_override != null:
				total += mmi.multimesh.instance_count
	return total


## Number of MultiMeshInstance3D nodes that draw deposit models and clumps.
func batch_count() -> int:
	var total := 0
	for chunk: Vector2i in _batches:
		total += (_batches[chunk] as Array).size()
	return total


## The glTF model for a deposit cell, or "" when the type is drawn as a sprite (trees, missing files).
func _model_path_for(cell: Vector2i, type: String) -> String:
	if Items.is_tree(type):
		return ""
	var path := Items.model_path(type, _cell_hash(cell) % Items.VARIANTS)
	return path if ResourceLoader.exists(path) else ""


func _cell_hash(cell: Vector2i) -> int:
	return ((cell.x * HASH_X) ^ (cell.y * HASH_Y)) & HASH_MASK


func _chunk_of(cell: Vector2i) -> Vector2i:
	return Vector2i(floori(float(cell.x) / PROP_CHUNK), floori(float(cell.y) / PROP_CHUNK))


## Where a deposit stands (px): the cell centre plus its jitter and the sprite drop.
func _deposit_px(cell: Vector2i, info: Dictionary) -> Vector2:
	return (Vector2(cell) + Vector2(0.5, 0.5)) * float(World.TILE) + (info.jitter as Vector2) \
		+ Vector2(0.0, float(info.drop) * float(info.scale))


## Lowest ground height (m) under the model's footprint, so a deposit on a slope sits in the hill, never above it.
func _footprint_ground(px: Vector2) -> float:
	var low := terrain.height_at_px(px)
	for off: Vector2 in FOOT_POINTS:
		low = minf(low, terrain.height_at_px(px + off * FOOT_R_PX))
	return low


## Remembers the model (`path`, or "" for none) a cell shows and marks its chunk for a rebuild.
func _set_model(cell: Vector2i, path: String) -> void:
	var chunk := _chunk_of(cell)
	if path == "":
		if _models.erase(cell):
			_unlist_cell(cell, chunk)
			_mark_dirty(chunk)
		return
	var h := _cell_hash(cell)
	var info := world.sprite_info(cell)
	var px := (Vector2(cell) + Vector2(0.5, 0.5)) * float(World.TILE) + (info.jitter as Vector2)
	var size: int = world.gen.deposits[cell].size
	var uniform := MODEL_SIZE_SCALE[clampi(size, 0, MODEL_SIZE_SCALE.size() - 1)] \
		* (1.0 + (float((h >> 14) % 9) / 8.0 - 0.5) * 2.0 * MODEL_SCALE_JITTER)
	var basis := Basis(Vector3.UP, float((h >> 6) % 360) * TAU / 360.0).scaled(Vector3.ONE * uniform)
	_models[cell] = {"path": path, "xf": Transform3D(basis, Space.to_3d(px, _footprint_ground(px) - MODEL_SINK_M))}
	_list_cell(cell, chunk)
	_mark_dirty(chunk)


func _list_cell(cell: Vector2i, chunk: Vector2i) -> void:
	if not _batch_cells.has(chunk):
		_batch_cells[chunk] = {}
	_batch_cells[chunk][cell] = true


## Drops `cell` from its chunk's list once it has neither a model nor a clump.
func _unlist_cell(cell: Vector2i, chunk: Vector2i) -> void:
	if _models.has(cell) or _clumps.has(cell):
		return
	if _batch_cells.has(chunk):
		_batch_cells[chunk].erase(cell)


func _mark_dirty(chunk: Vector2i) -> void:
	_dirty_chunks[chunk] = true
	if not _bulk:
		_flush_chunks()


## Rebuilds the MultiMeshes of every chunk whose models or clumps changed.
func _flush_chunks() -> void:
	for chunk: Vector2i in _dirty_chunks:
		_build_batches(chunk)
	_dirty_chunks.clear()


func _build_batches(chunk: Vector2i) -> void:
	for mmi: MultiMeshInstance3D in _batches.get(chunk, []):
		mmi.queue_free()
	var by_model := {}  # model path -> Array[Transform3D]
	var by_clump := {}  # material index -> Array[Transform3D]
	var cells: Dictionary = _batch_cells.get(chunk, {})
	for cell: Vector2i in cells:
		if _models.has(cell):
			var path: String = _models[cell].path
			if not by_model.has(path):
				by_model[path] = []
			by_model[path].append(_models[cell].xf)
		if _clumps.has(cell):
			var m: int = _clumps[cell].mat
			if not by_clump.has(m):
				by_clump[m] = []
			by_clump[m].append(_clumps[cell].xf)
	var made: Array[MultiMeshInstance3D] = []
	for path: String in by_model:
		var mesh := _prop_mesh(path)
		if mesh != null:
			made.append(_make_batch("Props_%d_%d_%s" % [chunk.x, chunk.y, path.get_file().get_basename()], mesh, by_model[path]))
	for m: int in by_clump:
		var mmi := _make_batch("Clumps_%d_%d_%d" % [chunk.x, chunk.y, m], _clump_mesh, by_clump[m])
		mmi.material_override = _clump_mats[m]
		made.append(mmi)
	_batches[chunk] = made


func _make_batch(batch_name: String, mesh: Mesh, list: Array) -> MultiMeshInstance3D:
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.mesh = mesh
	mm.instance_count = list.size()
	for i in list.size():
		mm.set_instance_transform(i, list[i])
	var mmi := MultiMeshInstance3D.new()
	mmi.name = batch_name
	mmi.multimesh = mm
	add_child(mmi)
	return mmi


## The mesh of a deposit model (every deposit GLB is one MeshInstance3D at the origin), loaded once per path.
func _prop_mesh(path: String) -> Mesh:
	if not _prop_meshes.has(path):
		var model := ModelLoader.instance(path)
		var meshes := ModelLoader.mesh_instances(model)
		_prop_meshes[path] = meshes[0].mesh if not meshes.is_empty() else null
		model.free()
	return _prop_meshes[path]


func _refresh_sprite_prop(cell: Vector2i, info: Dictionary) -> void:
	var s := _props.get(cell) as Sprite3D
	if s == null:
		s = Sprite3D.new()
		s.name = "Prop_%d_%d" % [cell.x, cell.y]
		s.billboard = BaseMaterial3D.BILLBOARD_ENABLED  # faces the camera, so it keeps its drawn proportions
		s.shaded = false
		s.alpha_cut = SpriteBase3D.ALPHA_CUT_DISCARD  # the baked soft shadows would show as boxes where the sprite meets the ground
		s.alpha_scissor_threshold = ALPHA_CUT
		s.texture_filter = BaseMaterial3D.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
		s.centered = false
		s.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(s)
		_props[cell] = s
	var scale_px: float = info.scale
	var region: Rect2 = info.region
	s.texture = info.texture
	s.region_enabled = true
	s.region_rect = region
	s.pixel_size = scale_px * Space.PX_TO_M
	var anchor: Vector2 = info.anchor
	# A non-centred Sprite3D has its bottom-left corner at `offset` (y up): put the ground point on the node.
	s.offset = Vector2(-anchor.x, anchor.y - region.size.y)
	var px := _deposit_px(cell, info)
	s.position = Space.to_3d(px, terrain.height_at_px(px))
	s.modulate = SPRITE_SHADE.lerp(Color.WHITE, maxf(_tint, 0.0))


## Records one grass clump beside the rock in `cell` while it is an exposed plains rock, otherwise drops it.
func _refresh_clump(cell: Vector2i, info: Dictionary) -> void:
	var chunk := _chunk_of(cell)
	var wanted: bool = not info.is_empty() and world.building_at(cell) == null \
		and world.gen.deposits[cell].type == CLUMP_TYPE and world.gen.region_at(cell) == CLUMP_REGION
	if not wanted:
		if _clumps.erase(cell):
			_unlist_cell(cell, chunk)
			_mark_dirty(chunk)
		return
	if _clump_mesh == null:
		_build_clump()
	var h := _cell_hash(cell)
	var side: Vector2 = (CLUMP_SIDES[h % CLUMP_SIDES.size()] as Vector2).normalized()
	var dist := CLUMP_ROCK_R_PX + CLUMP_GAP_PX + float((h >> 4) % 5) / 4.0 * CLUMP_JITTER_PX
	var px := (Vector2(cell) + Vector2(0.5, 0.5)) * float(World.TILE) + (info.jitter as Vector2) + side * dist
	var uniform := lerpf(CLUMP_SCALE.x, CLUMP_SCALE.y, float((h >> 12) % 8) / 7.0)
	var basis := Basis(Vector3.UP, float((h >> 8) % 360) * TAU / 360.0).scaled(Vector3.ONE * uniform)
	_clumps[cell] = {"xf": Transform3D(basis, Space.to_3d(px, terrain.height_at_px(px))), "mat": 1 if (h >> 16) % 100 < CLUMP_TEAL_SHARE else 0}
	_list_cell(cell, chunk)
	_mark_dirty(chunk)


## Builds the one clump mesh (a rosette of broad, folded low-poly leaves rising steeply, flat shaded) and the
## two shared materials. Vertex colours hold only the shading; the material gives the hue.
func _build_clump() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = CLUMP_SEED
	var verts := PackedVector3Array()
	var cols := PackedColorArray()
	var norms := PackedVector3Array()
	var outer := rng.randi_range(CLUMP_OUTER_LEAVES.x, CLUMP_OUTER_LEAVES.y)
	var yaw0 := rng.randf() * TAU
	for i in outer + CLUMP_INNER_LEAVES:
		var inner := i >= outer
		var yaw: float
		var pitch: float
		var len: float
		var root: float
		if inner:
			yaw = yaw0 + TAU * (float(i - outer) + rng.randf()) / CLUMP_INNER_LEAVES
			pitch = deg_to_rad(rng.randf_range(CLUMP_INNER_PITCH.x, CLUMP_INNER_PITCH.y))
			len = rng.randf_range(CLUMP_INNER_LEN_M.x, CLUMP_INNER_LEN_M.y)
			root = 0.0
		else:
			yaw = yaw0 + TAU * (float(i) + rng.randf_range(-CLUMP_YAW_JITTER, CLUMP_YAW_JITTER)) / outer
			pitch = deg_to_rad(rng.randf_range(CLUMP_LEAF_PITCH.x, CLUMP_LEAF_PITCH.y))
			len = rng.randf_range(CLUMP_LEAF_LEN_M.x, CLUMP_LEAF_LEN_M.y)
			root = CLUMP_ROOT_M
		var bend := deg_to_rad(rng.randf_range(CLUMP_TIP_BEND.x, CLUMP_TIP_BEND.y))
		var width := rng.randf_range(CLUMP_LEAF_W_M.x, CLUMP_LEAF_W_M.y) * (0.8 if inner else 1.0)
		var shade := 1.0 + rng.randf_range(-CLUMP_SHADE_VAR, CLUMP_SHADE_VAR)
		var dir := Vector3(sin(yaw), 0.0, cos(yaw))
		var across := Vector3(dir.z, 0.0, -dir.x)
		var up := Vector3.UP
		var base := dir * root
		var d1 := dir * cos(pitch) + up * sin(pitch)
		var d2 := dir * cos(pitch - bend) + up * sin(pitch - bend)
		var mid_c := base + d1 * len * CLUMP_LEAF_SPLIT
		var tip := mid_c + d2 * len * (1.0 - CLUMP_LEAF_SPLIT)
		var fold := up * width * CLUMP_LEAF_FOLD
		var hw := width * 0.5
		var bc := base + fold
		var bl := base - across * hw * CLUMP_BASE_W
		var br := base + across * hw * CLUMP_BASE_W
		var mc := mid_c + fold
		var ml := mid_c - across * hw
		var mr := mid_c + across * hw
		var s_root := CLUMP_SHADE_ROOT * shade
		var s_mid := lerpf(CLUMP_SHADE_ROOT, CLUMP_SHADE_TIP, 0.6) * shade
		var s_tip := CLUMP_SHADE_TIP * shade
		# Six facets per leaf (a folded blade bent at the tip), each with its own vertices so the normals stay flat.
		var tris: Array = [
			[bl, bc, mc, s_root, s_root, s_mid], [bl, mc, ml, s_root, s_mid, s_mid],
			[bc, br, mr, s_root, s_root, s_mid], [bc, mr, mc, s_root, s_mid, s_mid],
			[ml, mc, tip, s_mid, s_mid, s_tip], [mc, mr, tip, s_mid, s_mid, s_tip]]
		for t: Array in tris:
			var a: Vector3 = t[0]
			var b: Vector3 = t[1]
			var c: Vector3 = t[2]
			var n := (b - a).cross(c - a).normalized()
			if n.y < 0.0:
				n = -n
			for k in 3:
				var v: float = t[k + 3]
				verts.append(t[k])
				cols.append(Color(v, v, v))
				norms.append(n)
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_COLOR] = cols
	arrays[Mesh.ARRAY_NORMAL] = norms
	_clump_mesh = ArrayMesh.new()
	_clump_mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	for col in CLUMP_COLORS:
		var mat := StandardMaterial3D.new()
		mat.vertex_color_use_as_albedo = true
		mat.albedo_color = col
		mat.cull_mode = BaseMaterial3D.CULL_DISABLED
		mat.roughness = 0.85
		mat.specular_mode = BaseMaterial3D.SPECULAR_DISABLED
		_clump_mats.append(mat)


func add_player(p: Player) -> void:
	var m := ModelLoader.instance("res://assets/models/characters/colonist.glb")
	ModelLoader.tint_colonist(m, p.suit_color, p.accent_color)
	m.name = "Colonist%d" % p.player_index
	var ap := ModelLoader.find_animation_player(m)
	if ap != null:
		for a in ap.get_animation_list():
			ap.get_animation(a).loop_mode = Animation.LOOP_LINEAR
		ap.play("idle")
	var picks: Array[MeshInstance3D] = []
	for mi in ModelLoader.mesh_instances(m):
		if mi.name.begins_with(PICK_PREFIX):
			picks.append(mi)
	add_child(m)
	var tool := _make_scanner_device()
	m.add_child(tool.root)
	add_xray(m, p.accent_color, 1.0)
	_players[p] = {"model": m, "picks": picks, "anim": ap, "scanner_tool": tool}
	var ghost := BuildGhost.new()
	add_child(ghost)
	ghost.setup(p, world, terrain)


## A settler is the colonist model in its own tint, hidden while indoors.
func add_settler(s: Settler) -> void:
	if _settlers.has(s):  # a visitor already stands in the yard when it moves in
		return
	var m := ModelLoader.instance(Characters.MODEL)
	ModelLoader.tint_colonist(m, s.suit_color, s.accent_color)
	m.name = "Settler_%s" % s.settler_name
	var ap := ModelLoader.find_animation_player(m)
	if ap != null:
		for a in ap.get_animation_list():
			ap.get_animation(a).loop_mode = Animation.LOOP_LINEAR
		ap.play("idle")
	add_child(m)
	add_xray(m, s.accent_color, XRAY_SETTLER_STRENGTH)
	_settlers[s] = {"model": m, "anim": ap}


## Keeps a colonist readable behind tall machines: a see-through tinted silhouette drawn over the meshes
## only where something nearer covers them (xray_outline.gdshader). One shared-shader material per colonist.
static func add_xray(model: Node, color: Color, strength: float) -> ShaderMaterial:
	var mat := ShaderMaterial.new()
	mat.shader = XRAY_SHADER
	mat.set_shader_parameter("tint", color.lightened(0.35))
	mat.set_shader_parameter("strength", strength)
	mat.render_priority = 1
	for mi in ModelLoader.mesh_instances(model):
		if not mi.name.begins_with(PICK_PREFIX):
			mi.material_overlay = mat
	return mat


func _remove_settler(s: Settler) -> void:
	var v: Dictionary = _settlers.get(s, {})
	if not v.is_empty():
		(v.model as Node3D).queue_free()
	_settlers.erase(s)


func _sync_settlers(delta: float) -> void:
	for s: Settler in _settlers:
		if not is_instance_valid(s):
			continue
		var v: Dictionary = _settlers[s]
		var m: Node3D = v.model
		m.visible = not s.at_home
		if s.at_home:
			continue
		m.position = Space.to_3d(s.global_position, terrain.height_at_px(s.global_position))
		m.rotation.y = lerp_angle(m.rotation.y, atan2(s.facing.x, s.facing.y), clampf(delta * FACE_TURN, 0.0, 1.0))
		var ap: AnimationPlayer = v.anim
		if ap != null and _run_animation(ap):
			var clip := "walk" if s.moving else "idle"
			if ap.current_animation != clip:
				ap.play(clip, 0.15)


func _on_building_placed(b: Building) -> void:
	refresh_prop(b.cell)
	var model: String = Buildings.def(b.id).get("model", "")
	var m: Node3D
	if model != "":
		m = ModelLoader.instance(model)
	elif b.id == "wind_turbine":
		m = _make_turbine()  # no model yet (#238): a stand-in whose anim_rotor turns with the output
	else:
		m = b.stopgap_model()
	if m == null:
		return
	m.name = "Building_%s_%d_%d" % [b.id, b.cell.x, b.cell.y]
	var def := Buildings.def(b.id)
	if def.has("tint"):
		_tint_model(m, def.tint)
	m.scale = def.get("model_scale", Vector3.ONE)
	add_child(m)
	m.position = Space.to_3d(b.global_position, terrain.height_at_px(b.global_position))  # the footprint centre
	m.rotation.y = b.rot * -PI / 2.0  # a quarter turn takes the model's long X axis onto map y
	_buildings[b] = m
	_collect_effects(b, m)


## Stopgap look of a tier without its own model: every material but the glowing ones takes `tint`.
static func _tint_model(m: Node3D, tint: Color) -> void:
	for mi in ModelLoader.mesh_instances(m):
		for i in mi.mesh.get_surface_count():
			var sm := mi.mesh.surface_get_material(i) as StandardMaterial3D
			if sm == null or sm.resource_name.begins_with(EMIT_PREFIX):
				continue
			var copy := sm.duplicate() as StandardMaterial3D
			copy.albedo_color *= tint
			mi.set_surface_override_material(i, copy)


## Finds the emit_* materials (copied, so each building has its own) and anim_* nodes of a model.
func _collect_effects(b: Building, m: Node3D) -> void:
	var glows: Array[Dictionary] = []
	for mi in ModelLoader.mesh_instances(m):
		for i in mi.mesh.get_surface_count():
			var sm := mi.mesh.surface_get_material(i) as StandardMaterial3D
			if sm == null or not sm.resource_name.begins_with(EMIT_PREFIX):
				continue
			var copy := sm.duplicate() as StandardMaterial3D
			mi.set_surface_override_material(i, copy)
			glows.append({"mat": copy, "base": copy.emission_energy_multiplier, "name": sm.resource_name, "last": 1.0})
	if not glows.is_empty():
		_glows[b] = glows
	var spinners: Array[Dictionary] = []
	for n in m.find_children(ANIM_PREFIX + "*", "Node3D", true, false):
		spinners.append({"node": n, "name": n.name})
	if not spinners.is_empty():
		_spinners[b] = spinners


func _update_effects(delta: float) -> void:
	var lamp_boost := 1.0 + FOG_LAMP_BOOST * Weather.intensity_now("fog")
	for b: Building in _glows:
		if not is_instance_valid(b):
			continue
		for g: Dictionary in _glows[b]:
			var k := b.emission_scale(g.name) * lamp_boost
			if absf(k - g.last) > 0.01:
				g.last = k
				(g.mat as StandardMaterial3D).emission_energy_multiplier = g.base * k
	for b: Building in _spinners:
		if not is_instance_valid(b):
			continue
		for sp: Dictionary in _spinners[b]:
			var speed := b.spin_speed(sp.name)
			if speed != 0.0:
				(sp.node as Node3D).rotate_y(speed * GameClock.scaled(delta))


func _on_building_removed(b: Building) -> void:
	_glows.erase(b)
	_spinners.erase(b)
	refresh_prop(b.cell)
	if _rings.has(b):
		(_rings[b] as Node3D).queue_free()
		_rings.erase(b)
	var m: Node3D = _buildings.get(b)
	if m != null:
		m.queue_free()
	_buildings.erase(b)


func _process(delta: float) -> void:
	var turn_delta := 0.0 if GameClock.is_paused() else delta  # models stop turning mid-way on pause
	_sync_players(turn_delta)
	_sync_settlers(turn_delta)
	_update_effects(delta)
	_sync_drones(delta)
	_sync_rings()
	var light := GameClock.daylight()
	if absf(light - _tint) > TINT_STEP:
		_tint = light
		for n: Node3D in _props.values():
			if n is Sprite3D:  # models are lit by the sun; only the pre-lit sprites need a hand-made night tint
				(n as Sprite3D).modulate = SPRITE_SHADE.lerp(Color.WHITE, light)


func _sync_players(delta: float) -> void:
	for p: Player in _players:
		if not is_instance_valid(p):
			continue
		var v: Dictionary = _players[p]
		_sync_float(p)
		var m: Node3D = v.model
		m.position = Space.to_3d(p.global_position, terrain.height_at_px(p.global_position))
		# The model looks down its local +Z; the logic facing (px, +y down) maps onto world +Z.
		var want := atan2(p.facing.x, p.facing.y)
		m.rotation.y = lerp_angle(m.rotation.y, want, clampf(delta * FACE_TURN, 0.0, 1.0))
		var ap: AnimationPlayer = v.anim
		if ap != null and not _run_animation(ap):
			continue  # paused: the pose and the pick stay as they are
		var swinging := p.is_swinging()
		for mi: MeshInstance3D in v.picks:
			mi.visible = swinging
		_sync_scanner_tool(p, v.scanner_tool, swinging)
		if ap != null:
			var clip := "mine" if swinging else ("walk" if p.velocity.length() > MOVE_SPEED_MIN else "idle")
			if ap.current_animation != clip:
				ap.play(clip, 0.15)


## Freezes `ap` while the game is paused. True while it runs, so the caller may switch clips.
func _run_animation(ap: AnimationPlayer) -> bool:
	var paused := GameClock.is_paused()
	ap.speed_scale = 0.0 if paused else 1.0
	return not paused


## The float of a player's fishing line: it bobs on the water, and dips under on a bite.
func _sync_float(p: Player) -> void:
	if not _floats.has(p):
		_floats[p] = _make_float()
	var node: MeshInstance3D = _floats[p]
	node.visible = p.fishing.is_active()
	if not node.visible:
		return
	var px := world.center_of(p.fishing.cell)
	var bob := sin(GameClock.anim_time * FLOAT_BOB_RATE) * FLOAT_BOB_M
	var offset := -FLOAT_DIP_M if p.fishing.has_bite() else bob
	node.position = Space.to_3d(px, maxf(terrain.height_at_px(px), 0.0) + FLOAT_Y_M + offset)


func _make_float() -> MeshInstance3D:
	var mesh := SphereMesh.new()
	mesh.radius = FLOAT_R_M
	mesh.height = FLOAT_R_M * 2.0
	var mat := StandardMaterial3D.new()
	mat.albedo_color = FLOAT_COLOR
	var node := MeshInstance3D.new()
	node.name = "FishingFloat"
	node.mesh = mesh
	node.material_override = mat
	add_child(node)
	return node


## One flying model per drone, with a coloured ball for what it carries.
func _sync_drones(delta: float) -> void:
	var turn := DRONE_ROTOR_SPEED * GameClock.scaled(delta)
	for d in _drones.keys():  # untyped: a freed drone can't be assigned to a typed variable
		if not is_instance_valid(d):
			(_drones[d].node as Node3D).queue_free()
			_drones.erase(d)
	for b: Building in world.buildings.values():
		if not "drones" in b:
			continue
		for d: Drone in b.drones:
			if not _drones.has(d):
				var m := ModelLoader.instance(Buildings.DRONE_MODEL)
				m.name = "Drone"
				add_child(m)
				var ball := MeshInstance3D.new()
				var sm := SphereMesh.new()
				sm.radius = CARGO_R_M
				sm.height = CARGO_R_M * 2.0
				ball.mesh = sm
				ball.position = Vector3(0, -0.3, 0)
				m.add_child(ball)
				var rotors := m.find_children("anim_rotor_*", "Node3D", true, false)
				_drones[d] = {"node": m, "rotors": rotors, "ball": ball, "cargo_id": "-"}
			var v: Dictionary = _drones[d]
			for rotor: Node3D in v.rotors:
				rotor.rotate_y(turn)
			var n: Node3D = v.node
			n.position = Space.to_3d(d.global_position, terrain.height_at_px(d.global_position) + DRONE_ALT_M)
			var ball: MeshInstance3D = v.ball
			ball.visible = d.cargo > 0
			if d.cargo > 0 and v.cargo_id != d.cargo_id:
				v.cargo_id = d.cargo_id
				var mat := StandardMaterial3D.new()
				mat.albedo_color = Items.item_color(d.cargo_id)
				ball.material_override = mat


## Stand-in wind turbine: a grey tower with a three-blade rotor on an `anim_rotor` node, so `_collect_effects`
## finds it and `spin_speed` turns it like any model.
func _make_turbine() -> Node3D:
	var root := Node3D.new()
	var mat := StandardMaterial3D.new()
	mat.albedo_color = TURBINE_GREY
	var tower := MeshInstance3D.new()
	var cyl := CylinderMesh.new()
	cyl.top_radius = TURBINE_TOWER_R_M * 0.6
	cyl.bottom_radius = TURBINE_TOWER_R_M
	cyl.height = TURBINE_HEIGHT_M
	tower.mesh = cyl
	tower.material_override = mat
	tower.position.y = TURBINE_HEIGHT_M / 2.0
	root.add_child(tower)
	var rotor := Node3D.new()
	rotor.name = ANIM_PREFIX + "rotor"
	rotor.position.y = TURBINE_HEIGHT_M
	root.add_child(rotor)
	for k in TURBINE_BLADES:
		var angle := k * TAU / TURBINE_BLADES
		var blade := MeshInstance3D.new()
		var bm := BoxMesh.new()
		bm.size = Vector3(TURBINE_BLADE_W_M, TURBINE_BLADE_T_M, TURBINE_BLADE_M)
		blade.mesh = bm
		blade.material_override = mat
		blade.rotation.y = angle  # the long side points out from the hub along (sin, cos)
		blade.position = Vector3(sin(angle), 0.0, cos(angle)) * (TURBINE_BLADE_M / 2.0)
		rotor.add_child(blade)
	return root


## A square outline on the ground while a player targets a drone hub, showing how far its drones reach.
func _sync_rings() -> void:
	var targeted := {}
	for p: Player in _players:
		if is_instance_valid(p):
			var b := world.building_at(p.target_cell)
			if b != null and "drones" in b:
				targeted[b] = true
	for b: Building in targeted:
		if not _rings.has(b):
			_rings[b] = _make_ring(b)
	for b: Building in _rings:
		(_rings[b] as Node3D).visible = targeted.has(b)


func _make_ring(hub: Building) -> Node3D:
	var root := Node3D.new()
	root.name = "HubRange"
	add_child(root)
	var half: float = (hub.RADIUS + 0.5) * World.TILE * Space.PX_TO_M
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.albedo_color = Color(0.45, 0.9, 1.0, 0.6)
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	var centre := Space.to_3d(hub.global_position, terrain.height_at_px(hub.global_position) + RING_Y_M)
	for side in [Vector3(1, 0, 0), Vector3(-1, 0, 0), Vector3(0, 0, 1), Vector3(0, 0, -1)]:
		var strip := MeshInstance3D.new()
		var bm := BoxMesh.new()
		var along: bool = side.x == 0.0
		bm.size = Vector3(half * 2.0 if along else RING_W_M, RING_W_M, RING_W_M if along else half * 2.0)
		strip.mesh = bm
		strip.material_override = mat
		strip.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		strip.position = centre + side * half
		root.add_child(strip)
	return root


## Stopgap handheld scanner device until the Codex set A model lands: slate housing, glowing sonar screen,
## twin sensor prongs and a front lens ring that shifts to crystal blue once upgraded with a focus lens.
func _make_scanner_device() -> Dictionary:
	var root := Node3D.new()
	root.name = "StopgapScanner"
	root.position = SCANNER_POS
	root.rotation.x = SCANNER_TILT
	root.visible = false
	var body_mat := StandardMaterial3D.new()
	body_mat.albedo_color = SCANNER_BODY_COLOR
	body_mat.roughness = SCANNER_BODY_ROUGHNESS
	var body := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = SCANNER_BODY_SIZE
	body.mesh = bm
	body.material_override = body_mat
	root.add_child(body)

	var screen_mat := StandardMaterial3D.new()
	screen_mat.albedo_color = SCANNER_SCREEN_COLOR
	screen_mat.emission_enabled = true
	screen_mat.emission = SCANNER_SCREEN_COLOR
	screen_mat.emission_energy_multiplier = SCANNER_EMIT_IDLE
	var screen := MeshInstance3D.new()
	var sm := BoxMesh.new()
	sm.size = SCANNER_SCREEN_SIZE
	screen.mesh = sm
	screen.position = SCANNER_SCREEN_OFFSET
	screen.material_override = screen_mat
	root.add_child(screen)

	var lens_mat := StandardMaterial3D.new()
	lens_mat.albedo_color = SCANNER_SCREEN_COLOR
	lens_mat.emission_enabled = true
	lens_mat.emission = SCANNER_SCREEN_COLOR
	lens_mat.emission_energy_multiplier = SCANNER_LENS_EMIT_BASE
	var lens := MeshInstance3D.new()
	var cm := CylinderMesh.new()
	cm.top_radius = SCANNER_LENS_R_M
	cm.bottom_radius = SCANNER_LENS_R_M
	cm.height = SCANNER_LENS_H_M
	lens.mesh = cm
	lens.rotation.x = PI * 0.5
	lens.position = SCANNER_LENS_OFFSET
	lens.material_override = lens_mat
	root.add_child(lens)

	for side in [-1.0, 1.0]:
		var prong := MeshInstance3D.new()
		var pm := BoxMesh.new()
		pm.size = SCANNER_PRONG_SIZE
		prong.mesh = pm
		prong.position = Vector3(side * SCANNER_PRONG_OFFSET.x, SCANNER_PRONG_OFFSET.y, SCANNER_PRONG_OFFSET.z)
		prong.rotation.y = -side * SCANNER_PRONG_YAW
		prong.material_override = body_mat
		root.add_child(prong)
	return {"root": root, "screen_mat": screen_mat, "lens_mat": lens_mat}


func _sync_scanner_tool(p: Player, tool: Dictionary, swinging: bool) -> void:
	var root: Node3D = tool.root
	var held := p.inventory.count(Scanner.ITEM) > 0 and not swinging and not p.fishing.is_active()
	root.visible = held
	if not held:
		return
	var active := p.scanner.is_ring_active()
	var screen_mat: StandardMaterial3D = tool.screen_mat
	screen_mat.emission_energy_multiplier = SCANNER_EMIT_ACTIVE if active else SCANNER_EMIT_IDLE
	var lens_col := SCANNER_LENS_COLOR if p.scanner.upgraded else SCANNER_SCREEN_COLOR
	var lens_mat: StandardMaterial3D = tool.lens_mat
	lens_mat.albedo_color = lens_col
	lens_mat.emission = lens_col
	lens_mat.emission_energy_multiplier = SCANNER_LENS_EMIT_ACTIVE if active else (SCANNER_LENS_EMIT_UPGRADED if p.scanner.upgraded else SCANNER_LENS_EMIT_BASE)

class_name TerrainView
extends Node3D
## Draws the planet surface as 32x32-cell chunk meshes sharing one spatial shader, so biomes
## melt into each other and ponds sit lower than the ground. The TileMapLayer in World still
## holds the cells for collision and lookups; it is never drawn.

const SHADER := preload("res://scripts/world/terrain3d.gdshader")
const RING_SHADER := preload("res://scripts/world/scanner_ring.gdshader")
## Terrain chunks live on their own render layer (not 1), so the ColonyYard decals paint only the ground.
const RENDER_LAYER := 2
const RENDER_LAYER_MASK := 1 << (RENDER_LAYER - 1)
const CHUNK_CELLS := 32  # cells per chunk side
const SUBDIV := 2  # vertices per cell side; relief is baked per cell so more would add nothing
const DEPTH_CELLS := 6.0  # water this many cells from land counts as fully deep
# Relief in metres. Rolling hills come from noise, highlands and jungle sit higher, ponds are
# sunk below the shore so they get banks.
const HILL_SEED := 777
const HILL_FREQ := 0.18
const HILL_M := 0.3
const HIGHLAND_M := 0.5
const JUNGLE_M := 0.12
const BANK_M := 0.8
const HEIGHT_MIN_M := -1.2  # chunk bounding box, so culling never clips the displaced ground
const HEIGHT_MAX_M := 1.2

## Overlay look: premultiplied colour alpha for zone interiors and their one-cell edge band,
## and how fast the Z fade runs (1 / 0.25 s).
const ZONE_FILL_A := 0.3
const ZONE_EDGE_A := 0.65
const ZONE_VEIN_MIX := 0.5  # share of the generic vein colour mixed into the ore colour (keeps coal readable)
const ZONE_FADE_SPEED := 4.0
const RING_GRID := 56  # subdivisions per side of the terrain-hugging ring shader mesh
const RING_MARGIN_M := 2.6  # extra border (m) beyond max range so the outer halo never clips
const RING_DECAL_TEX_PX := 256  # resolution of the shared mipmapped ground-glow Decal texture
const RING_DECAL_DEPTH_M := 3.6  # vertical projection depth (m) across hills and pond banks
const RING_DECAL_ENERGY := 1.6  # emissive lift on the terrain under the pulse (visible at night and in fog)
const RING_ALBEDO_MIX := 0.35  # subtle ground albedo tint share under the emissive decal
const RING_DECAL_FADE_M := 0.5  # vertical upper and lower projection fade (m)
const RING_MIN_DIAM_M := 1.5  # minimum Decal projection box width (m) right as the pulse launches
const RING_FADE_IN_END := 0.05  # fraction of duration over which the pulse fades in
const RING_FADE_OUT_START := 0.76  # fraction of duration after which the pulse fades out
const RING_TEX_RADIUS := 0.88  # normalized radial position of the Decal ring peak
const RING_TEX_HALF_W := 0.10  # normalized half-width of the Decal ring band
const RING_TEX_WAKE_IN := 0.55  # normalized inner radius of the Decal trailing wake
const RING_TEX_WAKE_ALPHA := 0.25  # peak alpha of the Decal trailing wake
const RING_DECAL_COLOR := Color(0.28, 0.95, 0.90)  # cyan-teal Decal emission tint

## The player switched the zone overlay on with Z.
signal zones_opened

static var _decal_ring_tex: ImageTexture

var zone_overlay := 0.0  # current fade 0..1, fed to the shader
var zone_overlay_user := false  # toggled with Z
var zone_overlay_hint := false  # set while placing a zone-aware building
var zone_img: Image
var material: ShaderMaterial
var chunks: Array[MeshInstance3D] = []
var _gen: WorldGen
var _height_img: Image
var _height_tex: ImageTexture
var _deposit_img: Image
var _deposit_tex: ImageTexture
var _scan_rings: Array[Dictionary] = []


func setup(gen: WorldGen) -> void:
	name = "TerrainView"
	_gen = gen
	var land_img := _land_weights(gen)
	var water_img := _water_data(gen)
	_height_img = _height_map(gen, land_img, water_img)
	_deposit_img = Image.create(WorldGen.SIZE, WorldGen.SIZE, false, Image.FORMAT_RGBA8)
	for c in gen.deposits:
		_paint_deposit(c)
	_deposit_tex = ImageTexture.create_from_image(_deposit_img)
	material = ShaderMaterial.new()
	material.shader = SHADER
	material.set_shader_parameter("land_tex", ImageTexture.create_from_image(land_img))
	material.set_shader_parameter("water_tex", ImageTexture.create_from_image(water_img))
	_height_tex = ImageTexture.create_from_image(_height_img)
	material.set_shader_parameter("height_tex", _height_tex)
	material.set_shader_parameter("deposit_tex", _deposit_tex)
	zone_img = _zone_image(gen)
	material.set_shader_parameter("zone_tex", ImageTexture.create_from_image(zone_img))
	material.set_shader_parameter("zone_overlay", 0.0)
	material.set_shader_parameter("map_cells", float(WorldGen.SIZE))
	material.set_shader_parameter("cell_m", Space.CELL_M)
	var n := WorldGen.SIZE / CHUNK_CELLS
	for cy in n:
		for cx in n:
			var mi := MeshInstance3D.new()
			mi.name = "Chunk_%d_%d" % [cx, cy]
			mi.mesh = _chunk_mesh(Vector2i(cx, cy) * CHUNK_CELLS)
			mi.material_override = material
			mi.layers = RENDER_LAYER_MASK
			mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF  # flat enough to skip
			add_child(mi)
			chunks.append(mi)


## The overlay fades to this (0 or 1): on while Z is on or a zone-aware building is being placed.
var zone_overlay_target: float:
	get:
		return 1.0 if zone_overlay_user or zone_overlay_hint else 0.0


func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed("toggle_zones"):
		zone_overlay_user = not zone_overlay_user
		if zone_overlay_user:
			zones_opened.emit()


func _process(delta: float) -> void:
	if zone_overlay != zone_overlay_target:
		zone_overlay = move_toward(zone_overlay, zone_overlay_target, delta * ZONE_FADE_SPEED)
		material.set_shader_parameter("zone_overlay", zone_overlay)
	if not GameSession.menu_open:
		step_scan_rings(GameClock.scaled(delta))


## Per cell premultiplied zone colour, alpha higher on the one-cell outline; empty cells are clear.
func _zone_image(gen: WorldGen) -> Image:
	var n := WorldGen.SIZE
	var img := Image.create(n, n, false, Image.FORMAT_RGBA8)
	for y in n:
		for x in n:
			var id := gen.zone_id[y * n + x]
			if id < 0:
				continue
			var z: Dictionary = gen.zones[id]
			var col: Color = WorldGen.ZONES[z.type].color
			if z.type == "vein":
				col = Items.DEPOSITS[z.ore].color.lerp(col, ZONE_VEIN_MIX)
			var edge := false
			for o in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
				var m: Vector2i = Vector2i(x, y) + o
				if not gen.in_bounds(m) or gen.zone_id[m.y * n + m.x] != id:
					edge = true
			var a := ZONE_EDGE_A if edge else ZONE_FILL_A
			img.set_pixel(x, y, Color(col.r * a, col.g * a, col.b * a, a))
	return img


## Refresh the disturbed ground under one cell after a deposit appears or is mined out.
func update_deposit(cell: Vector2i) -> void:
	_paint_deposit(cell)
	_deposit_tex.update(_deposit_img)


func set_daylight(light: float) -> void:
	material.set_shader_parameter("sun", light)
	material.set_shader_parameter("cloud_time", GameClock.elapsed)


## Rain puddles and darkened soil and grass, 0 = dry, 1 = full rain.
func set_wetness(wetness: float) -> void:
	material.set_shader_parameter("wetness", wetness)


## Ground height in metres at a point given in cell units (a cell centre is x + 0.5). This
## samples the same baked texture as the shader, so props placed with it sit on the mesh.
func height_at(cell_pos: Vector2) -> float:
	var n := WorldGen.SIZE
	var p := cell_pos - Vector2(0.5, 0.5)  # texel i holds the cell centre i + 0.5
	var x0 := clampi(int(floor(p.x)), 0, n - 1)
	var y0 := clampi(int(floor(p.y)), 0, n - 1)
	var x1 := mini(x0 + 1, n - 1)
	var y1 := mini(y0 + 1, n - 1)
	var fx := clampf(p.x - x0, 0.0, 1.0)
	var fy := clampf(p.y - y0, 0.0, 1.0)
	var top := lerpf(_height_img.get_pixel(x0, y0).r, _height_img.get_pixel(x1, y0).r, fx)
	var bottom := lerpf(_height_img.get_pixel(x0, y1).r, _height_img.get_pixel(x1, y1).r, fx)
	return lerpf(top, bottom, fy)


## Ground height in metres under a 2D logic position (px).
func height_at_px(px: Vector2) -> float:
	return height_at(px / float(World.TILE))


## One flat grid of CHUNK_CELLS cells. The shader lifts the vertices, so the box is set by hand.
func _chunk_mesh(origin: Vector2i) -> ArrayMesh:
	var cnt := CHUNK_CELLS * SUBDIV
	var verts := PackedVector3Array()
	var uvs := PackedVector2Array()
	var idx := PackedInt32Array()
	verts.resize((cnt + 1) * (cnt + 1))
	uvs.resize(verts.size())
	for j in cnt + 1:
		for i in cnt + 1:
			var cell := Vector2(origin) + Vector2(i, j) / float(SUBDIV)
			var k := j * (cnt + 1) + i
			verts[k] = Vector3(cell.x * Space.CELL_M, 0.0, cell.y * Space.CELL_M)
			uvs[k] = cell / float(WorldGen.SIZE)
	for j in cnt:
		for i in cnt:
			var a := j * (cnt + 1) + i
			idx.append_array([a, a + 1, a + cnt + 1, a + 1, a + cnt + 2, a + cnt + 1])
	var arr := []
	arr.resize(Mesh.ARRAY_MAX)
	arr[Mesh.ARRAY_VERTEX] = verts
	arr[Mesh.ARRAY_TEX_UV] = uvs
	arr[Mesh.ARRAY_INDEX] = idx
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
	var size_m := CHUNK_CELLS * Space.CELL_M
	mesh.custom_aabb = AABB(Vector3(origin.x * Space.CELL_M, HEIGHT_MIN_M, origin.y * Space.CELL_M),
		Vector3(size_m, HEIGHT_MAX_M - HEIGHT_MIN_M, size_m))
	return mesh


## Per cell: RGB ground tint from the deposit's colour, A its kind (rock, plant or tree).
func _paint_deposit(c: Vector2i) -> void:
	if not _gen.in_bounds(c):
		return
	var d: Dictionary = _gen.deposits.get(c, {})
	if d.is_empty():
		_deposit_img.set_pixelv(c, Color(0, 0, 0, 0))
		return
	var col: Color = Items.DEPOSITS[d.type].color
	var kind := 1.0
	if Items.is_tree(d.type):
		kind = 0.33
	elif d.type == "plant":
		kind = 0.66
	_deposit_img.set_pixelv(c, Color(col.r, col.g, col.b, kind))


## Ground height in metres per cell centre (float image): noise hills, raised highlands and
## jungle, lakes and sea sunk below the shore. Same recipe the spike did in the vertex shader.
func _height_map(gen: WorldGen, land: Image, water: Image) -> Image:
	var n := WorldGen.SIZE
	var hills := FastNoiseLite.new()
	hills.seed = gen.seed_value + HILL_SEED
	hills.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	hills.fractal_octaves = 3
	hills.frequency = HILL_FREQ
	var h := PackedFloat32Array()
	h.resize(n * n)
	for y in n:
		for x in n:
			var lw := land.get_pixel(x, y)
			var wt := water.get_pixel(x, y)
			var rolling := hills.get_noise_2d(x, y) * HILL_M + lw.b * HIGHLAND_M + lw.g * JUNGLE_M
			var land_part := 1.0 - smoothstep(0.35, 0.6, wt.r)
			var bank := BANK_M * smoothstep(0.3, 0.62, wt.r) * (0.6 + 0.4 * wt.g)
			h[y * n + x] = rolling * land_part - bank
	h = _blur(h, n, 1)
	var img := Image.create(n, n, false, Image.FORMAT_RF)
	for y in n:
		for x in n:
			img.set_pixel(x, y, Color(h[y * n + x], 0.0, 0.0))
	return img


## R meadow (red plains), G jungle, B highlands, A shore, softened so biomes blend.
func _land_weights(gen: WorldGen) -> Image:
	var n := WorldGen.SIZE
	var w := PackedFloat32Array()
	w.resize(n * n * 4)
	for y in n:
		for x in n:
			var ch := -1
			match gen.region_at(Vector2i(x, y)):
				WorldGen.Region.RED_PLAINS: ch = 0
				WorldGen.Region.JUNGLE: ch = 1
				WorldGen.Region.HIGHLANDS: ch = 2
				WorldGen.Region.SHORE: ch = 3
			if ch >= 0:  # water cells add nothing, so sand stays a thin beach
				w[(y * n + x) * 4 + ch] = 1.0
	for i in 2:
		w = _blur(w, n, 4)
	var img := Image.create(n, n, false, Image.FORMAT_RGBA8)
	for y in n:
		for x in n:
			var k := (y * n + x) * 4
			img.set_pixel(x, y, Color(w[k], w[k + 1], w[k + 2], w[k + 3]))
	return img


## R water mask, G depth (distance from land), B lake vs ocean.
func _water_data(gen: WorldGen) -> Image:
	var n := WorldGen.SIZE
	var dist := PackedFloat32Array()
	dist.resize(n * n)
	var queue: Array[Vector2i] = []
	for y in n:
		for x in n:
			var c := Vector2i(x, y)
			if gen.is_water(c):
				dist[y * n + x] = INF
			else:
				dist[y * n + x] = 0.0
				queue.append(c)
	var head := 0
	while head < queue.size():
		var c := queue[head]
		head += 1
		var d := dist[c.y * n + c.x]
		for o in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
			var m: Vector2i = c + o
			if gen.in_bounds(m) and dist[m.y * n + m.x] > d + 1.0:
				dist[m.y * n + m.x] = d + 1.0
				queue.append(m)
	var depth := PackedFloat32Array()
	depth.resize(n * n)
	for i in n * n:
		depth[i] = clampf((dist[i] - 0.5) / DEPTH_CELLS, 0.0, 1.0) if dist[i] < INF else 1.0
	depth = _blur(depth, n, 1)
	var img := Image.create(n, n, false, Image.FORMAT_RGBA8)
	for y in n:
		for x in n:
			var r := gen.region_at(Vector2i(x, y))
			var water := 1.0 if gen.is_water(Vector2i(x, y)) else 0.0
			var lake := 1.0 if r == WorldGen.Region.LAKE else 0.0
			img.set_pixel(x, y, Color(water, depth[y * n + x], lake, 1.0))
	return img


## 3x3 box blur over an n*n grid with `ch` channels per cell.
func _blur(src: PackedFloat32Array, n: int, ch: int) -> PackedFloat32Array:
	var out := PackedFloat32Array()
	out.resize(src.size())
	for y in n:
		for x in n:
			for k in ch:
				var sum := 0.0
				var cnt := 0
				for dy in range(-1, 2):
					var yy := y + dy
					if yy < 0 or yy >= n:
						continue
					for dx in range(-1, 2):
						var xx := x + dx
						if xx < 0 or xx >= n:
							continue
						sum += src[(yy * n + xx) * ch + k]
						cnt += 1
				out[(y * n + x) * ch + k] = sum / cnt
	return out


## Spawns an expanding glowing scanner ring decal centred at `origin_px` reaching `range_cells` in `duration` game seconds.
func spawn_scan_ring(origin_px: Vector2, range_cells: int, duration := Scanner.RING_DURATION) -> Node3D:
	var c3 := Space.to_3d(origin_px)
	var center_m := Vector2(c3.x, c3.z)
	var max_r_m := float(maxi(range_cells, 1)) * Space.CELL_M
	var ground_y := height_at_px(origin_px) if _height_img != null else 0.0
	var root := Node3D.new()
	root.name = "ScannerRing"
	add_child(root)

	var decal := Decal.new()
	decal.name = "ScannerRingDecal"
	var rtex := _shared_decal_ring_tex()
	decal.texture_albedo = rtex
	decal.texture_emission = rtex
	decal.albedo_mix = RING_ALBEDO_MIX
	decal.emission_energy = RING_DECAL_ENERGY
	decal.upper_fade = RING_DECAL_FADE_M
	decal.lower_fade = RING_DECAL_FADE_M
	decal.cull_mask = RENDER_LAYER_MASK
	decal.position = Vector3(center_m.x, ground_y, center_m.y)
	root.add_child(decal)

	var mat := ShaderMaterial.new()
	mat.shader = RING_SHADER
	if _height_tex != null:
		mat.set_shader_parameter("height_tex", _height_tex)
	mat.set_shader_parameter("map_cells", float(WorldGen.SIZE))
	mat.set_shader_parameter("cell_m", Space.CELL_M)
	mat.set_shader_parameter("pulse_center_m", center_m)

	var mi := MeshInstance3D.new()
	mi.name = "ScannerRingShader"
	mi.mesh = _ring_grid_mesh(max_r_m + RING_MARGIN_M)
	mi.material_override = mat
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.position = Vector3(center_m.x, 0.0, center_m.y)
	root.add_child(mi)

	var entry := {
		"root": root, "decal": decal, "mesh": mi, "mat": mat,
		"center_m": center_m, "max_r_m": max_r_m, "age": 0.0, "duration": maxf(duration, 0.01),
	}
	_scan_rings.append(entry)
	_apply_scan_ring(entry)
	return root


## Advances every active scanner ring decal by `dt` game seconds and frees finished ones.
func step_scan_rings(dt: float) -> void:
	if dt <= 0.0 or _scan_rings.is_empty():
		return
	var i := _scan_rings.size() - 1
	while i >= 0:
		var entry: Dictionary = _scan_rings[i]
		var root: Node3D = entry.root
		if not is_instance_valid(root):
			_scan_rings.remove_at(i)
			i -= 1
			continue
		var age := float(entry.age) + dt
		entry.age = age
		if age >= float(entry.duration):
			root.queue_free()
			_scan_rings.remove_at(i)
		else:
			_apply_scan_ring(entry)
		i -= 1


func active_scan_ring_count() -> int:
	return _scan_rings.size()


func scan_ring_radius_m(index := 0) -> float:
	if index < 0 or index >= _scan_rings.size():
		return 0.0
	var entry: Dictionary = _scan_rings[index]
	return clampf(float(entry.age) / float(entry.duration), 0.0, 1.0) * float(entry.max_r_m)


func _apply_scan_ring(entry: Dictionary) -> void:
	var prog := clampf(float(entry.age) / float(entry.duration), 0.0, 1.0)
	var r_m := prog * float(entry.max_r_m)
	var mat: ShaderMaterial = entry.mat
	mat.set_shader_parameter("ring_radius_m", r_m)
	mat.set_shader_parameter("progress", prog)
	var decal: Decal = entry.decal
	var diam := maxf(RING_MIN_DIAM_M, (r_m + 1.0) * 2.0)
	decal.size = Vector3(diam, RING_DECAL_DEPTH_M, diam)
	var fade := smoothstep(0.0, RING_FADE_IN_END, prog) * (1.0 - smoothstep(RING_FADE_OUT_START, 1.0, prog))
	decal.modulate = Color(1.0, 1.0, 1.0, fade)


func _ring_grid_mesh(half_extent_m: float) -> ArrayMesh:
	var cnt := RING_GRID
	var step := (half_extent_m * 2.0) / float(cnt)
	var verts := PackedVector3Array()
	var idx := PackedInt32Array()
	verts.resize((cnt + 1) * (cnt + 1))
	for z in cnt + 1:
		for x in cnt + 1:
			verts[z * (cnt + 1) + x] = Vector3(-half_extent_m + x * step, 0.0, -half_extent_m + z * step)
	idx.resize(cnt * cnt * 6)
	var w := 0
	for z in cnt:
		for x in cnt:
			var a := z * (cnt + 1) + x
			var b := a + 1
			var c := a + cnt + 1
			var d := c + 1
			idx[w] = a; idx[w + 1] = b; idx[w + 2] = c
			idx[w + 3] = b; idx[w + 4] = d; idx[w + 5] = c
			w += 6
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = verts
	arrays[Mesh.ARRAY_INDEX] = idx
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	mesh.custom_aabb = AABB(Vector3(-half_extent_m, HEIGHT_MIN_M - 1.0, -half_extent_m),
		Vector3(half_extent_m * 2.0, HEIGHT_MAX_M - HEIGHT_MIN_M + 2.0, half_extent_m * 2.0))
	return mesh


static func _shared_decal_ring_tex() -> ImageTexture:
	if _decal_ring_tex != null:
		return _decal_ring_tex
	var n := RING_DECAL_TEX_PX
	var img := Image.create(n, n, true, Image.FORMAT_RGBA8)
	var half := float(n) * 0.5
	for y in n:
		for x in n:
			var uv := Vector2((float(x) + 0.5 - half) / half, (float(y) + 0.5 - half) / half)
			var r := uv.length()
			var band := clampf(1.0 - absf(r - RING_TEX_RADIUS) / RING_TEX_HALF_W, 0.0, 1.0)
			var wake_span := RING_TEX_RADIUS - RING_TEX_WAKE_IN
			var wake := clampf((r - RING_TEX_WAKE_IN) / wake_span, 0.0, 1.0) * (1.0 if r <= RING_TEX_RADIUS else 0.0) * RING_TEX_WAKE_ALPHA
			var a := clampf(band * band + wake, 0.0, 1.0)
			img.set_pixel(x, y, Color(RING_DECAL_COLOR.r, RING_DECAL_COLOR.g, RING_DECAL_COLOR.b, a))
	img.generate_mipmaps()
	_decal_ring_tex = ImageTexture.create_from_image(img)
	return _decal_ring_tex

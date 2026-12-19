extends Node3D
## Contact sheet of the exported models for art review (needs a display, so use xvfb, not --headless).
## For group=colonist use presets=1 labels=1 for the lineup or headings=1 for four poses in eight directions.
## `godot --rendering-driver opengl3 --path . res://tests/model_sheet.tscn -- out=/tmp/s.png group=deposits|trees|buildings|colonist|all [time=day|dusk] [labels=1]`
## Mockup views (docs/art-direction/mockup-flow.md): `names=<asset>[,<asset>] headings=1 [pitch=0|48|90] [ground=0]` puts each asset
## in one row at eight headings; tools/blender/view_sheet.py renders the same frame in Blender for comparison.

const GROUPS := {
	"deposits": ["rock", "iron", "copper", "coal", "bauxite", "sulfur", "crystal", "gold", "titanium", "salt", "lithium", "uranium", "plant_0", "plant_1", "plant_2"],
	"trees": ["tree_jungle", "tree_palm", "tree_golden", "tree_jungle_lod", "tree_palm_lod", "tree_golden_lod"],
	"buildings": ["crate", "smelter", "drill", "drone_hub", "solar", "battery", "crash_pod", "drone", "refinery", "fabricator", "shore_pump", "silo", "burner_gen", "vein_extractor", "grow_dome", "habitat", "signal_spire"],
}
const SPACING := 3.2  # metres between models
const PITCH := 48.0  # degrees below the horizon, the game camera
const WARMUP_FRAMES := 20
const HEADINGS := 8
const POSES := [["idle", 0.0], ["walk", 0.1], ["mine", 0.34], ["mine", 0.55]]  # clip and seconds
const SUIT_SPACING := 1.65  # metres, close enough to compare trims
const SUIT_PITCH := 16.0  # degrees, show the front of the suit

var args := {}


func _ready() -> void:
	for a in OS.get_cmdline_user_args():
		var kv := a.split("=", true, 1)
		args[kv[0]] = kv[1] if kv.size() > 1 else "1"
	var group: String = args.get("group", "deposits")
	var lineup := group == "colonist" and not args.has("names")
	# Named assets get headings too, so a mockup's front, side, back and top views can be checked in the engine.
	var headings: bool = (lineup or args.has("names")) and args.get("headings", "0") == "1"
	var presets: bool = lineup and not headings and args.get("presets", "0") == "1"
	var names: Array = []
	if args.has("names"):
		names = Array((args.names as String).split(","))
		if headings:
			var rows_of: Array = []
			for n: String in names:
				for _heading in HEADINGS:
					rows_of.append(n)
			names = rows_of
	elif group == "all":
		for g: String in GROUPS:
			names.append_array(GROUPS[g])
	elif group == "colonist":
		var count := Characters.PRESETS.size() if presets else 1
		names.resize(HEADINGS * POSES.size() if headings else count)
		names.fill("colonist")
	else:
		names = GROUPS[group]
	_build_environment(args.get("time", "day") == "dusk")
	var cols := HEADINGS if headings else mini(names.size(), 5)
	var spacing := SUIT_SPACING if presets else SPACING
	var rows := ceili(names.size() / float(cols))
	var models: Array[Node3D] = []
	for i in names.size():
		var path := _path_for(names[i])
		var m := ModelLoader.instance(path)
		m.position = Vector3((i % cols - (cols - 1) / 2.0) * spacing, 0, (i / cols - (rows - 1) / 2.0) * spacing)
		add_child(m)
		models.append(m)
		if headings:
			m.rotation.y = TAU * (i % cols) / HEADINGS
			if lineup:
				_pose(m, Characters.PRESETS[0], POSES[i / cols][0], POSES[i / cols][1])
			else:
				_post(m, names[i])
		elif presets:
			m.rotation.y = -PI / 8
			_pose(m, Characters.PRESETS[i], "idle", 0.0)
			names[i] = Characters.PRESETS[i].name
		else:
			_post(m, names[i])
	var ground := MeshInstance3D.new()
	var plane := PlaneMesh.new()
	plane.size = Vector2(60, 60)
	ground.mesh = plane
	var gm := StandardMaterial3D.new()
	gm.albedo_color = Color(0.34, 0.5, 0.3)
	gm.roughness = 1.0
	ground.material_override = gm
	ground.visible = args.get("ground", "1") != "0"  # off: a plain background, so silhouettes and colours compare cleanly
	add_child(ground)
	var cam := Camera3D.new()
	cam.projection = Camera3D.PROJECTION_ORTHOGONAL
	cam.size = maxf(cols * spacing * 9.0 / 16.0, rows * spacing * 0.75 + 1.5)  # fits the 16:9 frame
	cam.size /= float(args.get("zoom", "1.0"))
	cam.near = 0.5
	cam.far = 200.0
	var pitch := float(args.get("pitch", SUIT_PITCH if presets else PITCH))  # 0 = elevations, 90 = top view
	cam.rotation_degrees = Vector3(-pitch, 0, 0)
	cam.position = Vector3(0, 0.9 if presets else 0.5, 0) + cam.basis.z * 40.0
	add_child(cam)
	cam.current = true
	DisplayServer.window_set_size(Vector2i(1600, 900))
	if args.get("labels", "0") == "1":
		await get_tree().process_frame
		for i in names.size():
			var label := Label.new()
			label.text = names[i]
			label.add_theme_font_size_override("font_size", 22)
			label.add_theme_constant_override("outline_size", 5)
			add_child(label)
			label.position = cam.unproject_position(models[i].global_position) + Vector2(-label.size.x / 2.0, 62)
	for i in WARMUP_FRAMES:
		await get_tree().process_frame
	if args.has("out"):
		get_viewport().get_texture().get_image().save_png(args.out)
		get_tree().quit()


func _path_for(n: String) -> String:
	if n.begins_with("tree_") or n.begins_with("palm_"):
		return "res://assets/models/trees/%s.glb" % n
	if n == "colonist":
		return "res://assets/models/characters/colonist.glb"
	if n.trim_suffix("_lod") in (GROUPS.buildings as Array):
		return "res://assets/models/buildings/%s.glb" % n
	return "res://assets/models/deposits/%s.glb" % n


func _post(m: Node3D, n: String) -> void:
	if n == "colonist":
		var p: String = args.get("char", "kael")
		_pose(m, Characters.by_id(p), args.get("anim", "idle"), float(args.get("t", "0.2")))
	if n.begins_with("tree_") and n.ends_with("_lod"):
		m.position.y = 0.0


func _pose(m: Node3D, preset: Dictionary, clip: String, seconds: float) -> void:
	ModelLoader.tint_colonist(m, preset.suit, preset.accent)
	var ap := ModelLoader.find_animation_player(m)
	if ap != null:
		ap.play(clip)
		ap.advance(seconds)
		ap.pause()  # keep the requested sample through warm-up


func _build_environment(dusk: bool) -> void:
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-14.0 if dusk else -52.0, -135.0, 0.0)
	sun.light_color = Color(1.0, 0.62, 0.4) if dusk else Color(1.0, 0.95, 0.85)
	sun.light_energy = 1.3 if dusk else 1.1
	sun.shadow_enabled = true
	add_child(sun)
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.45, 0.62, 0.72)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.58, 0.72, 0.85)
	env.ambient_light_energy = 0.6 if dusk else 1.0
	env.tonemap_mode = Environment.TONE_MAPPER_LINEAR
	var we := WorldEnvironment.new()
	we.environment = env
	add_child(we)

extends "res://tests/test_base.gd"
## Headless checks. Run with:
##   godot --headless --path . res://tests/test_runner.tscn --fixed-fps 60
## `-- tier=core|features|art|sweeps|all` picks a tier, `-- area=<name>[,<name>]` picks areas (plus smoke).
## `-- test=<name>[,<name>]` runs only those test functions, e.g. test=power_poles for _test_power_poles.
## `-- shard=1/2` runs one of two equally long parts of the selected areas (CI splits core and features this way).
## `-- boot_steps=1` prints how long each step of every boot of the main scene took (see BootClock).
## Each area is a file tests/<tier>/test_<area>.gd; adding the file adds the area. Smoke runs first, the rest of a
## tier in alphabetical order.
## Exits with code 0 when everything passes, 1 otherwise. A run that touches the player's settings file fails.

const MODEL_TESTS := preload("res://tests/art/test_models.gd")
## Seconds each area takes in CI, to balance the shards: the median of 16 runs (2026-12-24), and for the sweeps and the
## areas they came from (#1045) the median of 5 runs (2026-12-25). Refresh from the log timestamps when one shard grows
## much slower than the rest.
const AREA_SECONDS := {
	"net_session": 269, "vent_sweep": 135, "requests": 101, "poi": 97, "coop": 88, "scenery": 87,
	"big_water_sweep": 81, "mover_stream": 71, "world_events": 68, "script_errors": 68,
	"start_area_sweep": 66, "four_players": 66, "intro": 59, "storage": 55, "worldgen": 54,
	"palms": 51, "pause": 44, "labels": 44, "drone_restock": 44, "depots": 43,
	"building_stream": 41, "hud": 40, "tutorial": 38, "drill": 36, "build_menu": 36,
	"sky_drops": 34, "settlers": 34, "prediction": 33, "place_stroke": 33, "sit": 31, "roads": 30,
	"blueprint": 30, "sleep": 27, "section_stream": 26, "first_minutes": 26, "trade": 25,
	"drones": 25, "mirror": 23, "minimap": 23, "save": 22, "letters": 22, "smoke": 20,
	"photo_mode": 19, "menus": 19, "forage": 18, "daily_tasks": 18, "creative": 18, "medals": 17,
	"power": 16, "weather": 15, "audio": 15, "big_water": 14, "find_sweep": 13, "gear": 13,
	"fauna": 13, "building": 13, "rain_fog": 12, "pinned_recipes": 12, "goals": 12, "gamepad": 12,
	"colony_identity": 12, "colony": 12, "pod_room_sweep": 12, "start_rock_sweep": 10, "sim": 10,
	"geothermal": 9, "finds": 4,
}
const DEFAULT_AREA_SECONDS := 6  # for new areas and the unlisted short ones, which take 0-8 s
const SMOKE := "smoke"  # runs with every tier and area selection
const TIERS := ["core", "features", "art", "sweeps"]  # folders of tests/, in run order
const VALID_TIERS := ["all"] + TIERS

static var AREAS := _areas_by_tier()  # tier -> its area names, in run order

var _script_errors := ScriptErrorLog.new()
var _shard := 1
var _shard_count := 1
var _failed_areas: Array[String] = []
var _area_problems := 0  # how much of _problem_count() came up while an area ran
var _watched_settings := GameSettings.PATH  # the player's file; the settings selftest watches a stand-in


## Collects engine script errors: one aborts its function without touching `failures`.
class ScriptErrorLog extends Logger:
	var found: Array[String] = []
	var _lock := Mutex.new()  # the engine may log from any thread

	func _log_error(_function: String, file: String, line: int, code: String, rationale: String, _editor_notify: bool, error_type: int, _backtraces: Array[ScriptBacktrace]) -> void:
		if error_type != ERROR_TYPE_SCRIPT:
			return
		_lock.lock()
		found.append("%s:%d %s" % [file, line, code if rationale.is_empty() else rationale])
		_lock.unlock()


func _ready() -> void:
	var tier := "all"
	var wanted: Array[String] = []
	var picked: Array[String] = []
	for arg: String in OS.get_cmdline_user_args():
		if arg.begins_with("tier="):
			tier = arg.substr(5).strip_edges().to_lower()
		elif arg.begins_with("area="):
			for area_name in arg.substr(5).to_lower().split(",", false):
				wanted.append(area_name.strip_edges())
		elif arg.begins_with("test="):
			for test_name in arg.substr(5).to_lower().split(",", false):
				picked.append("_test_" + test_name.strip_edges().trim_prefix("_test_"))
		elif arg.begins_with("shard=") and not _parse_shard(arg.substr(6)):
			printerr("Bad shard '%s'. Use shard=<n>/<count>, e.g. shard=1/2." % arg.substr(6))
			get_tree().quit(1)
			return
	if not (tier in VALID_TIERS):
		printerr("Unknown tier '%s'. Valid tiers: %s" % [tier, ", ".join(VALID_TIERS)])
		get_tree().quit(1)
		return
	var problem := _area_problem(wanted, tier)
	var found := {}  # area path -> the picked test functions in it
	if problem.is_empty() and not picked.is_empty():
		if tier != "all" or not wanted.is_empty() or _shard_count > 1:
			problem = "test= picks single tests; drop tier=, area= and shard=."
		else:
			problem = _find_tests(picked, found)
	if not problem.is_empty():
		printerr(problem)
		get_tree().quit(1)
		return
	OS.add_logger(_script_errors)
	SaveSystem.dir = TEST_SAVE_DIR  # never touch the real saves
	DirAccess.make_dir_recursive_absolute(TEST_SAVE_DIR)  # ConfigFile.save does not create the folder
	GameSettings.path = RUNNER_SETTINGS_PATH  # nor the real settings
	WorldReuse.on = true  # nearly every test boots the same seed-42 world
	BootClock.on = "boot_steps=1" in OS.get_cmdline_user_args()
	PowerGrid.new_world_legacy = true  # older tests place machines anywhere; the pole tests turn networks on
	Weather.new_run_calls = {}  # older tests read the seed's storm days; the first storm's test waits for its call
	_clear_test_saves()
	_clear_test_settings()
	if SETTINGS_SELFTEST_ARG in OS.get_cmdline_user_args():
		_watched_settings = SELFTEST_SETTINGS_PATH
		DirAccess.remove_absolute(_watched_settings)
	var settings_before := _settings_state()

	# An aborted function hands its caller null instead of true.
	var completed: Variant = null
	if picked.is_empty():
		completed = await _run_areas(tier, wanted)
	else:
		completed = await _run_tests(found)
	if completed != true:
		check(false, "the run stopped before the last test")
	for error in _script_errors.found:
		check(false, "script error at %s" % error)
	if _settings_state() != settings_before:
		check(false, "the run changed %s" % _watched_settings)

	_clear_test_saves()
	_clear_test_settings()

	# Every script error is a failure by now, so equal counts mean that nothing failed outside an area.
	if failures > 0 and failures == _area_problems:
		print("\n", FAILED_AREAS_HEADER, ",".join(_failed_areas))
	print("\n%s" % ("ALL PASSED" if failures == 0 else "%d FAILED" % failures))
	get_tree().quit(1 if failures else 0)


## Hash ("" when absent) and write time, because a rewrite of identical bytes still counts as touching the file.
func _settings_state() -> Array:
	return [FileAccess.get_sha256(_watched_settings), FileAccess.get_modified_time(_watched_settings)]


## Reads "1/2" into the shard fields; false when it is not a valid shard.
func _parse_shard(text: String) -> bool:
	var parts := text.split("/")
	if parts.size() != 2 or not parts[0].is_valid_int() or not parts[1].is_valid_int():
		return false
	_shard = parts[0].to_int()
	_shard_count = parts[1].to_int()
	return _shard >= 1 and _shard <= _shard_count


static func _areas_by_tier() -> Dictionary[String, Array]:
	var areas: Dictionary[String, Array] = {}
	for tier: String in TIERS:
		areas[tier] = _areas_in("res://tests/" + tier)
	return areas


## The areas whose test files are in `folder`: smoke first, then alphabetical.
static func _areas_in(folder: String) -> Array[String]:
	var names: Array[String] = []
	for file in DirAccess.get_files_at(folder):
		if file.begins_with("test_") and file.ends_with(".gd"):
			names.append(_area_name(file))
	names.sort()
	if SMOKE in names:
		names.erase(SMOKE)
		names.push_front(SMOKE)
	return names


## Why `wanted` cannot run, or "" when it can.
func _area_problem(wanted: Array[String], tier: String) -> String:
	var known: Array = []
	for names: Array in AREAS.values():
		known.append_array(names)
	for area_name in wanted:
		if not area_name in known:
			return "Unknown area '%s'. Valid areas: %s" % [area_name, ", ".join(known)]
		if tier != "all" and area_name != SMOKE and not area_name in AREAS[tier]:
			return "Area '%s' is not in tier '%s'." % [area_name, tier]
	return ""


## Fills `found` with the areas of every picked test; returns why one cannot run, or "" when all can.
## Areas may share a test name, so each one that has it runs.
func _find_tests(picked: Array[String], found: Dictionary) -> String:
	var needs_setup := {}  # test name -> areas whose function of that name takes what the area sets up
	var runnable := {}  # test names found in at least one area that can run them alone
	for path in _selected_areas("all", []):
		# Loading all the area scripts takes seconds, so only those that name a picked test are loaded.
		var source := FileAccess.get_file_as_string(path)
		if not picked.any(func(test_name: String) -> bool: return source.contains("func %s(" % test_name)):
			continue
		var script: GDScript = load(path)
		for method: Dictionary in script.get_script_method_list():
			var test_name: String = method.name
			if not test_name in picked:
				continue
			if method.args.size() > method.default_args.size():
				needs_setup.get_or_add(test_name, []).append(_area_name(path))
			else:
				runnable[test_name] = true
				found.get_or_add(path, []).append(test_name)
	for test_name in picked:
		var short := test_name.trim_prefix("_test_")
		var areas := ",".join(needs_setup.get(test_name, []))
		if not runnable.has(test_name):
			if areas.is_empty():
				return "Unknown test '%s'. Test names are the _test_ functions in tests/*/test_*.gd." % short
			return "Test '%s' needs what its area sets up. Run area=%s instead." % [short, areas]
		if not areas.is_empty():
			print("Not run: '%s' in area=%s needs what its area sets up." % [short, areas])
	return ""


## Runs single test functions, without smoke; returns true only when it got through all of them.
func _run_tests(found: Dictionary) -> bool:
	for path: String in found:
		var area := _add_area(path)
		if area == null:
			continue
		for test_name: String in found[path]:
			await area.call(test_name)
	return true


## Runs the selected areas; returns true only when it got through all of them.
func _run_areas(tier: String, wanted: Array[String]) -> bool:
	if SELFTEST_ARG in OS.get_cmdline_user_args():
		await get_tree().process_frame  # abort after an await, like a real test would
		var empty: Array[int] = []
		print(empty[0])
	if SETTINGS_SELFTEST_ARG in OS.get_cmdline_user_args():
		FileAccess.open(_watched_settings, FileAccess.WRITE).store_string("changed")
		return true
	print("Running test tier: %s" % tier)

	# The total is the length of the selected list, so `[n/total]` counts 1..total with no gaps.
	var sections := _shard_areas(_selected_areas(tier, wanted))
	# tools/job-progress.ps1 reads this line and the `[n/total]` lines to show how far a local run is.
	print("Expected seconds per area: ", " ".join(sections.map(func(path: String) -> String: return str(_area_seconds(path)))))
	for index in sections.size():
		print("[%d/%d] %s" % [index + 1, sections.size(), _area_name(sections[index])])
		await _run_area(sections[index])
	return true


## Paths of the areas to run, in AREAS order. Smoke always runs.
func _selected_areas(tier: String, wanted: Array[String]) -> Array[String]:
	var paths: Array[String] = []
	for area_tier: String in AREAS:
		for area_name: String in AREAS[area_tier]:
			var selected := (tier == "all" or tier == area_tier) and (wanted.is_empty() or area_name in wanted)
			if selected or area_name == SMOKE:
				paths.append("res://tests/%s/test_%s.gd" % [area_tier, area_name])
	return paths


## This shard's part of `paths`, in their given order. Every area lands in exactly one shard; smoke runs in all.
## The longest areas are placed first, each on the shard with the least time so far.
func _shard_areas(paths: Array[String]) -> Array[String]:
	var longest_first := paths.filter(func(path: String) -> bool: return _area_name(path) != SMOKE)
	longest_first.sort_custom(func(a: String, b: String) -> bool:
		# Equal times fall back to the path, so that every shard computes the same split.
		return a < b if _area_seconds(a) == _area_seconds(b) else _area_seconds(a) > _area_seconds(b))
	var totals: Array[int] = []
	totals.resize(_shard_count)
	var mine := {}
	for path: String in longest_first:
		var lightest := totals.find(totals.min())
		totals[lightest] += _area_seconds(path)
		if lightest == _shard - 1:
			mine[path] = true
	var part: Array[String] = []
	part.assign(paths.filter(func(path: String) -> bool: return mine.has(path) or _area_name(path) == SMOKE))
	return part


func _area_seconds(path: String) -> int:
	return AREA_SECONDS.get(_area_name(path), DEFAULT_AREA_SECONDS)


## The name the log shows for an area, e.g. "gear" for res://tests/features/test_gear.gd.
static func _area_name(path: String) -> String:
	return path.get_file().get_basename().trim_prefix("test_")


## The area's node, ready to run its tests, or null when its script does not load.
func _add_area(path: String) -> Node:
	var script: GDScript = load(path)
	if script == null or not script.can_instantiate():
		check(false, "%s did not load; see the parse errors above" % path)
		return null
	var area: Node = script.new()
	GameSettings.seasons = _area_name(path) == "seasons"  # other areas assume the unseasoned calendar; the seasons area turns it on
	print(AREA_HEADER, _area_name(path))
	add_child(area)  # stays in the tree: freeing it would change what later tests see
	return area


func _run_area(path: String) -> void:
	var area := _add_area(path)
	if area == null:
		return
	_clear_test_saves()  # a save left by an earlier area (a day jump autosaves) would change what this one sees
	area._drop_loading_covers()  # the last test of an earlier area may not have freed a run
	var problems_before := _problem_count()
	if FAILED_AREA_SELFTEST_ARG in OS.get_cmdline_user_args():
		check(false, "failed on purpose")
	if await area.run() != true:
		check(false, "%s stopped before its last test" % path)
	await get_tree().process_frame  # what the area queued to free goes now, not in the first timed frame of the next area
	if area is MODEL_TESTS:
		_test_settler_animations()
		_test_hand_scanner(area as MODEL_TESTS)
	if _problem_count() > problems_before:
		_failed_areas.append(_area_name(path))
		_area_problems += _problem_count() - problems_before


## Failed checks plus the script errors that become failed checks at the end of the run.
func _problem_count() -> int:
	return failures + _script_errors.found.size()


func _test_settler_animations() -> void:
	const CLIP_COUNT := 9
	var guide := FileAccess.get_file_as_string("res://docs/art-direction/settler-animations.md")
	var model := ModelLoader.instance(Characters.MODEL)
	var player := ModelLoader.find_animation_player(model)
	check(MODEL_TESTS.SETTLER_CLIPS.size() == CLIP_COUNT, "nine settler clips")
	for clip in MODEL_TESTS.SETTLER_CLIPS:
		check(player != null and player.has_animation(clip), "imported colonist AnimationPlayer has " + clip)
		check(guide.contains("`%s`" % clip), "settler guide documents " + clip)
	model.free()


func _test_hand_scanner(models: MODEL_TESTS) -> void:
	const DRAW_BUDGET := 1.5
	const PULSE_SIZE := 512  # Match the texture width in tools/blender/hand_scanner.py.
	const INNER_RADIUS := 0.56  # Match the unit-disc radius in tools/blender/hand_scanner.py.
	const MIN_RING_ALPHA := 0.9  # Allow small sampling differences across the bright core.
	check(FileAccess.file_exists("res://docs/art-direction/mockups/238.jpg"), "approved scanner mockup is present")
	var scene := load("res://assets/models/items/hand_scanner.glb") as PackedScene
	check(scene != null, "hand scanner GLB loads")
	if scene == null:
		return
	var scanner := scene.instantiate() as Node3D
	add_child(scanner)
	var stats: Dictionary = models._lod_stats(scanner)
	var bounds: AABB = stats.bounds
	var grip := scanner.find_child("anchor_grip", true, false) as Node3D
	var pulse := scanner.find_child("anchor_pulse", true, false) as Node3D
	var lens := scanner.find_child("emit_scanner", true, false) as MeshInstance3D
	check(lens != null and stats.features.has("emit_scanner"), "scanner loads with emissive lens and display")
	check(grip != null and pulse != null and bounds.has_point(grip.global_position)
		and grip.global_position.y < pulse.global_position.y and is_equal_approx(pulse.global_position.z, bounds.end.z),
		"scanner grip sits below the forward pulse anchor")
	check(is_zero_approx(bounds.position.y) and is_zero_approx(bounds.get_center().x)
		and is_zero_approx(bounds.get_center().z) and bounds.get_longest_axis_size() < Space.CELL_M,
		"hand scanner stands centred on the ground within one cell")
	scanner.free()
	var rod := ModelLoader.instance("res://assets/models/items/fishing_rod.glb")
	add_child(rod)
	check(stats.slots <= DRAW_BUDGET * models._lod_stats(rod).slots, "scanner draw surfaces stay within 1.5x the fishing rod")
	rod.free()
	var texture := load("res://assets/models/items/pulse_ring.png") as Texture2D
	check(texture != null and texture.get_size() == Vector2.ONE * PULSE_SIZE, "pulse decal loads at 512 square")
	if texture != null:
		var image := texture.get_image()
		if image.is_compressed():
			image.decompress()
		var centre := int(PULSE_SIZE / 2.0)  # Use an integer pixel index for the midpoint sample.
		# Sample the bright ring to the right of centre (256 + round(256 * 0.56) = pixel 399).
		var ring := centre + roundi(centre * INNER_RADIUS)
		check(image.get_pixel(centre, centre).a == 0 and image.get_pixel(0, 0).a == 0
			and image.get_pixel(ring, centre).a > MIN_RING_ALPHA, "pulse ring has a bright core and clear centre and corners")

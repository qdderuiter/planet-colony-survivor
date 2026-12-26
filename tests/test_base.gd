extends Node
## Base of the test runner and its areas: check() and the helpers more than one area uses.

static var failures := 0  # shared by the runner and every area

const FRIEND_PEER := 7  # a network peer id


func check(cond: bool, what: String) -> void:
	if cond:
		print("  ok   ", what)
	else:
		failures += 1
		printerr("  FAIL ", what)


const TEST_SAVE_DIR := "user://test_saves"
const RUNNER_SETTINGS_PATH := TEST_SAVE_DIR + "/settings.cfg"
const SELFTEST_ARG := "selftest=script_error"  # makes the run abort on purpose, see _test_script_error_fails_run
const SELECTION_CHILD_ARG := "selftest=selection_child"  # marks a run started by the area= tests
const SETTINGS_SELFTEST_ARG := "selftest=settings_write"  # makes the run write its watched settings file
const FAILED_AREA_SELFTEST_ARG := "selftest=failed_area"  # makes a check fail in every area the run holds
const SELFTEST_SETTINGS_PATH := TEST_SAVE_DIR + "/watched_settings.cfg"  # stands in for the player's file
const AREA_HEADER := "Area: "  # printed before each area's checks
const FAILED_AREAS_HEADER := "FAILED AREAS: "  # printed at the end when repeating those areas covers every failure; verify.ps1 reads it


func _free_cell_near(world: World, near: Vector2i, taken: Array) -> Vector2i:
	for r in range(1, 6):
		for dy in range(-r, r + 1):
			for dx in range(-r, r + 1):
				var c := near + Vector2i(dx, dy)
				if world.gen.is_walkable(c) and world.building_at(c) == null and not c in taken \
						and world.placement_error("crate", c) == "":
					return c
	return Vector2i(-1, -1)


## Top-left of the first open w x h block (open land, no deposit, no building, nothing within 20 cells) found around `near`.
func _find_block(world: World, near: Vector2i, w: int, h: int) -> Vector2i:
	for r in range(0, 60):
		for dy in range(-r, r + 1):
			for dx in range(-r, r + 1):
				if absi(dx) != r and absi(dy) != r:
					continue
				var c := near + Vector2i(dx, dy)
				var ok := true
				for y in h:
					for x in w:
						var t := c + Vector2i(x, y)
						ok = ok and world.gen.in_bounds(t) and world.gen.is_walkable(t) and not world.gen.deposits.has(t) and world.building_at(t) == null
				if ok and world.buildings.values().all(func(b: Building) -> bool: return Vector2(b.cell).distance_to(Vector2(c)) > 20.0):
					return c
	return Vector2i(-1, -1)


## Runs a machine for `seconds` of game time in 0.25 s steps.
func _run_machine(m: Machine, seconds: float) -> void:
	for i in int(seconds / 0.25):
		m._tick(0.25)


## A fresh seed-42 run: the main scene with every step built, or only the steps named in `build_only` and what they need.
## The colony has its survey map unless `with_map` is false, as a new game would (#476).
func _fresh_run(build_only: Array[String] = [], with_map := true) -> Node:
	_drop_loading_covers()
	var main: Node = load("res://scenes/main.tscn").instantiate()
	main.world_seed = 42
	main.build_only = build_only
	add_child(main)
	if not build_only.is_empty():
		print("Built only: ", ", ".join(build_only))  # after the `World seed:` line, so a log tells its boots apart
	await get_tree().process_frame
	if main.world != null:
		main.world.charter.deferred = true  # a test's habitat must not open the charter choice (#936)
		if with_map:
			main.world.survey_map.from_save(true)
	GameClock.set_speed_index(0)  # tests step time by hand
	return main


## Seats a friend who plays on another machine, as joining online does. Their colonist takes `inject_input` frames.
func _join_friend(main: Node, install := "") -> Player:
	return main.coop.player(main.coop.join_remote(FRIEND_PEER, install))


## The first anchor around `near` where `id` can be placed right now.
func _spot_near(world: World, id: String, near: Vector2i) -> Vector2i:
	for r in range(0, 20):
		for dy in range(-r, r + 1):
			for dx in range(-r, r + 1):
				if (absi(dx) == r or absi(dy) == r) and world.placement_error(id, near + Vector2i(dx, dy)) == "":
					return near + Vector2i(dx, dy)
	return Vector2i(-1, -1)


func _clear_test_saves() -> void:
	for slot in range(SaveSystem.AUTOSAVE, SaveSystem.SLOTS + 1):
		SaveSystem.delete(slot)


func _clear_test_settings() -> void:
	DirAccess.remove_absolute(RUNNER_SETTINGS_PATH)  # no-op when absent


func _click(at: Vector2) -> void:
	for down: bool in [true, false]:
		var event := InputEventMouseButton.new()
		event.button_index = MOUSE_BUTTON_LEFT
		event.position = at
		event.global_position = at
		event.pressed = down
		get_viewport().push_input(event, true)  # true: `at` is already in viewport coordinates


func _meteors_of(world: World) -> Array[Vector2i]:
	var out: Array[Vector2i] = []
	for cell: Vector2i in world.gen.deposits:
		if world.gen.deposits[cell].get("meteor", false):
			out.append(cell)
	return out


const POLE_BLOCK := Vector2i(21, 9)  # open ground the pole tests need, in cells


## The top-left cell of an open block at least `gap` cells from the crash pod, or (-1, -1).
func _open_block(world: World, size: Vector2i, gap: int) -> Vector2i:
	var pod := world.find_building("crash_pod")
	for r in range(gap, 60, 3):
		for dy in range(-r, r + 1, 3):
			for dx in range(-r, r + 1, 3):
				var o := pod.cell + Vector2i(dx, dy)
				var gx := maxi(0, maxi(o.x - (pod.cell.x + pod.size.x - 1), pod.cell.x - (o.x + size.x - 1)))
				var gy := maxi(0, maxi(o.y - (pod.cell.y + pod.size.y - 1), pod.cell.y - (o.y + size.y - 1)))
				if maxi(gx, gy) <= gap:
					continue
				var ok := true
				for y in size.y:
					for x in size.x:
						ok = ok and world.placement_error("drone_hub", o + Vector2i(x, y)) == ""
				if ok:
					return o
	return Vector2i(-1, -1)


## Ends a run and waits until it is gone.
func _free_run(main: Node) -> void:
	main.queue_free()
	_drop_loading_covers()
	await get_tree().process_frame


## A scene change in a test leaves its black cover on the root, where it would take every later mouse click.
func _drop_loading_covers() -> void:
	for layer: Node in get_tree().root.get_children():
		if layer is CanvasLayer and layer.get_child_count() > 0 and layer.get_child(0) is ColorRect \
				and (layer.get_child(0) as ColorRect).color == Transition.BACKGROUND:
			layer.free()


## Presses `key` for `p` for one frame.
func _press_player(p: Player, key: String) -> void:
	var frame := PlayerInput.new()
	frame.pressed.append(key)
	frame.held.append(key)
	p.inject_input(frame)
	await get_tree().physics_frame
	await get_tree().physics_frame


## How far a frame with `direction` held moves `p`.
func _walk_player(p: Player, direction: Vector2) -> float:
	var from := p.global_position
	var frame := PlayerInput.new()
	frame.direction = direction
	p.inject_input(frame)
	await get_tree().physics_frame
	await get_tree().physics_frame
	return from.distance_to(p.global_position)


## Sets the clock to `hour` o'clock on day `day` (paused: tests step it by hand).
func _set_day_hour(day: int, hour: float) -> void:
	GameClock.elapsed = (day - 1 + hour / 24.0 - GameClock.START_TIME) * GameClock.DAY_LENGTH
	GameClock.sync_day()

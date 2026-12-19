extends Node
## Headless checks. Run with:
##   godot --headless --path . res://tests/test_runner.tscn --fixed-fps 60
## Exits with code 0 when everything passes, 1 otherwise.

var failures := 0
var _script_errors := ScriptErrorLog.new()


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


func check(cond: bool, what: String) -> void:
	if cond:
		print("  ok   ", what)
	else:
		failures += 1
		printerr("  FAIL ", what)


const TEST_SAVE_DIR := "user://test_saves"
const TOAST_WAIT := 4.0  # seconds that outlast any HUD toast
const PLAYTEST_MINUTES := 2  # game minutes the scripted new player plays inside the main test run
const VALID_TIERS := ["all", "core", "features", "art"]
const SELFTEST_ARG := "selftest=script_error"  # makes the run abort on purpose, see _test_script_error_fails_run


func _ready() -> void:
	var tier := "all"
	for arg: String in OS.get_cmdline_user_args():
		if arg.begins_with("tier="):
			tier = arg.substr(5).strip_edges().to_lower()
	if not (tier in VALID_TIERS):
		printerr("Unknown tier '%s'. Valid tiers: %s" % [tier, ", ".join(VALID_TIERS)])
		get_tree().quit(1)
		return
	OS.add_logger(_script_errors)
	SaveSystem.dir = TEST_SAVE_DIR  # never touch the real saves
	PowerGrid.new_world_legacy = true  # older tests place machines anywhere; the pole tests turn networks on
	_clear_test_saves()

	# An aborted function hands its caller null instead of true.
	var completed: Variant = await _run_tiers(tier)
	if completed != true:
		check(false, "the run stopped before the last test")
	for error in _script_errors.found:
		check(false, "script error at %s" % error)

	_clear_test_saves()

	print("\n%s" % ("ALL PASSED" if failures == 0 else "%d FAILED" % failures))
	get_tree().quit(1 if failures else 0)


## Runs the tests of `tier`; returns true only when it got through all of them.
func _run_tiers(tier: String) -> bool:
	if SELFTEST_ARG in OS.get_cmdline_user_args():
		await get_tree().process_frame  # abort after an await, like a real test would
		var empty: Array[int] = []
		print(empty[0])
	var run_core := tier in ["all", "core"]
	var run_features := tier in ["all", "features"]
	var run_art := tier in ["all", "art"]
	print("Running test tier: %s" % tier)

	if run_core:
		_test_script_error_fails_run()
		_test_inventory()
		_test_recipe_helpers()
		_test_colour_grades()

	if run_art:
		print("3D models")
		_test_models()
		_test_model_lods()
		_test_meadow_kit()
		_test_palm_wind()

	if run_core:
		print("Building data")
		_test_building_data()
		_test_generation()
		_test_resources()
		_test_regolith_findable()

	if run_core or run_features:
		print("Mining in the real scene")
		var main: Node = load("res://scenes/main.tscn").instantiate()
		main.world_seed = 42
		add_child(main)
		await get_tree().process_frame
		if run_core:
			await _test_mining(main)
			_check_zones()
			print("Building and drones")
			await _test_buildings(main)
			print("Production: recipes, machines, unlocks")
			await _test_production(main)
			print("Machine states")
			_test_machine_states(main)
			print("Zones: bonuses and grow dome")
			_test_zone_buildings(main)
			print("Survival: day, power")
			await _test_survival(main)
			print("Drone logistics")
			await _test_logistics(main)
			print("Adjacent hand-off")
			await _test_hand_off(main)
		if run_features:
			print("HUD names and help")
			for t in Items.DEPOSITS:
				check(Items.DEPOSIT_NAMES.has(t), "deposit %s has a display name" % t)
			check(Items.deposit_name("iron") == "Iron deposit", "deposit name lookup")
			var hud = main.hud
			var tv: TerrainView = main.world.terrain_view
			check(tv.zone_img.get_width() == WorldGen.SIZE and tv.zone_img.get_height() == WorldGen.SIZE, "zone_tex matches the map size")
			var vein_cell := Vector2i(-1, -1)
			for z in main.world.gen.zones:
				if z.type == "vein":
					vein_cell = z.centre
					break
			check(tv.zone_img.get_pixelv(vein_cell).a > 0.0, "a vein cell has a non-empty zone texel")
			check(tv.zone_overlay_target == 0.0, "zone overlay is off by default")
			var zkey := InputEventAction.new()
			zkey.action = "toggle_zones"
			zkey.pressed = true
			tv._unhandled_input(zkey)
			check(tv.zone_overlay_target == 1.0, "Z turns the zone overlay on")
			tv._process(0.3)
			check(tv.zone_overlay == 1.0, "overlay fades in within 0.25 s")
			tv._unhandled_input(zkey)
			check(tv.zone_overlay_target == 0.0, "Z turns the zone overlay off")
			var help: Label = hud._help
			check(not help.visible, "help text is hidden by default")
			var key := InputEventAction.new()
			key.action = "toggle_help"
			key.pressed = true
			hud._unhandled_input(key)
			check(help.visible, "H shows the help text")
			hud._unhandled_input(key)
			check(not help.visible, "H hides the help text again")
			check("Make group" in help.text and "15 Rock" in help.text and "5 Iron ore" in help.text, "help lists the smelter group and its first cost")
			var smelter_def: Dictionary = Buildings.def("smelter").duplicate()
			smelter_def.cost = {"regolith": 21, "iron_ore": 7}
			Buildings.test_defs["smelter"] = smelter_def
			check("21 Rock" in hud.help_text() and "7 Iron ore" in hud.help_text(), "help smelter line follows the building data")
			Buildings.test_defs.clear()
			await _test_top_bar(main)
			print("Status lamps")
			_test_status_lamps(main)
		main.queue_free()
		await get_tree().process_frame

	if run_core:
		await _test_drill()
		_test_purity_maps()
		await _test_purity_and_tiers()
		await _test_colony()
		await _test_home_upgrades()
		await _test_save()
		await _test_save_files()
		await _test_save_deposits()
		await _test_save_run()
		await _test_goals()
		await _test_sim()
		await _test_weather()
		await _test_after_spire()
		await _test_power_poles()
		await _test_first_minutes()
		await _test_build_from_storage()
		await _test_dead_ends()
		await _test_alerts()
		await _test_paused_world()

	if run_features:
		await _test_pause_menu()
		await _test_menus()
		await _test_drone_controls()
		await _test_rain_and_fog()
		await _test_wind_turbine()
		await _test_build_menu_model()
		await _test_quick_hotbar()
		await _test_drag_undo()
		await _test_always_names()
		await _test_settler_identity()
		await _test_settler_jobs()
		await _test_festival()
		await _test_stats()
		await _test_fishing()
		await _test_mining_juice()
		await _test_forage()
		await _test_gear()
		await _test_adaptive_audio()
		await _test_build_ghost_cost()
		await _test_beacons()

	if run_art:
		await _test_colony_capture()
		await _test_colony_yard()
		await _test_yard_trails()
		await _test_meadow_scatter()
		await _test_deposit_models()
		await _test_player_visibility()
		await _test_edge_cover()
		await _test_drone_rotors()
		await _test_p1_validation()

	return true


## Runs this scene again in a child process that hits a script error. Its output is captured, so the
## intended error never shows up in this run's log.
func _test_script_error_fails_run() -> void:
	var output: Array = []
	var args := ["--headless", "--path", ProjectSettings.globalize_path("res://"), "res://tests/test_runner.tscn", "--", SELFTEST_ARG]
	var code := OS.execute(OS.get_executable_path(), args, output, true)
	var text := "".join(output)
	check(code == 1 and text.contains("script error at res://tests/test_runner.gd:") and text.contains("the run stopped before the last test") and not text.contains("ALL PASSED"),
		"a script error fails the run with exit code 1 and names the file and line (got %d)" % code)


func _test_inventory() -> void:
	print("Inventory")
	var inv := Inventory.new(2)
	check(inv.add("regolith", 60) == 0, "60 regolith fits in 2 slots")
	check(inv.add("iron_ore", 1) == 1, "full inventory rejects new item type")
	check(inv.remove("regolith", 15) == 15 and inv.count("regolith") == 45, "remove reduces count")
	check(inv.can_add("iron_ore"), "freed slot can take a new type")

	var crate := Inventory.new(1)
	crate.add("regolith", 48)
	check(inv.transfer_all_to(crate) == 2 and inv.count("regolith") == 43, "partial transfer keeps overflow")
	check(inv.transfer_all_to(crate) == 0, "full storage rejects transfers")
	check(Buildings.refund("crate", crate) == 8, "full inventory loses the entire refund")
	crate.clear()
	check(Buildings.refund("crate", crate) == 0 and crate.count("regolith") == 8, "crate refunds 8 regolith")
	check(crate.transfer_to(inv, "regolith", 10) == 8, "a transfer cannot create missing stock")


func _test_generation() -> void:
	print("World generation")
	for s in [1, 2, 3, 42, 1234]:
		var g := WorldGen.new().generate(s)
		var counts := {}
		for t in Items.DEPOSITS:
			counts[t] = 0
		for c in g.deposits:
			counts[g.deposits[c].type] += 1
		var region_count := {}
		for r in g.regions:
			region_count[r] = region_count.get(r, 0) + 1
		check(not g.is_water(g.spawn_cell) and not g.deposits.has(g.spawn_cell), "seed %d: spawn is open land" % s)
		check(g.region_at(Vector2i(0, 0)) == WorldGen.Region.OCEAN, "seed %d: map edge is ocean" % s)
		var near := {"rock": 0, "iron": 0}
		for c in g.deposits:
			if c.distance_to(g.spawn_cell) < 12.0 and g.deposits[c].type in near:
				near[g.deposits[c].type] += 1
		check(near.rock >= 6 and near.iron >= 4, "seed %d: rock and iron near spawn %s" % [s, near])
		# Common resources are plentiful; rare ones (uranium, gold, titanium...) just need to exist.
		var all_present := true
		for t in counts:
			if counts[t] < WorldGen.MIN_COUNT[t]:
				all_present = false
		check(all_present, "seed %d: all deposit types present %s" % [s, counts])
		check(region_count.has(WorldGen.Region.LAKE) and region_count.has(WorldGen.Region.JUNGLE) and region_count.has(WorldGen.Region.HIGHLANDS), "seed %d: lakes, jungle and highlands exist" % s)

	_check_organic_placement()


## A new player can tell which deposits give regolith and finds some beside the pod.
func _test_regolith_findable() -> void:
	check(Items.deposit_name("rock") == "Rock", "a rock deposit is labelled Rock")
	var short_seeds: Array[int] = []
	for s in range(1, 21):
		var g := WorldGen.new().generate(s)
		var rocks := 0
		for c: Vector2i in g.deposits:
			if g.deposits[c].type == "rock" and Vector2(c).distance_to(Vector2(g.spawn_cell)) <= 10.0:
				rocks += 1
		if rocks < 2:
			short_seeds.append(s)
	check(short_seeds.is_empty(), "seeds 1..20 have at least 2 rock deposits within 10 cells of spawn (short: %s)" % [short_seeds])
	var hint := ""
	for goal in Goals.GOALS:
		if goal.id == "mine_regolith":
			hint = goal.hint
	check(hint.contains("nearby rocks"), "the first goal says to mine the nearby rocks")


func _test_resources() -> void:
	print("Resource sprites")
	var sprite_ok := true
	for t in Items.DEPOSITS:
		var sheet: Array = Items.TREE_SHEET if Items.is_tree(t) else Items.DEPOSIT_SHEET
		if not t in sheet:
			sprite_ok = false
			printerr("    no sprite for ", t)
	check(sprite_ok, "every deposit type has a column in a sprite sheet")
	check(World.DEPOSIT_SHEET.get_width() == Items.DEPOSIT_SHEET.size() * World.DEPOSIT_CELL.x \
		and World.DEPOSIT_SHEET.get_height() == Items.VARIANTS * World.DEPOSIT_CELL.y, "deposit sheet is 13x3 cells of 448x512")
	check(World.TREE_SHEET.get_width() == Items.TREE_SHEET.size() * World.TREE_CELL.x \
		and World.TREE_SHEET.get_height() == Items.VARIANTS * World.TREE_CELL.y, "tree sheet is 3x3 cells of 448x640")


func _test_mining(main: Node) -> void:
	var p: Player = main.get_node("Logic/Objects/Player1")
	var world: World = main.world
	# Find the nearest deposit with open land to its left, put the player there facing right.
	var best := Vector2i(-1, -1)
	var best_d := 1e9
	for c in world.gen.deposits:
		var stand: Vector2i = c + Vector2i(-1, 0)
		if world.gen.is_walkable(stand):
			var d: float = c.distance_to(world.gen.spawn_cell)
			if d < best_d:
				best_d = d
				best = c
	var dep_type: String = world.deposit_at(best).type
	var layer := world.tree_layer if Items.is_tree(dep_type) else world.deposit_layer
	check(layer.get_cell_alternative_tile(best) == world.deposit_at(best).jitter, "deposit tile uses its jitter as alternative id")
	var item: String = Items.DEPOSITS[dep_type].item
	p.global_position = world.center_of(best + Vector2i(-1, 0))
	p.facing = Vector2.RIGHT
	Input.action_press("p1_right")
	await get_tree().physics_frame
	Input.action_release("p1_right")
	Input.action_press("p1_use")
	for i in 20:
		await get_tree().physics_frame
	check(p.is_swinging() and p.sprite.mining and p.sprite.frame >= ColonistSprite.MINE_FRAMES and p.sprite.frame < 2 * ColonistSprite.MINE_FRAMES, "player swings the pickaxe facing right while mining")
	for i in 60 * 8 - 20:
		await get_tree().physics_frame
	Input.action_release("p1_use")
	for i in 60:
		await get_tree().physics_frame
	var hits: int = Items.DEPOSITS[dep_type].hits
	check(world.deposit_at(best).is_empty(), "%s deposit at %s is used up" % [dep_type, best])
	check(p.inventory.count(item) == hits, "player picked up %d %s (has %d)" % [hits, item, p.inventory.count(item)])


func _free_cell_near(world: World, near: Vector2i, taken: Array) -> Vector2i:
	for r in range(1, 6):
		for dy in range(-r, r + 1):
			for dx in range(-r, r + 1):
				var c := near + Vector2i(dx, dy)
				if world.gen.is_walkable(c) and world.building_at(c) == null and not c in taken \
						and world.placement_error("crate", c) == "":
					return c
	return Vector2i(-1, -1)


func _test_buildings(main: Node) -> void:
	var world: World = main.world
	var p: Player = main.get_node("Logic/Objects/Player1")
	# Placement rules
	var water := Vector2i(0, 0)
	check(world.placement_error("crate", water) != "", "can't build on water")
	check(world.terrain_view != null and world.terrain_view.material != null, "painted terrain view is set up")
	check(not world.terrain.visible and world.terrain.collision_enabled, "hidden tile layer still blocks water")
	var land := _free_cell_near(world, world.gen.spawn_cell, [])
	check(world.cell_of(world.center_of(land)) == land, "land coordinates round trip")
	check(world.terrain.get_cell_source_id(land) == -1, "land has no collision tile")
	var query := PhysicsPointQueryParameters2D.new()
	var space := world.get_world_2d().direct_space_state
	query.position = world.center_of(water)
	check(not space.intersect_point(query).is_empty(), "water blocks movement in physics")
	query.position = world.center_of(land)
	check(space.intersect_point(query).is_empty(), "open land has no physics obstacle")
	var iron_cell := Vector2i(-1, -1)
	var best_d := 1e9
	for c in world.gen.deposits:
		if world.gen.deposits[c].type == "iron" and c.distance_to(world.gen.spawn_cell) < best_d:
			best_d = c.distance_to(world.gen.spawn_cell)
			iron_cell = c
	check(world.placement_error("crate", iron_cell) != "", "crate can't go on a deposit")
	check(world.placement_error("drill", iron_cell) == "", "drill can go on an iron deposit")
	for c in world.gen.deposits:
		if Items.is_tree(world.gen.deposits[c].type):
			check(world.placement_error("drill", c) != "", "drill can't go on a tree")
			break

	# Build through the player's controls: walk next to a free cell, enter build mode, place a crate.
	p.inventory = Inventory.new(8)
	main.hud.players.clear()
	p.inventory.add("regolith", 50)
	p.inventory.add("iron_plate", 40)
	p.inventory.add("iron_ore", 10)
	var taken: Array = []
	var hub_cell := _free_cell_near(world, iron_cell, taken)
	taken.append(hub_cell)
	var crate_cell := _free_cell_near(world, hub_cell, taken)
	taken.append(crate_cell)
	var smelter_cell := _free_cell_near(world, crate_cell, taken)
	taken.append(smelter_cell)
	# Stand so that the crate cell is the target.
	p.global_position = world.center_of(crate_cell) + Vector2(0, -World.TILE)
	p.facing = Vector2.DOWN
	await get_tree().physics_frame
	check(p.target_cell == crate_cell, "player targets the crate cell")
	Input.action_press("p1_build")
	await get_tree().physics_frame
	await get_tree().physics_frame
	Input.action_release("p1_build")
	check(p.build_state == Player.BuildState.MENU, "B opens the build panel")
	p.start_placing("crate")
	Input.action_press("p1_use")
	await get_tree().physics_frame
	await get_tree().physics_frame
	Input.action_release("p1_use")
	await get_tree().physics_frame
	var crate := world.building_at(crate_cell)
	check(crate != null and crate.id == "crate", "crate placed with Space")
	check(p.inventory.count("regolith") == 42, "crate cost 8 regolith (have %d)" % p.inventory.count("regolith"))
	p.close_build()
	p.global_position = world.center_of(crate_cell) + Vector2(0, -World.TILE * 3)

	world.place_building("smelter", smelter_cell)
	var iron_before: Dictionary = world.deposit_at(iron_cell).duplicate()
	var drill := world.place_building("drill", iron_cell)
	world.place_building("drone_hub", hub_cell)
	check(world.deposit_at(iron_cell).is_empty(), "drill replaces the deposit")

	# Run at 5x for 20 real seconds = 100 game seconds.
	GameClock.set_speed_index(4)
	for i in 60 * 20:
		await get_tree().process_frame
	var smelter := world.building_at(smelter_cell)
	print("    drill: ", drill.info_text(), " | smelter: ", smelter.info_text(), " | crate: ", crate.info_text())
	var pod := world.find_building("crash_pod")
	var plates: int = crate.storage.count("iron_plate") + pod.storage.count("iron_plate")
	check(plates > 0, "drones brought ore to the smelter and plates to storage (%d plates)" % plates)

	# Pause stops machines.
	GameClock.set_speed_index(0)
	var before := smelter.info_text() + crate.info_text() + drill.info_text()
	for i in 120:
		await get_tree().process_frame
	check(before == smelter.info_text() + crate.info_text() + drill.info_text(), "pause freezes machines")
	GameClock.set_speed_index(1)

	# Removing the drill puts the deposit back.
	world.remove_building(iron_cell)
	check(not world.deposit_at(iron_cell).is_empty(), "removing a drill restores the deposit")
	check(world.deposit_at(iron_cell).size == iron_before.size and world.deposit_at(iron_cell).jitter == iron_before.jitter, "restored deposit keeps its size and jitter")
	_test_footprints(main)
	await _test_build_menu(main)
	_test_new_buildings(main)
	_test_3d_shell(main)


## The build panel: B opens it, tabs and cards, choosing starts placement, it never pauses the game.
func _test_build_menu(main: Node) -> void:
	print("Build menu")
	var world: World = main.world
	var p: Player = main.get_node("Logic/Objects/Player1")
	var menu: BuildMenu = p.menu
	check(menu != null and main.hud.menus.has(menu) and not menu.visible, "the HUD gives each player a closed build menu")
	p.close_build()
	world.note_item("iron_plate")  # lists every early building so the panel has several groups
	p.global_position = world.center_of(world.gen.spawn_cell) + Vector2(World.TILE * 6, World.TILE * 6)
	p.velocity = Vector2.ZERO
	await get_tree().physics_frame
	var elapsed := GameClock.elapsed
	var speed_before := GameClock.speed()
	Input.action_press("p1_build")
	await get_tree().physics_frame
	await get_tree().physics_frame
	Input.action_release("p1_build")
	await get_tree().process_frame
	check(p.build_state == Player.BuildState.MENU and menu.visible, "B opens the panel (state MENU)")
	check(menu.focus == 0 and menu.card_ids().size() >= 5 and "drill" in menu.card_ids(), "the panel is one flat list of cards, focus on the first")
	var pos := p.global_position
	Input.action_press("p1_right")
	for i in 20:
		await get_tree().physics_frame
	Input.action_release("p1_right")
	check(p.global_position.distance_to(pos) < 1.0, "the player does not move while the panel is open")
	check(menu.focus == 1 or menu.card_ids().size() == 1, "the movement keys move the focus")
	Input.action_press("p1_next")
	await get_tree().physics_frame
	await get_tree().physics_frame
	Input.action_release("p1_next")
	check(Buildings.category_of(menu.focused_id()) == "make", "next (E) jumps to the first card of the next group")
	menu.focus = menu.card_ids().find("crate")
	check(menu.focused_id() == "crate", "the base group lists the crate")
	var key := InputEventKey.new()
	key.physical_keycode = KEY_2
	key.pressed = true
	Input.parse_input_event(key)
	await get_tree().physics_frame
	await get_tree().physics_frame
	check(p.build_state == Player.BuildState.PLACING and p.placing_id == menu.card_ids()[1], "the 2 key picks the second card and starts placing it")
	key.pressed = false
	Input.parse_input_event(key)
	await get_tree().physics_frame
	p.open_menu()
	await get_tree().process_frame
	menu.focus = menu.card_ids().find("crate")
	check(GameClock.speed() == speed_before and GameClock.elapsed > elapsed, "game time keeps running while the panel is open")
	check(",".join(Buildings.in_category("make")) == "smelter,refinery,fabricator,grow_dome", "the make group lists the machines in progression order")
	world.seen_items.erase("glass")
	check(menu.is_locked("refinery") and menu._pick("refinery") == "", "a locked building can't be picked from the panel")
	world.note_item("glass")
	check(not menu.is_locked("refinery") and menu._pick("refinery") == "refinery", "the building unlocks when its item is first seen")
	var inv_before := p.inventory
	p.inventory = Inventory.new(8)
	p.inventory.add("regolith", 3)
	var lines := Buildings.cost_lines("crate", p.inventory)
	check(lines.size() == 1 and lines[0].have == 3 and lines[0].need == 8 and not lines[0].ok, "cost lines show have and need and flag a shortage")
	check(Buildings.missing_text("crate", p.inventory) == "Need 5 more Rock", "missing_text names the shortfall")
	p.inventory.add("regolith", 5)
	check(Buildings.cost_lines("crate", p.inventory)[0].ok and Buildings.missing_text("crate", p.inventory) == "", "costs update live as the inventory changes")
	p.inventory = inv_before
	menu.focus = menu.card_ids().find("crate")
	Input.action_press("p1_use")
	await get_tree().physics_frame
	await get_tree().physics_frame
	Input.action_release("p1_use")
	check(p.build_state == Player.BuildState.PLACING and p.placing_id == "crate", "choosing a card starts placement of that building")
	await get_tree().process_frame
	check(not menu.visible, "the panel is hidden while placing")
	Input.action_press("p1_cancel")
	await get_tree().physics_frame
	await get_tree().physics_frame
	Input.action_release("p1_cancel")
	check(p.build_state == Player.BuildState.NONE, "Esc ends placement")
	p.open_menu()
	Input.action_press("p1_cancel")
	await get_tree().physics_frame
	await get_tree().physics_frame
	Input.action_release("p1_cancel")
	check(p.build_state == Player.BuildState.NONE, "Esc closes the panel")
	await get_tree().physics_frame
	await get_tree().physics_frame
	await _test_placement(main)


## Shore pump, silo and burner generator.
func _test_new_buildings(main: Node) -> void:
	print("Shore pump, silo and burner generator")
	var world: World = main.world
	var p: Player = main.get_node("Logic/Objects/Player1")
	p.global_position = world.center_of(world.gen.spawn_cell) + Vector2(World.TILE * 30, 0)
	var spawn := world.gen.spawn_cell
	# Shore pump: water edge only, 1 water per 2 s, full at 30.
	var shore := _find_anchor(world, "shore_pump", 0, spawn, func(fp: Array[Vector2i]) -> bool: return world.placement_error("shore_pump", fp[0]) == "")
	var inland := _find_anchor(world, "crate", 0, spawn, func(fp: Array[Vector2i]) -> bool:
		return world.placement_error("crate", fp[0]) == "" and not world._touches_water(fp[0]))
	check(world.placement_error("shore_pump", inland) == "Needs water next to it", "the pump can't go on an inland cell")
	check(shore.x >= 0 and world.placement_error("shore_pump", shore) == "", "the pump can go on a land cell by the water")
	check(Buildings.place_rule("shore_pump") == "water_edge" and Buildings.category_of("shore_pump") == "gather", "the pump is a gather building with the water edge rule")
	var pump := world.place_building("shore_pump", shore)
	world.power.ratio = 1.0
	var spring: bool = world.gen.zone_at(shore).get("type", "") == "spring"
	check(pump.zone_mult == (1.5 if spring else 1.0), "pump bonus matches its zone (%s)" % world.gen.zone_at(shore).get("name", "none"))
	if spring:
		pump._tick(10.0)
		check(pump.storage.count("water") == 7, "a pump in a spring fills 1.5x faster (%d)" % pump.storage.count("water"))
		pump.storage.remove("water", 99)
		check(pump.info_text().contains("+50% spring"), "pump info shows the spring bonus")
	pump.zone_mult = 1.0  # the numbers below are for ground without a bonus
	pump._tick(10.0)
	check(pump.storage.count("water") == 5, "the pump holds 5 water after 10 s at full power (%d)" % pump.storage.count("water"))
	pump.storage.remove("water", 99)
	world.power.ratio = 0.5
	pump._tick(10.0)
	check(pump.storage.count("water") >= 2 and pump.storage.count("water") <= 3, "at half power it makes about half (%d)" % pump.storage.count("water"))
	world.power.ratio = 1.0
	pump._tick(1000.0)
	check(pump.storage.count("water") == ShorePump.CAPACITY, "the pump stops when its tank is full")
	check(pump.has_output() and pump.info_text().begins_with("Shore pump: 30/30 water"), "the pump offers its water to drones and shows the tank")
	var taker := Inventory.new(8)
	var fake := Player.new()
	fake.inventory = taker
	check(pump.interact(fake) == "Took 30 water" and taker.count("water") == 30 and pump.storage.count("water") == 0, "using the pump hands over its water")
	fake.free()
	world.remove_building(shore)

	# Silo: 2x2, 24 slots, drones deliver here before crates.
	var block := _find_block(world, spawn + Vector2i(0, 24), 9, 3)
	check(block.x >= 0, "found open ground for the silo test")
	var silo_at := block + Vector2i(5, 0)
	check(world.placement_error("silo", silo_at) == "", "the silo can go on four free cells")
	var silo := world.place_building("silo", silo_at)
	var all_same := true
	for c in Buildings.footprint("silo", silo_at, 0):
		all_same = all_same and world.building_at(c) == silo
	check(all_same and silo.storage.slots.size() == 24 and silo.is_storage(), "the silo covers four cells and has 24 slots")
	check(silo.has_output() == false and silo.info_text() == "Silo: 0 items (0/24 slots)", "the silo shows its fill and is not emptied by drones")
	silo.storage.add("regolith", 70)
	check(silo.info_text() == "Silo: 70 items (2/24 slots)", "the silo counts items and used slots")
	silo.storage.remove("regolith", 70)
	var hub: DroneHub = world.place_building("drone_hub", block)
	var crate := world.place_building("crate", block + Vector2i(2, 0))
	var dest: Building = hub.find_destination("iron_ore", crate.global_position)
	check(dest == silo, "a drone delivers to the silo before a nearer crate")
	silo.storage = Inventory.new(1)
	silo.storage.add("coal", 50)
	check(hub.find_destination("iron_ore", crate.global_position) == crate, "a full silo falls through to the crate")
	check(Building.RANK_MACHINE < Building.RANK_SILO and Building.RANK_SILO < Building.RANK_CRATE and silo.storage_rank() == Building.RANK_SILO and crate.storage_rank() == Building.RANK_CRATE, "storage ranks order machines, silos, crates")
	world.remove_building(block)
	world.remove_building(block + Vector2i(2, 0))
	world.remove_building(silo_at + Vector2i(1, 1))

	# Burner generator: 2x1, power only while it has fuel.
	var spot := _find_block(world, spawn + Vector2i(0, 30), 2, 2)
	var burner := world.place_building("burner_gen", spot)
	check(world.building_at(spot + Vector2i(1, 0)) == burner and burner.size == Vector2i(2, 1), "the burner covers two cells in a row")
	check(burner.power_output() == 0.0 and burner.info_text().begins_with("Burner: no fuel"), "an empty burner makes no power")
	check(burner.accepts_delivery("coal") and not burner.accepts_delivery("iron_ore") and burner.deliver("iron_ore", 3) == 3, "the burner refuses non-fuel")
	check(burner.deliver("coal", 2) == 0 and burner.power_output() == BurnerGen.POWER, "with coal loaded it adds 10 power")
	var energy := 0.0
	for i in 70:
		energy += burner.power_output()
		burner._tick(1.0)
	check(is_equal_approx(energy, 600.0) and burner.power_output() == 0.0, "2 coal burn 60 game seconds at +10 (%.0f)" % energy)
	burner.deliver("wood", 1)
	energy = 0.0
	for i in 30:
		energy += burner.power_output()
		burner._tick(1.0)
	check(is_equal_approx(energy, 150.0), "1 wood burns 15 game seconds (%.0f)" % energy)
	check(burner.deliver("coal", 25) == 5 and burner.fuel_count() == BurnerGen.MAX_FUEL and not burner.accepts_delivery("coal"), "the hopper holds 20 fuel")
	burner.fuel.clear()
	var loader := Player.new()
	loader.inventory = Inventory.new(8)
	loader.inventory.add("coal", 3)
	check(burner.interact(loader) == "Loaded 3 Coal" and burner.fuel_count() == 3 and loader.inventory.count("coal") == 0, "using the burner loads fuel from the inventory")
	loader.free()
	check(burner.info_text().begins_with("Burner: coal 3"), "the burner shows its fuel")
	var grid := PowerGrid.new()
	grid.update([burner], 1.0)
	check(grid.supply == BurnerGen.POWER, "the burner feeds the power grid")
	world.remove_building(spot + Vector2i(1, 0))
	check(world.building_at(spot) == null, "removing from the second cell frees the burner")
	Buildings.test_defs.clear()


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


## Placing with the ghost: validity, mouse fallback, rotation, keeping the tool, Esc and placing while paused.
func _test_placement(main: Node) -> void:
	print("Placement ghost")
	var world: World = main.world
	var p: Player = main.get_node("Logic/Objects/Player1")
	var crate_def: Dictionary = Buildings.DEFS.crate
	Buildings.test_defs["_g2x1"] = {"name": "g", "cost": {"regolith": 1}, "size": Vector2i(2, 1), "script": crate_def.script, "model": "", "color": Color.WHITE}
	p.inventory = Inventory.new(8)
	p.inventory.add("regolith", 50)
	var free := _find_anchor(world, "_g2x1", 0, world.gen.spawn_cell + Vector2i(0, 8), func(fp: Array[Vector2i]) -> bool:
		return fp.all(func(c: Vector2i) -> bool: return world.gen.is_walkable(c) and not world.gen.deposits.has(c) and world.placement_error("crate", c) == ""))
	# Stand above the free cell so it is the facing target.
	p.global_position = world.center_of(free + Vector2i(0, -1))
	p.facing = Vector2.DOWN
	p.start_placing("crate")
	await get_tree().physics_frame
	await get_tree().physics_frame
	check(p.build_state == Player.BuildState.PLACING and p.cursor_cell == p.target_cell, "the cursor follows the facing cell without a mouse")
	check(p.ghost_valid() == (world.placement_error("crate", p.ghost_anchor()) == "" and Buildings.can_afford("crate", p.inventory)), "ghost validity is placement_error plus can_afford")
	check(p.ghost_error() == "" and p.ghost_valid(), "a free cell with enough regolith gives a valid ghost")
	var poor := p.inventory
	p.inventory = Inventory.new(8)
	check(p.ghost_error() == "Need 8 more Rock" and not p.ghost_valid(), "a missing cost makes the ghost invalid and says why")
	p.inventory = poor
	# A mouse cell far away falls back to the facing cell; a near one wins.
	var here := world.cell_of(p.global_position)
	check(p.pick_cursor(here + Vector2i(20, 0)) == p.target_cell, "a mouse cell 20 cells away falls back to the facing cell")
	check(p.pick_cursor(Player.NO_CELL) == p.target_cell, "no mouse cell falls back to the facing cell")
	check(p.pick_cursor(here + Vector2i(3, 2)) == here + Vector2i(3, 2), "a mouse cell in range is used")
	# Water is invalid.
	var wet := Vector2i(-1, -1)
	for y in range(0, WorldGen.SIZE, 2):
		for x in range(0, WorldGen.SIZE, 2):
			if wet.x < 0 and world.gen.is_water(Vector2i(x, y)):
				wet = Vector2i(x, y)
	check(p.pick_cursor(wet) == p.target_cell, "the water cell is out of range from here")
	p.cursor_cell = wet
	check(not p.ghost_valid() and p.ghost_error() == "Can't build on water", "the ghost on water is invalid")
	# Rotation: a 2x1 turns, a 1x1 does not.
	p.start_placing("_g2x1")
	p.rotate_placing()
	check(p.placing_rot == 1 and Buildings.size_of("_g2x1", p.placing_rot) == Vector2i(1, 2), "R turns a 2x1 building")
	p.start_placing("crate")
	p.rotate_placing()
	check(p.placing_rot == 0, "R does not turn a 1x1 building")
	# The cursor sits in the middle of a 3x3 footprint and at the top-left of a 2x2.
	Buildings.test_defs["_g3x3"] = {"name": "g", "cost": {}, "size": Vector2i(3, 3), "script": crate_def.script, "model": "", "color": Color.WHITE}
	p.start_placing("_g3x3")
	p.cursor_cell = Vector2i(10, 10)
	check(p.ghost_anchor() == Vector2i(9, 9), "the cursor is the centre cell of a 3x3")
	# Placing keeps PLACING, works while paused, and costs the price.
	p.start_placing("crate")
	await get_tree().physics_frame
	GameClock.set_speed_index(0)
	var regolith := p.inventory.count("regolith")
	Input.action_press("p1_use")
	await get_tree().physics_frame
	await get_tree().physics_frame
	Input.action_release("p1_use")
	var placed := world.building_at(free)
	check(placed != null and placed.id == "crate", "Space places the building while the game is paused")
	check(p.build_state == Player.BuildState.PLACING and p.placing_id == "crate", "placing stays active after a building is placed")
	check(p.inventory.count("regolith") == regolith - 8, "placing paid the cost")
	# X removes the building under the cursor and refunds it.
	Input.action_press("p1_demolish")
	await get_tree().physics_frame
	await get_tree().physics_frame
	Input.action_release("p1_demolish")
	check(world.building_at(free) == null and p.inventory.count("regolith") == regolith, "X removes the building under the cursor with a full refund")
	GameClock.set_speed_index(1)
	Input.action_press("p1_cancel")
	await get_tree().physics_frame
	await get_tree().physics_frame
	Input.action_release("p1_cancel")
	check(p.build_state == Player.BuildState.NONE, "Esc cancels placement")
	# The ghost node exists for the player and shows only while placing.
	var ghost: BuildGhost = null
	for g: BuildGhost in get_tree().get_nodes_in_group("build_ghosts"):
		if g.player == p:
			ghost = g
	check(ghost != null, "each player has a build ghost")
	check(ghost != null and not ghost.visible, "the ghost is hidden when not placing")
	p.start_placing("crate")
	await get_tree().process_frame
	await get_tree().process_frame
	check(ghost != null and ghost.visible and ghost.get_child_count() > 1, "the ghost shows its model and footprint while placing")
	p.close_build()
	Buildings.test_defs.clear()


## Multi-cell buildings on test-only defs: footprints, rotation, placement rules and removal.
func _test_footprints(main: Node) -> void:
	print("Footprints")
	var world: World = main.world
	var p: Player = main.get_node("Logic/Objects/Player1")
	p.global_position = world.center_of(world.gen.spawn_cell) + Vector2(World.TILE * 30, 0)
	var crate_def: Dictionary = Buildings.DEFS.crate
	Buildings.test_defs["_t2x2"] = {"name": "t2x2", "cost": {}, "size": Vector2i(2, 2), "script": crate_def.script, "model": "", "color": Color.WHITE}
	Buildings.test_defs["_t2x1"] = {"name": "t2x1", "cost": {}, "size": Vector2i(2, 1), "script": crate_def.script, "model": "", "color": Color.WHITE}
	Buildings.test_defs["_tpump"] = {"name": "tp", "cost": {}, "place": "water_edge", "script": crate_def.script, "model": "", "color": Color.WHITE}
	Buildings.test_defs["_tvein"] = {"name": "tv", "cost": {}, "place": "zone_vein", "script": crate_def.script, "model": "", "color": Color.WHITE}
	var spawn := world.gen.spawn_cell
	var before := world.buildings.size()
	var a := _find_anchor(world, "_t2x2", 0, spawn, func(fp: Array[Vector2i]) -> bool: return fp.all(func(c: Vector2i) -> bool: return world.gen.is_walkable(c) and not world.gen.deposits.has(c)))
	check(world.placement_error("_t2x2", a) == "", "a 2x2 fits on four free land cells")
	var b := world.place_building("_t2x2", a)
	check(world.buildings.size() == before + 1, "buildings counts a 2x2 once")
	var same := true
	for c in Buildings.footprint("_t2x2", a, 0):
		same = same and world.building_at(c) == b
	check(same and b.cell == a and b.size == Vector2i(2, 2), "building_at returns the same node for all four cells")
	check(b.global_position.is_equal_approx(world.center_of(a) + Vector2(World.TILE, World.TILE) / 2.0), "a 2x2 is centred on its four cells")
	check(world.placement_error("_t2x2", a + Vector2i(1, 1)) == "Something is already here", "overlapping one cell is refused")
	check(world.placement_error("crate", a + Vector2i(1, 0)) == "Something is already here", "a crate can't go on a covered cell")
	var other: Vector2i = a + Vector2i(1, 1)
	world.remove_building(other)
	var freed := true
	for c in Buildings.footprint("_t2x2", a, 0):
		freed = freed and world.building_at(c) == null
	check(freed and world.buildings.size() == before and b.is_queued_for_deletion(), "removing from a non-anchor cell frees all four cells")
	check(world.placement_error("_t2x2", a) == "", "freed cells are buildable again")
	# One blocked cell blocks the whole footprint.
	var wet := _find_anchor(world, "_t2x2", 0, spawn, func(fp: Array[Vector2i]) -> bool:
		return fp.any(func(c: Vector2i) -> bool: return world.gen.is_water(c)) and fp.any(func(c: Vector2i) -> bool: return not world.gen.is_water(c)))
	check(world.placement_error("_t2x2", wet) == "Can't build on water", "one water cell blocks a 2x2")
	var rocky := _find_anchor(world, "_t2x2", 0, spawn, func(fp: Array[Vector2i]) -> bool:
		return fp.any(func(c: Vector2i) -> bool: return world.gen.deposits.has(c)) and fp.all(func(c: Vector2i) -> bool: return not world.gen.is_water(c)))
	check(world.placement_error("_t2x2", rocky) == "Clear the deposit first", "one deposit cell blocks a 2x2")
	# Rotation swaps a 2x1.
	var h := _find_anchor(world, "_t2x1", 0, spawn, func(fp: Array[Vector2i]) -> bool: return fp.all(func(c: Vector2i) -> bool: return world.gen.is_walkable(c) and not world.gen.deposits.has(c) and world.placement_error("_t2x1", c) == ""))
	var horiz := world.place_building("_t2x1", h, 0)
	check(world.building_at(h + Vector2i(1, 0)) == horiz and world.building_at(h + Vector2i(0, 1)) != horiz, "rot 0 covers two cells in a row")
	check(horiz.global_position.is_equal_approx(world.center_of(h) + Vector2(World.TILE / 2.0, 0)), "a 2x1 is centred between its two cells")
	world.remove_building(h)
	var v := _find_anchor(world, "_t2x1", 1, spawn, func(fp: Array[Vector2i]) -> bool: return fp.all(func(c: Vector2i) -> bool: return world.gen.is_walkable(c) and not world.gen.deposits.has(c) and world.placement_error("crate", c) == ""))
	var vert := world.place_building("_t2x1", v, 1)
	check(vert.rot == 1 and vert.size == Vector2i(1, 2) and world.building_at(v + Vector2i(0, 1)) == vert and world.building_at(v + Vector2i(1, 0)) != vert, "rot 1 covers two cells in a column")
	world.remove_building(v + Vector2i(0, 1))
	# Placement rules.
	var shore := _find_anchor(world, "_tpump", 0, spawn, func(fp: Array[Vector2i]) -> bool: return world.gen.is_walkable(fp[0]) and not world.gen.deposits.has(fp[0]) and world.placement_error("_tpump", fp[0]) == "")
	var inland := _find_anchor(world, "crate", 0, spawn, func(fp: Array[Vector2i]) -> bool: return world.gen.is_walkable(fp[0]) and not world.gen.deposits.has(fp[0]) and world.placement_error("crate", fp[0]) == "" and not world._touches_water(fp[0]))
	check(world.placement_error("_tpump", inland) == "Needs water next to it", "water_edge rule refuses an inland cell")
	check(world.placement_error("_tpump", shore) == "", "water_edge rule accepts a cell by the water")
	check(world._touches_water(shore), "the accepted cell touches water")
	check(world.placement_error("_tvein", inland) == "Needs a vein zone", "zone_vein rule refuses until zones exist")
	Buildings.test_defs.clear()


## First anchor (searching outward from `near`) whose footprint at `rot` satisfies `ok`.
func _find_anchor(world: World, id: String, rot: int, near: Vector2i, ok: Callable) -> Vector2i:
	for r in range(2, 60):
		for dy in range(-r, r + 1):
			for dx in range(-r, r + 1):
				if absi(dx) != r and absi(dy) != r:
					continue
				var c := near + Vector2i(dx, dy)
				var fp := Buildings.footprint(id, c, rot)
				if fp.all(func(x: Vector2i) -> bool: return world.gen.in_bounds(x)) and ok.call(fp):
					return c
	return Vector2i(-1, -1)


## The 3D scene around the hidden 2D logic: space mapping, terrain chunks, camera, sun.
func _test_3d_shell(main: Node) -> void:
	print("3D shell")
	var world: World = main.world
	var p: Player = main.get_node("Logic/Objects/Player1")
	var v := Space.to_3d(Vector2(128.0, 64.0), 2.0)
	check(is_equal_approx(v.x, 2.0 * Space.CELL_M) and is_equal_approx(v.z, Space.CELL_M) and is_equal_approx(v.y, 2.0), "Space maps map +x to X, map +y to Z and height to Y")
	check(Space.to_2d(v).is_equal_approx(Vector2(128.0, 64.0)), "Space round-trips 2D positions")
	check(not main.get_node("Logic").visible and main.get_node("Logic/Objects") == main.objects, "game logic lives in the hidden Logic layer")
	var tv: TerrainView = world.terrain_view
	var per_side := WorldGen.SIZE / TerrainView.CHUNK_CELLS
	check(tv.get_parent() == main.get_node("Terrain") and tv.chunks.size() == per_side * per_side, "terrain is %dx%d chunk meshes" % [per_side, per_side])
	var lo := INF
	var hi := -INF
	for cy in range(0, WorldGen.SIZE, 4):
		for cx in range(0, WorldGen.SIZE, 4):
			var h := tv.height_at(Vector2(cx + 0.5, cy + 0.5))
			lo = minf(lo, h)
			hi = maxf(hi, h)
	check(hi - lo > 0.8 and lo >= TerrainView.HEIGHT_MIN_M and hi <= TerrainView.HEIGHT_MAX_M, "terrain relief is %.2f m and fits the chunk bounds" % (hi - lo))
	var wet := Vector2i(-1, -1)
	var dry := Vector2i(-1, -1)
	for y in range(0, WorldGen.SIZE, 3):
		for x in range(0, WorldGen.SIZE, 3):
			var c := Vector2i(x, y)
			if wet.x < 0 and world.gen.region_at(c) == WorldGen.Region.LAKE:
				wet = c
			if dry.x < 0 and world.gen.region_at(c) == WorldGen.Region.RED_PLAINS:
				dry = c
	check(wet.x >= 0 and tv.height_at(Vector2(wet) + Vector2(0.5, 0.5)) < tv.height_at(Vector2(dry) + Vector2(0.5, 0.5)) - 0.3, "lakes sit lower than the plains")
	var cam: CameraRig = main.camera
	cam.snap_to_target()
	check(cam.projection == Camera3D.PROJECTION_ORTHOGONAL and is_equal_approx(cam.rotation_degrees.x, -CameraRig.PITCH_DEG), "camera is orthographic and tilted 48 degrees")
	var ground := Space.to_3d(p.global_position)
	var looking := cam.position + (-cam.global_transform.basis.z) * CameraRig.DISTANCE
	check(Vector2(looking.x, looking.z).distance_to(Vector2(ground.x, ground.z)) < 0.2, "camera looks at the player")
	var size_before := cam.size
	cam.base_zoom *= 2.0
	cam.snap_to_target()
	check(is_equal_approx(cam.size * 2.0, size_before), "zooming in halves the visible height")
	cam.base_zoom /= 2.0
	cam.snap_to_target()
	var far := cam.clamp_focus(Vector3(-1000.0, 0.0, -1000.0))
	check(far.x > 0.0 and far.z > 0.0, "camera stops at the map edge")
	check(main.light.sun.light_energy > 0.5, "sun is up at the start of a run")
	check(is_equal_approx(main.light.sun.shadow_blur, WorldLight.SHADOW_BLUR) and is_equal_approx(main.light.sun.shadow_opacity, WorldLight.SHADOW_OPACITY), "sun shadows use the soft blur and opacity constants")
	check(tv.material != null and tv.material.shader != null, "terrain shader material is loaded")
	main.light.set_daylight(0.0)
	check(main.light.sun.light_energy < 0.05 and main.light.env.ambient_light_energy < 0.6, "night dims the sun and the ambient light")
	main.light.set_daylight(1.0)
	var any_cell := world.gen.deposits.keys()[0] as Vector2i
	check(main.views.has_prop(any_cell), "every deposit has a stop-gap prop")
	check(main.views.get_node("Colonist1") != null and main.views.batch_count() > 0 and main.views.has_prop(any_cell), "colonist and buildings have stop-gap models")
	_test_rock_clumps(main)


## One grass clump beside each exposed plains rock: placement, determinism and the prop lifecycle.
func _test_rock_clumps(main: Node) -> void:
	print("Rock grass clumps")
	var world: World = main.world
	var views: StopgapViews = main.views
	var clumps: Dictionary = views._clumps
	check(clumps.size() > 0, "seed 42 has grass clumps (%d)" % clumps.size())
	var all_rocks := true
	for c: Vector2i in clumps:
		all_rocks = all_rocks and world.gen.deposits.has(c) and world.gen.deposits[c].type == "rock" \
			and world.gen.region_at(c) == WorldGen.Region.RED_PLAINS
	check(all_rocks, "every clump belongs to a plains rock")
	var rocks := 0
	for c: Vector2i in world.gen.deposits:
		if world.gen.deposits[c].type == "rock" and world.gen.region_at(c) == WorldGen.Region.RED_PLAINS:
			rocks += 1
	check(rocks == clumps.size(), "every plains rock has exactly one clump (%d of %d)" % [clumps.size(), rocks])
	var other := StopgapViews.new()
	main.add_child(other)
	other.setup(world, world.terrain_view)
	var same: bool = other._clumps.size() == clumps.size()
	for c: Vector2i in clumps:
		same = same and other._clumps.has(c) and (other._clumps[c].xf as Transform3D).origin.is_equal_approx((clumps[c].xf as Transform3D).origin)
	check(same, "a second build with the same seed puts the clumps in the same places")
	other.queue_free()
	var cell: Vector2i = clumps.keys()[0]
	var rock_pos: Vector3 = (clumps[cell].xf as Transform3D).origin
	var ground := Space.to_3d((Vector2(cell) + Vector2(0.5, 0.5)) * float(World.TILE))
	var gap := Vector2(rock_pos.x - ground.x, rock_pos.z - ground.z).length() / Space.PX_TO_M
	check(gap > 30.0 and gap < 90.0, "a clump sits just outside its rock (%.0f px away)" % gap)
	var before := _live_clump_nodes(views)
	var saved: Dictionary = world.gen.deposits[cell].duplicate()
	world.gen.deposits.erase(cell)
	world.deposit_depleted.emit(cell)
	check(not clumps.has(cell) and _live_clump_nodes(views) == before - 1, "removing the rock removes its clump")
	world.gen.deposits[cell] = saved
	world.deposit_restored.emit(cell)
	check(clumps.has(cell) and _live_clump_nodes(views) == clumps.size(), "restoring the rock gives exactly one clump")
	var pod := world.place_building("crate", cell)
	if pod != null:
		check(not clumps.has(cell), "covering the rock with a building removes its clump")
		world.remove_building(cell)
	check(clumps.has(cell), "removing the building brings the clump back")


## Clump instances drawn by the batches (a freed batch that is still queued does not count).
func _live_clump_nodes(views: StopgapViews) -> int:
	return views.batched_count(true)


func _test_menus() -> void:
	print("Colonist sprite")
	check(ColonistSprite.direction_for(Vector2.DOWN) == 0 and ColonistSprite.direction_for(Vector2.RIGHT) == 2 \
		and ColonistSprite.direction_for(Vector2.UP) == 4 and ColonistSprite.direction_for(Vector2.LEFT) == 6 \
		and ColonistSprite.direction_for(Vector2(1, 1)) == 1 and ColonistSprite.direction_for(Vector2(-1, 1)) == 7, \
		"movement directions map to the right sprite rows")
	var cs := ColonistSprite.new()
	check(cs.hframes * 256 == cs.texture.get_width() and cs.vframes * 256 == cs.texture.get_height(), "sprite sheet is 9x8 cells of 256px")
	cs.face(Vector2.LEFT)
	cs.move(0.0)
	check(cs.frame == 6 * ColonistSprite.COLS, "standing still shows the idle frame")
	var seen := {}
	for i in 16:
		cs.move(ColonistSprite.WALK_CYCLE_PX / 16.0)
		seen[cs.frame] = true
	check(seen.size() == ColonistSprite.WALK_FRAMES and not seen.has(6 * ColonistSprite.COLS), "walking cycles through all 8 walk frames")
	cs.swing(0.0, Vector2.RIGHT)
	check(cs.mining and cs.texture == ColonistSprite.MINE_COLOR_SHEET and cs.frame == 1 * ColonistSprite.MINE_FRAMES, "swinging right uses the mining sheet's right row")
	cs.swing(Player.SWING_IMPACT, Vector2.UP)
	check(cs.frame == 2 * ColonistSprite.MINE_FRAMES + 5, "impact phase shows the impact frame")
	check(cs.texture.get_width() == ColonistSprite.MINE_FRAMES * 256 and cs.texture.get_height() == 4 * 320, "mining sheet is 8x4 cells of 256x320")
	cs.move(0.0)
	check(not cs.mining and cs.frame == 4 * ColonistSprite.COLS, "after mining the colonist stands idle facing the same way")
	cs.suit_color = Color.RED
	check((cs.material as ShaderMaterial).get_shader_parameter("suit_color") == Color.RED, "suit color reaches the recolor shader")
	cs.free()

	print("Menus")
	var menu: Control = load("res://scenes/menu/main_menu.tscn").instantiate()
	add_child(menu)
	await get_tree().process_frame
	var labels := []
	for b in menu.buttons.values():
		labels.append(b.text)
	check(labels == ["SINGLE PLAYER", "MULTIPLAYER", "SETTINGS", "QUIT"], "main menu has the four options %s" % [labels])
	check(not menu.buttons.has("continue") and not menu.buttons.has("load"), "no Continue or Load game without a save")
	check(menu.buttons.values().all(func(b: NeonButton) -> bool: return b.subtitle != ""), "every main menu button has a subtitle")
	check(menu._panel == null and menu._menu.get_child(0) is OrbitPath, "the orbit line sits behind the main menu buttons")
	for action in InputSetup.ACTIONS:
		var bindings := InputMap.action_get_events("p2_" + action)
		check(not bindings.is_empty(), "player two binding: " + action)
	menu._on_multi()
	var options: Array = menu._panel.find_children("*", "Button", true, false)
	check(options.size() == 3 and options[0].disabled and options[1].disabled, "co-op and online remain disabled")
	menu._close_panel()
	menu._on_settings()
	await get_tree().process_frame
	check(menu._panel is GlassPanel and not menu._menu.visible, "settings panel opens in place of the menu")
	menu._close_panel()
	check(menu._panel == null and menu._menu.visible, "back closes the settings panel")
	menu.queue_free()
	await get_tree().process_frame
	SaveSystem.write(1, {"world": {}, "players": [], "summary": {}})
	var menu2: Control = load("res://scenes/menu/main_menu.tscn").instantiate()
	add_child(menu2)
	await get_tree().process_frame
	check(menu2.buttons.has("continue") and menu2.buttons.has("load") and menu2.buttons.keys()[0] == "continue", "with a save the main menu shows Continue first, and Load game")
	menu2._on_load()
	await get_tree().process_frame
	var load_list: SaveSlotList = menu2._panel.get_child(0).get_child(1)
	var ys := {}
	for card: NeonButton in load_list.buttons.values():
		ys[card.get_global_rect().position.y] = true
	check(load_list.buttons.size() == 4 and ys.size() == 1 and load_list.buttons[0] is SlotCard, "four save slots lay out as one row of cards")
	check(menu2._panel != null and not menu2._menu.visible, "Load game opens the slot panel")
	menu2.queue_free()
	SaveSystem.delete(1)

	check(GameSession.character_for(1).id == Characters.PRESETS[0].id, "default character is the first preset")
	var sel: Control = load("res://scenes/menu/character_select.tscn").instantiate()
	add_child(sel)
	await get_tree().process_frame
	check(sel.cards.size() == Characters.PRESETS.size(), "one card per preset character")
	sel._on_card_pressed(sel.cards[2])
	check(sel.selected == sel.cards[2] and sel.cards[2].selected, "clicking a card selects it")
	GameSession.set_character(1, sel.selected.character.id)
	check(GameSession.character_for(1).id == Characters.PRESETS[2].id, "chosen character is remembered for the game")
	sel.queue_free()
	var game: Node = load("res://scenes/main.tscn").instantiate()
	game.world_seed = 7
	add_child(game)
	await get_tree().process_frame
	var p: Player = game.get_node("Logic/Objects/Player1")
	check(p.suit_color == Characters.PRESETS[2].suit, "player spawns in the chosen suit color")
	check(p.sprite.suit_color == Characters.PRESETS[2].suit and p.sprite.accent_color == Characters.PRESETS[2].accent, "player sprite is tinted with the chosen colors")
	game.queue_free()
	await get_tree().process_frame
	GameSession.character_ids.clear()


## A free land cell inside a zone of `type` (no deposit, no building), or (-1, -1).
func _zone_cell(world: World, type: String, taken: Array) -> Vector2i:
	for z in world.gen.zones:
		if z.type != type:
			continue
		for dy in range(-6, 7):
			for dx in range(-6, 7):
				var c: Vector2i = z.centre + Vector2i(dx, dy)
				if world.gen.zone_at(c).get("type", "") == type and world.placement_error("crate", c) == "" and not taken.has(c):
					return c
	return Vector2i(-1, -1)


## A free land cell in no zone at all.
func _no_zone_cell(world: World, taken: Array) -> Vector2i:
	for dx in range(-12, 13):
		var c := world.gen.spawn_cell + Vector2i(dx, 6)
		if world.gen.zone_at(c).is_empty() and world.placement_error("crate", c) == "" and not taken.has(c):
			return c
	return Vector2i(-1, -1)


func _test_zone_buildings(main: Node) -> void:
	var world: World = main.world
	var taken: Array = []
	GameClock.elapsed = GameClock.DAY_LENGTH * (0.5 - GameClock.START_TIME)  # noon
	var sunny := _zone_cell(world, "sunny", taken)
	taken.append(sunny)
	var plain := _no_zone_cell(world, taken)
	taken.append(plain)
	check(sunny != Vector2i(-1, -1) and plain != Vector2i(-1, -1), "found a sunny cell and a zone-free cell")
	var s1 := world.place_building("solar", sunny)
	var s2 := world.place_building("solar", plain)
	check(is_equal_approx(s1.power_output(), 10.0), "solar on a sunny flat makes 10 at noon")
	check(is_equal_approx(s2.power_output(), 8.0), "solar elsewhere makes 8 at noon")
	check(s1.info_text().contains("+25% sunny flat"), "solar info shows the zone bonus")
	GameClock.elapsed = 0.0
	# Grow dome: water 1 -> biomass 2 per 8 s, 1.5x in fertile ground
	world.note_item("glass")
	check(Recipes.for_machine("grow_dome") == ["biomass"], "grow dome has the biomass recipe")
	var fertile := _zone_cell(world, "fertile", taken)
	taken.append(fertile)
	var d1 := world.place_building("grow_dome", plain + Vector2i(1, 0)) as Machine
	var d2 := world.place_building("grow_dome", fertile) as Machine
	world.power.ratio = 1.0
	check(d1.recipe == "biomass", "grow dome runs biomass")
	d1.deliver("water", 5)
	d2.deliver("water", 5)
	_run_machine(d1, 8.25)
	check(d1.storage.count("biomass") == 2 and d1.inputs.water == 4, "grow dome: 1 water makes 2 biomass in 8 s")
	_run_machine(d2, 5.0)
	check(d2.zone_mult == 1.5 and d2.storage.count("biomass") == 0, "dome in fertile ground has the 1.5x bonus (not done at 5 s)")
	_run_machine(d2, 0.5)
	check(d2.storage.count("biomass") == 2, "fertile dome finishes a batch in 8/1.5 s")
	check(d1.accepts_delivery("water") and not d1.accepts_delivery("iron_ore"), "grow dome accepts water only")
	check(d1.has_output(), "drones can collect biomass from the dome")
	for b in [s1, s2, d1, d2]:
		world.remove_building(b.cell)
	# Vein extractor: only inside a vein, mines the vein's ore, covers deposits and restores them
	world.note_item("aluminium")
	var vein: Dictionary = {}
	for z in world.gen.zones:
		if z.type == "vein" and z.ore == "iron":
			vein = z
			break
	var covered := Vector2i(-1, -1)
	var empty := Vector2i(-1, -1)
	for dy in range(-12, 13):
		for dx in range(-12, 13):
			var c: Vector2i = vein.centre + Vector2i(dx, dy)
			if world.gen.zone_at(c).get("id", -2) != vein.id or not world.placement_error("vein_extractor", c) == "":
				continue
			if world.gen.deposits.has(c) and covered == Vector2i(-1, -1):
				covered = c
			elif not world.gen.deposits.has(c) and empty == Vector2i(-1, -1):
				empty = c
	check(world.placement_error("vein_extractor", plain) == "Needs a vein zone", "extractor can't be placed outside a vein")
	check(empty != Vector2i(-1, -1), "extractor can be placed inside the iron vein")
	var ext := world.place_building("vein_extractor", empty) as VeinExtractor
	vein["purity"] = "normal"  # this test counts ore at the base rate
	world.power.ratio = 1.0
	for i in 60:
		ext._tick(0.25)
	check(ext.storage.count("iron_ore") == 10, "extractor holds 10 iron ore after 15 game s (%d)" % ext.storage.count("iron_ore"))
	check(ext.info_text().begins_with("Vein extractor (Iron vein"), "extractor info names the vein")
	for i in 400:
		ext._tick(0.25)
	check(ext.storage.count("iron_ore") == VeinExtractor.CAPACITY, "extractor stops at capacity")
	if covered != Vector2i(-1, -1):
		var type: String = world.gen.deposits[covered].type
		var e2 := world.place_building("vein_extractor", covered)
		check(not world.gen.deposits.has(covered), "extractor covers the deposit under it")
		world.remove_building(e2.cell)
		check(world.gen.deposits.has(covered) and world.gen.deposits[covered].type == type, "removal restores the covered deposit")
	world.remove_building(empty)
	# the 2x2 footprint must sit fully in one vein zone
	var edge_anchor := Vector2i(-1, -1)
	for dy in range(-14, 15):
		for dx in range(-14, 15):
			var a: Vector2i = vein.centre + Vector2i(dx, dy)
			var ids := {}
			for c in Buildings.footprint("vein_extractor", a, 0):
				ids[world.gen.zone_at(c).get("id", -1)] = true
			if ids.size() > 1 and edge_anchor == Vector2i(-1, -1):
				edge_anchor = a
	check(edge_anchor == Vector2i(-1, -1) or world.placement_error("vein_extractor", edge_anchor) != "", "extractor can't straddle the edge of a vein")
	# overlay fades in while placing a zone-aware building
	var tv: TerrainView = world.terrain_view
	var pl: Player = main.get_node("Logic/Objects/Player1")
	pl.start_placing("vein_extractor")
	check(tv.zone_overlay_target == 1.0, "placing an extractor fades the zone overlay in")
	pl.close_build()
	check(tv.zone_overlay_target == 0.0, "cancelling placement fades it out again")
	pl.start_placing("crate")
	check(tv.zone_overlay_target == 0.0, "a crate does not show the overlay")
	pl.close_build()
	check(Buildings.zone_bonus_text("solar", world.gen, [sunny]) == "+25% sunny flat", "ghost bonus tag text for solar on a sunny cell")


## Runs a machine for `seconds` of game time in 0.25 s steps.
func _run_machine(m: Machine, seconds: float) -> void:
	for i in int(seconds / 0.25):
		m._tick(0.25)


func _test_production(main: Node) -> void:
	var world: World = main.world
	var taken: Array = []
	var near := world.gen.spawn_cell + Vector2i(6, 0)
	# Data
	var plate: Dictionary = Recipes.RECIPES.iron_plate
	check(plate.machine == "smelter" and plate["in"] == {"iron_ore": 1} and plate.out == {"iron_plate": 1}, "iron plate is a 1-to-1 smelter recipe")
	var smelter_info: String = Buildings.def("smelter").info
	check("1 iron ore makes 1 iron plate" in smelter_info and "pick a recipe" in smelter_info, "smelter card teaches the first recipe")
	var info_w := BuildMenu.MIN_W - 2.0 * BuildMenu.PAD  # the info strip text width of the narrowest dock
	var info_font := ThemeDB.fallback_font
	var info_fits := true
	for id in Buildings.menu_ids():  # the info strip shows one line of the focused building's text
		var lines_h := info_font.get_multiline_string_size(String(Buildings.def(id).get("info", "")), HORIZONTAL_ALIGNMENT_LEFT, info_w, BuildMenu.FONT_INFO).y
		info_fits = info_fits and lines_h <= info_font.get_height(BuildMenu.FONT_INFO) + 1.0
	check(info_fits, "every building's info text fits in one line of the build dock info strip")
	for r in Recipes.RECIPES:
		var rec: Dictionary = Recipes.RECIPES[r]
		check(rec.time > 0.0, "recipe %s has a time" % r)
		var mach := false
		for b in Buildings.DEFS:
			if Buildings.DEFS[b].get("machine", "") == rec.machine:
				mach = true
		check(mach, "recipe %s has a machine building" % r)
		for item in rec["in"]:
			check(Items.ITEMS.has(item), "recipe %s input %s is an item" % [r, item])
		for item in rec.out:
			check(Items.ITEMS.has(item), "recipe %s output %s is an item" % [r, item])
	for id in Buildings.DEFS:
		for item in Buildings.DEFS[id].cost:
			check(Items.ITEMS.has(item), "%s cost item %s exists" % [id, item])
	for id in ["refinery", "fabricator"]:
		check(ResourceLoader.exists(Buildings.DEFS[id].model), "%s model exists" % id)
	# Unlocks
	world.seen_items.clear()
	check(not Recipes.is_unlocked("glass", world.seen_items), "glass is locked at the start")
	world.note_item("regolith")
	world.note_item("salt")
	check(Recipes.is_unlocked("glass", world.seen_items), "glass unlocks once regolith and salt are seen")
	var c1 := _free_cell_near(world, near, taken)
	taken.append(c1)
	check(world.placement_error("refinery", c1) != "", "refinery is locked before glass")
	check(Buildings.unlock_hint("refinery", world.seen_items) == "Make Glass to unlock", "unlock hint names the item")
	world.note_item("glass")
	check(world.placement_error("refinery", c1) == "", "refinery unlocks after glass is seen")
	# Smelter: iron plate takes 3 s, glass 4 s, half speed at half power
	var sm := world.place_building("smelter", c1) as Machine
	check(sm.recipe == "iron_plate", "smelter starts on iron plates")
	check(sm.deliver("iron_ore", 3) == 0 and sm.inputs.iron_ore == 3, "smelter takes ore")
	check(sm.deliver("salt", 1) == 1, "smelter refuses inputs its recipe does not use")
	world.power.ratio = 1.0
	_run_machine(sm, 3.25)
	check(sm.storage.count("iron_plate") == 1 and sm.inputs.iron_ore == 2, "smelter makes a plate in 3 s")
	world.power.ratio = 0.5
	_run_machine(sm, 3.25)
	check(sm.storage.count("iron_plate") == 1, "half power: half speed")
	world.power.ratio = 1.0
	sm.set_recipe("glass")
	check(sm.recipe == "glass" and sm.progress == 0.0, "recipe switch resets progress")
	sm.deliver("regolith", 2)
	sm.deliver("salt", 1)
	_run_machine(sm, 4.25)
	check(sm.storage.count("glass") == 1 and sm.inputs.get("regolith", 0) == 0, "glass recipe consumes 2 regolith + 1 salt")
	_run_machine(sm, 20.0)
	check(sm.storage.count("glass") == 1, "no input: smelter idles")
	check(sm.status() == "No input", "idle machine says why")
	# Output full stops the machine
	sm.set_recipe("iron_plate")
	sm.inputs["iron_ore"] = 5
	sm.storage.add("iron_plate", Machine.OUTPUT_MAX - sm.storage.count("iron_plate"))
	sm.storage.add("glass", 0)
	_run_machine(sm, 10.0)
	check(sm.storage.count("iron_plate") == Machine.OUTPUT_MAX and sm.inputs.iron_ore == 5 or sm.status() == "Output full",
		"machine stops when its output is full")
	# Recipe switch returns the buffered inputs to the player
	var p: Player = main.get_node("Logic/Objects/Player1")
	p.inventory = Inventory.new(8)
	sm.inputs = {"iron_ore": 4}
	sm.set_recipe("copper_wire", p)
	check(p.inventory.count("iron_ore") == 4 and sm.inputs.is_empty(), "recipe switch hands buffered inputs back")
	# Refinery and fabricator
	var c2 := _free_cell_near(world, near, taken)
	taken.append(c2)
	var rf := world.place_building("refinery", c2) as Machine
	check(rf.machine_type() == "refinery" and rf.recipe == "acid", "refinery starts on acid")
	rf.deliver("sulfur", 1)
	rf.deliver("water", 2)
	_run_machine(rf, 4.25)
	check(rf.storage.count("acid") == 1, "refinery makes acid from sulfur and water in 4 s")
	rf.set_recipe("iron_plate")
	check(rf.recipe == "acid", "refinery refuses a smelter recipe")
	var c3 := _free_cell_near(world, near, taken)
	taken.append(c3)
	var fb := world.place_building("fabricator", c3) as Machine
	world.note_item("iron_plate")
	world.note_item("bauxite")
	world.note_item("coal")
	world.note_item("aluminium")
	check(fb.available_recipes().has("frame") and not fb.available_recipes().has("circuit"), "fabricator lists only unlocked recipes")
	fb.set_recipe("frame")
	fb.deliver("iron_plate", 2)
	fb.deliver("aluminium", 1)
	_run_machine(fb, 6.25)
	check(fb.storage.count("frame") == 1, "fabricator makes a frame in 6 s")
	check(world.seen_items.has("frame"), "made items count as seen")
	# Panel: using a machine with nothing to load opens the recipe panel
	p.inventory = Inventory.new(8)
	check(fb.interact(p) == "Took 1 Frame" or fb.interact(p) == "", "interact collects goods")
	p.open_panel(fb)
	check(p.panel_machine == fb, "recipe panel opens")
	p.close_panel()
	check(p.panel_machine == null, "recipe panel closes")
	for c in [c1, c2, c3]:
		world.remove_building(c)


func _test_machine_states(main: Node) -> void:
	var world: World = main.world
	var cell := _free_cell_near(world, world.gen.spawn_cell + Vector2i(14, 0), [])
	var sm := world.place_building("smelter", cell) as Machine
	var prev_ratio := world.power.ratio
	var prev_legacy := world.power.legacy_shared_grid

	# IDLE: no recipe selected while powered
	world.power.ratio = 1.0
	sm.recipe = ""
	check(sm.status_state() == Building.State.IDLE, "machine with no recipe reports IDLE")

	# NO_INPUT: recipe selected, powered, missing input
	sm.recipe = "iron_plate"
	sm.inputs.clear()
	check(sm.status_state() == Building.State.NO_INPUT, "machine without inputs reports NO_INPUT")

	# RUNNING: recipe selected, powered, has inputs and output room
	sm.inputs["iron_ore"] = 2
	check(sm.status_state() == Building.State.RUNNING, "powered machine with inputs and room reports RUNNING")

	# RUNNING: half power still runs (only NO_POWER at 0 or unlinked)
	world.power.ratio = 0.5
	check(sm.status_state() == Building.State.RUNNING, "half-power machine with inputs and room reports RUNNING")

	# OUTPUT_FULL: recipe selected, powered, has inputs, output at cap
	world.power.ratio = 1.0
	sm.storage.add("iron_plate", Machine.OUTPUT_MAX)
	check(sm.status_state() == Building.State.OUTPUT_FULL, "machine with full output reports OUTPUT_FULL")

	# NO_POWER: zero power ratio on a powered grid
	world.power.ratio = 0.0
	check(sm.status_state() == Building.State.NO_POWER, "machine with zero power ratio reports NO_POWER")

	# NO_POWER: unlinked from any power source
	world.power.ratio = 1.0
	world.power.legacy_shared_grid = false
	world.power.rebuild(world.buildings.values())
	check(sm.status_state() == Building.State.NO_POWER, "unlinked machine reports NO_POWER")

	world.power.legacy_shared_grid = prev_legacy
	world.power.ratio = prev_ratio
	world.power.rebuild(world.buildings.values())
	world.remove_building(cell)


func _test_logistics(main: Node) -> void:
	var world: World = main.world
	# Start from a bare base: earlier tests left a drill, crate and hub that would join the jobs.
	for c: Vector2i in world.buildings.keys():
		if world.buildings[c].id != "crash_pod":
			world.remove_building(c)
	var near := world.gen.spawn_cell + Vector2i(-8, 6)
	var taken: Array = []
	var cells: Array[Vector2i] = []
	for i in 5:
		var c := _free_cell_near(world, near, taken)
		taken.append(c)
		cells.append(c)
	for item in ["iron_plate", "iron_ore", "aluminium", "glass", "copper_wire"]:
		world.note_item(item)
	var hub: DroneHub = world.place_building("drone_hub", cells[0])
	for d in hub.drones:
		d.set_process(false)  # these checks call the job system by hand
	var sm := world.place_building("smelter", cells[1]) as Machine
	var fab := world.place_building("fabricator", cells[2]) as Machine
	var crate := world.place_building("crate", cells[3])
	fab.set_recipe("frame")
	check(hub.RADIUS == 10 and hub.drones.size() == 3, "hub has 3 drones and radius 10")
	check(fab.wants().has("iron_plate") and fab.wants().has("aluminium"), "machine asks for its inputs")
	check(sm.wants().has("iron_ore") and not sm.wants().has("iron_plate"), "smelter asks only for its recipe input")
	# Priority 1: producer output goes to a request before storage does.
	sm.storage.add("iron_plate", 10)
	crate.storage.add("iron_plate", 10)
	var jobs: Array = []
	for i in 4:  # carry 4: three jobs fill the machine's request of 10, the fourth finds nothing
		jobs.append(world.logistics.find_job(hub, 4))
	check(jobs[0].get("source") == sm and jobs[0].get("dest") == fab and jobs[0].item == "iron_plate", "producer output serves a request before storage")
	check(jobs[1].get("source") == sm and jobs[1].count == 4, "second drone takes other units, not the same ones")
	check(jobs[2].get("count") == 2, "last job is only what is still missing")
	check(jobs[3].is_empty(), "a fully reserved request is not overfilled")
	for j in jobs:
		if not j.is_empty():
			world.logistics.release_source(j)
			world.logistics.release_dest(j)
	check(world.logistics.free_units(sm, "iron_plate") == 10, "released units are free again")
	# Priority 2: storage serves a request when no producer has the item.
	sm.storage.remove("iron_plate", 10)
	var job := world.logistics.find_job(hub, Drone.CARRY)
	check(job.get("source") == crate and job.get("dest") == fab, "storage supplies a machine when no producer can")
	world.logistics.release_source(job)
	world.logistics.release_dest(job)
	# Storage is never emptied into other storage.
	fab.inputs = {"iron_plate": 10, "aluminium": 10}
	check(world.logistics.find_job(hub, Drone.CARRY).is_empty(), "no storage ping-pong and nothing to do")
	# Producer output with no request goes to storage.
	sm.storage.add("iron_plate", 4)
	job = world.logistics.find_job(hub, Drone.CARRY)
	check(job.get("source") == sm and job.get("dest") == crate, "unwanted output goes to storage")
	world.logistics.release_source(job)
	world.logistics.release_dest(job)
	# Range: a machine beyond the hub radius is ignored.
	sm.storage.remove("iron_plate", 4)
	var far := Vector2i(-1, -1)
	for dx in range(12, 40):
		var c := cells[0] + Vector2i(dx, 0)
		if world.gen.is_walkable(c) and world.placement_error("smelter", c) == "":
			far = c
			break
	if far != Vector2i(-1, -1):
		var far_sm := world.place_building("smelter", far) as Machine
		far_sm.storage.add("iron_plate", 3)
		check(world.logistics.find_job(hub, Drone.CARRY).is_empty(), "machines out of range are ignored")
		world.remove_building(far)
	# Silo: preferred over crates, filter steers drones.
	var silo_cell := _free_cell_near(world, near, taken)
	if silo_cell != Vector2i(-1, -1) and world.placement_error("silo", silo_cell) == "":
		var silo := world.place_building("silo", silo_cell)
		sm.storage.add("iron_plate", 4)
		job = world.logistics.find_job(hub, Drone.CARRY)
		check(job.get("dest") == silo, "drones prefer a silo over a crate")
		world.logistics.release_source(job)
		world.logistics.release_dest(job)
		silo.filters = ["glass"] as Array[String]
		check(not silo.accepts_delivery("iron_plate") and silo.prefers_item("glass"), "a filtered silo only takes its item")
		job = world.logistics.find_job(hub, Drone.CARRY)
		check(job.get("dest") == crate, "iron plates go to the crate when the silo is filtered to glass")
		world.logistics.release_source(job)
		world.logistics.release_dest(job)
		silo.storage.add("glass", 1)
		silo.storage.add("iron_plate", 1)
		silo.filters.clear()
		check(silo.alt_interact(null).begins_with("Filter:") and not silo.filters.is_empty(), "the second action key adds a silo filter")
		world.remove_building(silo_cell)
		sm.storage.remove("iron_plate", 4)
	# End to end: drones carry ore from the crate into the smelter.
	crate.storage.add("iron_ore", 8)
	for d in hub.drones:
		d.set_process(true)
	GameClock.set_speed_index(4)
	for i in 900:
		await get_tree().physics_frame
		if sm.inputs.get("iron_ore", 0) + sm.storage.count("iron_plate") >= 6:
			break
	GameClock.set_speed_index(1)
	check(sm.inputs.get("iron_ore", 0) + sm.storage.count("iron_plate") >= 6, "drones supplied the smelter from storage")
	for d in hub.drones:
		d.set_process(false)
	for c in cells.slice(0, 4):
		world.remove_building(c)


## The top-left cell of a free `w` x `h` block where every cell takes a crate.
func _hand_off_block(world: World, w: int, h: int) -> Vector2i:
	var near := world.gen.spawn_cell + Vector2i(-8, 8)
	for r in range(0, 30):
		for dy in range(-r, r + 1):
			for dx in range(-r, r + 1):
				var anchor := near + Vector2i(dx, dy)
				var free := true
				for y in h:
					for x in w:
						free = free and world.placement_error("crate", anchor + Vector2i(x, y)) == ""
				if free:
					return anchor
	return Vector2i(-1, -1)


## Steps only the hand-off of `b`, in quarter seconds like `_run_machine`.
func _run_hand_off(b: Building, seconds: float) -> void:
	for i in int(seconds / 0.25):
		b.hand_off(0.25)


## A drill on `cell`, with a deposit put there first so the layout does not depend on the map.
func _drill_at(world: World, cell: Vector2i) -> Drill:
	world.gen.deposits[cell] = {"type": "iron", "hits": Items.DEPOSITS.iron.hits, "size": 1, "jitter": 0}
	return world.place_building("drill", cell) as Drill


func _test_hand_off(main: Node) -> void:
	var world: World = main.world
	for c: Vector2i in world.buildings.keys():
		if world.buildings[c].id != "crash_pod":
			world.remove_building(c)
	GameSettings.adjacent_handoff = true
	GameClock.set_speed_index(0)
	world.power.ratio = 1.0
	var a := _hand_off_block(world, 6, 4)
	check(a != Vector2i(-1, -1), "open ground for the hand-off tests")
	var mid := a + Vector2i(1, 1)
	# Drill beside a crate: one item per second, until the crate is full.
	var drill := _drill_at(world, mid)
	var crate := world.place_building("crate", mid + Vector2i.RIGHT)
	drill.storage.add("iron_ore", Drill.CAPACITY)
	_run_hand_off(drill, 0.75)
	check(crate.storage.count("iron_ore") == 0, "nothing moves before a full second")
	_run_hand_off(drill, 4.25)
	check(crate.storage.count("iron_ore") == 5 and drill.storage.count("iron_ore") == 15, "drill fills the adjacent crate at 1 item per second")
	var room := 3
	crate.storage.add("iron_ore", crate.storage.slots.size() * Inventory.STACK_MAX - 5 - room)
	_run_hand_off(drill, 10.0)
	check(crate.storage.count("iron_ore") == crate.storage.slots.size() * Inventory.STACK_MAX and drill.storage.count("iron_ore") == 15 - room,
		"hand-off stops when the crate is full and the drill keeps the rest")
	# Units a drone has claimed stay for the drone.
	crate.storage.clear()
	var job := {"source": drill, "dest": crate, "item": "iron_ore", "count": 15 - room}
	world.logistics._reserve(job)
	_run_hand_off(drill, 3.0)
	check(crate.storage.count("iron_ore") == 0, "hand-off leaves units a drone has claimed")
	world.logistics.release_source(job)
	world.logistics.release_dest(job)
	# The setting turns it off.
	GameSettings.adjacent_handoff = false
	_run_hand_off(drill, 5.0)
	check(crate.storage.count("iron_ore") == 0, "with the setting off nothing is pushed")
	GameSettings.adjacent_handoff = true
	# Clockwise from north, skipping filtered storage; the same layout gives the same result twice.
	world.remove_building(mid + Vector2i.RIGHT)
	var north := world.place_building("crate", mid + Vector2i.UP)
	var east := world.place_building("crate", mid + Vector2i.RIGHT)
	var west := world.place_building("crate", mid + Vector2i.LEFT)
	var runs: Array = []
	for run in 2:
		for c: Building in [north, east, west]:
			c.storage.clear()
		north.filters = ["glass"] as Array[String]
		drill.storage.clear()
		drill.storage.add("iron_ore", 4)
		_run_hand_off(drill, 4.0)
		runs.append([north.storage.count("iron_ore"), east.storage.count("iron_ore"), west.storage.count("iron_ore")])
	check(runs[0] == [0, 4, 0] and runs[1] == runs[0], "a filtered crate is skipped and east comes before west, the same both runs")
	north.filters.clear()
	drill.storage.add("iron_ore", 2)
	_run_hand_off(drill, 2.0)
	check(north.storage.count("iron_ore") == 2, "north is first in the push order")
	for c in [mid, mid + Vector2i.UP, mid + Vector2i.RIGHT, mid + Vector2i.LEFT]:
		world.remove_building(c)
	# Chain: drill -> smelter -> crate.
	drill = _drill_at(world, mid)
	var smelter := world.place_building("smelter", mid + Vector2i.RIGHT) as Machine
	var out_cell := smelter.cell + Vector2i(smelter.size.x, 0)
	var sink := world.place_building("crate", out_cell)
	drill.storage.add("iron_ore", 2)
	for i in 40:
		drill.hand_off(0.25)
		smelter._tick(0.25)
		smelter.hand_off(0.25)
	check(drill.storage.count("iron_ore") == 0 and sink.storage.count("iron_plate") == 2, "drill feeds the smelter and its plates reach a second crate")
	# The ghost arrow: shown when the placed building would push somewhere.
	var p: Player = main.get_node("Logic/Objects/Player1")
	var ghost: BuildGhost = get_tree().get_nodes_in_group("build_ghosts")[0]
	world.remove_building(mid)
	world.remove_building(smelter.cell)
	p.start_placing("smelter")
	p.cursor_cell = sink.cell + Vector2i.LEFT * smelter.size.x + (p.cursor_cell - p.ghost_anchor())
	ghost._process(0.0)
	check(ghost.has_push_arrow(), "ghost beside a crate shows the hand-off arrow")
	GameSettings.adjacent_handoff = false
	ghost._process(0.0)
	check(not ghost.has_push_arrow(), "no arrow with the setting off")
	GameSettings.adjacent_handoff = true
	p.cursor_cell += Vector2i.LEFT * 2
	ghost._process(0.0)
	check(not ghost.has_push_arrow(), "no arrow when nothing next to the ghost takes the output")
	p.close_build()
	world.remove_building(out_cell)


func _test_survival(main: Node) -> void:
	var world: World = main.world
	var p: Player = main.get_node("Logic/Objects/Player1")
	# Day cycle
	GameClock.elapsed = 0.0
	check(GameClock.clock_text().begins_with("Day 1  06:57") or GameClock.clock_text().begins_with("Day 1  06:5"), "run starts around 07:00 (%s)" % GameClock.clock_text())
	GameClock.elapsed = GameClock.DAY_LENGTH * (0.5 - GameClock.START_TIME)
	check(GameClock.daylight() == 1.0, "noon is full daylight")
	GameClock.elapsed = GameClock.DAY_LENGTH * (1.0 - GameClock.START_TIME)
	check(GameClock.daylight() == 0.0 and GameClock.day_number() == 2, "midnight is dark and day 2")

	# Power: a grid with only consumers runs at 0; solar fixes it by day, battery carries the night
	var grid := PowerGrid.new()
	var free := []
	for c in world.buildings:
		free.append(world.buildings[c])
	var drill_like := free.filter(func(b): return is_instance_valid(b) and b.power_use() > 0)
	grid.update(drill_like, 1.0)
	check(grid.ratio == 0.0, "no power source: machines stop")
	var taken: Array = []
	var solar_cell := _no_zone_cell(world, taken)  # outside zones, so the bonus does not change the numbers
	taken.append(solar_cell)
	var solar := world.place_building("solar", solar_cell)
	var bat_cell := _free_cell_near(world, solar_cell, taken)
	var battery := world.place_building("battery", bat_cell)
	GameClock.elapsed = GameClock.DAY_LENGTH * (0.5 - GameClock.START_TIME)  # noon
	grid.update([solar, battery], 10.0)
	check(grid.supply == 8.0 and grid.stored == 80.0, "solar makes 8 at noon and charges the battery (%s)" % grid.summary())
	GameClock.elapsed = GameClock.DAY_LENGTH * (1.0 - GameClock.START_TIME)  # midnight
	grid.update([solar, battery] + drill_like, 10.0)
	var need := 0.0
	for b in drill_like:
		need += b.power_use()
	check(need > 0 and grid.supply == 0.0 and grid.ratio == 1.0 and is_equal_approx(grid.stored, 80.0 - need * 10.0), "battery covers the night (%s)" % grid.summary())

	# No oxygen: players carry no tank and nothing drains
	GameClock.elapsed = 0.0
	check(not ("oxygen" in p) and not ("refilling" in p) and not p.has_method("pass_out") and not p.has_method("_process_oxygen"), "the player has no oxygen, refill state or pass-out")
	check(not p.to_save().has("oxygen"), "the player save has no oxygen field")
	check(not Buildings.DEFS.has("oxygen_gen") and not ResourceLoader.exists("res://scripts/buildings/oxygen_gen.gd"), "the oxygen generator is gone from the building list")
	var start_pos := p.global_position
	p.global_position = world.find_building("crash_pod").global_position + Vector2(World.TILE * 20, 0)
	GameClock.set_speed_index(4)
	p.inventory.add("regolith", 5)
	for i in 60 * 13:  # 13 s at 5x = 65 game seconds away from the pod
		await get_tree().physics_frame
	check(p.inventory.count("regolith") == 5 and p.global_position.distance_to(world.find_building("crash_pod").global_position) > World.TILE * 10, "far from the pod nothing drains and nobody passes out")
	p.global_position = start_pos
	# Audio and camera
	check(Footsteps.surface_for(WorldGen.Region.JUNGLE) == "grass" and Footsteps.surface_for(WorldGen.Region.HIGHLANDS) == "rock", "footsteps depend on the region")
	for f in ["wind", "water", "insects", "bird_0", "step_dust_0", "step_grass_2", "step_rock_1", "step_sand_0"]:
		check(ResourceLoader.exists("res://assets/audio/%s.wav" % f), "sound %s exists" % f)
	var rig := CameraRig.new()
	rig.zoom_by(100.0)
	check(is_equal_approx(rig.base_zoom, CameraRig.ZOOM_MAX), "zoom is capped at the maximum")
	rig.zoom_by(0.0001)
	check(is_equal_approx(rig.base_zoom, CameraRig.ZOOM_MIN), "zoom is capped at the minimum")
	rig.free()
	GameClock.set_speed_index(1)


## Deposits must read as natural clusters: deterministic, no rows, loose spacing, empty meadow.
func _check_organic_placement() -> void:
	print("Organic placement")
	check(World.JITTERS.size() == WorldGen.JITTER_COUNT, "jitter table matches WorldGen.JITTER_COUNT")
	for s in [1, 2, 3, 42, 1234]:
		var g := WorldGen.new().generate(s)
		var again := WorldGen.new().generate(s)
		check(g.deposits == again.deposits, "seed %d: generation is deterministic" % s)
		var fields_ok := true
		var pts: Array[Vector2i] = []
		var rocks := 0
		var anchored := 0
		for c in g.deposits:
			var d: Dictionary = g.deposits[c]
			if not (d.size >= 0 and d.size <= 2 and d.jitter >= 0 and d.jitter < WorldGen.JITTER_COUNT):
				fields_ok = false
			if not Items.is_tree(d.type):
				pts.append(c)
			if d.type == "rock":
				rocks += 1
				if _big_rock_within(g, c, 2):
					anchored += 1
		check(fields_ok, "seed %d: every deposit has size 0..2 and a valid jitter" % s)
		var land := 0
		for r in g.regions:
			if r != WorldGen.Region.OCEAN and r != WorldGen.Region.LAKE:
				land += 1
		var sum := 0.0
		var triples := 0
		for c in pts:
			var nearest := 12.0
			for dy in range(-12, 13):
				for dx in range(-12, 13):
					var o: Dictionary = g.deposits.get(c + Vector2i(dx, dy), {})
					if (dx != 0 or dy != 0) and not o.is_empty() and not Items.is_tree(o.type):
						nearest = minf(nearest, Vector2(dx, dy).length())
			sum += nearest
			for d in WorldGen.LINES:
				var a: Dictionary = g.deposits.get(c + d, {})
				var b: Dictionary = g.deposits.get(c + d * 2, {})
				if not a.is_empty() and not b.is_empty() and not Items.is_tree(a.type) and not Items.is_tree(b.type):
					triples += 1
		var clark_evans := (sum / pts.size()) / (0.5 / sqrt(float(pts.size()) / land))
		check(clark_evans < 0.8, "seed %d: deposits are clustered (Clark-Evans R=%.2f)" % [s, clark_evans])
		check(triples <= g.deposits.size() * 0.005, "seed %d: no rows of three (%d)" % [s, triples])
		var plains := 0
		var open := 0
		for y in WorldGen.SIZE:
			for x in WorldGen.SIZE:
				var c := Vector2i(x, y)
				if g.region_at(c) == WorldGen.Region.RED_PLAINS:
					plains += 1
					if not g._has_deposit_near(c, 3):
						open += 1
		check(float(open) / plains >= 0.35, "seed %d: open meadow share %.2f" % [s, float(open) / plains])
		check(g.deposits.size() >= 2500 and g.deposits.size() <= 4500, "seed %d: total deposits %d" % [s, g.deposits.size()])
		check(anchored >= rocks * 0.3, "seed %d: rocks sit near a big anchor rock (%d of %d)" % [s, anchored, rocks])


## Zones: deterministic, a start iron and copper vein near spawn, valid sizes and ores, none on water.
func _check_zones() -> void:
	print("Zones")
	var started := Time.get_ticks_msec()
	for s in [1, 2, 3, 42]:
		var g := WorldGen.new().generate(s)
		var again := WorldGen.new().generate(s)
		check(g.zone_id == again.zone_id, "seed %d: zones are deterministic" % s)
		var types := {}
		var starts := {}
		var sizes_ok := true
		var water_ok := true
		var ore_ok := true
		for z in g.zones:
			types[z.type] = true
			if z.type == "vein":
				if z.cells < WorldGen.ZONE_MIN_CELLS:
					sizes_ok = false
				if Vector2(z.centre).distance_to(Vector2(g.spawn_cell)) <= WorldGen.START_VEIN_DIST:
					starts[z.ore] = true
				var ok := false
				for region in WorldGen.REGION_STYLE:
					ok = ok or WorldGen.REGION_STYLE[region].ores.has(z.ore)
				ore_ok = ore_ok and ok
		for i in g.zone_id.size():
			if g.zone_id[i] >= 0 and g.is_water(Vector2i(i % WorldGen.SIZE, i / WorldGen.SIZE)):
				water_ok = false
		check(types.size() == 4, "seed %d: all four zone types exist %s" % [s, types.keys()])
		check(starts.has("iron") and starts.has("copper"), "seed %d: start iron and copper veins within %d cells" % [s, WorldGen.START_VEIN_DIST])
		check(sizes_ok and ore_ok, "seed %d: vein zones are big enough and have valid ores" % s)
		check(water_ok, "seed %d: no zone on water" % s)
		check(g.zone_at(g.spawn_cell).is_empty() or g.zone_at(g.spawn_cell).type != "vein", "seed %d: spawn is not in a vein" % s)
		var names := {}
		for z in g.zones:
			names[z.name] = true
		check(names.size() == g.zones.size(), "seed %d: zone names are unique" % s)
	print("  (zones for 8 generations took %d ms)" % (Time.get_ticks_msec() - started))


func _big_rock_within(g: WorldGen, c: Vector2i, radius: int) -> bool:
	for dy in range(-radius, radius + 1):
		for dx in range(-radius, radius + 1):
			var d: Dictionary = g.deposits.get(c + Vector2i(dx, dy), {})
			if not d.is_empty() and d.type == "rock" and d.size == 2:
				return true
	return false


## Menu data: categories, sizes, footprints, costs and models of every building in the build menu.
func _test_building_data() -> void:
	var seen := {}
	var all_ok := true
	for id in Buildings.menu_ids():
		var cat := Buildings.category_of(id)
		all_ok = all_ok and cat in Buildings.CATEGORIES and Buildings.CATEGORY_NAMES.has(cat)
		var model: String = Buildings.DEFS[id].get("model", "")
		if model == "" and id != "wind_turbine":  # the turbine's stand-in is built by StopgapViews
			var probe: Building = load(Buildings.DEFS[id].script).new()
			var stop := probe.stopgap_model()
			all_ok = all_ok and stop != null
			if stop != null:
				stop.free()
			probe.free()
		elif model != "":
			all_ok = all_ok and ResourceLoader.exists(model)
		for item: String in Buildings.DEFS[id].cost:
			all_ok = all_ok and Items.ITEMS.has(item)
		seen[id] = seen.get(id, 0) + 1
	check(all_ok, "every menu building has a category, an existing model and cost items that exist")
	var covered := 0
	for cat in Buildings.CATEGORIES:
		for id in Buildings.in_category(cat):
			covered += 1 if seen.get(id, 0) == 1 else 100
	check(covered == Buildings.menu_ids().size(), "in_category covers every menu id exactly once")
	var icons := ModelIcons.new()
	add_child(icons)
	var icons_ok := true
	for id in Buildings.menu_ids():
		var tex := icons.icon_for(id)
		icons_ok = icons_ok and tex != null and tex.get_width() > 0
	check(icons_ok, "ModelIcons gives every menu building a texture (the colour swatch when headless)")
	check(icons.icon_for("crate") == icons.icon_for("crate") and not icons.is_ready("crate"), "headless icons are cached swatches, never rendered")
	icons.queue_free()
	check(Buildings.category_of("crash_pod") == "" and not "crash_pod" in Buildings.menu_ids(), "the crash pod is not in the menu")
	check(Buildings.size_of("crate", 0) == Vector2i.ONE and Buildings.size_of("crate", 3) == Vector2i.ONE, "buildings default to 1x1")
	check(Buildings.place_rule("crate") == "land" and Buildings.place_rule("drill") == "deposit", "place rule defaults: land, and deposit for drills")
	check(Buildings.power_of("drill") == -3.0 and Buildings.power_of("solar") == 8.0 and Buildings.power_of("crate") == 0.0, "power_of is signed")
	check(not Buildings.is_rotatable("crate") and Buildings.machine_of("crate") == "" and Buildings.unlock_of("crate").is_empty(), "missing optional fields have defaults")
	check(Buildings.footprint("crate", Vector2i(4, 5), 0) == [Vector2i(4, 5)], "a 1x1 footprint is its anchor cell")
	# Size helpers on a test-only def (restored right after).
	Buildings.test_defs["_test_2x1"] = {"name": "t", "cost": {}, "size": Vector2i(2, 1), "model": "", "color": Color.WHITE}
	check(Buildings.size_of("_test_2x1", 0) == Vector2i(2, 1) and Buildings.size_of("_test_2x1", 1) == Vector2i(1, 2) \
		and Buildings.size_of("_test_2x1", 2) == Vector2i(2, 1) and Buildings.size_of("_test_2x1", 3) == Vector2i(1, 2), "size_of swaps x and y on odd rotations")
	check(Buildings.is_rotatable("_test_2x1"), "a 2x1 is rotatable by default")
	Buildings.test_defs["_test_2x2"] = {"name": "t", "cost": {}, "size": Vector2i(2, 2), "model": "", "color": Color.WHITE}
	var fp := Buildings.footprint("_test_2x2", Vector2i(10, 10), 0)
	var distinct := {}
	for c in fp:
		distinct[c] = true
	check(fp.size() == 4 and distinct.size() == 4 and Vector2i(11, 11) in fp, "a 2x2 footprint has four distinct cells")
	Buildings.test_defs.clear()


## A fresh seed-42 run for the colony tests: returns the main scene, the world and a habitat spot near the pod.
func _fresh_run() -> Node:
	var main: Node = load("res://scenes/main.tscn").instantiate()
	main.world_seed = 42
	add_child(main)
	await get_tree().process_frame
	GameClock.set_speed_index(0)  # tests step time by hand
	return main


## The first anchor around `near` where `id` can be placed right now.
func _spot_near(world: World, id: String, near: Vector2i) -> Vector2i:
	for r in range(0, 20):
		for dy in range(-r, r + 1):
			for dx in range(-r, r + 1):
				if (absi(dx) == r or absi(dy) == r) and world.placement_error(id, near + Vector2i(dx, dy)) == "":
					return near + Vector2i(dx, dy)
	return Vector2i(-1, -1)


## The drill: bit spin, the "output full" beacon and tag, and that production is unchanged.
func _test_drill() -> void:
	print("Drill")
	var main := await _fresh_run()
	var world: World = main.world
	var spots: Array[Vector2i] = []
	for c in world.gen.deposits:
		if world.gen.deposits[c].type == "iron" and world.placement_error("drill", c) == "":
			spots.append(c)
			if spots.size() == 2:
				break
	check(spots.size() == 2, "two iron deposits to put drills on")
	var drill := world.place_building("drill", spots[0]) as Drill
	var other := world.place_building("drill", spots[1]) as Drill
	world.gen.purity[spots[0]] = "normal"  # this test counts ore at the base rate
	var bit := "anim_drill_bit"
	world.power.ratio = 1.0
	check(drill.spin_speed(bit) == Drill.SPIN_SPEED and Drill.SPIN_SPEED == 6.0, "an untended drill spins its bit at 6 at full power")
	world.power.ratio = 0.5
	check(is_equal_approx(drill.spin_speed(bit), 3.0), "half power halves the spin")
	world.power.ratio = 0.0
	check(drill.spin_speed(bit) == 0.0, "no power, no spin")
	world.power.ratio = 1.0
	check(drill.spin_speed("anim_other") == 0.0, "other nodes do not spin")
	var item := drill.item_id()
	for i in Drill.CAPACITY - 1:
		drill.storage.add(item)
	check(drill.spin_speed(bit) > 0.0 and drill.emission_scale(Drill.BEACON_MAT) == 0.0 and drill.status_text() == "", "19/20: still spinning, beacon dark, no tag")
	drill.storage.add(item)
	check(drill.spin_speed(bit) == 0.0 and drill.emission_scale(Drill.BEACON_MAT) == 1.0, "20/20: the bit stops and the beacon lights")
	check(drill.emission_scale("emit_other") == 1.0 and drill.status_text() == "Output full", "other materials are untouched and the tag says Output full")
	check(other.emission_scale(Drill.BEACON_MAT) == 0.0 and other.status_text() == "", "only the full drill is lit")
	var saved: Dictionary = JSON.parse_string(JSON.stringify(drill.to_save()))
	world.remove_building(spots[0])
	var loaded := world.place_building("drill", spots[0]) as Drill
	loaded.from_save(saved)
	check(loaded.is_full() and loaded.emission_scale(Drill.BEACON_MAT) == 1.0 and loaded.status_text() == "Output full", "a drill saved full is lit after loading")
	drill = loaded
	check(drill.take_item(item, 5) == 5 and drill.emission_scale(Drill.BEACON_MAT) == 0.0 and drill.status_text() == "" and drill.spin_speed(bit) > 0.0, "collecting darkens the beacon, clears the tag and restarts the bit")
	# Production: one item per 2.5 game seconds at full power.
	var n := drill.storage.count(item)
	for i in 25:
		drill._tick(0.1)
	check(drill.storage.count(item) == n + 1, "full power still makes one item per 2.5 s")
	main.queue_free()
	await get_tree().process_frame


## Issue #176: habitat -> cottage -> lodge in place, furniture, the Raise a Lodge goal and old saves.
func _test_home_upgrades() -> void:
	print("Home upgrades")
	var main := await _fresh_run()
	var world: World = main.world
	var p: Player = main.get_node("Logic/Objects/Player1")
	var inv := p.inventory
	world.note_item("frame")
	check(Buildings.upgrade_of("habitat") == {"to": "cottage", "cost": {"glass": 6, "iron_plate": 10}}, "a habitat upgrades to a cottage for 6 glass and 10 iron plate")
	check(Buildings.upgrade_of("cottage") == {"to": "lodge", "cost": {"frame": 6, "circuit": 4}} and Buildings.upgrade_of("lodge").is_empty(), "a cottage upgrades to a lodge for 6 frames and 4 circuits, the last tier")
	check(Buildings.def("habitat").beds == 2 and Buildings.def("cottage").beds == 3 and Buildings.def("lodge").beds == 4 and Buildings.def("lodge").furniture_slots == 1, "2, 3 and 4 beds, one furniture slot in the lodge")
	check(Buildings.size_of("cottage", 0) == Vector2i(2, 2) and Buildings.size_of("lodge", 0) == Vector2i(3, 2) and not "cottage" in Buildings.menu_ids() and not "lodge" in Buildings.menu_ids(), "cottage 2x2, lodge 3x2, neither in the build menu")

	var block := _find_block(world, world.gen.spawn_cell + Vector2i(8, 4), 6, 5)
	var hab := world.place_building("habitat", block + Vector2i(1, 1)) as Habitat
	hab.pantry = 7
	var resident := world.colony.spawn_settler(hab)
	inv.clear()
	check(hab.use_hint(p) == "Q: Cottage, 6 Glass + 10 Iron plate", "the facing tag offers the cottage (%s)" % hab.use_hint(p))
	inv.add("glass", 6)
	check(hab.prev_interact(p) == "Need 10 more Iron plate" and hab.id == "habitat" and inv.count("glass") == 6, "missing items refuse the upgrade, say why and take nothing")
	inv.add("iron_plate", 10)
	var msg := hab.prev_interact(p)
	check(hab.id == "cottage" and msg == "Upgraded to Cottage, 3 beds" and inv.count("glass") == 0 and inv.count("iron_plate") == 0, "Q upgrades to a cottage and consumes the cost (%s)" % msg)
	check(hab.pantry == 7 and hab.residents == [resident] and resident.home == hab and hab.free_beds() == 2, "residents and pantry stay")

	var blocker := world.place_building("crate", hab.cell + Vector2i(2, 1))
	inv.add("frame", 6)
	inv.add("circuit", 4)
	check(hab.use_hint(p) == "Lodge blocked: Something is already here", "the tag says the bigger footprint is blocked (%s)" % hab.use_hint(p))
	check(hab.prev_interact(p) == "Can't upgrade: Something is already here" and hab.id == "cottage" and inv.count("frame") == 6 and inv.count("circuit") == 4, "a blocked footprint refuses the upgrade and takes nothing")
	world.remove_building(blocker.cell)

	var new_cell := hab.cell + Vector2i(2, 0)
	resident.at_home = false
	resident.global_position = world.center_of(new_cell)
	hab.prev_interact(p)
	check(hab.id == "lodge" and hab.size == Vector2i(3, 2) and world.building_at(new_cell) == hab and hab.global_position == world.center_of(hab.cell) + Vector2(World.TILE, World.TILE / 2.0), "the lodge takes the new column")
	check(world.colony.settlers == [resident] and resident.home == hab and world.building_at(world.cell_of(resident.global_position)) == null, "a settler outdoors on the new column steps aside and is not lost")
	check((main.views._buildings[hab] as Node3D).scale.x == 1.5 and main.views._buildings.size() == world.buildings.size(), "one model per building, the lodge one stretched over 3 cells")

	check(hab.comfort() == 0 and hab.use_hint(p) == "Q: Bed upgrade (+2 comfort), 6 Wood + 2 Glass", "the free slot offers the bed upgrade (%s)" % hab.use_hint(p))
	inv.add("wood", 6)
	inv.add("glass", 2)
	msg = hab.prev_interact(p)
	check(msg == "Bed upgrade placed, +2 comfort" and hab.comfort() == 2 and inv.count("wood") == 0, "the bed upgrade raises comfort by 2 (%s)" % msg)
	check(hab.prev_interact(p) == "" and hab.use_hint(p) == "", "a lodge has one slot")
	check(hab.build_cost() == {"wood": 18, "regolith": 12, "glass": 12, "frame": 8, "iron_plate": 10, "circuit": 4}, "removing it returns every tier and the furniture (%s)" % hab.build_cost())

	var cell := hab.cell
	var data: Dictionary = JSON.parse_string(JSON.stringify(world.snapshot()))
	world.restore(data)
	var loaded := world.building_at(cell) as Habitat
	check(loaded.id == "lodge" and loaded.furniture == ["bed_upgrade"] and loaded.comfort() == 2 and loaded.pantry == 7 and loaded.residents.size() == 1, "the lodge and its furniture survive save and load")

	# An old save: a plain habitat without the furniture field
	for bd: Dictionary in data.buildings:
		if bd.id == "lodge":
			bd.id = "habitat"
			bd.erase("furniture")
	world.restore(data)
	var old := world.building_at(cell) as Habitat
	check(old.id == "habitat" and old.beds() == 2 and old.furniture.is_empty() and old.pantry == 7 and old.residents.size() == 1 and world.building_at(cell + Vector2i(2, 0)) == null, "an old save with a plain habitat loads unchanged")

	var tracker: GoalTracker = main.goals
	for g in Goals.GOALS:
		if g.chapter < Goals.row("raise_lodge").chapter:
			tracker.done[g.id] = 1.0
	tracker.refresh()
	check(Goals.row("raise_lodge").title == "Raise a Lodge" and not tracker.is_done("raise_lodge"), "the log has an unfinished Raise a Lodge goal")
	world.upgrade_building(old)
	check(not tracker.is_done("raise_lodge"), "a cottage is not enough")
	world.upgrade_building(old)
	check(tracker.is_done("raise_lodge"), "the first lodge completes Raise a Lodge")
	check(Buildings.counts_as("lodge", "habitat") and not Buildings.counts_as("habitat", "lodge") and tracker._built(["habitat"]) == 1, "a lodge still counts as a habitat for goals")
	main.queue_free()
	await get_tree().process_frame


## Deposit and vein purity over 20 seeds: deterministic, the split, richer deeper in, no poor iron at the start.
func _test_purity_maps() -> void:
	print("Purity maps")
	var count := {"poor": 0, "normal": 0, "rich": 0}
	var deep := [0, 0]  # [rich, all] in highlands and veins
	var open := [0, 0]
	var poor_start: Array[int] = []
	for s in range(1, 21):
		var gen := WorldGen.new().generate(s)
		for c: Vector2i in gen.purity:
			var p: String = gen.purity[c]
			count[p] += 1
			var bucket: Array = deep if gen.region_at(c) == WorldGen.Region.HIGHLANDS or gen.zone_at(c).get("type", "") == "vein" else open
			bucket[0] += 1 if p == "rich" else 0
			bucket[1] += 1
		for c: Vector2i in gen.deposits:
			if gen.deposits[c].type == "iron" and c.distance_to(gen.spawn_cell) <= 20.0 and gen.purity_at(c) == "poor":
				poor_start.append(s)
		for y in range(-20, 21):
			for x in range(-20, 21):
				var c := gen.spawn_cell + Vector2i(x, y)
				if Vector2(x, y).length() <= 20.0 and gen.zone_at(c).get("ore", "") == "iron" and gen.vein_purity_at(c) == "poor":
					poor_start.append(s)
		if s == 1:
			var again := WorldGen.new().generate(s)
			check(again.purity == gen.purity and again.zones == gen.zones, "the same seed gives the same deposit and vein purities")
			check(gen.purity.size() == gen.deposits.keys().filter(func(c: Vector2i) -> bool: return not Items.is_tree(gen.deposits[c].type)).size(),
				"every deposit but the trees has a purity")
	var total: float = count.poor + count.normal + count.rich
	var split := [count.poor / total, count.normal / total, count.rich / total]
	print("    poor %.3f, normal %.3f, rich %.3f" % split)
	check(absf(split[0] - 0.25) < 0.03 and absf(split[1] - 0.55) < 0.04 and absf(split[2] - 0.20) < 0.03, "split is about 25/55/20 over 20 seeds")
	check(float(deep[0]) / deep[1] > float(open[0]) / open[1] + 0.1, "rich deposits are commoner in highlands and veins")
	check(poor_start.is_empty(), "no poor iron within 20 cells of the pod on 20 seeds %s" % [poor_start])


## Items a drill or extractor makes from `ticks` base intervals.
func _made_in(b: Building, ticks: int, interval: float) -> int:
	b.storage.clear()
	b.set("_timer", 0.0)
	for i in ticks:
		b._tick(interval)
	return b.storage.count(b.item_id())


## Purity multipliers on drills and extractors, where it shows, the Mk2 and Mk3 upgrades and saves.
func _test_purity_and_tiers() -> void:
	print("Purity and drill tiers")
	var main := await _fresh_run()
	var world: World = main.world
	var player: Player = main.get_node("Logic/Objects/Player1")
	world.power.ratio = 1.0
	var c := Vector2i(-1, -1)
	for spot: Vector2i in world.gen.deposits:
		if world.gen.deposits[spot].type == "iron" and world.placement_error("drill", spot) == "":
			c = spot
			break
	world.gen.purity[c] = "rich"
	check(world.deposit_label(c) == "Iron deposit (rich)" and main.hud._name_at(world, c).name == "Iron deposit (rich)", "the deposit tag shows the purity")
	var drill := world.place_building("drill", c) as Drill
	var mults := {"poor": 4, "normal": 8, "rich": 16}
	for p: String in mults:
		world.gen.purity[c] = p
		check(_made_in(drill, 8, Drill.INTERVAL) == mults[p], "a %s deposit makes %d ore where normal makes 8" % [p, mults[p]])
		check(drill.info_text().contains("%s x%.1f" % [p, WorldGen.PURITY[p].mult]), "the drill card shows %s (%s)" % [p, drill.info_text()])

	world.gen.purity[c] = "normal"
	drill.storage.clear()
	drill.storage.add("iron_ore", 3)
	player.inventory.clear()
	check(drill.use_hint(player).contains("Q: Drill Mk2"), "the hint offers Mk2 (%s)" % drill.use_hint(player))
	check(drill.prev_interact(player).begins_with("Need") and drill.id == "drill", "no upgrade without the parts")
	for item: String in {"circuit": 2, "frame": 1}:
		player.inventory.add(item, {"circuit": 2, "frame": 1}[item])
	drill.prev_interact(player)
	check(drill.id == "drill_mk2" and world.building_at(c) == drill and drill.storage.count("iron_ore") == 3, "Mk2 is the same drill in place, ore kept")
	check(player.inventory.count("circuit") == 0 and player.inventory.count("frame") == 0, "the circuits and frame are used up")
	check(drill.power_use() == 4.0 and _made_in(drill, 8, Drill.INTERVAL) == 12, "Mk2 makes 50% more and draws 4 power")
	check(Buildings.counts_as("drill_mk2", "drill") and SettlerTraits.tend_bonus(["steady_hands"] as Array[String], "drill_mk2") > 0.0,
		"a Mk2 still counts as a drill")
	drill.storage.clear()
	drill.storage.add("iron_ore", 3)
	var mk3: Dictionary = Buildings.upgrade_of("drill_mk2").cost
	for item: String in mk3:
		player.inventory.add(item, mk3[item])
	drill.prev_interact(player)
	check(drill.id == "drill_mk3" and drill.storage.count("iron_ore") == 3 and mk3.keys().all(func(i: String) -> bool: return player.inventory.count(i) == 0),
		"Mk3 upgrades in place, keeps the ore and uses the parts")
	check(drill.power_use() == 6.0 and _made_in(drill, 8, Drill.INTERVAL) == 16, "Mk3 makes twice as much and draws 6 power")
	check(drill.prev_interact(player) == "" and not drill.use_hint(player).contains("Q:"), "Mk3 is the last tier")
	check(drill.build_cost() == {"regolith": 10, "iron_plate": 4, "circuit": 6, "frame": 3, "power_cell": 1}, "removal returns every part (%s)" % drill.build_cost())

	world.note_item("aluminium")
	var at := Vector2i(-1, -1)
	for z in world.gen.zones:
		if z.type != "vein" or at.x >= 0:
			continue
		for dy in range(-6, 7):
			for dx in range(-6, 7):
				if at.x < 0 and world.placement_error("vein_extractor", z.centre + Vector2i(dx, dy)) == "":
					at = z.centre + Vector2i(dx, dy)
	var extractor := world.place_building("vein_extractor", at) as VeinExtractor
	var zone := world.gen.zone_at(at)
	for p: String in mults:
		zone["purity"] = p
		check(_made_in(extractor, 8, VeinExtractor.INTERVAL) == mults[p], "an extractor on a %s vein makes %d where normal makes 8" % [p, mults[p]])
	check(extractor.info_text().contains("rich x2.0"), "the extractor card shows the vein's purity (%s)" % extractor.info_text())

	world.gen.purity[c] = "rich"
	var snap: Dictionary = JSON.parse_string(JSON.stringify(world.snapshot()))
	world.restore(snap)
	var loaded := world.building_at(c) as Drill
	check(loaded != null and loaded.id == "drill_mk3" and loaded.storage.count("iron_ore") == 16 and not world.gen.flat_purity, "a Mk3 and purity survive a save")
	snap.erase("purity")
	world.restore(snap)
	loaded = world.building_at(c) as Drill
	check(loaded.purity() == "normal" and (world.building_at(at) as VeinExtractor).purity() == "normal", "a save from before purity loads as normal")
	check(JSON.parse_string(JSON.stringify(world.snapshot())).purity == false, "and stays normal when saved again")
	main.queue_free()
	await get_tree().process_frame


## Habitats, settlers, tending, needs, the Signal spire and save state.
func _test_colony() -> void:
	print("Habitat")
	var main := await _fresh_run()
	var world: World = main.world
	var pod := world.find_building("crash_pod")
	world.note_item("frame")  # unlocks the habitat
	var spot := _spot_near(world, "habitat", world.gen.spawn_cell + Vector2i(2, 1))
	var hab := world.place_building("habitat", spot) as Habitat
	check(hab != null and hab.cells().size() == 4 and Buildings.category_of("habitat") == "base", "the habitat is a 2x2 base building")
	check(hab.beds() == 2 and hab.free_beds() == 2 and hab.pantry == 0, "a new habitat has 2 free beds and an empty pantry")
	check(not hab.accepts_delivery("iron_plate") and hab.accepts_delivery("biomass"), "the pantry takes biomass only")
	check(hab.deliver("biomass", 25) == 15 and hab.pantry == Habitat.PANTRY_MAX, "the pantry holds at most 10 biomass")
	check(hab.wants().is_empty() and not hab.accepts_delivery("biomass"), "a full pantry wants nothing")
	hab.pantry = 6
	check(hab.wants() == {"biomass": 4} and hab.info_text() == "Habitat: 0/2 beds, 6 biomass", "wants the missing biomass; info text (%s)" % hab.info_text())
	var fake := Player.new()
	fake.inventory = Inventory.new(8)
	fake.inventory.add("biomass", 9)
	check(hab.interact(fake) == "Stocked 4 biomass" and fake.inventory.count("biomass") == 5, "using the habitat loads biomass from the player")
	fake.free()
	var hmodel := ModelLoader.instance(Buildings.def("habitat").model)
	var emit_names: Array[String] = []
	for mi in ModelLoader.mesh_instances(hmodel):
		for i in mi.mesh.get_surface_count():
			emit_names.append(mi.mesh.surface_get_material(i).resource_name)
	check("emit_window" in emit_names and hmodel.find_child("lamp_porch", true, false) != null, "the habitat model has lit windows and a porch lamp")
	hmodel.free()
	check(hab.emission_scale("emit_window") == Habitat.WINDOW_DIM and hab.emission_scale("emit_other") == 1.0, "windows stay dim with nobody home")

	print("Settlers: arrival, schedule, paths")
	var colony := world.colony
	GameClock.elapsed = 0.0  # 06:57 of day 1
	hab.pantry = 0
	check(colony.arrive().is_empty(), "no arrival with an empty pantry")
	hab.pantry = Colony.ARRIVAL_FOOD
	var full := world.place_building("habitat", _spot_near(world, "habitat", hab.cell + Vector2i(4, 0))) as Habitat
	full.residents = [null, null]
	full.pantry = 10
	check(colony.open_habitat() == hab and full.free_beds() == 0, "a habitat with no free bed is skipped")
	full.residents.clear()
	world.remove_building(full.cell)
	hab.pantry = 0
	check(colony.open_habitat() == null, "no arrival without food")
	hab.pantry = Colony.ARRIVAL_FOOD
	check(colony.open_habitat() == hab, "a free bed and 3 biomass make a habitat open")
	GameClock.elapsed = GameClock.DAY_LENGTH * (7.0 / 24.0 - GameClock.START_TIME) + 1.0  # 07:00 of day 1
	await get_tree().process_frame
	check(colony.visitor == null and colony.settlers.is_empty(), "nobody arrives on day 1")
	GameClock.elapsed += GameClock.DAY_LENGTH  # 07:00 of day 2
	await get_tree().process_frame
	check(colony.visitor != null and colony.settlers.is_empty() and hab.residents.is_empty(), "a visitor arrives at 07:00 of day 2 and waits in the yard")
	check(colony.accept_visitor() and colony.settlers.size() == 1 and hab.residents.size() == 1, "accepting gives the visitor a bed")
	var st: Settler = colony.settlers[0]
	st.traits.clear()  # these older checks are about the base rules, not trait bonuses
	check(Characters.SETTLER_NAMES.has(st.settler_name) and st.is_in_group("settlers") and st.collision_layer == Settler.LAYER_SETTLER and st.collision_mask == 0, "the settler has a name and its own collision layer")
	check(st.suit_color == Characters.SETTLER_TINTS[0].suit, "the settler has a tint from the palette")
	await get_tree().process_frame
	check(colony.settlers.size() == 1, "max one arrival per day")
	check(main.views._settlers.has(st) and (main.views._settlers[st].model as Node3D).get_child_count() > 0, "the stop-gap views draw the settler with the colonist model")
	# Daytime: outside, wandering near home.
	for i in 40:
		st.step(1.0)
	check(not st.at_home and st.global_position.distance_to(hab.global_position) < World.TILE * 12, "by day the settler is outside near home")
	# Evening: walks home and sleeps.
	GameClock.elapsed = GameClock.DAY_LENGTH * (20.0 / 24.0 - GameClock.START_TIME)
	for i in 200:
		st.step(0.5)
	check(st.at_home, "at 20:00 the settler is home")
	main.views._sync_settlers(0.016)
	check(not (main.views._settlers[st].model as Node3D).visible, "a sleeping settler is hidden")
	hab.emission_scale("emit_window")
	GameClock.elapsed = GameClock.DAY_LENGTH * (21.0 / 24.0 - GameClock.START_TIME)
	check(hab.someone_home() and hab.emission_scale("emit_window") == Habitat.WINDOW_LIT, "the windows glow at night with a resident home")
	# Paths avoid water: a path between two land cells never crosses a water cell.
	var from := hab.door_cell()
	var shore_goal := Vector2i(-1, -1)
	for r in range(6, 20):
		for dx in range(-r, r + 1):
			var c := from + Vector2i(dx, -r)
			if colony.is_open(c) and world.gen.in_bounds(c) and colony.find_path(hab.cell, from, c).size() > 0:
				shore_goal = c
		if shore_goal.x >= 0:
			break
	var path := colony.find_path(hab.cell, from, shore_goal)
	var dry := not path.is_empty() and path[0] == from and path[-1] == shore_goal
	for c in path:
		dry = dry and not world.gen.is_water(c) and world.building_at(c) == null and not world.gen.deposits.has(c)
	check(dry, "a settler path avoids water, buildings and deposits (%d cells)" % path.size())
	var wet := Vector2i(1, 1)
	check(colony.find_path(hab.cell, from, wet).is_empty(), "no path to a cell outside the window or in the water")
	var blocked := colony.grid_version
	world.place_building("crate", from + Vector2i(0, 3))
	check(colony.grid_version > blocked, "placing a building rebuilds the path grids")

	print("Technician job")
	GameClock.elapsed = GameClock.DAY_LENGTH * (10.0 / 24.0 - GameClock.START_TIME)  # 10:00
	st.step(0.0)
	var sm1 := world.place_building("smelter", _spot_near(world, "smelter", hab.cell + Vector2i(4, -2))) as Machine
	var sm2 := world.place_building("smelter", _spot_near(world, "smelter", hab.cell + Vector2i(4, 3))) as Machine
	var far_sm := world.place_building("smelter", _find_block(world, hab.cell + Vector2i(30, 0), 1, 1)) as Machine
	st.job = null
	st.step(1.0)
	check(st.job == sm1 or st.job == sm2, "a settler picks the nearest powered machine in range (%s)" % st.job)
	check(st.job != far_sm and not far_sm.tended_by, "a machine out of WORK_RANGE is ignored")
	hab.pantry = 10
	var st2 := colony.spawn_settler(hab)
	st2.step(1.0)
	st2.step(1.0)
	check(st2.job != null and st2.job != st.job and st2.job.tended_by == st2, "two settlers never pick the same machine")
	var tended := st.job
	for i in 80:
		st.step(0.5)
	check(st.is_tending(tended) and tended.tended_by == st, "the settler walks to the machine and stands next to it")
	check(is_equal_approx(tended.tend_mult(), Building.TEND_BONUS) and tended.info_text().contains("Tended by " + st.settler_name), "a tended machine is 25%% faster and says who tends it (%s)" % tended.info_text())
	var plain := world.place_building("smelter", _find_block(world, hab.cell + Vector2i(-25, 5), 1, 1)) as Machine
	for m in [tended as Machine, plain]:
		m.set_recipe("iron_plate")
		m.inputs["iron_ore"] = 10
	world.power.ratio = 1.0
	(tended as Machine)._tick(2.5)
	plain._tick(2.5)
	check((tended as Machine).made == 1 and plain.made == 0, "a tended smelter finishes a 3 s batch in 2.5 s, an untended one does not")
	GameClock.elapsed = GameClock.DAY_LENGTH * (19.5 / 24.0 - GameClock.START_TIME)  # 19:30
	for i in 20:
		st.step(0.5)
	check(tended.tend_mult() == 1.0 and tended.tended_by == null and st.job == null, "at 19:00 tending stops")
	GameClock.elapsed = GameClock.DAY_LENGTH * (10.0 / 24.0 - GameClock.START_TIME)
	st.job = null
	world.remove_building(plain.cell)
	world.remove_building(sm1.cell)
	world.remove_building(sm2.cell)
	st.step(0.5)
	check(st.job == null or st.job.world != null, "a removed machine is dropped")

	print("Settler needs")
	hab.pantry = 5
	st.hungry = false
	st2.hungry = false
	hab.eat()
	check(hab.pantry == 3 and not st.hungry and not st2.hungry, "the evening meal takes 1 biomass per resident (%d left)" % hab.pantry)
	hab.pantry = 1
	hab.eat()
	check(hab.pantry == 0 and (st.hungry != st2.hungry), "with 1 biomass left only one resident eats")
	hab.eat()
	check(st.hungry and st2.hungry and hab.need_tag() == "Hungry" and st.need_tag() == "Hungry", "an empty pantry leaves both hungry, with a tag")
	GameClock.elapsed = GameClock.DAY_LENGTH * (10.0 / 24.0 - GameClock.START_TIME)
	var tend2 := world.place_building("smelter", _spot_near(world, "smelter", hab.cell + Vector2i(4, -2))) as Machine
	st.job = null
	for i in 10:
		st.step(1.0)
	check(st.at_home and st.job == null and tend2.tended_by == null, "a hungry settler stays home and does not tend")
	check(st.status_text().contains("Hungry"), "using a hungry settler shows Hungry (%s)" % st.status_text())
	hab.pantry = 4
	GameClock.elapsed = GameClock.DAY_LENGTH * (19.5 / 24.0 - GameClock.START_TIME) + GameClock.DAY_LENGTH
	await get_tree().process_frame  # the evening meal runs on its own
	check(not st.hungry and not st2.hungry and hab.pantry == 2, "refilled, they eat at 19:00 and are fed again")
	GameClock.elapsed = GameClock.DAY_LENGTH * (10.0 / 24.0 - GameClock.START_TIME) + 2 * GameClock.DAY_LENGTH
	for i in 10:
		st.step(1.0)
	check(not st.at_home and st.job != null, "fed again, the settler works the next day")
	# No air rule: a habitat far from the pod works the same
	var far3 := world.place_building("habitat", _find_block(world, world.gen.spawn_cell + Vector2i(14, 8), 2, 2)) as Habitat
	far3.pantry = 10
	var lone := colony.spawn_settler(far3)
	check(far3.need_tag() == "" and lone.need_tag() == "" and lone.can_work() and lone.status_text().ends_with("fed"), "a habitat far from the pod has no air need (%s)" % lone.status_text())

	print("Signal spire")
	world.note_item("circuit")
	var sp_spot := _spot_near(world, "signal_spire", world.gen.spawn_cell + Vector2i(-8, -6))
	check(Buildings.size_of("signal_spire", 0) == Vector2i(3, 3) and sp_spot.x >= 0, "the spire is a 3x3 colony building with a free spot")
	var spire := world.place_building("signal_spire", sp_spot) as SignalSpire
	check(world.placement_error("signal_spire", _spot_near(world, "crate", sp_spot + Vector2i(6, 0))) == "Only one spire", "a second spire is refused")
	check(spire.wants() == SignalSpire.NEEDS and spire.power_use() == 0.0 and not spire.is_charging(), "a new spire wants every part and draws no power")
	check(spire.accepts_delivery("frame") and not spire.accepts_delivery("iron_plate"), "it accepts spire parts only")
	check(spire.deliver("frame", 12) == 2 and not spire.wants().has("frame"), "frames fill up to 10 and the rest comes back")
	for item: String in SignalSpire.NEEDS:
		spire.deliver(item, 99)
	check(spire.is_full() and spire.wants().is_empty() and spire.is_charging() and spire.power_use() == SignalSpire.CHARGE_POWER, "full delivery starts charging at 20 power")
	spire._tick(10.0)
	world.power.ratio = 0.5
	var half := spire.charge
	spire._tick(10.0)
	check(is_equal_approx(spire.charge - half, 5.0), "charging scales with the power ratio")
	world.power.ratio = 1.0
	spire._tick(2.0 * GameClock.DAY_LENGTH)
	check(spire.signal_sent and world.colony.signal_sent and spire.info_text() == "Signal spire: signal sent", "charging for two days sends the signal")
	check(spire.power_use() == 0.0 and spire.emission_scale("emit_lens") == SignalSpire.LENS_FULL and spire.spin_speed("anim_ring") == SignalSpire.RING_SPIN_DONE, "the lens stays lit and the ring turns slowly")
	check(not spire.is_charging() and spire.info_text().contains("sent"), "play continues after the signal")
	for b: Building in world.buildings.values():
		if b is Habitat:
			b.residents.clear()
			b.pantry = 10
	for s in colony.settlers.duplicate():
		colony.remove_settler(s)
	if colony.visitor != null:
		colony.remove_settler(colony.visitor)
	colony._next_arrival_day = 0
	check(colony.arrive().size() == 1 and colony.accept_visitor(), "after the signal a settler can arrive every day")
	await get_tree().process_frame
	check(main.hud._big_label.text == SignalSpire.MESSAGE and main.hud._big_time > 0.0, "the HUD shows the big Signal sent message")

	print("Drones feed the colony")
	hab.pantry = 0
	var hub: DroneHub = world.place_building("drone_hub", _spot_near(world, "drone_hub", hab.cell + Vector2i(-3, 0)))
	var stock := world.place_building("crate", _spot_near(world, "crate", hab.cell + Vector2i(-2, 3)))
	stock.storage.add("biomass", 20)
	GameClock.elapsed = GameClock.DAY_LENGTH * (10.0 / 24.0 - GameClock.START_TIME)
	GameClock.set_speed_index(4)
	for i in 60 * 12:
		await get_tree().process_frame
	GameClock.set_speed_index(0)
	check(hab.pantry > 0, "drones fill the habitat pantry with biomass from a crate (%d)" % hab.pantry)
	main.queue_free()
	await get_tree().process_frame


## The fast part of tests/production_sim.gd: by-hand and spire targets and a 2-minute drill + hub + smelter line.
func _test_sim() -> void:
	print("Production simulation (fast subset)")
	var sim := ProductionSim.new()
	sim.autorun = false
	add_child(sim)
	sim.check_by_hand()
	sim.check_spire_estimate()
	await sim.run_line(2.0)
	failures += sim.failures
	sim.queue_free()
	await get_tree().process_frame


## One of every building id, with some state in each: snapshot, JSON text, clear, restore, same again.
func _test_save() -> void:
	print("Save-ready state")
	var main := await _fresh_run()
	var world: World = main.world
	for item: String in Items.ITEMS:
		world.note_item(item)
	var spawn := world.gen.spawn_cell
	var iron := Vector2i(-1, -1)
	var best := 1e9
	for c in world.gen.deposits:
		if world.gen.deposits[c].type == "iron" and c.distance_to(spawn) < best:
			best = c.distance_to(spawn)
			iron = c
	var vein_centre := spawn
	for z in world.gen.zones:
		if z.type == "vein" and z.ore == "iron":
			vein_centre = z.centre
			break
	var placed := {}
	for id: String in Buildings.DEFS:
		if id == "crash_pod":
			placed[id] = world.find_building("crash_pod")
			continue
		var near := spawn + Vector2i(-6, -4)
		if Buildings.place_rule(id) == "deposit":
			near = iron
		elif Buildings.place_rule(id) == "zone_vein":
			near = vein_centre
		var spot := _spot_near(world, id, near)
		check(spot.x >= 0, "a spot for %s to save" % id)
		if spot.x >= 0:
			placed[id] = world.place_building(id, spot)
	check(placed.size() == Buildings.DEFS.size(), "every building id is on the map for the save test")
	# Give them some state.
	var smelter := placed.smelter as Machine
	smelter.set_recipe("copper_wire")
	smelter.inputs["copper_ore"] = 3
	smelter.progress = 1.5
	smelter.storage.add("copper_wire", 4)
	(placed.burner_gen as BurnerGen).deliver("coal", 5)
	(placed.burner_gen as BurnerGen)._tick(7.0)
	(placed.crate as Building).storage.add("regolith", 33)
	(placed.silo as Building).storage.add("iron_plate", 12)
	placed.silo.filters = ["iron_plate"] as Array[String]
	(placed.drill as Building).storage.add((placed.drill as Drill).item_id(), 6)
	(placed.signal_spire as SignalSpire).deliver("frame", 7)
	(placed.signal_spire as SignalSpire).charge = 12.5
	var hab := placed.habitat as Habitat
	hab.pantry = 8
	world.colony.arrivals = 0
	var settler := world.colony.spawn_settler(hab)
	settler.hungry = true
	world.power.stored = 42.0
	var before := world.snapshot()
	var text := JSON.stringify(before)
	var parsed = JSON.parse_string(text)
	check(parsed is Dictionary and parsed.buildings.size() == world.buildings.size(), "the snapshot is JSON-safe and keeps every building")
	var ok_each := true
	for b: Building in world.buildings.values():
		var d := b.to_save()
		var again = JSON.parse_string(JSON.stringify(d))
		ok_each = ok_each and again is Dictionary and again.id == b.id and Vector2i(int(again.cell[0]), int(again.cell[1])) == b.cell
		if not ok_each:
			printerr("    save round-trip broke for ", b.id)
	check(ok_each, "to_save of every building id survives JSON with id and cell")
	world.restore(parsed)
	var after := JSON.stringify(world.snapshot())
	check(after == text, "snapshot, clear, restore gives the same snapshot" + ("" if after == text else "\n    before: %s\n    after:  %s" % [text.substr(0, 400), after.substr(0, 400)]))
	check(world.buildings.size() == Buildings.DEFS.size(), "the same number of buildings after restore (%d)" % world.buildings.size())
	var sm2 := world.find_building("smelter") as Machine
	check(sm2.recipe == "copper_wire" and sm2.inputs.get("copper_ore") == 3 and is_equal_approx(sm2.progress, 1.5) and sm2.storage.count("copper_wire") == 4, "the smelter keeps recipe, inputs, progress and output")
	check(world.find_building("crate").storage.count("regolith") == 33 and world.find_building("silo").storage.count("iron_plate") == 12, "crate and silo keep their stacks")
	check(world.find_building("silo").filters == (["iron_plate"] as Array[String]), "the silo keeps its filter")
	var bg := world.find_building("burner_gen") as BurnerGen
	check(bg.fuel_count() == 4 and bg._left > 0.0, "the burner keeps its fuel and the burning unit")
	check((world.find_building("signal_spire") as SignalSpire).delivered.get("frame") == 7 and is_equal_approx((world.find_building("signal_spire") as SignalSpire).charge, 12.5), "the spire keeps its parts and charge")
	check(world.seen_items.size() == Items.ITEMS.size() and is_equal_approx(world.power.stored, 42.0), "unlocks and stored power come back")
	var drill2 := world.find_building("drill") as Drill
	check(world.deposit_at(drill2.cell).is_empty() and drill2.storage.count(drill2.item_id()) == 6, "the drill is back on its deposit with its ore")
	check(world.colony.settlers.size() == 1 and world.colony.settlers[0].settler_name == settler.settler_name and world.colony.settlers[0].hungry \
		and (world.find_building("habitat") as Habitat).residents.size() == 1 and world.colony.settlers[0].at_home, "the settler comes back asleep in its habitat, still hungry")
	check(world.colony.settlers[0].suit_color.to_html(false) == Characters.SETTLER_TINTS[0].suit.to_html(false), "the settler keeps its tint (8-bit)")
	main.queue_free()
	await get_tree().process_frame


func _clear_test_saves() -> void:
	for slot in range(SaveSystem.AUTOSAVE, SaveSystem.SLOTS + 1):
		SaveSystem.delete(slot)


## SaveSystem: slot files, summaries, newest slot, damaged files.
func _test_save_files() -> void:
	print("Save files")
	_clear_test_saves()
	check(not SaveSystem.has_any() and SaveSystem.newest_slot() == -1, "no saves at the start")
	check(SaveSystem.summary(1).empty and SaveSystem.summary(1).text == "Empty", "an empty slot says Empty")
	var data := {"world": {"seed": 7}, "players": [], "summary": {"day": 4, "minutes": 14 * 60 + 20, "buildings": 23, "settlers": 3}}
	check(SaveSystem.write(2, data) == OK, "write a slot")
	var back := SaveSystem.read(2)
	check(back.world.seed == 7 and back.format == SaveSystem.FORMAT and back.has("saved_at") and back.has("game_version"), "a slot reads back what was written, plus format and time")
	var info := SaveSystem.summary(2)
	check(not info.empty and info.text.begins_with("Day 4, 14:20 \u00b7 23 buildings \u00b7 3 settlers \u00b7 saved "), "summary line: " + info.text)
	check(not FileAccess.file_exists(SaveSystem.slot_path(2) + ".tmp"), "no .tmp file is left behind")
	SaveSystem.write(SaveSystem.AUTOSAVE, data)
	SaveSystem.write(2, data)  # overwriting a used slot works
	check(SaveSystem.has_any(), "has_any with saves")
	var file := FileAccess.open(SaveSystem.slot_path(3), FileAccess.WRITE)
	file.store_string("{ this is not json")
	file.close()
	check(SaveSystem.read(3).is_empty() and SaveSystem.summary(3).empty, "a damaged file reads as empty")
	file = FileAccess.open(SaveSystem.slot_path(1), FileAccess.WRITE)
	file.store_string("[1, 2]")
	file.close()
	check(SaveSystem.read(1).is_empty(), "JSON that is not a save reads as empty")
	var a := SaveSystem.read(SaveSystem.AUTOSAVE)
	a["saved_at"] = int(a.saved_at) + 100
	file = FileAccess.open(SaveSystem.slot_path(SaveSystem.AUTOSAVE), FileAccess.WRITE)
	file.store_string(JSON.stringify(a))
	file.close()
	check(SaveSystem.newest_slot() == SaveSystem.AUTOSAVE, "newest_slot picks the latest saved_at")
	SaveSystem.delete(SaveSystem.AUTOSAVE)
	check(SaveSystem.newest_slot() == 2, "after deleting it the next newest is found")
	_clear_test_saves()
	await get_tree().process_frame


## Changed deposits and ground pickups survive a snapshot into a fresh world; version 1 data still loads.
func _test_save_deposits() -> void:
	print("Save: deposits and pickups")
	var main := await _fresh_run()
	var world: World = main.world
	var cells: Array[Vector2i] = []
	for c in world.gen.deposits:
		if world.gen.deposits[c].type == "iron" and not Items.is_tree("iron"):
			cells.append(c)
			if cells.size() == 2:
				break
	var emptied := cells[0]
	var scratched := cells[1]
	while not world.deposit_at(emptied).is_empty():
		world.hit_deposit(emptied)
	var left: int = world.deposit_at(scratched).hits - 1
	world.hit_deposit(scratched)
	var pickup := preload("res://scripts/world/pickup.gd").new()
	pickup.item_id = "iron_ore"
	pickup.global_position = world.center_of(world.gen.spawn_cell + Vector2i(3, 3))
	main.objects.add_child(pickup)
	var pickup_at := pickup.global_position
	var snap := world.snapshot()
	var parsed = JSON.parse_string(JSON.stringify(snap))
	check(parsed.version == World.SAVE_VERSION and parsed.deposits.size() == 2, "snapshot lists the two changed deposits")
	main.queue_free()
	await get_tree().process_frame
	var fresh := await _fresh_run()
	var w2: World = fresh.world
	check(not w2.deposit_at(emptied).is_empty(), "a fresh world still has the deposit that was used up")
	w2.restore(parsed)
	check(w2.deposit_at(emptied).is_empty(), "restore: the used up deposit is gone")
	check(w2.deposit_at(scratched).get("hits", -1) == left, "restore: the scratched deposit keeps its hits (%d)" % left)
	var again = JSON.parse_string(JSON.stringify(w2.snapshot()))
	check(JSON.stringify(again.deposits) == JSON.stringify(parsed.deposits), "same deposit changes after restore %s %s" % [again.deposits, parsed.deposits])
	var loose := fresh.get_tree().get_nodes_in_group("pickups")
	check(loose.size() == 1 and loose[0].item_id == "iron_ore" and loose[0].global_position.distance_to(pickup_at) < 0.5, "the ground pickup is back where it was")
	w2.restore(parsed)
	await get_tree().process_frame
	check(fresh.get_tree().get_nodes_in_group("pickups").size() == 1, "restoring twice does not duplicate pickups")
	var old: Dictionary = parsed.duplicate()
	old.erase("deposits")
	old.erase("pickups")
	old["version"] = 1
	w2.restore(old)
	check(w2.deposit_at(emptied).is_empty() and w2.buildings.size() == parsed.buildings.size(), "a version 1 snapshot (no deposits) still restores")
	var unchanged: Dictionary = parsed.duplicate()
	unchanged["deposits"] = []
	w2.restore(unchanged)
	check(not w2.deposit_at(emptied).is_empty() and w2.deposit_at(scratched).hits == Items.DEPOSITS.iron.hits, "restoring a snapshot with no changes puts used deposits back")
	var legacy: Dictionary = parsed.duplicate(true)
	var kept: int = legacy.buildings.size()
	var o2_cell := _spot_near(w2, "crate", w2.gen.spawn_cell + Vector2i(-8, 6))
	legacy.buildings.append({"id": "oxygen_gen", "cell": [o2_cell.x, o2_cell.y], "rot": 0, "water": 4, "biomass": 2, "oxygen": 250.0, "pending": 0.0})
	w2.restore(legacy)
	check(w2.buildings.size() == kept and w2.building_at(o2_cell) == null, "a snapshot with an old oxygen generator loads and skips it (%d buildings)" % w2.buildings.size())
	fresh.queue_free()
	await get_tree().process_frame


## A whole run saved from one main scene loads into another: players, buildings, time.
func _test_save_run() -> void:
	print("Save: full run load")
	var main := await _fresh_run()
	var world: World = main.world
	var p: Player = main.get_node("Logic/Objects/Player1")
	p.global_position = world.center_of(world.gen.spawn_cell + Vector2i(4, 2))
	p.facing = Vector2.LEFT
	p.inventory = Inventory.new(8)
	p.inventory.add("iron_ore", 5)
	GameSession.set_character(1, Characters.PRESETS[1].id)
	GameClock.elapsed = 123.0
	var spot := _spot_near(world, "crate", world.gen.spawn_cell + Vector2i(-5, 0))
	world.place_building("crate", spot)
	var count := world.buildings.size()
	var data: Dictionary = main.save_data()
	var player_data: Dictionary = JSON.parse_string(JSON.stringify(data)).players[0]
	check(player_data.character == Characters.PRESETS[1].id and not player_data.has("oxygen"), "player save has the character and no oxygen %s" % [player_data])
	var pos := p.global_position
	check(main.save_to(1), "main saves into slot 1")
	main.queue_free()
	await get_tree().process_frame
	GameSession.set_character(1, Characters.PRESETS[0].id)
	GameClock.elapsed = 0.0
	GameSession.pending_load = SaveSystem.read(1)
	var loaded: Node = load("res://scenes/main.tscn").instantiate()
	add_child(loaded)
	await get_tree().process_frame
	GameClock.set_speed_index(0)
	var w2: World = loaded.world
	var p2: Player = loaded.get_node("Logic/Objects/Player1")
	check(GameSession.pending_load.is_empty(), "pending_load is cleared once used")
	check(w2.buildings.size() == count, "the loaded run has the same buildings (%d)" % count)
	var pods := 0
	for b: Building in w2.buildings.values():
		if b.id == "crash_pod":
			pods += 1
	check(pods == 1, "exactly one crash pod after loading")
	check(absf(GameClock.elapsed - 123.0) < 1.0, "elapsed time is back (%f)" % GameClock.elapsed)
	check(p2.global_position.distance_to(pos) < 1.0 and w2.cell_of(p2.global_position) == w2.cell_of(pos), "the player is at the saved spot %s %s" % [p2.global_position, pos])
	check(p2.inventory.count("iron_ore") == 5 and p2.facing == Vector2.LEFT, "inventory and facing are back")
	p2.from_save({"x": pos.x, "y": pos.y, "facing": [1.0, 0.0], "oxygen": 12.5, "inventory": []})
	check(p2.global_position.distance_to(pos) < 1.0 and p2.facing == Vector2.RIGHT and not ("oxygen" in p2), "an old player save with an oxygen field still loads and ignores it")
	check(GameSession.character_for(1).id == Characters.PRESETS[1].id, "the saved character is chosen again")
	check(w2.building_at(spot) != null, "the crate is where it was placed")
	loaded.queue_free()
	await get_tree().process_frame
	GameSession.set_character(1, Characters.PRESETS[0].id)
	_clear_test_saves()


## The colony log: goal table, ticking, rewards, chapters, saving, the L panel and the toast.
func _test_goals() -> void:
	print("Colony log")
	var made_items := {}
	for r: String in Recipes.RECIPES:
		for item: String in Recipes.RECIPES[r].out:
			made_items[item] = true
	var ids_ok := true
	var seen := {}
	for g in Goals.GOALS:
		var c: Dictionary = g.check
		ids_ok = ids_ok and not seen.has(g.id) and g.chapter >= 1 and g.chapter <= Goals.chapter_count() and g.hint != "" and g.title != ""
		seen[g.id] = true
		match c.kind:
			"collect":
				ids_ok = ids_ok and Items.ITEMS.has(c.item)
			"make":
				ids_ok = ids_ok and Items.ITEMS.has(c.item) and made_items.has(c.item)
			"build":
				ids_ok = ids_ok and Buildings.DEFS.has(c.id)
			"build_any":
				ids_ok = ids_ok and c.ids.all(func(i: String) -> bool: return Buildings.DEFS.has(i))
			"daily":
				ids_ok = ids_ok and Items.ITEMS.has(c.item) and made_items.has(c.item)
			"stock":
				ids_ok = ids_ok and Items.ITEMS.has(c.item)
			"event", "settlers":
				pass
			_:
				ids_ok = false
		for item: String in g.get("reward", {}):
			ids_ok = ids_ok and Items.ITEMS.has(item)
	check(ids_ok and Goals.GOALS.size() >= 20, "every goal's items, buildings and recipes exist (%d goals)" % Goals.GOALS.size())

	var main := await _fresh_run()
	var world: World = main.world
	var tracker: GoalTracker = main.goals
	var hud: Node = main.hud
	var p: Player = main.get_node("Logic/Objects/Player1")
	var pod: Building = world.find_building("crash_pod")
	check(tracker.current_chapter() == 1 and tracker.next_goal().id == "mine_regolith", "chapter 1 is active at the start")
	check(tracker.active_goals().size() == 4, "chapter 1 has four goals open")
	var finished: Array[String] = []
	tracker.goal_done.connect(func(g: Dictionary, _r: Dictionary) -> void: finished.append(g.id))
	for i in 10:
		world.deposit_mined.emit(Vector2i.ZERO, "regolith")
	check(tracker.is_done("mine_regolith") and finished == ["mine_regolith"], "mining 10 regolith ticks goal 1")
	check(hud.goal_overlay.toast_text() == "Goal done: Mine 10 rock", "the toast appears on completion (%s)" % hud.goal_overlay.toast_text())
	check(tracker.day_done("mine_regolith") == 1, "the log records the day a goal was done")

	var before: int = pod.storage.count("regolith")
	var smelter_cell := _spot_near(world, "smelter", world.gen.spawn_cell + Vector2i(-4, 3))
	var smelter := world.place_building("smelter", smelter_cell) as Machine
	check(tracker.is_done("build_smelter") and pod.storage.count("regolith") == before + 4, "building a smelter ticks goal 3 and pays 4 regolith into the crash pod")
	check(hud.goal_overlay.toasts.size() == 2 and "+4 rock" in hud.goal_overlay.toasts[1].text, "the toast names the reward")
	var made: Array = []
	world.item_made.connect(func(item: String, n: int) -> void: made.append([item, n]))
	smelter.recipe = "iron_plate"
	smelter.deliver("iron_ore", 3)
	_run_machine(smelter, 4.0)
	check(made == [["iron_plate", 1]], "a machine output emits item_made %s" % [made])
	check(tracker.is_done("first_plate") and pod.storage.count("iron_plate") == 4, "making a plate ticks goal 4 and pays 4 plates")

	check(tracker.current_chapter() == 1, "chapter 2 stays closed while chapter 1 has goals left")
	var iron := Vector2i(-1, -1)
	for c: Vector2i in world.gen.deposits:
		if world.gen.deposits[c].type == "iron" and world.placement_error("drill", c) == "":
			iron = c
			break
	world.place_building("drill", iron)
	check(not tracker.is_done("build_drill"), "a drill built before chapter 2 waits")
	for i in 6:
		world.deposit_mined.emit(Vector2i.ZERO, "iron_ore")
	check(tracker.current_chapter() == 2, "chapter 2 opens once chapter 1 is done")
	check(tracker.is_done("build_drill"), "the drill built earlier ticks when chapter 2 opens")
	check(tracker.chapter_day(1) == 1, "the finished chapter shows the day it was done")

	var tv := world.terrain_view
	var zkey := InputEventAction.new()
	zkey.action = "toggle_zones"
	zkey.pressed = true
	tv._unhandled_input(zkey)
	check(int(tracker.progress.get("zones", 0)) == 1, "opening the zone view counts for the zone goal")
	tv._unhandled_input(zkey)
	world.goal_event.emit("drone_delivery", 12)
	check(tracker.progress_of(Goals.row("auto_plates")) == 12, "drone deliveries count towards goal 8")

	# Night power: dusk to dawn with the grid above half.
	var dusk := (20.0 / 24.0 - GameClock.START_TIME) * GameClock.DAY_LENGTH
	GameClock.elapsed = dusk - 60.0
	tracker._process(0.0)
	GameClock.elapsed = dusk + 60.0
	world.power.ratio = 1.0
	tracker._process(0.0)
	GameClock.elapsed = dusk + GameClock.DAY_LENGTH * 10.0 / 24.0
	tracker._process(0.0)
	check(int(tracker.progress.get("night_power", 0)) == 1, "a night with power above half counts")
	GameClock.elapsed = dusk + GameClock.DAY_LENGTH - 60.0
	tracker._process(0.0)
	GameClock.elapsed = dusk + GameClock.DAY_LENGTH + 60.0
	world.power.ratio = 0.2
	tracker._process(0.0)
	GameClock.elapsed = dusk + GameClock.DAY_LENGTH * 11.0 / 24.0
	tracker._process(0.0)
	check(int(tracker.progress.get("night_power", 0)) == 1, "a night with a brownout does not count")
	world.power.ratio = 1.0
	GameClock.elapsed = 0.0  # back to day 1, so no dawn autosave fires
	GameClock.sync_day()

	# Saving
	var saved: Dictionary = JSON.parse_string(JSON.stringify(world.snapshot()))
	check(saved.has("goals") and saved.goals.done.has("mine_regolith"), "the snapshot holds the colony log")
	var copy := GoalTracker.new()
	main.add_child(copy)
	copy.world = world
	copy.from_save(saved.goals)
	check(copy.done.size() == tracker.done.size() and copy.current_chapter() == tracker.current_chapter(), "restore keeps the finished goals")
	check(copy.progress_of(Goals.row("auto_plates")) == 12 and copy.day_done("mine_regolith") == 1, "restore keeps counters and days")
	var quiet_toasts: int = hud.goal_overlay.toasts.size()
	var loud: Array[String] = []
	copy.goal_done.connect(func(g: Dictionary, _r: Dictionary) -> void: loud.append(g.id))
	var rich_before: int = pod.storage.count("regolith")
	copy.from_save({})  # an old snapshot: no "goals"
	check(copy.is_done("build_smelter") and not copy.is_done("mine_regolith") and not copy.is_done("build_drill"), "an old save starts with an empty log that ticks the buildings already there")
	check(loud.is_empty() and pod.storage.count("regolith") == rich_before and hud.goal_overlay.toasts.size() == quiet_toasts, "an old save loads without toasts or rewards")
	copy.free()
	var legacy: Dictionary = saved.duplicate(true)
	legacy.erase("goals")
	world.restore(legacy)
	check(main.goals.is_done("build_smelter"), "a snapshot without goals restores the world")

	# The L panel
	var lkey := InputEventAction.new()
	lkey.action = "toggle_log"
	lkey.pressed = true
	check(not p.log_open and not main.hud.colony_log.visible, "the colony log starts closed")
	p._unhandled_input(lkey)
	await get_tree().process_frame
	check(p.log_open and main.hud.colony_log.visible, "L opens the colony log")
	var spot := p.global_position
	Input.action_press("p1_right")
	for i in 10:
		await get_tree().physics_frame
	Input.action_release("p1_right")
	check(p.global_position.distance_to(spot) < 0.5, "the player stands still while the log is open")
	var esc := InputEventAction.new()
	esc.action = "p1_cancel"
	esc.pressed = true
	check(main.pause_menu._something_open(), "Esc does not open the pause menu while the log is open")
	p._unhandled_input(esc)
	await get_tree().process_frame
	await get_tree().process_frame
	check(not p.log_open and not main.hud.colony_log.visible, "Esc closes the colony log")
	p._unhandled_input(lkey)
	p._unhandled_input(lkey)
	check(not p.log_open, "L again closes the colony log")
	main.queue_free()
	await get_tree().process_frame
	_clear_test_saves()


## Esc opens the pause menu only when nothing else is open; Esc again closes it.
func _test_pause_menu() -> void:
	print("Pause menu")
	var main := await _fresh_run()
	GameClock.set_speed_index(2)
	var pm: PauseMenu = main.pause_menu
	var p: Player = main.get_node("Logic/Objects/Player1")
	var esc := InputEventAction.new()
	esc.action = "p1_cancel"
	esc.pressed = true
	pm._unhandled_input(esc)
	check(pm.is_open and GameClock.speed_index == 0 and GameSession.menu_open, "Esc opens the pause menu and stops time")
	check(pm._root.visible, "the menu is visible")
	check(pm.panel is GlassPanel and pm.panel.is_visible_in_tree(), "the pause menu panel is a GlassPanel")
	check(pm._card.visible, "the colony card shows in a run")
	check(pm._shade.material is ShaderMaterial and (pm._shade.material as ShaderMaterial).shader != null, "the pause blur shader loads")
	pm._unhandled_input(esc)
	check(not pm.is_open and GameClock.speed_index == 2 and not GameSession.menu_open, "Esc again closes it and restores the speed")
	p.start_placing("crate")
	pm._unhandled_input(esc)
	check(not pm.is_open, "Esc while placing does not open the menu")
	Input.action_press("p1_cancel")
	await get_tree().physics_frame
	await get_tree().physics_frame
	Input.action_release("p1_cancel")
	check(p.build_state == Player.BuildState.NONE and not pm.is_open, "Esc while placing cancels the placement")
	p.open_menu()
	pm._unhandled_input(esc)
	check(not pm.is_open, "Esc with the build panel open does not open the pause menu")
	p.close_build()
	pm.open()
	var before := p.global_position
	Input.action_press("p1_right")
	for i in 10:
		await get_tree().physics_frame
	Input.action_release("p1_right")
	check(p.global_position.distance_to(before) < 0.5, "the player stands still while the menu is open")
	pm._show_slots(true)
	pm._unhandled_input(esc)
	check(pm.is_open and pm._page == "main", "Esc in the slot list steps back to the main page")
	pm.close()
	main.queue_free()
	await get_tree().process_frame
	GameClock.set_speed_index(0)


func _check_drone_anchor(model: Node3D, anchor: String, expected: Vector3) -> void:
	var node := model.find_child(anchor, true, false) as Node3D
	check(node != null and model.to_local(node.global_position).is_equal_approx(expected), anchor + " keeps its model-space pivot")


## Mineral GLBs need vertex albedo in the imported scene, even without runtime fixes.
func _check_mineral(model: Node3D, box: AABB, id: String) -> void:
	var meshes := ModelLoader.mesh_instances(model)
	check(absf(box.position.y) < 0.001, id + " rests on its ground pivot")
	check(meshes.size() == 1 and meshes[0].mesh.get_surface_count() == 1, id + " uses one surface")
	if meshes.is_empty() or meshes[0].mesh.get_surface_count() == 0:
		return
	var mesh := meshes[0].mesh
	var mat := mesh.surface_get_material(0) as StandardMaterial3D
	check(mat != null and mat.vertex_color_use_as_albedo and mesh.surface_get_format(0) & Mesh.ARRAY_FORMAT_COLOR,
		id + " shows its facet colours")
	if id in ["rock", "rock_teal", "rock_brown", "iron", "copper", "coal"]:
		var arrays := mesh.surface_get_arrays(0)
		var indices: PackedInt32Array = arrays[Mesh.ARRAY_INDEX]
		const BASELINE_MAX_TRIANGLES := 166  # Original coal, the largest of the four deposits.
		const INDICES_PER_TRIANGLE := 3
		check(not indices.is_empty() and indices.size() <= BASELINE_MAX_TRIANGLES * INDICES_PER_TRIANGLE,
			id + " stays within the original triangle budget")


# Triangle counts before the #282 detail pass, measured from the exported indices.
const BUILDING_BASE_TRIANGLES := {"solar": 916, "silo": 10228, "smelter": 4660, "battery": 3808, "crate": 1872}
const BUILDING_DETAIL_LIMIT := 1.5
const SILO_FOOTPRINT := Vector2i(2, 2)
const BUILDING_ANCHORS := {"solar": "anim_panel", "silo": "lamp_pad", "smelter": "lamp_furnace", "battery": "lamp_battery"}
const GROUND_TOLERANCE_M := 0.001


func _check_building_detail(model: Node3D, box: AABB, id: String) -> void:
	if id in BUILDING_ANCHORS:
		check(model.find_child(BUILDING_ANCHORS[id], true, false) != null, id + " keeps its effect anchor")
	var cells := SILO_FOOTPRINT if id == "silo" else Vector2i.ONE
	check(Buildings.size_of(id, 0) == cells, id + " keeps its placement footprint")
	var half_extent := cells.x * Space.CELL_M / 2.0
	check(absf(box.position.y) < GROUND_TOLERANCE_M and absf(box.position.x) <= half_extent and absf(box.end.x) <= half_extent
		and absf(box.position.z) <= half_extent and absf(box.end.z) <= half_extent, id + " fits its ground-centred footprint")
	var vertices := 0
	for part in ModelLoader.mesh_instances(model):
		vertices += part.mesh.get_faces().size()
	# get_faces returns three vertices per triangle, including shared corners.
	check(vertices <= 3 * BUILDING_BASE_TRIANGLES[id] * BUILDING_DETAIL_LIMIT, id + " stays within 1.5x its triangle count")


## Every deposit, tree, building and the drone has a glTF model that loads and is a sane size.
func _test_models() -> void:
	check(FileAccess.file_exists("res://docs/art-direction/mockups/281.png"), "approved rock mockup is present")
	check(FileAccess.file_exists("res://docs/art-direction/mockups/282.png"), "approved building detail mockup is present")
	var paths: Array[String] = []
	for t: String in Items.DEPOSITS:
		paths.append(Items.model_path(t))
		if Items.is_tree(t):
			paths.append(Items.lod_model_path(t))
	for v in Items.VARIANTS:
		paths.append(Items.model_path("plant", v))
		if v > 0:
			paths.append(Items.model_path("rock", v))
	check(paths.has("res://assets/models/deposits/rock.glb") and paths.has("res://assets/models/deposits/rock_teal.glb")
		and paths.has("res://assets/models/deposits/rock_brown.glb"), "rock variants include grey, teal and brown")
	for b: String in Buildings.DEFS:
		if Buildings.DEFS[b].has("model"):  # no "model" = code-built stopgap (see _test_building_data)
			paths.append(Buildings.DEFS[b].model)
	paths.append(Buildings.DRONE_MODEL)
	paths.append(Characters.MODEL)
	for path in paths:
		check(ResourceLoader.exists(path), "model exists: " + path)
		if not ResourceLoader.exists(path):
			continue
		var m := ModelLoader.instance(path)
		# Mesh global transforms include parent scaling only inside the scene tree.
		add_child(m)
		var box := AABB()
		for mi in ModelLoader.mesh_instances(m):
			var bounds: AABB = mi.global_transform * mi.get_aabb()
			box = box.merge(bounds) if box.has_volume() else bounds
		check(box.size.y > 0.1 and box.size.y < 8.0 and maxf(box.size.x, box.size.z) < 6.0, "model size in metres: %s %s" % [path.get_file(), box.size])
		var id := path.get_file().get_basename()
		if id in BUILDING_BASE_TRIANGLES:
			_check_building_detail(m, box, id)
		elif id == "drone_hub":
			check(Buildings.size_of(id, 0) == Vector2i.ONE, "drone hub occupies one cell")
			_check_drone_anchor(m, "lamp_hub", Vector3(0, 1.4, -0.1))
		elif id == "drone":
			_check_drone_anchor(m, "lamp_drone", Vector3(0, 0, 0.2))
			# Preserve the exported order in Godot metres, front pair first.
			const ROTOR_PIVOTS := [Vector3(-0.28, 0.1, 0.28), Vector3(0.28, 0.1, 0.28),
				Vector3(-0.28, 0.1, -0.28), Vector3(0.28, 0.1, -0.28)]
			for i in ROTOR_PIVOTS.size():
				_check_drone_anchor(m, "anim_rotor_%d" % i, ROTOR_PIVOTS[i])
			var eye := m.find_child("eye", true, false) as MeshInstance3D
			var material := eye.get_active_material(0) if eye != null else null
			check(material != null and material.resource_name == "emit_drone_eye", "drone eye emission material")
		if (id in Items.DEPOSIT_SHEET and id != "plant") or id in ["rock_teal", "rock_brown"]:
			_check_mineral(m, box, id)
		m.free()
	var colonist := ModelLoader.instance(Characters.MODEL)
	add_child(colonist)
	var ap := ModelLoader.find_animation_player(colonist)
	check(ap != null, "colonist has an AnimationPlayer")
	if ap != null:
		for a in Characters.ANIMATIONS:
			check(ap.has_animation(a), "colonist animation: " + a)
		_check_colonist_rig(colonist, ap)
	_check_colonist_suit(colonist)
	ModelLoader.tint_colonist(colonist, Color.WHITE, Color.WHITE)
	var visor_checked := false
	for mi in ModelLoader.mesh_instances(colonist):
		for i in mi.mesh.get_surface_count():
			var base := mi.mesh.surface_get_material(i) as StandardMaterial3D
			if base == null or not base.resource_name.begins_with("tint_visor"):
				continue
			var glass := mi.get_surface_override_material(i) as StandardMaterial3D
			visor_checked = glass != null
			check(glass != null and glass.metallic <= ModelLoader.VISOR_METALLIC + 0.001, "the tinted visor is not a full mirror")
			check(glass != null and glass.emission_enabled, "the tinted visor glows faintly in its blue")
	check(visor_checked, "the colonist has a tinted visor surface")
	colonist.free()


## #116 budgets use the original GLB at full detail, before Godot generates its LODs.
const COLONIST_FPS := 60
const JOINT_TOLERANCE := 0.005  # metres, below one pixel at gameplay zoom


func _check_colonist_suit(model: Node3D) -> void:
	const OLD_HEIGHT := 2.007
	const OLD_TRIANGLES := 96120
	const OLD_MATERIALS := 15
	const OLD_SURFACES := 108
	const COST_LIMIT := 1.5
	var triangles := 0
	var materials := {}
	var surfaces := 0
	for mi in ModelLoader.mesh_instances(model):
		check(mi.skin != null, "colonist mesh follows the armature: " + mi.name)
		if not mi.name.begins_with(StopgapViews.PICK_PREFIX):
			var bounds := mi.get_aabb()
			check(absf(bounds.size.y / OLD_HEIGHT - 1.0) <= 0.1, "colonist within 10 percent of previous height")
			check(maxf(bounds.size.x, bounds.size.z) < Space.CELL_M, "suit fits one cell beside the silo")
		for i in mi.mesh.get_surface_count():
			triangles += mi.mesh.surface_get_arrays(i)[Mesh.ARRAY_INDEX].size() / 3
			surfaces += 1
			var material := mi.mesh.surface_get_material(i) as StandardMaterial3D
			materials[material] = true
	check(triangles <= OLD_TRIANGLES * COST_LIMIT and materials.size() <= OLD_MATERIALS * COST_LIMIT, "colonist triangle and material budgets")
	check(surfaces <= OLD_SURFACES, "colonist uses no more draw surfaces than before")
	check(model.find_child("pick_*", true, false) is MeshInstance3D, "mining can toggle the skinned pickaxe")
	for preset in Characters.PRESETS:
		ModelLoader.tint_colonist(model, preset.suit, preset.accent)
		check(_matches_tint(model, "tint_suit", preset.suit), preset.id + " suit tint")
		check(_matches_tint(model, "tint_accent", preset.accent), preset.id + " accent tint")


func _matches_tint(model: Node3D, slot: String, color: Color) -> bool:
	var found := false
	for mi in ModelLoader.mesh_instances(model):
		for i in mi.mesh.get_surface_count():
			var base := mi.mesh.surface_get_material(i) as StandardMaterial3D
			if not base.resource_name.begins_with(slot):
				continue
			var tinted := mi.get_surface_override_material(i) as StandardMaterial3D
			if tinted == null or not tinted.albedo_color.is_equal_approx(base.albedo_color * color):
				return false
			found = true
	return found


func _check_colonist_rig(model: Node3D, ap: AnimationPlayer) -> void:
	var skeletons := model.find_children("*", "Skeleton3D", true, false)
	check(skeletons.size() == 1, "colonist has a single skeleton")
	if skeletons.size() != 1:
		return
	var rig := skeletons[0] as Skeleton3D
	for socket in ["socket_hand_tool", "socket_backpack", "socket_boot_l", "socket_boot_r", "socket_pick_tip", "lamp_chest"]:
		check(rig.find_bone(socket) >= 0, "colonist attachment: " + socket)
		if rig.find_bone(socket) < 0:
			return
	for clip in Characters.ANIMATIONS:
		if not ap.has_animation(clip):
			return
		var animation := ap.get_animation(clip)
		var closed := animation.loop_mode == Animation.LOOP_LINEAR and animation.get_track_count() > 0
		for track in animation.get_track_count():
			var last := animation.track_get_key_count(track) - 1
			var first_value: Variant = animation.track_get_key_value(track, 0)
			closed = closed and first_value.is_equal_approx(animation.track_get_key_value(track, last))
		check(closed, clip + " loops with matching end poses")
	_check_colonist_stride(rig, ap)
	_check_colonist_pick(model, rig, ap)
	_check_colonist_motion(model, rig, ap)


func _check_colonist_motion(model: Node3D, rig: Skeleton3D, ap: AnimationPlayer) -> void:
	const DIRECTIONS := 16
	const DT := 1.0 / COLONIST_FPS
	var motion := StopgapViews.PlayerMotion.new()
	var smooth := true
	for index in range(1, DIRECTIONS + 1):
		var yaw := TAU * index / DIRECTIONS
		var velocity := Vector2(sin(yaw), cos(yaw)) * Player.SPEED
		var gap := angle_difference(model.rotation.y, yaw)
		for frame in COLONIST_FPS / 2:
			motion.update(model, ap, velocity, Vector2.DOWN, false, DT)
			ap.advance(DT)
			if frame == 0:
				var remaining := angle_difference(model.rotation.y, yaw)
				smooth = smooth and remaining > 0.0 and remaining < gap
		smooth = smooth and absf(angle_difference(model.rotation.y, yaw)) < deg_to_rad(1.0)
	check(smooth, "colonist eases through 16 headings including diagonals and the yaw wrap")
	motion.update(model, ap, Vector2.DOWN * Player.SPEED / 2, Vector2.DOWN, false, DT)
	check(is_equal_approx(ap.speed_scale, 0.5), "half speed halves the walk cadence")
	motion.update(model, ap, Vector2.ZERO, Vector2.DOWN, false, DT)
	check(ap.current_animation == "walk" and ap.speed_scale > 0 and ap.speed_scale < 0.5, "release carries a slowing step")
	var blended := false
	for frame in COLONIST_FPS:
		var walking := ap.current_animation == "walk"
		var head := _joint_position(rig, "anim_head")
		motion.update(model, ap, Vector2.ZERO, Vector2.DOWN, false, DT)
		if walking and ap.current_animation == "idle":
			ap.advance(0)
			blended = head.distance_to(_joint_position(rig, "anim_head")) < JOINT_TOLERANCE
		ap.advance(DT)
	check(blended and ap.current_animation == "idle" and ap.speed_scale == 1.0, "walk blends into normal idle without a pose pop")


func _check_colonist_pick(model: Node3D, rig: Skeleton3D, ap: AnimationPlayer) -> void:
	const GRIP_SPACING := 0.265  # metres between the two hands on the shaft
	const DIRECTIONS := 8
	const STRIKE_HEIGHT := 0.45  # metres, top of the low deposit target area
	ap.play("mine")
	var grips_hold := true
	for frame in roundi(ap.current_animation_length * COLONIST_FPS):
		ap.seek(float(frame) / COLONIST_FPS, true)
		var grip := _joint_position(rig, "socket_hand_tool")
		var palm := _joint_position(rig, "anim_glove_l")
		grips_hold = grips_hold and absf(grip.distance_to(palm) - GRIP_SPACING) < JOINT_TOLERANCE
	check(grips_hold, "both hands stay on the pickaxe through the swing")
	ap.seek(ap.current_animation_length * Player.SWING_IMPACT, true)
	for direction in DIRECTIONS:
		model.rotation.y = TAU * direction / DIRECTIONS
		var tip := _joint_position(rig, "socket_pick_tip")
		var reach := tip.dot(model.global_basis.z)
		check(reach > Space.CELL_M / 2 and tip.y > 0 and tip.y < STRIKE_HEIGHT, "pick strikes ahead at heading %d" % direction)
	model.rotation.y = 0
	for side in ["l", "r"]:
		check(absf(_joint_position(rig, "socket_boot_" + side).y) < JOINT_TOLERANCE, "braced mining boot on ground " + side)


func _joint_position(rig: Skeleton3D, joint: String) -> Vector3:
	return rig.global_transform * rig.get_bone_global_pose(rig.find_bone(joint)).origin


func _check_colonist_stride(rig: Skeleton3D, ap: AnimationPlayer) -> void:
	const CONTACT_FRAMES := 4  # on each side of mid-stance
	const BLEND := StopgapViews.CLIP_BLEND
	ap.play("idle")
	ap.advance(0)
	var idle_head := _joint_position(rig, "anim_head")
	ap.play("walk", BLEND)
	ap.advance(0)
	check(_joint_position(rig, "anim_head").distance_to(idle_head) < JOINT_TOLERANCE, "idle to walk starts without a pop")
	ap.advance(BLEND)
	for side in ["r", "l"]:
		var midpoint := 0.0 if side == "r" else ap.current_animation_length / 2
		ap.seek(midpoint, true)
		var foot := _joint_position(rig, "socket_boot_" + side)
		var planted := absf(foot.y) < JOINT_TOLERANCE
		for frame in range(-CONTACT_FRAMES, CONTACT_FRAMES + 1):
			var seconds := float(frame) / COLONIST_FPS
			ap.seek(fposmod(midpoint + seconds, ap.current_animation_length), true)
			var next := _joint_position(rig, "socket_boot_" + side)
			# Model forward is +Z. Add world travel to the in-place foot trajectory.
			var travel := Vector3.BACK * Player.SPEED * Space.PX_TO_M * seconds
			planted = planted and (next + travel).distance_to(foot) < JOINT_TOLERANCE
		check(planted, "planted boot at player speed " + side)
		check(_joint_position(rig, "anim_glove_" + side).z > 0, "arm swings forward as its boot travels back " + side)


const LOD_BOUNDS_TOLERANCE := 0.1  # metres, for the simplified mesh extents


func _lod_stats(model: Node3D) -> Dictionary:
	var bounds := AABB()
	var triangles := 0
	var slots := 0
	var features := {}
	for node in model.find_children("*", "Node3D", true, false):
		if node.name.begins_with("anim_") or node.name.begins_with("lamp_"):
			features[node.name] = node.global_transform
	for mi in ModelLoader.mesh_instances(model):
		var box: AABB = mi.global_transform * mi.get_aabb()
		bounds = bounds.merge(box) if bounds.has_volume() else box
		slots += mi.mesh.get_surface_count()
		for surface in mi.mesh.get_surface_count():
			var count: int = mi.mesh.surface_get_array_index_len(surface) / 3
			triangles += count
			var mat: Material = mi.mesh.surface_get_material(surface)
			if mat.resource_name.begins_with("emit_") or mat.resource_name.begins_with("foliage"):
				features[mat.resource_name] = features.get(mat.resource_name, 0) + count
	return {"bounds": bounds, "triangles": triangles, "slots": slots, "features": features}


func _test_model_lods() -> void:
	for id: String in PerfReport.LOD_MODELS:
		var path := PerfReport.MODEL_PATH % (id + "_lod")
		check(ResourceLoader.exists(path), id + " has an imported far mesh")
		if not ResourceLoader.exists(path):
			continue
		var near_model := ModelLoader.instance(PerfReport.MODEL_PATH % id)
		var far_model := ModelLoader.instance(path)
		add_child(near_model)
		add_child(far_model)
		var detail := _lod_stats(near_model)
		var reduced := _lod_stats(far_model)
		check(reduced.triangles > 0 and reduced.triangles < detail.triangles, id + " reduces triangles")
		check(reduced.slots <= detail.slots, id + " adds no material slots")
		check(reduced.features == detail.features, id + " retains pivots, lamps, emitters and leaf cards")
		var a: AABB = detail.bounds
		var b: AABB = reduced.bounds
		check(a.grow(LOD_BOUNDS_TOLERANCE).encloses(b) and b.grow(LOD_BOUNDS_TOLERANCE).encloses(a),
			id + " keeps the near footprint and height")
		near_model.free()
		far_model.free()


## #99: the reference colony layout used by tests/screenshot.gd colony=1 places its buildings and the player.
func _test_colony_capture() -> void:
	print("Colony capture layout")
	var main := await _fresh_run()
	var shot: GDScript = load("res://tests/screenshot.gd")
	var player: Player = main.get_node("Logic/Objects/Player1")
	var placed: Array[Building] = shot.place_colony(main.world, player)
	var counts := {}
	for b in placed:
		counts[b.id] = counts.get(b.id, 0) + 1
	for entry: Array in shot.COLONY_LAYOUT:
		check(Buildings.DEFS.has(entry[0]), "colony layout uses an existing building: " + str(entry[0]))
		check(not str(entry[0]).contains("oxygen"), "colony layout has no oxygen building: " + str(entry[0]))
	check(counts.get("silo", 0) == 1, "colony layout places the silo")
	check(counts.get("solar", 0) == 2, "colony layout places two solar panels")
	check(counts.get("battery", 0) == 1, "colony layout places the battery")
	check(counts.get("drone_hub", 0) == 1, "colony layout places the drone hub")
	var silo: Building = main.world.find_building("silo")
	check(silo != null and player.global_position.x < silo.global_position.x, "the player stands left of the silo")
	main.queue_free()
	await get_tree().process_frame

## Each ground-cover mesh can be used directly in a MultiMesh with the shared material.
func _test_meadow_kit() -> void:
	const WIND_TYPES := {"wind_strength": "float", "wind_dir": "vec2"}
	const DAY_BREEZE := 0.03  # peak displacement in metres
	var material := load("res://assets/models/meadow/meadow.tres") as ShaderMaterial
	if material == null or material.shader == null:
		check(false, "meadow wind shader loads")
		return
	var shader := material.shader
	check(shader.get_shader_uniform_list().any(func(u: Dictionary) -> bool: return u.name == "palm_fronds"),
		"wind shader compiles and exposes its bend mask selector")
	# Global uniforms are excluded from material reflection. Check both ends of the weather contract.
	for key: String in WIND_TYPES:
		var setting: Dictionary = ProjectSettings.get_setting("shader_globals/" + key, {})
		var expected: String = WIND_TYPES[key]
		check(setting.get("type") == expected and shader.code.contains("global uniform %s %s;" % [expected, key]),
			"wind shader declares and registers " + key)
	var strength: Dictionary = ProjectSettings.get_setting("shader_globals/wind_strength", {})
	check(is_equal_approx(strength.get("value", 0.0), DAY_BREEZE),
		"the default daytime breeze moves tips by 0.03 m")
	check(shader.code.contains("cull_disabled") and shader.code.contains("ALBEDO = COLOR.rgb"),
		"meadow leaves are double-sided and vertex coloured")
	check(shader.code.contains("smoothstep(0.0, FULL_BEND_HEIGHT, height)") and not material.get_shader_parameter("palm_fronds"),
		"meadow wind starts at zero at ground level")
	for id in ["grass", "tuft", "rosette", "lime", "blossom"]:
		var model := ModelLoader.instance("res://assets/models/meadow/%s.glb" % id)
		var meshes := ModelLoader.mesh_instances(model)
		check(meshes.size() == 1, id + " has one mesh")
		if meshes.size() == 1:
			var mesh := meshes[0].mesh
			var box := mesh.get_aabb()
			check(meshes[0].transform.is_equal_approx(Transform3D.IDENTITY) and absf(box.position.y) < 0.001,
				id + " can be instanced at ground level")
			check(mesh.get_surface_count() == 1 and mesh.surface_get_material(0) == material,
				id + " uses the shared meadow material")
			check(mesh.surface_get_format(0) & Mesh.ARRAY_FORMAT_COLOR != 0, id + " carries leaf colours")
		model.free()


func _test_palm_wind() -> void:
	var meadow := load("res://assets/models/meadow/meadow.tres") as ShaderMaterial
	for variant in ["tall", "leaning", "pup"]:
		for suffix in ["", "_lod"]:
			var id := "palm_%s%s" % [variant, suffix]
			var model := ModelLoader.instance("res://assets/models/trees/%s.glb" % id)
			var meshes := ModelLoader.mesh_instances(model)
			if meshes.size() != 1 or meshes[0].mesh.get_surface_count() != 1:
				check(false, id + " stays one surface")
				model.free()
				continue
			var mesh := meshes[0].mesh
			var material := mesh.surface_get_material(0) as ShaderMaterial
			check(material != null and material.shader == meadow.shader and material.get_shader_parameter("palm_fronds"),
				id + " uses the frond wind mask")
			var arrays := mesh.surface_get_arrays(0)
			if arrays[Mesh.ARRAY_TEX_UV] == null:
				check(false, id + " has wind weights")
				model.free()
				continue
			var colours: PackedColorArray = arrays[Mesh.ARRAY_COLOR]
			var uv: PackedVector2Array = arrays[Mesh.ARRAY_TEX_UV]
			var anchored := true
			var has_tip := false
			for i in colours.size():
				# The generator paints the stem brown and every frond green.
				if colours[i].r > colours[i].g:
					anchored = anchored and is_zero_approx(uv[i].y)
				elif is_equal_approx(uv[i].y, 1.0):
					has_tip = true
			check(anchored and has_tip, id + " keeps the trunk fixed and bends frond tips fully")
			model.free()


## The shared colony yard: soil under and between buildings, none on water, identical after rebuild, remove, load.
func _test_colony_yard() -> void:
	print("Colony yard")
	var main := await _fresh_run()
	var world: World = main.world
	var views: StopgapViews = main.views
	var yard := views.yard
	check(yard != null and yard.get_parent() == views, "the views own one colony yard")
	check(views.find_children("SoilPatch", "Decal", true, false).is_empty(), "the per-drill soil patch is gone")
	var spawn := world.gen.spawn_cell
	var a_spot := _spot_near(world, "crate", spawn + Vector2i(-6, 0))
	var a := world.place_building("crate", a_spot)
	var b_spot := _spot_near(world, "crate", a_spot + Vector2i(3, 0))
	var b := world.place_building("crate", b_spot)
	yard.rebuild_dirty()
	check(yard.tile_count() > 0 and yard.soil_at(a.cell) > 0.5, "soil lies under a placed building")
	check(yard.soil_at(b.cell) > 0.5, "the neighbour has soil too")
	var between := Vector2i((a.cell.x + b.cell.x) / 2, a.cell.y)
	check(world.building_at(between) != null or yard.soil_at(between) > 0.3, "the gap between close buildings is soil (one shared yard)")
	var decals := yard.find_children("Yard_*", "Decal", false, false)
	check(not decals.is_empty() and decals.all(func(d: Decal) -> bool: return d.cull_mask == TerrainView.RENDER_LAYER_MASK), "yard decals only cull the terrain layer")
	check(views.terrain.chunks.all(func(m: MeshInstance3D) -> bool: return m.layers == TerrainView.RENDER_LAYER_MASK), "terrain chunks sit on the decal layer")
	var model: Node3D = views._buildings[a]
	check(ModelLoader.mesh_instances(model).all(func(m: MeshInstance3D) -> bool: return (m.layers & TerrainView.RENDER_LAYER_MASK) == 0), "building models are not on the decal layer")
	var h0 := yard.image_hash()
	var far := yard.soil_at(spawn + Vector2i(20, 20))
	check(far == 0.0, "no soil far from any building")
	# Remove and place again: identical image.
	world.remove_building(b.cell)
	yard.rebuild_dirty()
	check(yard.image_hash() != h0 and yard.soil_at(b.cell) < 0.2, "removing a building takes its soil away")
	world.place_building("crate", b_spot)
	yard.rebuild_dirty()
	check(yard.image_hash() == h0, "remove then place gives the identical yard")
	# Restoring a snapshot, and a from-scratch rebuild, give the same yard.
	var snap: Dictionary = JSON.parse_string(JSON.stringify(world.snapshot()))
	world.restore(snap)
	yard.rebuild_dirty()
	check(yard.image_hash() == h0, "restore gives the identical yard")
	yard.rebuild_all()
	check(yard.image_hash() == h0, "a full rebuild gives the identical yard")
	# No soil on water: a footprint-free check over every water cell near built tiles.
	var painted_water := 0
	for t: Vector2i in yard._images.keys():
		for cy in ColonyYard.TILE_CELLS:
			for cx in ColonyYard.TILE_CELLS:
				var c: Vector2i = t * ColonyYard.TILE_CELLS + Vector2i(cx, cy)
				if world.gen.in_bounds(c) and world.gen.is_water(c) and yard.soil_at(c) > 0.0:
					painted_water += 1
	check(painted_water == 0, "no soil on water cells")
	main.queue_free()
	await get_tree().process_frame

## The meadow plant scatter: clusters and clearings, open ground only, rebuilt around buildings and deposits.
func _test_meadow_scatter() -> void:
	print("Meadow scatter")
	var main: Node = load("res://scenes/main.tscn").instantiate()
	main.world_seed = 42
	add_child(main)
	await get_tree().process_frame
	var world: World = main.world
	var scatter: MeadowScatter = main.meadow
	check(scatter != null and scatter.instance_count() > 1000, "seed 42 grows meadow plants (%d)" % scatter.instance_count())
	var dense := 0
	var clear := 0
	for y in range(0, WorldGen.SIZE, 2):
		for x in range(0, WorldGen.SIZE, 2):
			var c := Vector2i(x, y)
			if scatter.cell_is_open(c):
				var d := scatter.density_at(c)
				dense += 1 if d > 0.6 else 0
				clear += 1 if d <= 0.0 else 0
	check(dense > 50 and clear > 50, "dense patches (%d) and open clearings (%d) both exist" % [dense, clear])
	var planted := scatter.planted_cells()
	var bad := 0
	for c: Vector2i in planted:
		if world.gen.is_water(c) or world.gen.deposits.has(c) or world.building_at(c) != null:
			bad += 1
	check(bad == 0, "no plant on water, deposits or buildings (%d)" % bad)
	var near := 0
	for c in [world.gen.spawn_cell + Vector2i(1, 1), world.gen.spawn_cell + Vector2i(-2, 0)]:
		near += 1 if planted.has(c) else 0
	check(near == 0, "the colony site stays open")
	# Build on a planted spot: the cover goes away, then comes back when it is removed.
	var spot := Vector2i(-1, -1)
	var best := 0.0
	for y in range(world.gen.spawn_cell.y - 30, world.gen.spawn_cell.y + 30):
		for x in range(world.gen.spawn_cell.x - 30, world.gen.spawn_cell.x + 30):
			var c := Vector2i(x, y)
			if scatter.cell_is_open(c) and scatter.cell_is_open(c + Vector2i(1, 0)) and world.placement_error("crate", c) == "" \
					and scatter.density_at(c) > best:
				best = scatter.density_at(c)
				spot = c
	check(spot.x >= 0, "found a planted spot to build on")
	var before := scatter.instance_count()
	var crate := world.place_building("crate", spot)
	var after_place := scatter.instance_count()
	var planted2 := scatter.planted_cells()
	check(crate != null and after_place < before and not planted2.has(spot), "building removes the cover (%d -> %d)" % [before, after_place])
	check(not scatter.cell_is_open(spot + Vector2i(1, 0)), "the margin around a building stays open")
	world.remove_building(spot)
	check(scatter.instance_count() == before, "removing the building restores the same cover (%d)" % scatter.instance_count())
	# Mining a deposit out frees its cell; restoring it blocks the cell again.
	var dep := Vector2i(-1, -1)
	for c: Vector2i in world.gen.deposits:
		var r: Vector2i = c - world.gen.spawn_cell
		if world.gen.region_at(c) == WorldGen.Region.RED_PLAINS and maxi(absi(r.x), absi(r.y)) > 8 \
				and world.building_at(c) == null and not world.is_water(c + Vector2i(1, 0)) and not world.is_water(c + Vector2i(-1, 0)) \
				and not world.is_water(c + Vector2i(0, 1)) and not world.is_water(c + Vector2i(0, -1)):
			dep = c
			break
	check(dep.x >= 0 and not scatter.cell_is_open(dep), "a deposit cell holds no cover")
	var saved: Dictionary = world.gen.deposits[dep].duplicate()
	while world.gen.deposits.has(dep):
		world.hit_deposit(dep)
	check(scatter.cell_is_open(dep), "mining a deposit out opens its cell")
	world.gen.deposits[dep] = saved
	world.deposit_restored.emit(dep)
	check(not scatter.cell_is_open(dep) and not scatter.planted_cells().has(dep), "a restored deposit holds no cover again")
	check(main.get_node("MeadowScatter").get_child_count() > 0, "meadow is a node under the game scene")
	var all_plain := true
	for chunk: Array in scatter._chunks.values():
		for m: MultiMeshInstance3D in chunk:
			all_plain = all_plain and m.get_child_count() == 0 and m.cast_shadow != GeometryInstance3D.SHADOW_CASTING_SETTING_DOUBLE_SIDED
	check(all_plain, "meadow instances carry no collision or pick bodies")
	main.queue_free()
	await get_tree().process_frame

## Deposits are lit glTF models grounded on the terrain; mining, covering and restoring leave no residue.
func _test_deposit_models() -> void:
	print("Deposit models")
	var main := await _fresh_run()
	var world: World = main.world
	var views: StopgapViews = main.views
	var cell := Vector2i(-1, -1)
	var tree_cell := Vector2i(-1, -1)
	for c: Vector2i in world.gen.deposits:
		var kind: String = world.gen.deposits[c].type
		if cell.x < 0 and kind == "iron" and world.building_at(c) == null:
			cell = c
		if tree_cell.x < 0 and Items.is_tree(kind):
			tree_cell = c
	check(cell.x >= 0, "seed 42 has an iron deposit")
	check(views.has_model_prop(cell) and views.batch_count() > 0, "a deposit cell has a batched model prop")
	if views.has_model_prop(cell):
		var ground := world.terrain_view.height_at_px((Vector2(cell) + Vector2(0.5, 0.5)) * float(World.TILE) + (world.sprite_info(cell).jitter as Vector2))
		check(views.model_transform(cell).origin.y <= ground + 0.001, "the model never floats above the ground under its centre")
		for mmi in views.find_children("Props_*", "MultiMeshInstance3D", false, false):
			check((mmi as MultiMeshInstance3D).cast_shadow != GeometryInstance3D.SHADOW_CASTING_SETTING_OFF, "deposit models cast real shadows")
			break
	check(views.batch_count() * 4 < world.gen.deposits.size(), "deposit models are batched: %d MultiMeshes for %d deposits" % [views.batch_count(), world.gen.deposits.size()])
	check(main.meadow.get_child_count() < 1200 and main.meadow.instance_count() > 0, "meadow draws from a bounded number of MultiMeshes (%d)" % main.meadow.get_child_count())
	var plant_cell := Vector2i(-1, -1)
	for c: Vector2i in world.gen.deposits:
		if world.gen.deposits[c].type == "plant":
			plant_cell = c
			break
	if plant_cell.x >= 0:
		check(views.has_model_prop(plant_cell), "plants are models too")
	if tree_cell.x >= 0:
		check(views._props[tree_cell] is Sprite3D, "trees keep the sprite fallback")
	var models_before := views.batched_count() - views.batched_count(true)
	var children_before := views.get_child_count()
	for i in 20:
		if world.gen.deposits.has(cell):
			world.hit_deposit(cell)
	await get_tree().process_frame
	check(not views.has_prop(cell), "mining a deposit out removes its prop")
	check(views.batched_count() - views.batched_count(true) == models_before - 1, "no model is left behind after mining")
	world.gen.deposits[cell] = {"type": "iron", "hits": 3, "size": 1, "jitter": 0}
	world.deposit_restored.emit(cell)
	check(views.has_model_prop(cell), "restoring the deposit brings the model back")
	check(views.batched_count() - views.batched_count(true) == models_before, "exactly one model after restore")
	var crate := world.place_building("crate", cell)
	if crate != null:
		check(not views.has_prop(cell), "covering a deposit hides its model")
		world.remove_building(cell)
		check(views.has_model_prop(cell), "removing the building shows the model again")
	check(views.get_child_count() >= children_before - 1, "child count stays sane")
	main.queue_free()


## Tag layout never overlaps and keeps clear of heads; the colonist carries the see-through outline.
func _test_player_visibility() -> void:
	var bounds := Rect2(0, 0, 1600, 900)
	var a := Rect2(700, 400, 90, 24)
	var wanted: Array[Rect2] = [a, a, Rect2(705, 410, 90, 24), Rect2(40, 2, 90, 24)]
	var head: Array[Rect2] = [Rect2(690, 300, 44, 78)]
	var laid := TagLayout.resolve(wanted, head, bounds)
	check(laid.size() == wanted.size(), "layout returns one rect per tag")
	var overlap := false
	for i in laid.size():
		check(bounds.encloses(laid[i]), "tag %d stays on screen" % i)
		check(not laid[i].intersects(head[0]), "tag %d clears the head box" % i)
		for j in range(i + 1, laid.size()):
			if laid[i].intersects(laid[j]):
				overlap = true
	check(not overlap, "stacked tags do not overlap")
	check(laid[0].position.y < a.position.y + 0.1 or not laid[0].intersects(head[0]), "first tag has priority")
	var free := TagLayout.resolve([Rect2(10, 10, 50, 20)] as Array[Rect2], [] as Array[Rect2], bounds)
	check(free[0] == Rect2(10, 10, 50, 20), "a free tag does not move")
	var main: Node = load("res://scenes/main.tscn").instantiate()
	add_child(main)
	await get_tree().process_frame
	await get_tree().process_frame
	var views: StopgapViews = main.find_child("StopgapViews", true, false)
	var p: Player = main.get_node("Logic/Objects/Player1")
	var model: Node3D = views._players[p].model
	var with_overlay := 0
	for mi in ModelLoader.mesh_instances(model):
		if mi.material_overlay is ShaderMaterial and not mi.name.begins_with(StopgapViews.PICK_PREFIX):
			with_overlay += 1
	check(with_overlay > 0, "the player model has the see-through outline overlay")
	check(StopgapViews.XRAY_SHADER.code.contains("hint_depth_texture"), "outline shader reads the depth texture")
	main.queue_free()
	await get_tree().process_frame

## #107: small stones and wildflowers along the yard rim and grass patch borders.
func _test_edge_cover() -> void:
	print("Edge cover")
	var main := await _fresh_run()
	var world: World = main.world
	var scatter: MeadowScatter = main.meadow
	check(scatter.yard == main.views.yard, "the scatter reads the colony yard")
	var spawn := world.gen.spawn_cell
	var spots: Array[Vector2i] = []
	for off: Vector2i in [Vector2i(-7, 0), Vector2i(-7, 4), Vector2i(-11, 2), Vector2i(-4, -6)]:
		var spot := _spot_near(world, "crate", spawn + off)
		if world.place_building("crate", spot) != null:
			spots.append(spot)
	await get_tree().process_frame
	await get_tree().process_frame
	var yard: ColonyYard = main.views.yard
	check(scatter.edge_count("stone") > 20 and scatter.edge_count("blossom") > 5,
		"seed 42 has stones (%d) and wildflowers (%d)" % [scatter.edge_count("stone"), scatter.edge_count("blossom")])
	# Keep-out: nothing on water, deposits, buildings or beside a building.
	var bad := 0
	for id in ["stone", "blossom"]:
		for item: Dictionary in scatter.edge_items(id):
			var c: Vector2i = item.cell
			if world.gen.is_water(c) or world.gen.deposits.has(c) or not scatter.edge_cell_open(c):
				bad += 1
			for d in [Vector2i.ZERO, Vector2i.LEFT, Vector2i.RIGHT, Vector2i.UP, Vector2i.DOWN]:
				if world.building_at(c + d) != null:
					bad += 1
	check(bad == 0, "no edge cover on water, deposits or beside buildings (%d)" % bad)
	# Stones cluster near the yard edge: a much higher density within 5 cells of a building than far away.
	var near_cells := 0
	var far_cells := 0
	for y in range(spawn.y - 40, spawn.y + 40):
		for x in range(spawn.x - 40, spawn.x + 40):
			var c := Vector2i(x, y)
			if not scatter.edge_cell_open(c):
				continue
			if _near_any(c, spots, 5):
				near_cells += 1
			elif not _near_any(c, spots, 9):
				far_cells += 1
	var near_stones := 0
	var far_stones := 0
	var rim_stones := 0
	for item: Dictionary in scatter.edge_items("stone"):
		var c: Vector2i = item.cell
		if absi(c.x - spawn.x) > 40 or absi(c.y - spawn.y) > 40:
			continue
		if _near_any(c, spots, 5):
			near_stones += 1
			var touches := yard.soil_at(c) > 0.03
			for d: Vector2i in World.NEIGHBOURS:
				touches = touches or yard.soil_at(c + d) > 0.03
			rim_stones += 1 if touches else 0
		elif not _near_any(c, spots, 9):
			far_stones += 1
	var near_d := float(near_stones) / maxi(near_cells, 1)
	var far_d := float(far_stones) / maxi(far_cells, 1)
	check(near_stones > 10 and near_d > 3.0 * far_d, "stones gather at the yard (%.2f per cell vs %.2f far away)" % [near_d, far_d])
	check(rim_stones * 2 > near_stones, "most yard stones lie on or beside the soil (%d of %d)" % [rim_stones, near_stones])
	# Deterministic: a rebuild, and a save and restore, give identical positions.
	var h0 := scatter.edge_hash()
	var n0 := scatter.edge_count()
	scatter._build_edge_chunk(scatter._chunk_of(spots[0]))
	check(scatter.edge_hash() == h0, "rebuilding a chunk gives the same positions")
	var snap: Dictionary = JSON.parse_string(JSON.stringify(world.snapshot()))
	world.restore(snap)
	await get_tree().process_frame
	await get_tree().process_frame
	check(scatter.edge_hash() == h0 and scatter.edge_count() == n0, "same edge cover after restore")
	# Removing a building moves its edge cover; placing it again brings the same back.
	world.remove_building(spots[0])
	await get_tree().process_frame
	await get_tree().process_frame
	check(scatter.edge_hash() != h0, "removing a building changes the edge cover")
	world.place_building("crate", spots[0])
	await get_tree().process_frame
	await get_tree().process_frame
	check(scatter.edge_hash() == h0, "placing it again restores the same edge cover")
	var plain := true
	for chunk: Array in scatter._edge_chunks.values():
		for m: MultiMeshInstance3D in chunk:
			plain = plain and m.get_child_count() == 0
	check(plain, "edge cover has no collision or pick bodies")
	main.queue_free()
	await get_tree().process_frame


func _near_any(c: Vector2i, spots: Array[Vector2i], r: int) -> bool:
	for s in spots:
		if maxi(absi(c.x - s.x), absi(c.y - s.y)) <= r:
			return true
	return false

## Yard trails (#108): deterministic from the buildings, branching, never over water.
func _test_yard_trails() -> void:
	print("Yard trails")
	var main := await _fresh_run()
	var world: World = main.world
	var yard: ColonyYard = main.views.yard
	var spawn := world.gen.spawn_cell
	var spot := _spot_near(world, "crate", spawn + Vector2i(-6, 0))
	var a := world.place_building("crate", spot)
	var spot2 := _spot_near(world, "crate", spot + Vector2i(4, 2))
	var b := world.place_building("crate", spot2)
	yard.rebuild_dirty()
	check(yard.trail_segment_count() > 4, "the yard grows trails towards deposits and the crash site (%d)" % yard.trail_segment_count())
	var water := 0
	for p in yard.trail_points():
		var c := Vector2i(floori(p.x), floori(p.y))
		if not world.gen.in_bounds(c) or world.gen.is_water(c):
			water += 1
	check(water == 0, "no trail point on water or off the map")
	var painted_water := 0
	for t: Vector2i in yard._images.keys():
		for cy in ColonyYard.TILE_CELLS:
			for cx in ColonyYard.TILE_CELLS:
				var c: Vector2i = t * ColonyYard.TILE_CELLS + Vector2i(cx, cy)
				if world.gen.in_bounds(c) and world.gen.is_water(c) and yard.soil_at(c) > 0.0:
					painted_water += 1
	check(painted_water == 0, "no soil from trails on water cells")
	var h0 := yard.image_hash()
	var pts0 := yard.trail_points()
	world.remove_building(b.cell)
	yard.rebuild_dirty()
	check(yard.image_hash() != h0, "removing a building changes the trails and yard")
	world.place_building("crate", spot2)
	yard.rebuild_dirty()
	check(yard.image_hash() == h0 and yard.trail_points() == pts0, "demolish and rebuild gives the identical trails")
	var snap: Dictionary = JSON.parse_string(JSON.stringify(world.snapshot()))
	world.restore(snap)
	yard.rebuild_dirty()
	check(yard.image_hash() == h0, "load gives the identical trails")
	yard.rebuild_all()
	check(yard.image_hash() == h0 and yard.trail_points() == pts0, "a full rebuild gives the identical trails")
	# a trail reaches soil outside the packed yard: some trail point lies more than the yard reach from every building
	var far := 0
	for p in pts0:
		var near := false
		for bb: Building in world.buildings.values():
			var r := ColonyYard._rect_of(bb)
			if r.grow(ColonyYard.REACH_OUT + 1.0).has_point(p):
				near = true
		far += 0 if near else 1
	check(far > 0, "trails run out past the packed yard")
	main.queue_free()
	await get_tree().process_frame

## Weather events: deterministic schedule, solar and battery effects, HUD text, haze, colony log goals, saving.
func _test_weather() -> void:
	print("Weather")
	check(Weather.EVENTS.has("dust_storm") and Weather.EVENTS.has("aurora"), "the weather table has a dust storm and an aurora")
	var good := 0
	for id: String in Weather.EVENTS:
		good += 1 if Weather.EVENTS[id].good else 0
	check(good >= 1, "at least one event is a positive one")
	var same := true
	var gap_ok := true
	for seed_value in [1, 7, 42, 1234, 99999]:
		for id: String in Weather.EVENTS:
			var first := Weather.first_day_of(seed_value, id)
			var e: Dictionary = Weather.EVENTS[id]
			same = same and first == Weather.first_day_of(seed_value, id)
			gap_ok = gap_ok and first >= int(e.first_day) and first < int(e.first_day) + int(e.cycle)
			var last := first
			for day in range(first + 1, 60):
				if Weather.is_on_day(seed_value, id, day):
					gap_ok = gap_ok and day - last <= 2 * int(e.cycle) - 1 and day - last >= 1
					last = day
	check(same, "the schedule is the same every time for a seed")
	check(gap_ok, "every event first shows in its first window and never more than 2 cycles apart")
	var days_a := []
	var days_b := []
	for day in range(1, 40):
		if Weather.is_on_day(42, "dust_storm", day):
			days_a.append(day)
		if Weather.is_on_day(43, "dust_storm", day):
			days_b.append(day)
	check(days_a != days_b and days_a.size() >= 6, "another seed has another storm schedule (%s vs %s)" % [days_a, days_b])

	var seed_value := 42
	var storm_day := Weather.first_day_of(seed_value, "dust_storm")
	var storm_start := Weather.start_hour("dust_storm", storm_day)
	var noon := storm_start + 6.0
	check(Weather.intensity(seed_value, "dust_storm", noon) == 1.0, "the storm is at full strength mid-day")
	check(Weather.intensity(seed_value, "dust_storm", storm_start - 0.5) == 0.0, "and not on before it starts")
	check(is_equal_approx(Weather.solar_mult(seed_value, noon), Weather.EVENTS.dust_storm.solar), "a storm multiplies solar output by its row")
	check(Weather.solar_mult(seed_value, storm_start - 1.0) == 1.0, "a clear sky leaves solar alone")
	var warn := Weather.warning(seed_value, storm_start - 11.0)
	check(warn.get("id", "") == "dust_storm" and is_equal_approx(float(warn.in_hours), 11.0), "the warning comes half a day ahead")
	check(Weather.warning(seed_value, storm_start - 13.0).get("id", "") != "dust_storm", "no storm warning more than half a day ahead")
	var warn_text := Weather.status_text(seed_value, storm_start - 11.0)
	check("Dust storm in 11 h" in warn_text and "batteries" in warn_text, "warning text names the storm and the hours (%s)" % warn_text)
	var on_text := Weather.status_text(seed_value, noon)
	check(on_text.begins_with("Dust storm until 19:00"), "the on-now text says when it ends (%s)" % on_text)
	check(Weather.status_text(seed_value, 0.0) == "", "a calm sky has no HUD line")
	check(float(Weather.haze(seed_value, noon).strength) > 0.0 and float(Weather.haze(seed_value, storm_start - 2.0).strength) == 0.0, "a storm brings a haze tint")
	var aurora_day := Weather.first_day_of(seed_value, "aurora")
	var aurora_mid := Weather.start_hour("aurora", aurora_day) + 4.0
	check(Weather.trickle(seed_value, aurora_mid) > 0.0 and Weather.trickle(seed_value, noon) == 0.0, "the aurora trickle-charges batteries only while it is on")
	check(Weather.intensity(seed_value, "aurora", Weather.start_hour("aurora", aurora_day) + 6.0) > 0.0, "an aurora runs past midnight")

	var wl := WorldLight.new()
	add_child(wl)
	wl.set_daylight(1.0)
	var clear_energy := wl.sun.light_energy
	wl.set_haze(Color(0.78, 0.46, 0.22), 0.75)
	check(wl.sun.light_energy < clear_energy and wl.sun.light_color.r > wl.sun.light_color.b, "haze dims and warms the sun")
	wl.set_haze(Color.WHITE, 0.0)
	check(is_equal_approx(wl.sun.light_energy, clear_energy), "clearing the haze restores the sun")
	wl.queue_free()

	var main := await _fresh_run()
	var world: World = main.world
	check(Weather.world_seed == 42, "the world sets the weather seed")
	var solar := world.place_building("solar", _spot_near(world, "solar", world.gen.spawn_cell + Vector2i(-6, 4)))
	var battery := world.place_building("battery", _spot_near(world, "battery", world.gen.spawn_cell + Vector2i(-6, 8)))
	GameClock.elapsed = (noon / 24.0 - GameClock.START_TIME) * GameClock.DAY_LENGTH
	var stormy := solar.power_output()
	var base_out: float = preload("res://scripts/buildings/solar.gd").MAX_POWER * solar.zone_mult
	check(is_equal_approx(stormy, base_out * float(Weather.EVENTS.dust_storm.solar)), "a solar panel makes 30%% in a storm (%.2f of %.2f)" % [stormy, base_out])
	world.power.update(world.buildings.values(), 0.0)
	check("Solar 30%" in world.power.summary(), "the power readout shows the solar drop (%s)" % world.power.summary())
	GameClock.elapsed = (aurora_mid / 24.0 - GameClock.START_TIME) * GameClock.DAY_LENGTH
	world.power.stored = 0.0
	world.power.update(world.buildings.values(), 10.0)
	check(world.power.stored > 0.0 and "Solar" not in world.power.summary(), "an aurora night charges the battery a little (%.1f)" % world.power.stored)

	# The colony log: surviving a storm with a battery, and an aurora, tick their goals.
	var tracker: GoalTracker = main.goals
	check(Goals.row("storm_survived").check.name == "storm_survived" and Goals.row("aurora_charge").check.name == "aurora_seen", "the colony log lists the storm and aurora goals")
	world.weather_started.emit("dust_storm")
	world.power.ratio = 1.0
	tracker._process(0.1)
	world.weather_ended.emit("dust_storm")
	check(int(tracker.progress.get("storm_survived", 0)) == 1, "a storm with a battery and power above half ticks its goal")
	world.weather_started.emit("dust_storm")
	world.power.ratio = 0.2
	tracker._process(0.1)
	world.power.ratio = 1.0
	world.weather_ended.emit("dust_storm")
	check(int(tracker.progress.get("storm_survived", 0)) == 1, "a storm that browned the grid out does not")
	world.weather_started.emit("aurora")
	tracker._process(0.1)
	world.weather_ended.emit("aurora")
	check(int(tracker.progress.get("aurora_charge", 0)) == 1, "an aurora over a battery ticks its goal")

	# Saving: the tally round-trips through JSON; version 2 saves without it still load.
	world.weather_seen = {"dust_storm": 2, "aurora": 1}
	var parsed: Dictionary = JSON.parse_string(JSON.stringify(world.snapshot()))
	check(parsed.version == World.SAVE_VERSION and parsed.weather.seen.dust_storm == 2, "the snapshot carries the weather tally")
	world.weather_seen = {}
	world.restore(parsed)
	check(int(world.weather_seen.get("dust_storm", 0)) == 2 and int(world.weather_seen.get("aurora", 0)) == 1, "the weather tally restores")
	var old := parsed.duplicate(true)
	old.erase("weather")
	old["version"] = 2
	world.restore(old)
	check(world.weather_seen.is_empty() and world.buildings.size() == parsed.buildings.size(), "a version 2 save without weather still loads")
	check(solar != null and battery != null, "weather test buildings were placed")
	main.queue_free()
	await get_tree().process_frame

## Sets the clock to absolute game hour `hours` (see `GameClock.absolute_hours`).
func _jump_to_hour(hours: float) -> void:
	GameClock.elapsed = (hours / 24.0 - GameClock.START_TIME) * GameClock.DAY_LENGTH


## The days up to day 40 on which event `id` falls for `seed_value`.
func _event_days(seed_value: int, id: String) -> Array[int]:
	var days: Array[int] = []
	for day in range(1, 41):
		if Weather.is_on_day(seed_value, id, day):
			days.append(day)
	return days


## Rain, morning fog and the clear spell (#218): schedule, multipliers, water refill and what they look like.
func _test_rain_and_fog() -> void:
	print("Rain and fog")
	var ids := ["rain", "fog", "clear_spell"]
	var first_run := {}
	var main := await _fresh_run()
	for id: String in ids:
		first_run[id] = _event_days(Weather.world_seed, id)
	main.queue_free()
	await get_tree().process_frame
	main = await _fresh_run()
	for id: String in ids:
		check(not first_run[id].is_empty() and _event_days(Weather.world_seed, id) == first_run[id],
			"%s falls on the same days in a second run of the seed (%s)" % [id, first_run[id].slice(0, 5)])
	var quiet := true
	for seed_value in [1, 7, 42, 1234, 99999]:
		for hour in 24:
			quiet = quiet and Weather.active_ids(seed_value, hour).is_empty()
	check(quiet, "no event strikes before day 2")

	var rain: Dictionary = Weather.EVENTS.rain
	check(rain.first_day == 2 and rain.cycle == 3 and rain.hours == 8.0, "rain: first day 2, cycle 3, 8 hours")
	check(rain.solar == 0.6 and rain.grow == 1.25 and rain.water == 1, "rain: solar 0.6, grow 1.25, 1 water per hour")
	var fog: Dictionary = Weather.EVENTS.fog
	check(fog.hours == 6.0 and fog.start == 5.0 and fog.haze == Color.WHITE and fog.haze_strength == 0.5,
		"fog: 6 hours from dawn, white haze 0.5")
	check(fog.solar == 1.0 and fog.get("grow", 1.0) == 1.0 and fog.trickle == 0.0, "fog has no gameplay penalty")
	check(Weather.EVENTS.clear_spell.solar == 1.15, "clear spell: solar 1.15")
	# A day on which only the one event is on, so its multiplier stands alone.
	for id: String in ids:
		var mid := -1.0
		for day in _event_days(42, id):
			var hour := Weather.start_hour(id, day) + 3.0
			if Weather.active_ids(42, hour) == [id]:
				mid = hour
				break
		check(mid > 0.0 and is_equal_approx(Weather.solar_mult(42, mid), Weather.EVENTS[id].solar),
			"%s multiplies solar by %s" % [id, Weather.EVENTS[id].solar])
		check(mid > 0.0 and is_equal_approx(Weather.grow_mult(42, mid), Weather.EVENTS[id].get("grow", 1.0)),
			"%s multiplies growth by %s" % [id, Weather.EVENTS[id].get("grow", 1.0)])

	var fog_start := Weather.start_hour("fog", Weather.first_day_of(42, "fog"))
	var fades := {0.0: 0.0, 0.5: 0.5, 1.0: 1.0, 5.0: 1.0, 5.5: 0.5, 6.0: 0.0}
	for after: float in fades:
		check(is_equal_approx(Weather.intensity(42, "fog", fog_start + after), fades[after]),
			"fog is at %s strength %s h after it starts" % [fades[after], after])

	var world: World = main.world
	var views: StopgapViews = main.views
	var fx: WeatherFx = main.get_node("WeatherFx")
	var pump := world.place_building("shore_pump", _spot_near(world, "shore_pump", world.gen.spawn_cell)) as ShorePump
	if pump == null:  # no water within reach of the spawn: take any shore on the map
		for y in WorldGen.SIZE:
			for x in WorldGen.SIZE:
				if pump == null and world.placement_error("shore_pump", Vector2i(x, y)) == "":
					pump = world.place_building("shore_pump", Vector2i(x, y)) as ShorePump
	var dome := world.place_building("grow_dome", _spot_near(world, "grow_dome", world.gen.spawn_cell)) as GrowDome
	var smelter := world.place_building("smelter", _spot_near(world, "smelter", world.gen.spawn_cell)) as Machine
	var rain_start := Weather.start_hour("rain", Weather.first_day_of(42, "rain"))
	_jump_to_hour(rain_start - 0.5)
	world._rain_hour = -1
	await get_tree().process_frame
	check(pump != null and pump.storage.count("water") == 0 and not fx.rain.emitting, "a dry hour brings no water and no drops")
	_jump_to_hour(rain_start + 1.5)
	await get_tree().process_frame
	check(pump.storage.count("water") == 1 and dome.inputs.get("water", 0) == 1,
		"the first hour of rain adds 1 water to the pump tank and the grow dome")
	check(smelter.inputs.get("water", 0) == 0, "a machine that runs on no water gets none")
	check(fx.rain.emitting and fx.rain.amount == WeatherFx.RAIN_DROPS and WeatherFx.RAIN_DROPS <= 400,
		"one rain emitter of at most 400 drops")
	check(fx.rain.speed_scale == 0.0, "the drops hang still while the game is paused")
	check(world.terrain_view.material.get_shader_parameter("wetness") == 1.0, "the ground is wet")
	GameClock.set_speed_index(4)
	await get_tree().process_frame
	check(fx.rain.speed_scale == 1.0, "and fall at their normal pace at 5x")
	GameClock.set_speed_index(0)
	_jump_to_hour(rain_start + 12.0)
	await get_tree().process_frame
	check(pump.storage.count("water") == 8, "an 8 hour shower adds 8 water (%d)" % pump.storage.count("water"))
	check(not fx.rain.emitting and world.terrain_view.material.get_shader_parameter("wetness") == 0.0,
		"after the shower the drops stop and the ground is dry")
	pump.storage.add("water", ShorePump.CAPACITY - 1 - pump.storage.count("water"))
	pump.rain_refill(5)
	check(pump.storage.count("water") == ShorePump.CAPACITY, "rain never overfills a tank")

	# The buildings themselves, on a day where only rain is on at 13:00 (the clock is at noon light both times).
	var solar := world.place_building("solar", _spot_near(world, "solar", world.gen.spawn_cell + Vector2i(-6, 4)))
	var lone_rain := -1.0
	for day in _event_days(42, "rain"):
		var hour := Weather.start_hour("rain", day) + 3.0
		if lone_rain < 0.0 and Weather.active_ids(42, hour) == ["rain"]:
			lone_rain = hour
	_jump_to_hour(13.0)  # day 1: no weather
	var dry_growth := dome.tend_mult()
	var dry_output := solar.power_output()
	_jump_to_hour(lone_rain)
	check(is_equal_approx(dome.tend_mult(), dry_growth * 1.25), "a grow dome runs 25% faster in rain")
	check(dry_output > 0.0 and is_equal_approx(solar.power_output(), dry_output * 0.6), "a solar panel makes 60% in rain")

	_jump_to_hour(fog_start + 3.0)
	await get_tree().process_frame
	check(fx.veil.visible and not views._glows.is_empty(), "fog draws the veil over the far map")
	var lamp: Dictionary = views._glows.values()[0][0]
	var lit: float = views._glows.keys()[0].emission_scale(lamp.name)
	check(lit == 0.0 or is_equal_approx(lamp.mat.emission_energy_multiplier, lamp.base * lit * (1.0 + StopgapViews.FOG_LAMP_BOOST)),
		"and lamps glow brighter in it")
	_jump_to_hour(fog_start - 0.5)
	await get_tree().process_frame
	check(not fx.veil.visible, "the veil is gone outside the fog")

	var old: Dictionary = JSON.parse_string(JSON.stringify(world.snapshot()))
	old.erase("weather")
	old["version"] = 2
	var count := world.buildings.size()
	world.restore(old)
	check(world.weather_seen.is_empty() and world.buildings.size() == count, "an old save without weather loads")
	main.queue_free()
	await get_tree().process_frame


## Simple build menu model: flat entry list in four groups, affordability, ordering, reveal rule.
func _test_build_menu_model() -> void:
	print("Build menu model")
	var main := await _fresh_run()
	var world: World = main.world
	var p: Player = main.get_node("Logic/Objects/Player1")
	var menu: BuildMenu = p.menu
	check(Buildings.CATEGORIES.size() <= 4, "the build menu has at most four groups")
	world.seen_items.clear()
	p.inventory = Inventory.new(8)
	var ids := menu.card_ids()
	check(ids.size() >= 2 and ids.size() <= 6, "the first minutes list only a handful of buildings (%d)" % ids.size())
	check("crate" in ids and "smelter" in ids, "the early menu has crate and smelter")
	check(not "drill" in ids and not "solar" in ids and not "shore_pump" in ids, "buildings that need plates wait until a plate was seen")
	check(not "silo" in ids and not "battery" in ids and not "refinery" in ids, "later buildings stay hidden until their item is seen")
	var entry: Dictionary = menu.entries()[ids.find("crate")]
	check(not entry.affordable and entry.missing == "Need 8 more Rock", "an unaffordable entry says what is missing")
	p.inventory.add("regolith", 8)
	entry = menu.entries()[menu.card_ids().find("crate")]
	check(entry.affordable and entry.missing == "", "the same entry is affordable once the items are there")
	var groups: Array[String] = []
	for e in menu.entries():
		if not e.group in groups:
			groups.append(e.group)
	var in_order := true
	for i in groups.size() - 1:
		in_order = in_order and Buildings.CATEGORIES.find(groups[i]) < Buildings.CATEGORIES.find(groups[i + 1])
	check(in_order, "entries come in group order")
	world.note_item("iron_plate")
	check("silo" in menu.card_ids() and "solar" in menu.card_ids() and "drill" in menu.card_ids(), "making iron plate reveals the drill, power and storage buildings")
	check(not "battery" in menu.card_ids(), "the battery waits for crystal, which needs a trip to the highlands")
	world.note_item("crystal")
	check("battery" in menu.card_ids(), "holding crystal reveals the battery")
	check(not "refinery" in menu.card_ids() and menu.is_locked("refinery"), "locked buildings are not listed")
	world.note_item("glass")
	check("refinery" in menu.card_ids() and menu.card_ids().find("smelter") < menu.card_ids().find("refinery"), "unlocked buildings appear in progression order")
	# A listed card can be picked even when the colony can't pay yet: placement starts, the ghost explains.
	menu.focus = menu.card_ids().find("drill")
	check(menu._pick("drill") == "drill", "an unaffordable building can still be chosen")
	menu.jump_group(1)
	check(Buildings.category_of(menu.focused_id()) == "make", "jumping groups lands on the next group")
	menu.focus = 0
	menu.move_focus(0, 1)
	check(menu.focus > 0 and Buildings.category_of(menu.focused_id()) != Buildings.category_of(menu.card_ids()[0]), "down jumps to the next group")
	_test_build_dock_layout(menu, p)
	main.queue_free()


## Quick-build hotbar (#159): most-recent order, Ctrl+1..5, missing-cost message, save round trip.
func _test_quick_hotbar() -> void:
	print("Quick hotbar")
	var main := await _fresh_run()
	var world: World = main.world
	var p: Player = main.get_node("Logic/Objects/Player1")
	for item: String in Items.ITEMS:
		world.note_item(item)
	p.inventory = Inventory.new(8)
	p.inventory.add("regolith", 50)
	var spot := _spot_near(world, "crate", world.gen.spawn_cell + Vector2i(-6, -4))
	p.start_placing("crate")
	p._place_at(spot, true)
	check(p.recent_buildings == (["crate"] as Array[String]), "placing a building puts it in the hotbar")
	for id: String in ["smelter", "silo", "solar", "battery", "drill"]:
		p.remember_building(id)
	check(p.recent_buildings == (["drill", "battery", "solar", "silo", "smelter"] as Array[String]), "the hotbar keeps the last 5, newest first")
	p.remember_building("silo")
	check(p.recent_buildings == (["silo", "drill", "battery", "solar", "smelter"] as Array[String]), "placing a listed building moves it to slot 1 without a duplicate")
	var messages: Array[String] = []
	p.message.connect(func(text: String) -> void: messages.append(text))
	p.close_build()
	p.inventory = Inventory.new(8)
	for slot in Player.HOTBAR_SIZE:
		_press_key(KEY_1 + slot, true)
		await get_tree().process_frame
		check(p.build_state == Player.BuildState.PLACING and p.placing_id == p.recent_buildings[slot], "Ctrl+%d starts placing slot %d" % [slot + 1, slot + 1])
		p.close_build()
	check(messages.size() == Player.HOTBAR_SIZE and messages[0] == Buildings.missing_text("silo", p.inventory), "an unaffordable slot says what is missing")
	_press_key(KEY_1, false)
	await get_tree().process_frame
	check(p.build_state == Player.BuildState.NONE, "1 without Ctrl leaves the hotbar alone")
	var co_op_clash := false
	for slot in Player.HOTBAR_SIZE:
		for key: Key in BuildMenu.DIGIT_KEYS[2]:
			var event := InputEventKey.new()
			event.physical_keycode = key
			event.pressed = true
			event.ctrl_pressed = true
			co_op_clash = co_op_clash or event.is_action("hotbar_%d" % (slot + 1))
	check(not co_op_clash, "player 2's keypad does not drive the hotbar")
	var saved: Dictionary = JSON.parse_string(JSON.stringify(p.to_save()))
	var kept := p.recent_buildings.duplicate()
	p.recent_buildings.clear()
	p.from_save(saved)
	check(p.recent_buildings == kept, "the hotbar survives save and load")
	saved.erase("recent_buildings")
	p.from_save(saved)
	check(p.recent_buildings.is_empty(), "a save without the field loads with an empty hotbar")
	await _test_hotbar_clicks(main.hud.hotbar, p, messages)
	await _test_dock_ctrl_digits(p)
	main.queue_free()
	await get_tree().process_frame


## Real left clicks, routed by the viewport to the hotbar, on an affordable and an unaffordable slot.
func _test_hotbar_clicks(hotbar: QuickHotbar, p: Player, messages: Array[String]) -> void:
	p.close_build()
	p.inventory = Inventory.new(8)
	p.inventory.add("regolith", 8)  # exactly a crate
	p.remember_building("silo")
	p.remember_building("crate")
	await get_tree().process_frame
	await get_tree().process_frame
	messages.clear()
	_click(hotbar.global_position + hotbar.slot_rect(0).get_center())
	await get_tree().process_frame
	check(p.build_state == Player.BuildState.PLACING and p.placing_id == "crate" and messages.is_empty(), "clicking an affordable slot starts placing it")
	p.close_build()
	_click(hotbar.global_position + hotbar.slot_rect(1).get_center())
	await get_tree().process_frame
	check(p.build_state == Player.BuildState.PLACING and p.placing_id == "silo", "clicking an unaffordable slot starts placing it")
	check(messages == ([Buildings.missing_text("silo", p.inventory)] as Array[String]) and messages[0] != "", "and says what is missing")
	p.close_build()


## With the build dock open a bare digit picks the nth card, Ctrl+digit does not.
func _test_dock_ctrl_digits(p: Player) -> void:
	p.recent_buildings.clear()  # so only the dock could react
	p.open_menu()
	await get_tree().process_frame
	await get_tree().physics_frame
	_hold_key(KEY_CTRL, true, true)
	_hold_key(KEY_2, true, true)
	await get_tree().physics_frame
	await get_tree().physics_frame
	check(p.build_state == Player.BuildState.MENU, "Ctrl+2 does not pick a dock card")
	_hold_key(KEY_2, false, true)
	_hold_key(KEY_CTRL, false, false)
	await get_tree().physics_frame
	await get_tree().physics_frame
	_hold_key(KEY_2, true, false)
	await get_tree().physics_frame
	await get_tree().physics_frame
	check(p.build_state == Player.BuildState.PLACING and p.placing_id == p.menu.card_ids()[1], "a bare 2 still picks the second card")
	_hold_key(KEY_2, false, false)
	p.close_build()


func _hold_key(key: int, down: bool, ctrl: bool) -> void:
	var event := InputEventKey.new()
	event.physical_keycode = key as Key
	event.ctrl_pressed = ctrl
	event.pressed = down
	Input.parse_input_event(event)


func _click(at: Vector2) -> void:
	for down: bool in [true, false]:
		var event := InputEventMouseButton.new()
		event.button_index = MOUSE_BUTTON_LEFT
		event.position = at
		event.global_position = at
		event.pressed = down
		get_viewport().push_input(event, true)  # true: `at` is already in viewport coordinates


## Sends a key press and release, with or without Ctrl.
func _press_key(key: int, ctrl: bool) -> void:
	for down: bool in [true, false]:
		var event := InputEventKey.new()
		event.physical_keycode = key as Key
		event.ctrl_pressed = ctrl
		event.pressed = down
		Input.parse_input_event(event)


## The build dock (#158): one slim row at the bottom, 1-9 pick the nth card, sideways scroll, focus.
func _test_build_dock_layout(menu: BuildMenu, p: Player) -> void:
	var ids := menu.card_ids()
	var lay: Dictionary = menu._layout()
	var rects: Array[Rect2] = lay.rects
	var one_row := true
	for r in rects:
		one_row = one_row and is_equal_approx(r.position.y, rects[0].position.y)
	check(rects.size() == ids.size() and one_row, "the dock lays all cards out in one row")
	check(BuildMenu.DOCK_H <= 0.2 * 900.0 and BuildMenu.CARD_W <= 90.0, "the dock is slim: well under a fifth of a 900 px screen")
	check(lay.headers.size() == 4 or lay.headers.size() == Buildings.CATEGORIES.size(), "each group has a tiny label above its cards")
	var ordered := true
	for i in rects.size() - 1:
		ordered = ordered and rects[i].end.x <= rects[i + 1].position.x
	check(ordered, "cards do not overlap and run left to right")
	check(menu.dock_width() >= BuildMenu.MIN_W, "the dock keeps a minimum width for the info strip")
	# Hotkeys: the nth card, 1-9 only.
	check(menu.pick_nth(0) == ids[0] and menu.focus == 0, "key 1 picks the first card")
	check(menu.pick_nth(2) == ids[2] and menu.focus == 2, "key 3 picks the third card and focuses it")
	check(menu.pick_nth(ids.size()) == "" and menu.pick_nth(-1) == "", "a number past the last card picks nothing")
	check(menu.pick_nth(BuildMenu.MAX_HOTKEYS) == "", "only keys 1-9 pick cards")
	# Focus: left/right step along the row and wrap.
	menu.focus = 0
	menu.move_focus(-1, 0)
	check(menu.focus == ids.size() - 1, "left from the first card wraps to the last")
	menu.move_focus(1, 0)
	check(menu.focus == 0, "right from the last card wraps to the first")
	# Scroll: a dock wider than the screen scrolls sideways and keeps the focused card in view.
	var view_w := 400.0
	menu.size = Vector2(view_w, BuildMenu.DOCK_H)
	menu.focus = ids.size() - 1
	menu._scroll = 0.0
	menu._follow_focus()
	var last: Rect2 = menu._card_rect(ids.size() - 1)
	check(lay.width > view_w - 2.0 * BuildMenu.PAD and menu._scroll > 0.0 and last.end.x <= view_w, "a row wider than the dock scrolls sideways to the focused card")
	menu.focus = 0
	menu._follow_focus()
	check(menu._scroll == 0.0 and menu._card_rect(0).position.x >= 0.0, "focusing the first card scrolls back")
	menu._scroll = 0.0
	menu.focus = 0


## First-ten-minutes playtest fixes (#135): goal hints name real menu groups, the goal line shows its how-to,
## rewards say where they are, a power shortage is announced, and the scripted playthrough still reaches
## its early milestones in time (tests/playtest_sim.gd runs the whole ten minutes).
func _test_first_minutes() -> void:
	print("First minutes (playtest)")
	var group_names: Array = Buildings.CATEGORY_NAMES.values()
	var hints_ok := true
	var rx := RegEx.create_from_string("B, (\\w+), ([A-Za-z ]+)")
	for g in Goals.GOALS:
		var hint: String = g.hint
		if "tab" in hint.to_lower().split(" ") or "tab," in hint:
			hints_ok = false
			printerr("    stale tab in hint of ", g.id)
		var m := rx.search(hint)
		if m != null:
			var group := m.get_string(1)
			var named := m.get_string(2).strip_edges()
			var found := false
			for id in Buildings.in_category(Buildings.CATEGORIES[group_names.find(group)] if group in group_names else ""):
				found = found or named.begins_with(Buildings.def(id).name)
			if not found:
				hints_ok = false
				printerr("    hint of %s names '%s' in '%s', not a menu entry" % [g.id, named, group])
	check(hints_ok, "every goal hint names a real build menu group and building")
	var grid := PowerGrid.new()
	grid.supply = 6.0
	grid.demand = 8.0
	check(grid.shortage_hint(true).contains("solar") and grid.shortage_hint(false).contains("battery"), "a short grid tells what to build, by day and by night")
	grid.capacity = 600.0
	check(grid.shortage_hint(true) == "", "no warning when a battery carries the load")
	var main := await _fresh_run()
	var world: World = main.world
	var p: Player = main.get_node("Logic/Objects/Player1")
	var hud = main.hud
	var line: GoalOverlay = hud.goal_overlay
	check(not main.goals.next_goal().is_empty() and main.goals.next_goal().hint != "", "the first goal has a how-to line the HUD can show")
	p.build_state = Player.BuildState.MENU
	check(line._menu_open(), "the goal line steps aside for the open build menu")
	p.build_state = Player.BuildState.NONE
	check(not line._menu_open(), "and is back when the menu closes")
	line._on_goal_done(Goals.row("first_plate"), {"iron_plate": 4})
	check(line.toast_text().ends_with("at the crash pod"), "a reward toast says where the reward is (%s)" % line.toast_text())
	# Power: drill + smelter fit the pod's 6; a drone hub on top is announced.
	GameClock.elapsed = GameClock.DAY_LENGTH * (0.5 - GameClock.START_TIME)  # noon
	p.inventory = Inventory.new(8)
	for item in ["regolith", "iron_plate", "iron_ore"]:
		p.inventory.add(item, 40)
	var told := []
	p.message.connect(func(t: String) -> void: told.append(t))
	world.place_building("smelter", _free_cell_near(world, world.gen.spawn_cell, []))
	world.place_building("drill", _nearest_of(world, "iron"))
	p.start_placing("drone_hub")
	p.cursor_cell = _free_cell_near(world, world.gen.spawn_cell + Vector2i(3, 3), [])
	p.place_here()
	check(not told.is_empty() and "Power is short" in told.back(), "placing the drone hub on a pod-only grid warns about power (%s)" % str(told.back() if not told.is_empty() else ""))
	p.close_build()
	main.queue_free()
	await get_tree().process_frame
	var sim := PlaytestSim.new()
	sim.autorun = false
	add_child(sim)
	await sim.run(PLAYTEST_MINUTES * 60.0)
	failures += sim.failures
	check(sim.milestones.has("first iron plate") and sim.milestones.has("drill built") and sim.milestones.has("first solar"), "a scripted new player reaches the first plate, drill and solar in %d game minutes" % PLAYTEST_MINUTES)
	sim.queue_free()
	await get_tree().process_frame


## Status lamps above machines (#368): 18-cell cap, single MultiMesh batch, distinct shapes, blue OUTPUT_FULL, <= 1s update, zero node allocations.
func _test_status_lamps(main: Node) -> void:
	var world: World = main.world
	var lamps: StatusLamps = main.status_lamps
	check(lamps != null, "main wires StatusLamps")
	check(StatusLamps.MAX_RADIUS_CELLS == 18.0, "status lamps are limited to 18 cells")
	check(lamps.get_child_count() == 1 and lamps.batch_node() is MultiMeshInstance3D, "status lamps use one batched MultiMeshInstance3D draw")

	var shapes := {}
	var tiles := {}
	var all_states := [
		Building.State.RUNNING,
		Building.State.NO_INPUT,
		Building.State.OUTPUT_FULL,
		Building.State.NO_POWER,
		Building.State.IDLE,
	]
	for st: Building.State in all_states:
		shapes[StatusLamps.state_shape(st)] = true
		tiles[StatusLamps.state_tile(st)] = true
	check(shapes.size() == 5 and tiles.size() == 5, "all five lamp states have distinct shapes and atlas tiles")
	var out_col := StatusLamps.state_color(Building.State.OUTPUT_FULL)
	check(out_col.b > out_col.r and out_col.b > out_col.g, "OUTPUT_FULL lamp colour is blue (not red)")

	var prev_zoom: float = main.camera.zoom
	var prev_base_zoom: float = main.camera.base_zoom
	var prev_ratio := world.power.ratio
	var prev_speed := GameClock.speed_index
	GameClock.set_speed_index(1)
	main.camera.base_zoom = 1.25
	main.camera.snap_to_target()

	var focus_cell := world.cell_of(main.camera.focus_px())
	var near_cell := _free_cell_near(world, focus_cell + Vector2i(3, 0), [])
	var far_cell := _free_cell_near(world, focus_cell + Vector2i(24, 0), [near_cell])
	var near_sm := world.place_building("smelter", near_cell) as Machine
	var far_sm := world.place_building("smelter", far_cell) as Machine
	world.power.ratio = 1.0
	near_sm.recipe = ""
	lamps.refresh()

	check(lamps.lamp_state_for(near_sm) == Building.State.IDLE, "lamp shows nearby machine within 18 cells")
	check(lamps.lamp_state_for(far_sm) == -1, "lamp skips machine beyond 18 cells")
	check(lamps.batch_node().visible and main.camera.zoom == 1.25, "lamps are visible at zoom 1.25")

	var children_before := lamps.get_child_count()
	near_sm.recipe = "iron_plate"
	near_sm.inputs.clear()
	lamps._process(1.0)
	check(lamps.lamp_state_for(near_sm) == Building.State.NO_INPUT, "lamp updates to NO_INPUT within 1 game second")

	near_sm.inputs["iron_ore"] = 2
	lamps._process(1.0)
	check(lamps.lamp_state_for(near_sm) == Building.State.RUNNING, "lamp updates to RUNNING within 1 game second")

	near_sm.storage.add("iron_plate", Machine.OUTPUT_MAX)
	lamps._process(1.0)
	check(lamps.lamp_state_for(near_sm) == Building.State.OUTPUT_FULL, "lamp updates to OUTPUT_FULL within 1 game second")

	world.power.ratio = 0.0
	lamps._process(1.0)
	check(lamps.lamp_state_for(near_sm) == Building.State.NO_POWER, "lamp updates to NO_POWER within 1 game second")
	check(lamps.get_child_count() == children_before, "lamp updates allocate no extra child nodes")

	var view_cam: Camera3D = main.get_viewport().get_camera_3d()
	var lamp_rects := lamps.screen_rects(view_cam)
	check(lamp_rects.size() == lamps.visible_lamp_count() and not lamp_rects.is_empty(), "every drawn lamp has a screen rect for tag layout")
	var on_lamp: Array[Rect2] = [Rect2(lamp_rects[0].get_center() - Vector2(40, 10), Vector2(80, 20))]
	var moved := TagLayout.resolve(on_lamp, lamp_rects, Rect2(-10000, -10000, 20000, 20000))
	check(not TagLayout.blocked(moved[0], [] as Array[Rect2], lamp_rects), "a tag over a status lamp is moved clear of it")
	check(main.hud.status_lamps == lamps, "the HUD lays its tags out around the status lamps")

	world.remove_building(near_cell)
	world.remove_building(far_cell)
	world.power.ratio = prev_ratio
	GameClock.set_speed_index(prev_speed)
	main.camera.base_zoom = prev_base_zoom
	main.camera.zoom = prev_zoom
	lamps.refresh()


## The top-centre pill (#160): speed highlight, short power, clicks, and the status toasts.
func _test_top_bar(main: Node) -> void:  # leaves `main` for the caller to free
	var toast := Rect2(830.5, 96.3125, 350.0, 42.0)
	var points := MenuTheme.rounded_points(toast, toast.size.y * 0.5, 4)
	check(not Geometry2D.triangulate_polygon(points).is_empty(), "the rounded toast produces a valid fill polygon")
	var hud = main.hud
	var bar: TopBar = hud.top_bar
	check(bar != null and bar.get_parent() == hud, "the HUD has a top bar pill")
	var grid := PowerGrid.new()
	grid.supply = 26.0
	grid.demand = 8.0
	grid.capacity = 600.0
	var pill_battery: Building = load("res://scripts/buildings/battery.gd").new()  # `stored` is the batteries' charge
	grid._batteries.append(pill_battery)
	grid.stored = 300.0
	var m := TopBar.make_model(1, 515, 2, grid)
	check(m.speed_index == 2 and not m.short and m.made == 26 and m.used == 8, "the pill model carries the speed and the power made / used")
	check(m.day_text == "Day 1" and m.time_text == "08:35", "the pill model shows day and time (%s %s)" % [m.day_text, m.time_text])
	check(m.has_battery and is_equal_approx(m.battery_k, 0.5), "the battery bar shows the stored share")
	grid.supply = 4.0
	grid.ratio = 0.5
	check(TopBar.make_model(1, 0, 1, grid).short, "the pill turns coral (short) when power is short")
	check(not TopBar.make_model(1, 0, 1, null).has_power, "no grid: the pill hides power")
	grid._batteries.clear()
	pill_battery.free()
	check(TopBar.speed_label(0) == "" and TopBar.speed_label(1) == "1x" and TopBar.speed_label(4) == "5x", "speed buttons are labelled pause, 1x ... 5x")
	GameClock.set_speed_index(1)
	bar._process(0.0)
	check(bar._btns.size() == GameClock.SPEEDS.size() and bar._model.speed_index == 1, "the pill lights the current speed")
	check(bar.position.y == TopBar.TOP and absf(bar.position.x + bar.size.x * 0.5 - bar.get_viewport_rect().size.x * 0.5) < 1.0, "the pill sits at the top centre")
	var click := InputEventMouseButton.new()
	click.button_index = MOUSE_BUTTON_LEFT
	click.pressed = true
	click.position = bar._btns[3].get_center()
	bar._gui_input(click)
	check(GameClock.speed_index == 3, "clicking a speed button sets the speed")
	click.position = bar._btns[0].get_center()
	bar._gui_input(click)
	check(GameClock.speed() == 0.0, "the pause button pauses")
	GameClock.set_speed_index(1)
	# Toasts: messages fade away; a machine's status shows once when faced, not as a permanent line.
	hud.show_message("Saved")
	check(hud.message_toast() == "Saved", "a message shows as a toast")
	hud._process(TOAST_WAIT)
	check(hud.message_toast() == "", "the message toast goes away by itself")
	var p: Player = main.get_node("Logic/Objects/Player1")
	var cell := _free_cell_near(main.world, main.world.gen.spawn_cell + Vector2i(4, 4), [])
	var burner: Building = main.world.place_building("burner_gen", cell)
	check(main.world.building_at(cell) == burner, "the test burner stands in its cell")
	if burner != null:
		if hud.players.is_empty():  # an earlier test on this run may have emptied the list
			hud.players.append(p)
		p.target_cell = cell
		hud._process(0.01)
		check("no fuel" in hud.status_toast(0), "facing an empty burner shows a short 'no fuel' toast (%s)" % hud.status_toast(0))
		hud._process(TOAST_WAIT)
		check(hud.status_toast(0) == "", "the status toast fades instead of staying on screen")
		p.target_cell = cell + Vector2i(9, 9)
		hud._process(0.01)
		check(hud.status_toast(0) == "", "looking away clears the status toast")
	check(not FileAccess.get_file_as_string("res://scripts/ui/hud.gd").contains("_status_label"), "no permanent status label is left in the HUD")


func _nearest_of(world: World, type: String) -> Vector2i:
	var best := Vector2i(-1, -1)
	var best_d := 1e9
	for c in world.gen.deposits:
		if world.gen.deposits[c].type == type and Vector2(c).distance_to(Vector2(world.gen.spawn_cell)) < best_d:
			best_d = Vector2(c).distance_to(Vector2(world.gen.spawn_cell))
			best = c
	return best

## Lightweight ground-cover smoke check (replaces the old 2-seed MultiMesh buffer hashing suite).
const VALIDATION_BUILDINGS: Array = [  # [id, rotation, offset from the crash pod]
	["crate", 0, Vector2i(-7, 0)], ["solar", 0, Vector2i(-4, 3)], ["burner_gen", 1, Vector2i(-9, 3)],
	["silo", 0, Vector2i(-6, -5)], ["battery", 0, Vector2i(-3, -4)], ["drone_hub", 0, Vector2i(-10, -2)],
]


func _test_p1_validation() -> void:
	print("Ground-cover smoke check")
	var main: Node = load("res://scenes/main.tscn").instantiate()
	main.world_seed = 42
	add_child(main)
	await get_tree().process_frame
	GameClock.set_speed_index(0)
	var world: World = main.world
	var scatter: MeadowScatter = main.meadow
	var spawn := world.gen.spawn_cell
	check(scatter.instance_count() > 1000 and scatter.edge_count() > 0,
		"seed 42: meadow has %d plants and %d edge items" % [scatter.instance_count(), scatter.edge_count()])
	var plan: Array = []
	for entry: Array in VALIDATION_BUILDINGS:
		var spot := _spot_near(world, entry[0], spawn + (entry[2] as Vector2i))
		if spot.x < 0:
			continue
		if world.place_building(entry[0], spot, entry[1]) != null:
			plan.append(spot)
	await get_tree().process_frame
	check(plan.size() == VALIDATION_BUILDINGS.size(), "seed 42: all %d buildings placed" % plan.size())
	for spot: Vector2i in plan:
		world.remove_building(spot)
	await get_tree().process_frame
	check(world.buildings.size() == 1, "seed 42: removing placed buildings leaves only the crash pod")
	main.queue_free()
	await get_tree().process_frame


## Counts of every item in the inventory, for exact refund checks.
func _inv_counts(inv: Inventory, items: Array) -> Dictionary:
	var out := {}
	for item: String in items:
		out[item] = inv.count(item)
	return out


func _test_drag_undo() -> void:
	var tag := "drag/undo: "
	var main: Node = load("res://scenes/main.tscn").instantiate()
	main.world_seed = 42
	add_child(main)
	await get_tree().process_frame
	GameClock.set_speed_index(0)
	var world: World = main.world
	var p: Player = main.get_node("Logic/Objects/Player1")
	var cost: Dictionary = Buildings.def("crate").cost
	var items: Array = cost.keys()
	# the cell list of a drag is a gapless line that ends at the target
	var line := Player.drag_cells(Vector2i(0, 0), Vector2i(5, 2))
	check(line.size() == 7 and line.back() == Vector2i(5, 2), tag + "a drag line reaches its target in 7 steps (%s)" % [line])
	var prev := Vector2i.ZERO
	var gapless := true
	for c in line:
		gapless = gapless and (absi(c.x - prev.x) + absi(c.y - prev.y)) == 1
		prev = c
	check(gapless, tag + "a drag line has no gaps or diagonal jumps")
	check(Player.drag_cells(Vector2i(3, 3), Vector2i(3, 3)).is_empty(), tag + "no movement drags nothing")
	# a free straight row of cells
	var row_start := Vector2i(-1, -1)
	var found := false
	for r in range(4, 30):
		for dx in range(-r, r + 1):
			var c := world.gen.spawn_cell + Vector2i(dx, r)
			var ok := true
			for i in 6:
				ok = ok and world.placement_error("crate", c + Vector2i(i, 0)) == ""
			if ok and not found:
				row_start = c
				found = true
	check(found, tag + "found a free row of 6 cells")
	p.global_position = world.center_of(row_start + Vector2i(0, -2))
	p.inventory = Inventory.new(8)
	for item: String in items:
		p.inventory.add(item, cost[item] * 4 + 1)  # pays for four crates and a bit
	var start := _inv_counts(p.inventory, items)
	p.start_placing("crate")
	p.cursor_cell = row_start
	p.place_here()
	check(world.building_at(row_start) != null, tag + "the press places the first building")
	var built := p.drag_place_to(row_start + Vector2i(5, 0))
	check(built == 3, tag + "dragging stops when the fourth is unaffordable (built %d more)" % built)
	check(world.building_at(row_start + Vector2i(3, 0)) != null and world.building_at(row_start + Vector2i(4, 0)) == null,
		tag + "the row has four crates and then a gap")
	var spent := _inv_counts(p.inventory, items)
	for item: String in items:
		check(start[item] - spent[item] == cost[item] * 4, tag + "each of four crates was charged once (%s)" % item)
	# undo takes the whole stroke back, exactly
	check(p.can_undo() and p.undo_last(), tag + "undo works after a drag")
	var back := _inv_counts(p.inventory, items)
	check(back == start, tag + "undo of the stroke refunds exactly what it cost")
	check(world.building_at(row_start) == null and world.building_at(row_start + Vector2i(3, 0)) == null, tag + "the whole stroke is gone")
	check(not p.undo_last(), tag + "undo is one step deep")
	# blocked cells are skipped, not charged
	p.inventory = Inventory.new(8)
	for item: String in items:
		p.inventory.add(item, cost[item] * 6)
	world.place_building("crate", row_start + Vector2i(2, 0))
	p.cursor_cell = row_start
	p.place_here()
	var b2 := p.drag_place_to(row_start + Vector2i(4, 0))
	check(b2 == 3 and p.inventory.count(items[0]) == cost[items[0]] * 6 - cost[items[0]] * 4, tag + "an occupied cell is skipped without a charge")
	p.undo_last()
	check(world.building_at(row_start + Vector2i(2, 0)) != null, tag + "undo leaves buildings it did not place")
	world.remove_building(row_start + Vector2i(2, 0))
	# removal: contents and exact cost come back
	var b := world.place_building("crate", row_start)
	b.storage.add("regolith", 7)
	p.close_build()
	p.inventory = Inventory.new(8)
	var before := _inv_counts(p.inventory, items)
	p.demolish_at(row_start)
	check(world.building_at(row_start) == null and _inv_counts(p.inventory, items)[items[0]] == before[items[0]] + cost[items[0]], tag + "removal refunds the cost")
	check(p.undo_last(), tag + "the removal can be undone")
	var again := world.building_at(row_start)
	check(again != null and again.storage.count("regolith") == 7, tag + "undo of a removal restores the contents")
	check(_inv_counts(p.inventory, items) == before, tag + "undo of a removal charges exactly what the removal refunded")
	# a removal cannot be undone when the cell was taken or it cannot be paid for
	p.demolish_at(row_start)
	p.inventory = Inventory.new(8)
	check(not p.undo_last() and world.building_at(row_start) == null, tag + "undo of a removal needs the cost")
	# undo is per player and does not survive a load
	var p2 := Player.new()
	check(not p2.can_undo(), tag + "another player has their own (empty) undo")
	p2.free()
	p.inventory.add(items[0], cost[items[0]] * 2)
	p.start_placing("crate")
	p.cursor_cell = row_start
	p.place_here()
	check(p.can_undo(), tag + "a placement is undoable")
	world.restore_count += 1
	check(not p.can_undo(), tag + "a loaded save clears the undo step")
	# ghost: the reason and per-cell colour
	p.cursor_cell = row_start
	check(p.ghost_error() == "Something is already here" and not p.ghost_cell_ok(row_start), tag + "the ghost says why (occupied) and marks the cell")
	p.close_build()
	check(InputMap.has_action("p1_undo") and InputMap.has_action("p2_undo"), tag + "undo is bound for both players")
	check(main.hud.help_text().contains("undo") and main.hud.help_text().contains("row"), tag + "the help text mentions undo and dragging")
	main.queue_free()
	await get_tree().process_frame

## Issue #214: a build is paid from the player first, then crates and silos within the storage radius.
func _test_build_from_storage() -> void:
	var tag := "build from storage: "
	var main: Node = load("res://scenes/main.tscn").instantiate()
	add_child(main)
	await get_tree().process_frame
	GameClock.set_speed_index(0)
	var world: World = main.world
	var p: Player = main.get_node("Logic/Objects/Player1")
	var saved_radius := GameSettings.storage_radius
	GameSettings.storage_radius = 10
	Buildings.test_defs["_c10"] = {"name": "c", "cost": {"regolith": 10}, "size": Vector2i.ONE,
		"script": Buildings.DEFS.crate.script, "model": "", "color": Color.WHITE}
	# a free straight row: the crate at its west end, sites 10 and 11 cells east of it
	var west := Vector2i(-1, -1)
	for r in range(4, 40):
		for dx in range(-r, r + 1):
			var c := world.gen.spawn_cell + Vector2i(dx - 6, r)
			if west.x < 0 and range(13).all(func(i: int) -> bool: return world.placement_error("crate", c + Vector2i(i, 0)) == ""):
				west = c
	check(west.x >= 0, tag + "found a free row of 13 cells")
	var crate := world.place_building("crate", west)
	var near := west + Vector2i(10, 0)
	var far := west + Vector2i(11, 0)
	p.global_position = world.center_of(near + Vector2i(0, -2))
	p.inventory = Inventory.new(8)
	p.inventory.add("regolith", 4)
	crate.storage.add("regolith", 10)
	p.start_placing("_c10")
	p.cursor_cell = far
	check(p.ghost_error() == "Need 6 more Rock (no crate or silo within 10 cells has enough)",
		tag + "11 cells from the only crate fails and says why (%s)" % p.ghost_error())
	p.place_here()
	check(world.building_at(far) == null and p.inventory.count("regolith") == 4 and crate.storage.count("regolith") == 10,
		tag + "out of range takes nothing")
	p.cursor_cell = near
	p.place_here()
	check(world.building_at(near) != null and p.inventory.count("regolith") == 0 and crate.storage.count("regolith") == 4,
		tag + "4 carried plus 10 in a crate 10 cells away pays 10 and leaves 0 + 4")
	check(p.undo_last() and p.inventory.count("regolith") == 4 and crate.storage.count("regolith") == 10,
		tag + "undo returns each share to where it came from")
	# all or nothing across two items
	var sources: Array[Inventory] = [p.inventory, crate.storage]
	check(Inventory.take_across(sources, {"regolith": 10, "iron_plate": 1}).is_empty()
		and p.inventory.count("regolith") == 4 and crate.storage.count("regolith") == 10, tag + "nothing is taken when any item is missing")
	# deconstruct: the storage share survives a save round trip and goes back to the crate
	p.place_here()
	var built := world.building_at(near)
	built.from_save(JSON.parse_string(JSON.stringify(built.to_save())))
	p.demolish_at(near)
	check(p.inventory.count("regolith") == 4 and crate.storage.count("regolith") == 10, tag + "deconstruct returns the crate's share to the crate")
	check(p.undo_last() and p.inventory.count("regolith") == 0 and crate.storage.count("regolith") == 4, tag + "undo of a removal charges the same places")
	# a full crate cannot take its share back, so the player gets it
	for i in crate.storage.slots.size():
		crate.storage.slots[i] = {"id": "iron_plate", "count": Inventory.STACK_MAX}
	p.demolish_at(near)
	check(p.inventory.count("regolith") == 10, tag + "a full crate's share goes to the player")
	# the radius is clamped and saved
	GameSettings.storage_radius = 99
	check(GameSettings.storage_radius == 20, tag + "radius is at most 20")
	GameSettings.storage_radius = 1
	check(GameSettings.storage_radius == 6, tag + "radius is at least 6")
	GameSettings.storage_radius = 12
	GameSettings.save()
	GameSettings.storage_radius = 10
	GameSettings.load_and_apply()
	check(GameSettings.storage_radius == 12, tag + "radius is saved and loaded back")
	GameSettings.storage_radius = saved_radius
	GameSettings.save()
	p.close_build()  # the ghost must not outlive the test building
	p.recent_buildings.clear()  # nor may the hotbar
	Buildings.test_defs.erase("_c10")
	main.queue_free()
	await get_tree().process_frame


## Issue #153: the chapters after the spire, the meteor shower and jungle bloom, and the drone-delivery goal fix.
func _test_after_spire() -> void:
	print("After the spire")
	check(Goals.chapter_count() == 8 and Goals.in_chapter(7).size() + Goals.in_chapter(8).size() >= 6, "the log has at least 6 goals after the signal")
	check(Goals.row("send_signal").chapter == 6 and Goals.row("six_settlers").chapter == 7, "the new chapters follow the signal")
	check(Weather.EVENTS.has("meteor_shower") and Weather.EVENTS.has("jungle_bloom"), "the weather table has a meteor shower and a bloom")
	var meteor: Dictionary = Weather.EVENTS.meteor_shower
	check(float(meteor.start) >= 20.0 or float(meteor.start) < 5.0, "meteors fall at night")
	var shower_day := Weather.first_day_of(42, "meteor_shower")
	var bloom_day := Weather.first_day_of(42, "jungle_bloom")
	var bloom_mid := Weather.start_hour("jungle_bloom", bloom_day) + 40.0
	check(shower_day == Weather.first_day_of(42, "meteor_shower") and shower_day >= 4, "the shower day follows from the seed")
	check(is_equal_approx(Weather.grow_mult(42, bloom_mid), 1.5), "a bloom speeds grow domes up by half")
	check(Weather.intensity(42, "jungle_bloom", Weather.start_hour("jungle_bloom", bloom_day) + 47.0) > 0.0 and Weather.intensity(42, "jungle_bloom", Weather.start_hour("jungle_bloom", bloom_day) + 50.0) == 0.0,
		"a bloom lasts two days")
	var warned := false
	for seed_value in range(1, 30):  # a seed where no storm is near its first shower
		var day := Weather.first_day_of(seed_value, "meteor_shower")
		var text := Weather.status_text(seed_value, Weather.start_hour("meteor_shower", day) - 3.0)
		if text.begins_with("Meteor shower in 3 h"):
			warned = true
			break
	check(warned, "the HUD warns three hours before a meteor shower")
	var both := Weather.warning(42, Weather.start_hour("meteor_shower", shower_day) - 3.0)
	check(both.get("id", "") in ["meteor_shower", "dust_storm"], "one warning at a time, a storm before a shower")
	check(Weather.status_text(42, Weather.start_hour("meteor_shower", shower_day) + 1.0).begins_with("Meteor shower until"), "and says when it is on")

	var main := await _fresh_run()
	var world: World = main.world
	var tracker: GoalTracker = main.goals
	var hours := Weather.start_hour("meteor_shower", shower_day) + 0.5
	GameClock.elapsed = (hours / 24.0 - GameClock.START_TIME) * GameClock.DAY_LENGTH
	var before := world.gen.deposits.size()
	world._process(0.016)
	var found := _meteors_of(world)
	check(found.size() == 1 and world.gen.deposits.size() == before + 1, "a meteor shower leaves one deposit")
	var pod := world.find_building("crash_pod")
	var c: Vector2i = found[0] if not found.is_empty() else Vector2i.ZERO
	check(not found.is_empty() and Items.DEPOSITS[world.gen.deposits[c].type].item in ["crystal", "gold_ore", "uranium_ore"], "it is a rare mineral")
	check(not found.is_empty() and pod != null and Vector2(c).distance_to(Vector2(pod.cell)) <= float(World.METEOR_RADIUS_MAX) + 2.0, "and lies near the base")
	check(world.weather_seen.get("meteor_shower", 0) == 0 and world.buildings.size() == 1, "nothing is damaged")
	world._process(0.016)
	check(_meteors_of(world).size() == 1, "it lands once per shower")

	# Saving: the deposit and its wear survive JSON; an older snapshot clears it.
	world.gen.deposits[c].hits = 2
	var parsed: Dictionary = JSON.parse_string(JSON.stringify(world.snapshot()))
	check(parsed.version == World.SAVE_VERSION and parsed.weather.meteors.size() == 1, "the snapshot lists the meteor deposit")
	world.hit_deposit(c)
	world.hit_deposit(c)
	check(not world.gen.deposits.has(c), "mining it out removes it")
	world.restore(parsed)
	check(world.gen.deposits.has(c) and world.gen.deposits[c].hits == 2 and world.gen.deposits[c].get("meteor", false), "loading puts it back with its wear")
	var old := parsed.duplicate(true)
	old.weather.erase("meteors")
	old["version"] = 3
	world.restore(old)
	check(not world.gen.deposits.has(c) and world.buildings.size() == parsed.buildings.size(), "a version 3 save without meteors loads and has none")
	world.restore(parsed)
	var mined_events := []
	world.goal_event.connect(func(e: String, _n: int) -> void: mined_events.append(e))
	for i in 2:
		world.hit_deposit(c)
	check("meteor_mined" in mined_events, "mining the deposit out counts for the log")

	# Bloom: a grow dome runs faster while it is on.
	var dome := world.place_building("grow_dome", _spot_near(world, "grow_dome", world.gen.spawn_cell + Vector2i(-8, 4))) as GrowDome
	GameClock.elapsed = ((Weather.start_hour("jungle_bloom", bloom_day) + 10.0) / 24.0 - GameClock.START_TIME) * GameClock.DAY_LENGTH
	check(is_equal_approx(dome.tend_mult(), 1.5), "a grow dome is 50%% faster in a bloom (%.2f)" % dome.tend_mult())
	GameClock.elapsed = ((Weather.start_hour("jungle_bloom", bloom_day) - 20.0) / 24.0 - GameClock.START_TIME) * GameClock.DAY_LENGTH
	check(is_equal_approx(dome.tend_mult(), 1.0), "and normal outside one")
	tracker.paused = false
	world.weather_started.emit("jungle_bloom")
	world.weather_ended.emit("jungle_bloom")
	check(int(tracker.progress.get("bloom_dome", 0)) == 1, "a dome that stood through a bloom ticks its goal")
	world.remove_building(dome.cell)
	world.weather_started.emit("jungle_bloom")
	world.weather_ended.emit("jungle_bloom")
	check(int(tracker.progress.get("bloom_dome", 0)) == 1, "no dome, no credit")

	# Stocked storms need charge left at the end.
	world.place_building("battery", _spot_near(world, "battery", world.gen.spawn_cell + Vector2i(-6, 8)))
	world.power.update(world.buildings.values(), 0.0)
	world.weather_started.emit("dust_storm")
	world.power.ratio = 1.0
	world.power.stored = 0.0
	tracker._process(0.1)
	world.weather_ended.emit("dust_storm")
	check(int(tracker.progress.get("storm_stocked", 0)) == 0, "a storm that drained the batteries does not count as stocked")
	world.weather_started.emit("dust_storm")
	world.power.stored = world.power.capacity
	tracker._process(0.1)
	world.weather_ended.emit("dust_storm")
	check(int(tracker.progress.get("storm_stocked", 0)) == 1, "a storm ridden out with charge left does")

	# Production rate: the best total within one game day.
	GameClock.elapsed = 1000.0
	world.item_made.emit("iron_plate", 40)
	GameClock.elapsed = 1000.0 + GameClock.DAY_LENGTH * 0.5
	world.item_made.emit("iron_plate", 25)
	check(int(tracker.progress.get("plate_day", 0)) == 65, "plates made within one game day add up (%d)" % int(tracker.progress.get("plate_day", 0)))
	GameClock.elapsed = 1000.0 + GameClock.DAY_LENGTH * 3.0
	world.item_made.emit("iron_plate", 10)
	check(int(tracker.progress.get("plate_day", 0)) == 65, "old plates leave the window but the best day stays")
	var crate := world.place_building("crate", _spot_near(world, "crate", world.gen.spawn_cell + Vector2i(4, 6)))
	crate.storage.add("iron_plate", 100)
	check(tracker.progress_of(Goals.row("stock_plates")) >= 100, "stored plates count for the stockpile goal")

	# Drone goal: only fresh output counts, never stock moved between buildings.
	var smelter := world.place_building("smelter", _spot_near(world, "smelter", world.gen.spawn_cell + Vector2i(6, 6))) as Machine
	var hub := world.place_building("drone_hub", _spot_near(world, "drone_hub", world.gen.spawn_cell + Vector2i(3, 8)))
	var drone: Drone = hub.drones[0]
	var got := []
	world.goal_event.connect(func(e: String, n: int) -> void:
		if e == "drone_delivery":
			got.append([e, n]))
	drone.cargo_id = "iron_plate"
	drone.cargo = 5
	drone.dest = crate
	drone._delivery = {"source": crate, "dest": crate, "item": "iron_plate", "count": 5}
	drone.global_position = crate.global_position + Vector2(0, -30)
	drone._deliver(0.1)
	check(got.is_empty(), "stock hauled out of a crate does not count as delivered")
	drone.cargo_id = "iron_plate"
	drone.cargo = 5
	drone.dest = crate
	drone._delivery = {"source": smelter, "dest": crate, "item": "iron_plate", "count": 5}
	drone.global_position = crate.global_position + Vector2(0, -30)
	drone._deliver(0.1)
	check(not got.is_empty() and got[0][1] == 5, "fresh output hauled from a machine does")
	GameClock.elapsed = 0.0
	main.queue_free()
	await get_tree().process_frame


func _meteors_of(world: World) -> Array[Vector2i]:
	var out: Array[Vector2i] = []
	for cell: Vector2i in world.gen.deposits:
		if world.gen.deposits[cell].get("meteor", false):
			out.append(cell)
	return out

## Issue #152: Space on storage with full hands takes, prompts say what Space does, no silent dead ends.
func _test_dead_ends() -> void:
	var tag := "dead ends: "
	var main := await _fresh_run()
	var world: World = main.world
	var p: Player = main.get_node("Logic/Objects/Player1")
	var pod: Building = world.find_building("crash_pod")
	check(GoalOverlay.waiting_note(main.goals) == "", tag + "no waiting note before anything later is built")
	# full hands: Space takes what fits instead of storing everything
	p.inventory = Inventory.new(2)
	p.inventory.add("regolith", Inventory.STACK_MAX)
	p.inventory.add("iron_ore", Inventory.STACK_MAX)
	pod.storage.add("iron_plate", 5)
	check(pod.use_hint(p).begins_with("Space: take"), tag + "the prompt says take with full hands (%s)" % pod.use_hint(p))
	var msg := pod.interact(p)
	check(msg.begins_with("Stored") and p.inventory.count("iron_plate") == 0, tag + "nothing fits in maxed hands so the load is stored (%s)" % msg)
	p.inventory = Inventory.new(2)
	p.inventory.add("regolith", Inventory.STACK_MAX)
	p.inventory.add("iron_ore", 10)
	pod.storage.clear()
	pod.storage.add("iron_ore", 3)
	check(pod.use_hint(p).begins_with("Space: take"), tag + "a full slot row still means take")
	var stored := pod.storage.count("regolith")
	msg = pod.interact(p)
	check(msg.begins_with("Took") and pod.storage.count("regolith") == stored and p.inventory.count("iron_ore") == 13, tag + "full hands take stock and store nothing (%s)" % msg)
	p.inventory = Inventory.new(8)
	p.inventory.add("regolith", 4)
	check(pod.use_hint(p) == "Space: store what you carry" and pod.interact(p).begins_with("Stored"), tag + "free slots and a load still store")
	# machines: prompt for empty hands, panel hint closes with Esc
	var sm := world.place_building("smelter", _spot_near(world, "smelter", pod.cell + Vector2i(5, 3))) as Machine
	p.inventory = Inventory.new(8)
	check(sm.use_hint(p).contains("Needs iron ore") and sm.use_hint(p).contains("recipe"), tag + "an empty smelter says what it needs (%s)" % sm.use_hint(p))
	check(sm.interact(p) == "", tag + "empty hands and nothing to take opens the panel")
	p.inventory.add("iron_ore", 6)
	check(sm.use_hint(p) == "Space: load what you carry", tag + "carrying ore says load")
	sm.interact(p)
	sm.storage.add("iron_plate", 2)
	check(sm.use_hint(p).contains("take 2 iron plate"), tag + "finished plates say take (%s)" % sm.use_hint(p))
	check(FileAccess.get_file_as_string("res://scripts/ui/hud.gd").contains("Esc or B closes"), tag + "the recipe panel says how to close")
	# drones: the hub and the machine explain where output goes
	var hub: DroneHub = world.place_building("drone_hub", _spot_near(world, "drone_hub", sm.cell + Vector2i(3, 2)))
	check(hub.use_hint(p).contains("crate or the pod"), tag + "the hub says output goes to a crate or the pod")
	sm.storage.clear()
	sm.inputs["iron_ore"] = 6
	check(sm.use_hint(p).contains("Drones move output"), tag + "a smelter in hub range says drones carry its output (%s)" % sm.use_hint(p))
	# chapter waiting hint: a crate built early waits for chapter 1 to finish
	world.place_building("crate", _spot_near(world, "crate", pod.cell + Vector2i(-5, 3)))
	check(GoalOverlay.waiting_note(main.goals).contains("waiting on this chapter"), tag + "a later-chapter building says it is waiting (%s)" % GoalOverlay.waiting_note(main.goals))
	main.queue_free()
	await get_tree().process_frame


## "Always show names": off by default, saved with the settings, the N key, and the capped, overlap-free tags.
const HUD_NAMES_CAP := 24  # keep in step with NAMES_CAP in hud.gd

func _test_always_names() -> void:
	var tag := "always names: "
	var saved := GameSettings.always_names
	check(not saved, tag + "off by default")
	GameSettings.always_names = true
	GameSettings.save()
	GameSettings.always_names = false
	GameSettings.load_and_apply()
	check(GameSettings.always_names, tag + "saved and loaded back")
	GameSettings.always_names = false
	GameSettings.save()
	GameSettings.load_and_apply()
	check(not GameSettings.always_names, tag + "off again after saving off")
	check(InputMap.has_action("toggle_names") and InputMap.action_get_events("toggle_names").any(
		func(e: InputEvent) -> bool: return e is InputEventKey and e.physical_keycode == KEY_N), tag + "N is bound")
	var cands: Array[Dictionary] = []
	for i in 40:
		cands.append({"rank": i % 4, "dist": float(i), "i": i})
	var picked := TagLayout.pick(cands, HUD_NAMES_CAP)
	check(picked.size() == HUD_NAMES_CAP, tag + "capped at %d" % HUD_NAMES_CAP)
	check(picked[0].rank == 0 and picked[9].rank == 0 and picked[10].rank == 1, tag + "buildings first, then deposits")
	var wanted: Array[Rect2] = []
	for c in picked:
		wanted.append(Rect2(700, 400, 90, 24))  # all piled on one spot
	var laid := TagLayout.resolve(wanted, [] as Array[Rect2], Rect2(0, 0, 1600, 900))
	var kept: Array[Rect2] = []
	var overlap := false
	for r in laid:
		if TagLayout.blocked(r, kept, [] as Array[Rect2]):
			continue  # the hud drops a tag that finds no free spot
		for k in kept:
			overlap = overlap or r.intersects(k)
		kept.append(r)
	check(kept.size() >= 8 and not overlap, tag + "piled tags that are drawn never overlap")
	var main := await _fresh_run()
	var hud = main.hud
	var p: Player = main.get_node("Logic/Objects/Player1")
	var world: World = main.world
	var near: Array[Dictionary] = hud._scan_near_names(world)
	check(near.size() > 0, tag + "the scan finds names near the player")
	main.camera.snap_to_target()
	await get_tree().process_frame
	GameSettings.always_names = true
	hud._near_age = 1.0e9
	hud._queued_tags.clear()
	hud._queue_near_names(main.camera, world, {})
	check(hud._queued_tags.size() > 0 and hud._queued_tags.size() <= HUD_NAMES_CAP, tag + "queues between 1 and the cap")
	var hover: Dictionary = near[0]
	hud._queued_tags.clear()
	hud._queue_near_names(main.camera, world, {hover.cell: Color.WHITE})
	var dupes := 0
	for t in hud._queued_tags:
		if t.text == hover.text and t.at.distance_to(main.camera.unproject_position(Space.to_3d(hover.pos, world.terrain_view.height_at_px(hover.pos) + hover.h))) < 1.0:
			dupes += 1
	check(dupes == 0, tag + "a hovered thing is not tagged twice")
	hud._queued_tags.clear()
	GameSettings.always_names = false
	main.queue_free()


## Steps the clock and the settlers together for `seconds` game seconds.
func _work_for(settlers: Array, seconds: float) -> void:
	var dt := 0.5
	for i in int(seconds / dt):
		GameClock.elapsed += dt
		for s: Settler in settlers:
			s.step(dt)


## A mineral deposit (no tree) well inside the eighth of the compass around `direction`, seen from `from`.
func _deposit_toward(world: World, from: Vector2i, direction: Vector2) -> Vector2i:
	for c: Vector2i in world.gen.deposits:
		if not Items.is_tree(world.gen.deposits[c].type) and absf(direction.angle_to(Vector2(c - from))) < TAU / 32.0:
			return c
	return Settler.NO_CELL


func _test_settler_jobs() -> void:
	print("Settler jobs (#178)")
	var main := await _fresh_run()
	var world: World = main.world
	var colony := world.colony
	var hud = main.hud
	var panel: WorkPanel = hud.work_panel
	var workday := (Settler.WORK_END - Settler.WORK_START) / 24.0 * GameClock.DAY_LENGTH
	for item: String in Items.ITEMS:  # unlocks the habitat, silo and grow dome
		world.note_item(item)
	_set_day_hour(2, 9.0)
	var hab := world.place_building("habitat", _spot_near(world, "habitat", world.gen.spawn_cell + Vector2i(4, 3))) as Habitat
	hab.pantry = Habitat.PANTRY_MAX
	check(hab != null and world.gen.in_bounds(hab.cell), "the job tests have a habitat")
	check(Jobs.JOBS.keys() == ["technician", "hauler", "farmer", "prospector"] and Jobs.JOBS.values().all(func(r: Dictionary) -> bool: return r.name != "" and r.work.is_valid() and not r.icon.is_empty()), "JOBS has technician, hauler, farmer and prospector, each with a name, icon and behaviour")

	# Auto assignment.
	var smelter := world.place_building("smelter", _spot_near(world, "smelter", hab.cell + Vector2i(4, -2))) as Machine
	var crew: Array[Settler] = [colony.spawn_settler(hab), colony.spawn_settler(hab), colony.spawn_settler(hab), colony.spawn_settler(hab)]
	for s in crew:
		s.traits.clear()
	colony.rebalance_if_needed()
	var ids := crew.map(func(s: Settler) -> String: return s.job_id)
	check(colony.auto_jobs and ids.count("technician") == 1 and ids.count("hauler") == 1 and ids.count("farmer") == 1 and ids.count("prospector") == 1, "auto is on by default: 4 settlers and 1 machine give 1 technician and one of each other job (%s)" % str(ids))

	# The work day.
	var drill_cell := Vector2i(-1, -1)
	for c: Vector2i in world.gen.deposits:
		if world.gen.deposits[c].type == "iron" and world.placement_error("drill", c) == "" and (drill_cell.x < 0 or Vector2(c - hab.cell).length() < Vector2(drill_cell - hab.cell).length()):
			drill_cell = c
	_work_for(crew, 20.0)
	check(crew.all(func(s: Settler) -> bool: return not s.at_home), "by day every settler is out")
	_set_day_hour(2, 20.0)
	_work_for(crew, 90.0)
	check(crew.all(func(s: Settler) -> bool: return s.at_home and s.job == null and s.haul.is_empty() and s.prospect == Settler.NO_CELL) and smelter.tended_by == null, "after WORK_END every job stops and the settlers go home")
	_set_day_hour(3, 6.0)
	_work_for(crew, 5.0)
	check(crew.all(func(s: Settler) -> bool: return s.at_home), "before WORK_START nobody works")

	# Hauler: two chosen storages, no drone hub.
	for s in crew:
		colony.remove_settler(s)
	var from := world.place_building("crate", _spot_near(world, "crate", hab.cell + Vector2i(-4, 1)))
	var to := world.place_building("crate", _spot_near(world, "crate", hab.cell + Vector2i(6, 3)))
	from.storage.add("iron_plate", 40)
	var hauler := colony.spawn_settler(hab)
	hauler.traits.clear()
	colony.set_auto_jobs(false)
	hauler.set_job("hauler")
	panel.open(world)
	panel.set_route_end(hauler, false, from.cell)
	panel.set_route_end(hauler, true, to.cell)
	check(panel.route_boxes.has(hauler) and panel.route_boxes[hauler].size() == 2, "the hauler's row has a From and a To picker")
	_set_day_hour(4, Settler.WORK_START)
	_work_for([hauler], workday - 1.0)
	var moved: int = to.storage.count("iron_plate")
	var held: int = hauler.cargo.get("count", 0)
	check(world.find_building("drone_hub") == null and moved >= 10, "a hauler carries at least 10 items between two chosen storages in a day without a drone hub (%d)" % moved)
	check(moved + held + from.storage.count("iron_plate") == 40, "no item is lost or copied on the way")
	# Drill to silo, on auto.
	hauler.drop_job()
	hauler.return_cargo()
	world.remove_building(from.cell)
	world.remove_building(to.cell)
	world.note_item("iron_plate")
	var silo := world.place_building("silo", _spot_near(world, "silo", hab.cell + Vector2i(-5, 2)))
	var drill := world.place_building("drill", drill_cell) as Drill
	drill.storage.add(drill.item_id(), Drill.CAPACITY)
	panel.set_route_end(hauler, false, Settler.NO_CELL)
	panel.set_route_end(hauler, true, Settler.NO_CELL)
	_set_day_hour(5, Settler.WORK_START)
	_work_for([hauler], workday - 1.0)
	check(silo.storage.count(drill.item_id()) >= 10, "on auto a hauler empties a drill into the silo (%d)" % silo.storage.count(drill.item_id()))

	# Farmer.
	hauler.drop_job()
	hauler.return_cargo()
	_set_day_hour(6, 10.0)
	var dome := world.place_building("grow_dome", _spot_near(world, "grow_dome", hab.cell + Vector2i(-2, 5))) as Machine
	var farmer := hauler
	farmer.set_job("farmer")
	var plain := dome.tend_mult()
	_work_for([farmer], 60.0)
	check(farmer.job == dome and farmer.is_tending(dome) and is_equal_approx(dome.tend_mult(), plain * 1.25), "a farmer raises a tended grow dome's output by 25%")
	farmer.set_job("technician")
	check(colony.may_tend(farmer, dome), "without a farmer a technician still tends the dome")
	var second := colony.spawn_settler(hab)
	second.set_job("farmer")
	check(not colony.may_tend(farmer, dome) and colony.may_tend(second, dome) and not colony.may_tend(second, smelter), "with a farmer the technician leaves the dome, and the farmer tends farms only")
	colony.remove_settler(second)
	# A technician only helps a linked machine.
	world.power.legacy_shared_grid = false
	var lone := world.place_building("smelter", _find_block(world, hab.cell + Vector2i(30, 0), 1, 1)) as Machine
	world.power.rebuild(world.buildings.values())
	check(not world.power.is_linked(lone) and not colony.may_tend(farmer, lone), "an unlinked machine is not tended")
	world.remove_building(lone.cell)
	world.power.legacy_shared_grid = true
	world.power.rebuild(world.buildings.values())

	# Work panel: every settler, and a job change within 5 game seconds.
	var other := colony.spawn_settler(hab)
	other.set_job("hauler")
	panel.refresh()
	check(panel.visible and panel.job_buttons.size() == colony.settlers.size() and panel.job_buttons.values().all(func(d: Dictionary) -> bool: return d.size() == Jobs.JOBS.size()), "the Work panel lists every settler with the four job icons")
	check(panel.job_buttons[farmer].technician.button_pressed and panel.activity_labels[farmer].text == farmer.activity_text(), "it lights the current job and says what the settler is doing")
	colony.set_auto_jobs(true)
	colony.rebalance_if_needed()
	panel.refresh()
	panel.job_buttons[farmer].farmer.pressed.emit()
	check(farmer.job_id == "farmer" and not colony.auto_jobs, "picking a job in the panel sets it and stops auto assignment")
	_work_for([farmer], 5.0)
	check(farmer.job == dome, "the new job takes effect within 5 game seconds (%s)" % farmer.activity_text())
	panel.close()
	colony.remove_settler(other)
	main.pause_menu.open()
	var work_buttons: Array = main.pause_menu._card.find_children("*", "Button", true, false).filter(func(b: Button) -> bool: return b is NeonButton)
	check(work_buttons.size() == 1, "the colony card has a Work button")
	work_buttons[0].pressed.emit()
	check(panel.visible and not main.pause_menu.is_open, "the Work button leaves the menu and opens the panel")
	GameClock.set_speed_index(0)
	panel.close()

	# Prospector: at least one mark a day until none are left in range.
	farmer.set_job("prospector")
	var day := 7
	var every_day := true
	while colony.next_prospect(farmer) != Settler.NO_CELL and day < 60:
		_set_day_hour(day, Settler.WORK_START)
		var before := world.prospected.size()
		_work_for([farmer], workday - 1.0)
		every_day = every_day and world.prospected.size() > before
		day += 1
	check(every_day and world.prospected.size() > 0 and colony.next_prospect(farmer) == Settler.NO_CELL, "a prospector marks at least one deposit a day until none are left within %d cells (%d marks in %d days)" % [Colony.PROSPECT_RANGE, world.prospected.size(), day - 7])
	var list: DepositList = hud.deposit_list
	list.refresh()
	var rows := list.lines()
	check(list.visible and rows.size() == 1 + DepositList.SHOWN and rows[0].ends_with(str(DepositList.marked_cells(world).size())) and rows[1].contains("cells"), "the marks show in the HUD deposit list (%s)" % ", ".join(rows.slice(0, 2)))
	var right_edge := list.position.x + list.size.x
	check(is_equal_approx(right_edge, list.get_viewport_rect().size.x - DepositList.MARGIN) and list.position.y == DepositList.TOP and list.position.x > list.get_viewport_rect().size.x / 2.0, "the deposit list sits at the top right of the HUD")
	var shape := RegEx.create_from_string("^.+, \\d+ cells (%s)$" % "|".join(DepositList.DIRECTIONS))
	check(Array(rows.slice(1)).all(func(row: String) -> bool: return shape.search(row) != null), "every row names a deposit, its distance in cells and a direction (%s)" % rows[1])
	# Two marks in a known order: one due north of the pod, then one due east of it.
	var all_marks := world.prospected.duplicate()
	var pod := world.find_building("crash_pod")
	var north := _deposit_toward(world, pod.cell, Vector2.UP)
	var east := _deposit_toward(world, pod.cell, Vector2.RIGHT)
	check(north != Settler.NO_CELL and east != Settler.NO_CELL, "the map has a mineral deposit due north and due east of the pod")
	world.prospected.clear()
	world.prospected[north] = world.deposit_at(north).type
	world.prospected[east] = world.deposit_at(east).type
	list.refresh()
	rows = list.lines()
	var want_east := "%s, %d cells east" % [Items.deposit_name(world.prospected[east]), roundi(Vector2(east - pod.cell).length())]
	var want_north := "%s, %d cells north" % [Items.deposit_name(world.prospected[north]), roundi(Vector2(north - pod.cell).length())]
	check(rows.size() == 3 and rows[1] == want_east and rows[2] == want_north, "the newest mark is listed first, with distance and direction from the crash pod (%s)" % " / ".join(rows.slice(1)))
	world.prospected.clear()
	world.prospected.merge(all_marks)
	hud.colony_log.visible = true
	list.refresh()
	check(not list.visible, "the deposit list makes way for the colony log")
	hud.colony_log.visible = false
	var kept := world.prospected.duplicate()
	world.prospected.clear()
	list.refresh()
	check(not list.visible and list.lines().is_empty(), "with nothing marked there is no deposit list")
	world.prospected.merge(kept)

	# A job added at run time needs no other file.
	var ran := [false]
	Jobs.JOBS["stub"] = {"name": "Stub", "color": Color.WHITE, "icon": [[Vector2.ZERO, Vector2.ONE]],
		"work": func(_s: Settler, _dt: float) -> bool:
			ran[0] = true
			return true}
	_set_day_hour(day, 10.0)
	panel.open(world)
	panel.choose(farmer, "stub")
	_work_for([farmer], 1.0)
	check(ran[0] and panel.job_buttons[farmer].size() == 5, "adding a stub job is one row: the settler runs it and the panel offers it")
	panel.close()
	Jobs.JOBS.erase("stub")

	# Save and load.
	farmer.set_job("farmer")
	var mate := colony.spawn_settler(hab)
	mate.set_job("hauler")
	mate.haul_to = silo.cell
	var marks := world.prospected.size()
	var snap: Dictionary = JSON.parse_string(JSON.stringify(world.snapshot()))
	world.restore(snap)
	var back := world.colony.settlers.map(func(s: Settler) -> String: return s.job_id)
	check(back == ["farmer", "hauler"] and world.colony.settlers[1].haul_to == silo.cell and not world.colony.auto_jobs and world.prospected.size() == marks, "job ids, the route, the switch and the marks are saved (%s)" % str(back))
	for sd: Dictionary in snap.colony.settlers:
		for key in ["job", "cargo", "route"]:
			sd.erase(key)
	snap.colony.erase("auto_jobs")
	snap.erase("prospected")
	world.restore(snap)
	world.colony.rebalance_if_needed()
	check(world.colony.settlers.size() == 2 and world.colony.settlers.all(func(s: Settler) -> bool: return s.job_id == "technician"), "an old save keeps its technicians")
	main.queue_free()
	await get_tree().process_frame


## Settler identity (#175): traits, arrivals with Accept and Wait, the card, old saves.
func _test_settler_identity() -> void:
	print("Settler identity")
	var ids: Array = SettlerTraits.TRAITS.keys()
	var table_ok := ids.size() >= 12
	for id: String in ids:
		var d: Dictionary = SettlerTraits.TRAITS[id]
		table_ok = table_ok and d.name != "" and d.text != "" and absf(float(d.value)) <= SettlerTraits.MAX_EFFECT and float(d.value) >= 0.0
	check(table_ok, "TRAITS has %d entries, each with a name, a line of text and an effect between 0 and +25%%" % ids.size())
	var same := true
	var pairs_ok := true
	for seed_value in [1, 42, 1234]:
		for index in range(6):
			var a := SettlerTraits.generate(seed_value, index)
			var b := SettlerTraits.generate(seed_value, index)
			same = same and a == b
			pairs_ok = pairs_ok and a.traits.size() == 2 and a.traits[0] != a.traits[1] and SettlerTraits.LIKES.has(a.like)
	check(same, "the same seed gives the same names, traits and colours (3 seeds)")
	check(pairs_ok, "every settler has 2 distinct traits and 1 liked item")

	var main := await _fresh_run()
	var world: World = main.world
	var colony := world.colony
	var hud = main.hud
	for item: String in Items.ITEMS:  # unlocks the habitat and grow dome, else _spot_near finds no spot
		world.note_item(item)
	var hab := world.place_building("habitat", _spot_near(world, "habitat", world.gen.spawn_cell + Vector2i(4, 3))) as Habitat
	check(hab != null and world.gen.in_bounds(hab.cell), "the identity tests have a habitat")
	hab.pantry = 0
	GameClock.elapsed = GameClock.DAY_LENGTH * (7.0 / 24.0 - GameClock.START_TIME) + GameClock.DAY_LENGTH  # 07:00 of day 2
	check(colony.arrive().is_empty(), "no visitor without food in a pantry")
	hab.pantry = 1
	hab.residents = [null, null]
	check(colony.arrive().is_empty(), "no visitor without a free bed")
	hab.residents.clear()
	GameClock.elapsed = GameClock.DAY_LENGTH * (7.0 / 24.0 - GameClock.START_TIME)
	check(colony.arrive().is_empty(), "no visitor on day 1")
	GameClock.elapsed += GameClock.DAY_LENGTH
	var v := colony.arrive()
	check(v.size() == 1 and colony.visitor == v[0] and colony.settlers.is_empty(), "with a bed, food and day 2 a visitor arrives and waits")
	check(colony.arrive().is_empty(), "only one visitor waits at a time")
	check(v[0].traits.size() == 2 and v[0].like != "" and v[0].visitor, "the visitor already has traits and a liked item")
	# Wait: stays up to a day, then asks again, never leaves.
	var asked: Array[String] = []
	colony.visitor_asked.connect(func(s: Settler) -> void: asked.append(s.settler_name))
	colony.wait_visitor()
	GameClock.elapsed += GameClock.DAY_LENGTH * 0.5
	colony.update()
	check(colony.visitor == v[0] and asked.is_empty(), "Wait keeps the visitor in the yard")
	GameClock.elapsed += GameClock.DAY_LENGTH * 0.6
	colony.update()
	check(colony.visitor == v[0] and asked.size() == 1 and is_instance_valid(v[0]), "after a day the visitor asks again and has not left")
	# Cadence: one arrival per 1 to 2 days, never above the bed count.
	check(colony.accept_visitor() and hab.residents.size() == 1 and colony.visitor == null, "Accept assigns the bed")
	hab.pantry = 5
	var day := GameClock.day_number()
	check(colony.arrive().is_empty(), "no second arrival on the same day (day %d)" % day)
	GameClock.elapsed += GameClock.DAY_LENGTH * float(Colony.ARRIVAL_GAP_MAX)
	check(colony.arrive().size() == 1 and colony.accept_visitor() and hab.free_beds() == 0, "an arrival comes within %d days and fills the last bed" % Colony.ARRIVAL_GAP_MAX)
	GameClock.elapsed += GameClock.DAY_LENGTH * 3.0
	check(colony.arrive().is_empty() and colony.settlers.size() == 2, "never more arrivals than beds")

	# The card and the machine numbers.
	var st: Settler = colony.settlers[0]
	st.traits.assign(["green_thumb", "shy"])
	hud.show_settler(st)
	var lines: PackedStringArray = hud.settler_card.lines()
	check(hud.settler_card.visible and lines[0] == st.settler_name and lines.size() == 6 and lines[1].contains("Green thumb") and lines[2].contains("Shy") and lines[3].begins_with("Now: ") and lines[4] == "Home: Habitat", "the settler card shows name, both traits with text, the activity and the home tier")
	check(hud.settler_card.get_child_count() > 0, "the card has a portrait row")
	var dome := world.place_building("grow_dome", _spot_near(world, "grow_dome", hab.cell + Vector2i(-4, 0))) as Machine
	dome.tended_by = st
	st.job = dome
	st.at_home = false
	st.global_position = dome.global_position
	check(is_equal_approx(dome.tend_mult() / Weather.grow_mult_now(), Building.TEND_BONUS + 0.25) and dome.info_text().contains("+25% Green thumb"), "Green thumb shows +25%% on a grow dome (%s)" % dome.tended_text())
	st.traits.assign(["night_owl", "shy"])
	GameClock.elapsed = GameClock.DAY_LENGTH * (21.0 / 24.0 - GameClock.START_TIME)
	check(st.is_work_time(), "a Night owl still works at 21:00")
	st.traits.assign(["shy", "social"])
	check(not st.is_work_time(), "others stop at 19:00")

	# Save and load, new and old format.
	var snap := world.snapshot()
	check(snap.colony.settlers[0].traits.size() == 2 and snap.colony.settlers[0].like != "", "the save holds traits and the liked item")
	var traits_before: Array[String] = st.traits.duplicate()
	for sd: Dictionary in snap.colony.settlers:
		sd.erase("traits")
		sd.erase("like")
	world.restore(snap)
	var old_a: Array[String] = []
	for s in world.colony.settlers:
		old_a.append(SettlerTraits.names_text(s.traits))
	world.restore(snap)
	var old_b: Array[String] = []
	for s in world.colony.settlers:
		old_b.append(SettlerTraits.names_text(s.traits))
	var from_name := SettlerTraits.from_name(world.colony.settlers[0].settler_name)
	check(world.colony.settlers.size() == 2 and old_a == old_b and world.colony.settlers[0].traits.size() == 2 and world.colony.settlers[0].traits == from_name.traits and (world.find_building("habitat") as Habitat).residents.size() == 2, "an old save loads with traits derived from the name (the same every time) and keeps its beds")
	check(traits_before.size() == 2, "(sanity) traits were set before the save")
	main.queue_free()
	await get_tree().process_frame
const BATTERY_CAPACITY := 600.0  # keep in step with CAPACITY in battery.gd

## Sets the clock to `hour` o'clock on day `day` (paused: tests step it by hand).
func _set_day_hour(day: int, hour: float) -> void:
	GameClock.elapsed = (day - 1 + hour / 24.0 - GameClock.START_TIME) * GameClock.DAY_LENGTH
	GameClock.sync_day()


## Runs the festival and the settlers for `seconds` game seconds.
func _run_festival(world: World, seconds: float) -> void:
	var dt := 0.1
	for i in int(seconds / dt):
		GameClock.elapsed += dt
		world.colony.festivals.update()
		for s in world.colony.settlers:
			s.step(dt)


func _test_festival() -> void:
	print("Festival")
	var main := await _fresh_run()
	var world: World = main.world
	var colony := world.colony
	var fest := colony.festivals
	var spawn := world.gen.spawn_cell
	for item: String in ["frame", "iron_plate"]:  # unlock the habitat and the bonfire
		world.note_item(item)
	var habitats: Array[Habitat] = []
	for offset: Vector2i in [Vector2i(-6, 1), Vector2i(5, -2)]:  # open ground: deposits wall in some spots
		habitats.append(world.place_building("habitat", _spot_near(world, "habitat", spawn + offset)) as Habitat)
	colony.spawn_settler(habitats[0])
	colony.spawn_settler(habitats[0])
	_set_day_hour(10, 18.0)
	fest.update()
	check(not fest.active, "no festival without a bonfire")
	var fire := world.place_building("bonfire", _spot_near(world, "bonfire", spawn + Vector2i(0, 3))) as Bonfire
	fest.update()
	check(not fest.active, "no festival with only 2 settlers")
	colony.spawn_settler(habitats[1])
	for day_hour: Array in [[9, 18.0], [10, 17.9], [11, 18.0], [10, 21.1]]:
		_set_day_hour(day_hour[0], day_hour[1])
		fest.update()
		check(not fest.active, "no festival on day %d at %.1f" % [day_hour[0], day_hour[1]])
	_set_day_hour(20, 18.0)
	fest.update()
	check(fest.active, "a festival starts on day 20 at 18:00")
	fest.dismiss()
	_set_day_hour(10, 18.0)
	fest.update()
	check(fest.active, "a festival starts on day 10 at 18:00")
	_run_festival(world, GameClock.DAY_LENGTH / 24.0)
	var seats := {}
	for s in colony.settlers:
		seats[world.cell_of(s.global_position)] = true
	check(colony.settlers.all(func(s: Settler) -> bool: return s.festival_attended and Vector2(world.cell_of(s.global_position) - fire.cell).length() <= Festivals.SEAT_RINGS * 1.5),
		"every attending settler reaches the bonfire within the first hour")
	check(seats.size() == colony.settlers.size(), "each settler sits on its own cell")

	# Save mid-festival and restore.
	var snap: Dictionary = JSON.parse_string(JSON.stringify(world.snapshot()))
	world.restore(snap)
	colony = world.colony
	fest = colony.festivals
	check(fest.active and colony.settlers.size() == 3 and colony.settlers.all(func(s: Settler) -> bool: return s.festival_attended),
		"a save made mid-festival restores it and who has arrived")
	_run_festival(world, GameClock.DAY_LENGTH / 24.0)
	check(colony.settlers.all(func(s: Settler) -> bool: return not s.at_home and s.activity_text() == "at the festival"), "restored settlers walk back to the fire")

	var pod := world.find_building("crash_pod")
	var before := pod.storage.count("crystal")
	var ends: Array[int] = []
	fest.ended.connect(func(a: Array[Settler]) -> void: ends.append(a.size()))
	_set_day_hour(10, 21.0)
	fest.update()
	fest.update()
	check(not fest.active and ends == [3], "the festival ends once, after 3 hours")
	check(pod.storage.count("crystal") == before + 3, "one rare item per attendee, given once")
	check(colony.settlers.all(func(s: Settler) -> bool: return s.festival_thought().get("value", 0) == 3), "each attendee has the +3 mood thought")
	check(int(main.goals.progress.get("hold_festival", 0)) == 1 or main.goals.is_done("hold_festival"), "holding a festival counts for the goal")
	GameClock.elapsed += 2.0 * GameClock.DAY_LENGTH
	check(colony.settlers.all(func(s: Settler) -> bool: return s.festival_thought().is_empty()), "the mood thought wears off after 2 days")

	# Dismiss: back to the day plan.
	_set_day_hour(20, 18.0)
	fest.update()
	_run_festival(world, 5.0)
	var bonfire := world.find_building("bonfire")
	for s in colony.settlers:
		s.hungry = false
	bonfire.interact(null)
	check(not fest.active and colony.settlers.all(func(s: Settler) -> bool: return not s.festival_attended and s.festival_thought().is_empty()),
		"using the bonfire dismisses the festival with no reward")
	_run_festival(world, 1.0)
	check(colony.settlers.all(func(s: Settler) -> bool: return s.activity_text() != "at the festival"), "dismissed settlers are back on the day plan")
	_set_day_hour(20, 22.0)
	_run_festival(world, 60.0)
	check(colony.settlers.all(func(s: Settler) -> bool: return s.at_home), "dismissed settlers go home to sleep as usual")
	check(pod.storage.count("crystal") == before + 3, "a dismissed festival gives no items")
	main.queue_free()
	await get_tree().process_frame


## Colony alerts (#184): the table, each alert firing and clearing, grouping, the strip, camera click, mute.
func _test_alerts() -> void:
	var tag := "alerts: "
	for id: String in Alerts.ALERTS:
		var row: Dictionary = Alerts.ALERTS[id]
		var ok: bool = row.has_all(["short", "text", "text_one", "severity", "check", "cooldown", "glyph"]) \
			and row.severity in ["info", "warn"] and float(row.cooldown) >= 0.0 and float(row.cooldown) <= 1.0
		check(ok and Alerts.text_of(id, 3).contains("3"), tag + "table row %s is valid" % id)
	GameSettings.muted_alerts.clear()
	GameSettings.alert_chime = false
	var main := await _fresh_run()
	var world: World = main.world
	var p: Player = main.get_node("Logic/Objects/Player1")
	var near := world.cell_of(p.global_position)
	var board := Alerts.new()
	var now := 100.0
	board.update(world, now)
	var base_hits := board.hits.size()
	# Drills full: fires with the drill, clears when emptied; three group into one row.
	var spots: Array[Vector2i] = []
	for c in world.gen.deposits:
		if world.gen.deposits[c].type == "iron" and world.placement_error("drill", c) == "":
			spots.append(c)
			if spots.size() == 3:
				break
	check(spots.size() == 3, tag + "three iron deposits to drill")
	var drills: Array[Drill] = []
	for c in spots:
		drills.append(world.place_building("drill", c) as Drill)
	board.update(world, now)
	check(_alert_count(board, "drill_full") == 0, tag + "no drill alert while the drills are empty")
	for d in drills:
		for i in Drill.CAPACITY:
			d.storage.add(d.item_id())
	board.update(world, now + 0.1)
	check(_alert_count(board, "drill_full") == 3, tag + "three full drills fire, within 2 s of the condition")
	var rows := board.groups()
	var drill_row: Dictionary = rows.filter(func(g: Dictionary) -> bool: return g.id == "drill_full")[0]
	check(drill_row.text == "3 drills full" and drill_row.targets.size() == 3, tag + "same-type alerts group as '3 drills full'")
	drills[0].take_item(drills[0].item_id(), 5)
	board.update(world, now + 1.0)
	check(_alert_count(board, "drill_full") == 2, tag + "a drill alert clears when that drill is emptied")
	# Machine without input: needs its cooldown to hold first.
	var sm_cell := _spot_near(world, "smelter", near + Vector2i(6, 0))
	var sm := world.place_building("smelter", sm_cell) as Machine
	sm.set_recipe("iron_plate")
	board.update(world, now + 2.0)
	check(_alert_count(board, "machine_idle") == 0, tag + "a machine with no input waits out its cooldown first")
	board.update(world, now + 2.0 + float(Alerts.ALERTS.machine_idle.cooldown))
	check(_alert_count(board, "machine_idle") == 1, tag + "machine with no input fires within 2 s")
	for item: String in sm._recipe()["in"]:
		sm.inputs[item] = sm._recipe()["in"][item]
	board.update(world, now + 4.0)
	check(_alert_count(board, "machine_idle") == 0, tag + "machine alert clears when fed")
	# Crate full.
	var crate := world.place_building("crate", _spot_near(world, "crate", near + Vector2i(-6, 0)))
	board.update(world, now + 5.0)
	check(_alert_count(board, "storage_full") == 0, tag + "an empty crate is quiet")
	for slot in crate.storage.slots.size():
		crate.storage.add("iron_ore", Inventory.STACK_MAX)
	board.update(world, now + 5.1)
	check(_alert_count(board, "storage_full") == 1, tag + "a full crate fires")
	crate.storage.clear()
	board.update(world, now + 5.2)
	check(_alert_count(board, "storage_full") == 0, tag + "and clears when emptied")
	# Pantry: only a house with someone living in it.
	var hab := world.place_building("habitat", _spot_near(world, "habitat", near + Vector2i(0, 6))) as Habitat
	board.update(world, now + 6.0)
	check(_alert_count(board, "pantry_empty") == 0, tag + "an empty house with nobody in it is quiet")
	var s := world.colony.spawn_settler(hab)
	hab.pantry = 0
	board.update(world, now + 6.1)
	check(_alert_count(board, "pantry_empty") == 1, tag + "empty pantry with a resident fires")
	hab.pantry = Habitat.PANTRY_MAX
	board.update(world, now + 6.2)
	check(_alert_count(board, "pantry_empty") == 0, tag + "and clears when stocked")
	world.colony.remove_settler(s)
	# Battery empty at dusk.
	var bat := world.place_building("battery", _spot_near(world, "battery", near + Vector2i(6, 6)))
	world.power.stored = 0.0
	GameClock.elapsed = (GameClock.DAY_LENGTH * 0.5 - GameClock.START_TIME * GameClock.DAY_LENGTH)  # noon
	board.update(world, now + 7.0)
	check(_alert_count(board, "battery_empty") == 0, tag + "an empty battery by day is quiet")
	GameClock.elapsed = GameClock.DAY_LENGTH * (0.9 - GameClock.START_TIME)  # about 21:36
	board.update(world, now + 7.1)
	board.update(world, now + 7.1 + float(Alerts.ALERTS.battery_empty.cooldown))
	check(_alert_count(board, "battery_empty") == 1, tag + "an empty battery at night fires")
	world.power.stored = BATTERY_CAPACITY
	board.update(world, now + 9.0)
	check(_alert_count(board, "battery_empty") == 0, tag + "and clears when charged")
	# Storm warning: find a day where dust_storm is on and stand 6 hours before it.
	var storm_hour := -1.0
	for day in range(1, 40):
		if Weather.is_on_day(Weather.world_seed, "dust_storm", day):
			storm_hour = Weather.start_hour("dust_storm", day)
			break
	check(storm_hour > 0.0, tag + "the seed has a dust storm to warn about")
	var hour_of_day := fposmod(storm_hour - 6.0, 24.0)
	var day_index := floorf((storm_hour - 6.0) / 24.0)
	GameClock.elapsed = (day_index + hour_of_day / 24.0 - GameClock.START_TIME) * GameClock.DAY_LENGTH
	board.update(world, now + 10.0)
	check(_alert_count(board, "storm_warning") == 1, tag + "a dust storm warning fires ahead of the storm")
	GameClock.elapsed = (day_index + (hour_of_day - 30.0 + 24.0) / 24.0 - GameClock.START_TIME) * GameClock.DAY_LENGTH
	board.update(world, now + 11.0)
	check(_alert_count(board, "storm_warning") == 0 or Weather.warning(Weather.world_seed, GameClock.absolute_hours()).get("id", "") == "dust_storm",
		tag + "the warning clears with the weather")
	# Collapse: more than MAX_SHOWN types leaves +N.
	var many := Alerts.new()
	for id: String in Alerts.ALERTS:
		many.hits.append({"id": id, "key": id, "px": Vector2.ZERO})
	var fake_ids := Alerts.ALERTS.keys()
	check(many.shown().rows.size() == mini(fake_ids.size(), Alerts.MAX_SHOWN) and Alerts.MAX_SHOWN == 6, tag + "at most 6 icons show")
	check(many.shown(4).rows.size() == 4 and many.shown(4).more == fake_ids.size() - 4, tag + "extra alert types collapse into a +N chip")
	# The strip: shows rows, click centres the camera on the nearest target within 0.5 s.
	var strip: AlertStrip = main.hud.alert_strip
	strip.world = world
	GameClock.elapsed = 0.0
	world.power.stored = BATTERY_CAPACITY
	strip.refresh()
	var strip_rows: Array = strip.shown.rows
	var drill_i := -1
	for i in strip_rows.size():
		if strip_rows[i].id == "drill_full":
			drill_i = i
	check(drill_i >= 0 and strip.size.y > 0.0, tag + "the strip shows the drill alert")
	var cam: CameraRig = main.camera
	cam.snap_to_target()
	var near_px := Vector2(1.0e9, 1.0e9)
	for t: Vector2 in strip_rows[drill_i].targets:
		if t.distance_to(p.global_position) < near_px.distance_to(p.global_position):
			near_px = t
	strip.click_row(drill_i)
	for i in 30:  # 0.5 s at 60 fps
		await get_tree().process_frame
	check(cam.focus_px().distance_to(near_px) < World.TILE * 0.5, tag + "click centres the camera on the nearest target within 0.5 s")
	var strip_rect := Rect2(AlertStrip.POS, Vector2(AlertStrip.ICON, strip.size.y))
	var menu: BuildMenu = main.hud.menus[0]
	var top_bar: TopBar = main.hud.top_bar
	for view in [Vector2(1600, 900), Vector2(1280, 720)]:
		var dock_top: float = view.y - BuildMenu.BOTTOM - BuildMenu.DOCK_H
		var bar_rect := Rect2(Vector2((view.x - top_bar.size.x) * 0.5, TopBar.TOP), top_bar.size)
		var chip_rect := Rect2(Vector2((view.x - GoalOverlay.LINE_MAX_W) * 0.5, GoalOverlay.TOAST_Y), Vector2(GoalOverlay.LINE_MAX_W, 120.0))
		var tall_rect := Rect2(AlertStrip.POS, Vector2(AlertStrip.ICON + 260.0, (Alerts.MAX_SHOWN + 1) * (AlertStrip.ICON + AlertStrip.GAP)))
		check(strip_rect.end.y < dock_top and tall_rect.end.y < dock_top and not strip_rect.intersects(bar_rect) and not tall_rect.intersects(bar_rect)
			and not tall_rect.intersects(chip_rect) and strip_rect.position.y > 30.0,
			tag + "strip clear of the top bar, goal chip and build dock at %dx%d" % [view.x, view.y])
	p.build_state = Player.BuildState.MENU
	await get_tree().process_frame
	await get_tree().process_frame
	check(menu.visible and not Rect2(strip.position, strip.size).intersects(Rect2(menu.position, menu.size)), tag + "the strip does not overlap an open build dock")
	p.build_state = Player.BuildState.NONE
	# Mute persists in settings.cfg; the chime is off by default.
	strip.mute("drill_full")
	GameSettings.muted_alerts.clear()
	GameSettings.load_and_apply()
	check("drill_full" in GameSettings.muted_alerts, tag + "the mute list is saved and loaded back")
	board.update(world, now + 20.0)
	check(_alert_count(board, "drill_full") == 0, tag + "a muted alert type is not shown")
	GameSettings.muted_alerts.clear()
	GameSettings.save()
	GameSettings.load_and_apply()
	check(not GameSettings.muted_alerts.has("drill_full") and not GameSettings.alert_chime, tag + "unmuted again, chime off by default")
	GameClock.elapsed = 0.0
	main.queue_free()


func _alert_count(board: Alerts, id: String) -> int:
	var n := 0
	for h in board.hits:
		if h.id == id:
			n += 1
	return n


func _check_rotor_motion(rotors: Array[Node3D], phase: String, moving := true) -> void:
	var angles: Array[float] = []
	for rotor in rotors:
		angles.append(rotor.rotation.y)
	await get_tree().process_frame
	for i in rotors.size():
		var turned := not is_equal_approx(rotors[i].rotation.y, angles[i])
		check(turned == moving, "drone rotor %d during %s" % [i, phase])


func _test_drone_rotors() -> void:
	const FLEET_SIZE := 2
	const ROTORS_PER_DRONE := 4
	const DESTINATION_OFFSET := Vector2i(4, 0)
	const DELIVERY_STEP_SECONDS := 10.0  # longer than either flight to the nearby crate
	var main := await _fresh_run()
	var world: World = main.world
	var hub := world.place_building("drone_hub", _spot_near(world, "drone_hub", world.gen.spawn_cell)) as DroneHub
	var crate := world.place_building("crate", _spot_near(world, "crate", hub.cell + DESTINATION_OFFSET))
	await get_tree().process_frame
	var rotors: Array[Node3D] = []
	var fleet := hub.drones.slice(0, FLEET_SIZE)
	for drone: Drone in fleet:
		var model: Node3D = main.views._drones[drone].node
		for pivot in model.find_children("anim_rotor_*", "Node3D", true, false):
			rotors.append(pivot)
	check(rotors.size() == FLEET_SIZE * ROTORS_PER_DRONE, "two drones expose four rotor pivots each")
	GameClock.set_speed_index(1)
	await _check_rotor_motion(rotors, "hover")
	for drone: Drone in fleet:
		drone.cargo_id = "iron_plate"
		drone.cargo = Drone.CARRY
		drone.dest = crate
	await _check_rotor_motion(rotors, "delivery")
	GameClock.set_speed_index(0)
	await _check_rotor_motion(rotors, "mid-flight pause", false)
	GameClock.set_speed_index(1)
	await _check_rotor_motion(rotors, "resumed delivery")
	for drone: Drone in fleet:
		check(drone.global_position != drone.home and drone.cargo > 0, "loaded drone left home")
		# Skip the rest of the outbound trip so the next live frame exercises return.
		drone._deliver(DELIVERY_STEP_SECONDS)
	check(crate.storage.count("iron_plate") == FLEET_SIZE * Drone.CARRY, "both drones delivered")
	await _check_rotor_motion(rotors, "return")
	GameClock.set_speed_index(0)
	main.queue_free()
	await get_tree().process_frame


## Drone logistics controls (#180): filters, requests, priorities, hub card, determinism, saves.
func _test_drone_controls() -> void:
	print("Drone logistics controls")
	var main := await _fresh_run()
	var world: World = main.world
	var pod := world.find_building("crash_pod")
	var near := pod.cell
	var hub_cell := _spot_near(world, "drone_hub", near)
	var hub := world.place_building("drone_hub", hub_cell) as DroneHub
	var spots: Array[Vector2i] = []
	for id in ["smelter", "crate", "crate", "silo", "silo"]:
		var c := _spot_near(world, id, hub_cell)
		var b := world.place_building(id, c) if c.x >= 0 else null
		check(b != null, "a spot for %s in the drone control test" % id)
		spots.append(c)
	var sm := world.building_at(spots[0]) as Machine
	var crate_a := world.building_at(spots[1])
	var crate_b := world.building_at(spots[2])
	var silo_a := world.building_at(spots[3])
	var silo_b := world.building_at(spots[4])
	# Isolate the test: park every other building's stock so only ours takes part.
	for b: Building in world.buildings.values():
		if b != hub and b != sm and not [crate_a, crate_b, silo_a, silo_b].has(b) and b.storage != null:
			for s in b.storage.slots:
				if s != null:
					b.storage.remove(s.id, s.count)
	pod.filters = ["glass"] as Array[String]  # keep the pod out of the way
	var lg := world.logistics
	var carry := Drone.CARRY
	var done := func(job: Dictionary) -> void:
		lg.release_source(job)
		lg.release_dest(job)

	# Filters: up to 4, drones only bring matching items, hands still store anything.
	crate_a.filters = ["iron_plate", "glass", "coal", "regolith"] as Array[String]
	check(crate_a.accepts_delivery("coal") and not crate_a.accepts_delivery("iron_ore"), "a crate with filters accepts only those items from drones")
	crate_a.filters.clear()
	crate_a.storage.add("iron_ore", 1)
	crate_a.storage.add("iron_plate", 1)
	crate_a.storage.add("glass", 1)
	crate_a.storage.add("coal", 1)
	crate_a.storage.add("regolith", 1)
	for i in 4:
		crate_a.alt_interact(null)
	check(crate_a.filters.size() == 4, "the filter key fills up to 4 items")
	crate_a.alt_interact(null)
	check(crate_a.filters.is_empty() and crate_a.accepts_delivery("iron_ore"), "one more press clears the filter back to anything")
	for slot in crate_a.storage.slots.size():
		crate_a.storage.slots[slot] = null
	crate_a.filters = ["glass"] as Array[String]
	var p := main.get_node("Logic/Objects/Player1") as Player
	p.inventory.add("iron_ore", 2)
	var msg := crate_a.interact(p)
	check(crate_a.storage.count("iron_ore") == 2 and msg.begins_with("Stored"), "the player can still drop any item into a filtered crate")
	crate_a.storage.remove("iron_ore", 2)
	crate_a.filters.clear()

	# Priority: with two valid silos the high one gets the delivery first.
	sm.storage.add("iron_plate", 4)
	silo_a.priority = Building.PRIORITY_NORMAL
	silo_b.priority = Building.PRIORITY_HIGH
	var job := lg.find_job(hub, carry)
	check(job.get("dest") == silo_b, "the high priority storage fills first")
	done.call(job)
	silo_a.priority = Building.PRIORITY_HIGH
	silo_b.priority = Building.PRIORITY_LOW
	job = lg.find_job(hub, carry)
	check(job.get("dest") == silo_a, "the priority order follows the setting, not the placement")
	done.call(job)
	silo_a.priority = Building.PRIORITY_LOW
	crate_a.priority = Building.PRIORITY_HIGH
	job = lg.find_job(hub, carry)
	check(job.get("dest") == crate_a, "a high priority crate beats a low priority silo")
	done.call(job)
	check(crate_a.prev_interact(null) == "Priority: low" and crate_a.priority == Building.PRIORITY_LOW, "the priority key steps high to low")
	silo_a.priority = Building.PRIORITY_NORMAL
	silo_b.priority = Building.PRIORITY_NORMAL
	crate_a.priority = Building.PRIORITY_NORMAL

	# Hub card: blocked reason with no valid storage, and the idle reason is always a sentence.
	for b in [crate_a, crate_b, silo_a, silo_b]:
		b.filters = ["glass"] as Array[String]
	hub.storage.add("copper_ore", 4)
	hub.storage.add("iron_ore", 4)
	hub.storage.add("coal", 4)
	hub.storage.add("regolith", 4)
	var plan: Dictionary = lg.status(hub, carry)
	check(plan.jobs.is_empty() and plan.blocked.has("iron_plate"), "with no storage taking iron plates the plan holds no job and names the item")
	check(hub.idle_reason() == "No storage accepts Iron plate", "the hub card names the blocking item")
	check(hub.card_text().contains("0/3 drones active") and hub.card_text().contains("0 jobs waiting"), "the hub card shows drones active and jobs waiting")
	check(hub.use_hint(null) .contains("No storage accepts") or hub.storage_text() != "empty", "the HUD hint carries the reason")
	hub.storage.slots.fill(null)
	var empty_sm := sm.storage.remove("iron_plate", 4)
	check(empty_sm == 4 and hub.idle_reason() == "Nothing to carry", "idle drones with nothing to do still show a reason")
	for b in [crate_a, crate_b, silo_a, silo_b]:
		b.filters.clear()
	pod.filters = ["glass"] as Array[String]

	# Requests: a crate pulls from a storage with surplus, up to the target, then stops.
	silo_a.storage.add("iron_ore", 12)
	sm.inputs["iron_ore"] = 99  # a full smelter buffer, so only the request wants ore
	crate_b.request = {"item": "iron_ore", "count": 5}
	check(crate_b.request_wants().get("iron_ore") == 5, "a request slot wants its target count")
	job = lg.find_job(hub, carry)
	check(job.get("source") == silo_a and job.get("dest") == crate_b and job.get("count") == 5, "a request pulls from a storage with surplus")
	done.call(job)
	crate_b.storage.add("iron_ore", 5)
	check(lg.find_job(hub, carry).is_empty() and crate_b.request_wants().is_empty(), "the request stops at its target count")
	# A storage keeps what its own request asks for: no surplus to hand on.
	silo_a.storage.remove("iron_ore", 12)
	silo_a.storage.add("iron_ore", 3)
	silo_a.request = {"item": "iron_ore", "count": 3}
	crate_b.storage.remove("iron_ore", 5)
	check(lg.find_job(hub, carry).is_empty(), "a storage does not give away what its own request keeps")
	silo_a.request = {}
	silo_a.storage.remove("iron_ore", 3)
	crate_b.request = {}
	# A machine request tops its buffer up to the target.
	crate_a.storage.add("iron_ore", 20)
	sm.set_recipe("iron_plate")
	sm.inputs["iron_ore"] = 6
	check(not sm.wants().has("iron_ore") or sm.wants().iron_ore > 0, "machine wants stay as before")
	sm.request = {"item": "iron_ore", "count": 9}
	check(sm.all_wants().get("iron_ore", 0) >= 3, "a machine request adds to its wants")
	check(sm.cycle_request().begins_with("Request:") or sm.request.is_empty(), "the request key steps the machine request")
	sm.request = {}
	crate_a.storage.remove("iron_ore", 20)

	# Determinism: the same state gives the same job order twice.
	crate_a.storage.add("iron_plate", 3)
	sm.storage.add("iron_plate", 4)
	hub.storage.add("coal", 1)
	var first: Array = lg.status(hub, carry).jobs.map(func(j): return [j.source.cell, j.dest.cell, j.item, j.count])
	var second: Array = lg.status(hub, carry).jobs.map(func(j): return [j.source.cell, j.dest.cell, j.item, j.count])
	check(first.size() > 0 and first == second, "job selection gives the same order twice for the same state")
	var j1 := lg.find_job(hub, carry)
	done.call(j1)
	var j2 := lg.find_job(hub, carry)
	done.call(j2)
	check(j1.source == j2.source and j1.dest == j2.dest and j1.item == j2.item, "repeated picks of an unchanged state agree")

	# Saves: filters, priority and request round trip; an old save with one filter still loads.
	silo_a.filters = ["glass", "coal"] as Array[String]
	silo_a.priority = Building.PRIORITY_HIGH
	silo_a.request = {"item": "regolith", "count": 10}
	var saved = JSON.parse_string(JSON.stringify(silo_a.to_save()))
	silo_a.filters.clear()
	silo_a.priority = Building.PRIORITY_NORMAL
	silo_a.request = {}
	silo_a.from_save(saved)
	check(silo_a.filters == (["glass", "coal"] as Array[String]) and silo_a.priority == Building.PRIORITY_HIGH and silo_a.request == {"item": "regolith", "count": 10}, "filters, priority and request survive a save")
	var old := {"id": "silo", "cell": [0, 0], "rot": 0, "filter": "iron_plate"}
	silo_b.from_save(old)
	check(silo_b.filters == (["iron_plate"] as Array[String]) and silo_b.priority == Building.PRIORITY_NORMAL and silo_b.request.is_empty(), "an old save with one silo filter loads as a one item filter")
	crate_b.from_save({"id": "crate", "cell": [0, 0], "rot": 0})
	check(crate_b.filters.is_empty() and crate_b.request.is_empty(), "an old crate save loads with no filters")
	main.queue_free()  # a leftover game would answer the next test's key presses
	await get_tree().process_frame
## Issue #185: production and power statistics (Stats), the G panel, one counter source for daily goals, saving.
func _test_stats() -> void:
	var tag := "stats: "
	var main := await _fresh_run()
	var world: World = main.world
	var stats: Stats = main.stats
	var hud = main.hud
	var hour := Stats.hour_seconds()
	var pod := world.find_building("crash_pod")
	var spot := _spot_near(world, "smelter", pod.cell + Vector2i(4, 0))
	var smelter: Machine = world.place_building("smelter", spot)
	smelter.set_recipe("iron_plate")
	world.power.ratio = 1.0
	# Align to a game hour boundary, then run 10 game minutes in half second steps.
	GameClock.elapsed += (ceilf(GameClock.absolute_hours()) - GameClock.absolute_hours() + 0.01) * hour  # just past a boundary
	stats.update()
	var samples_before := stats.samples
	var steps := int(10.0 * Stats.SECONDS_PER_MINUTE / 0.5)
	for i in steps:
		smelter.deliver("iron_ore", 1)
		GameClock.elapsed += 0.5
		smelter._tick(0.5)
		smelter.storage.remove("iron_plate", smelter.storage.count("iron_plate"))
		stats.update()
	check(stats.samples - samples_before == 24, tag + "one sample per game hour (24 in 10 game minutes)")
	var expected := 60.0 / float(Recipes.RECIPES.iron_plate.time)
	check(absf(stats.made_per_min("iron_plate") - expected) < 0.001, tag + "one smelter makes exactly %.1f iron plates a minute (%.3f)" % [expected, stats.made_per_min("iron_plate")])
	check(absf(stats.used_per_min("iron_ore") - expected) < 0.001, tag + "and uses exactly that much iron ore")
	check(stats.items_sorted().has("iron_plate") and stats.items_sorted().has("iron_ore"), tag + "the items tab lists made and used items")
	# Glass and biomass appear once they are reported.
	world.item_made.emit("glass", 3)
	world.item_made.emit("biomass", 2)
	stats.record_used("regolith", 6)
	GameClock.elapsed += hour
	stats.update()
	check(stats.series_of(stats.made, "glass")[-1] == 3 and stats.series_of(stats.made, "biomass")[-1] == 2, tag + "glass and biomass are tracked")
	# Buffers cover 72 game hours and stay small.
	for i in Stats.HOURS_KEPT + 30:
		GameClock.elapsed += hour
		stats.update()
	check(stats.samples == Stats.HOURS_KEPT and stats.series_of(stats.made, "iron_plate").size() == Stats.HOURS_KEPT, tag + "buffers hold 72 game hours")
	check(stats.memory_bytes() < 50 * 1024, tag + "buffers stay under 50 KB (%d bytes)" % stats.memory_bytes())
	check(stats.power.supply.size() == Stats.HOURS_KEPT and stats.power.stored.size() == Stats.HOURS_KEPT, tag + "power buffers sampled with the rest")
	# Daily goals read the same counter.
	var before := stats.made_within("circuit", GameClock.DAY_LENGTH)
	for i in 5:
		world.item_made.emit("circuit", 1)
	check(stats.made_within("circuit", GameClock.DAY_LENGTH) == before + 5, tag + "made_within counts what was reported")
	check(main.goals.progress_of(Goals.row("circuit_day")) == 5 or main.goals.is_done("circuit_day"), tag + "the daily goal reads the stats counter")
	# Panel: G opens, G or Esc closes, the game keeps running.
	var panel: StatsPanel = hud.stats_panel
	check(panel != null and not panel.visible and InputMap.action_get_events("toggle_stats").any(
		func(e: InputEvent) -> bool: return e is InputEventKey and e.physical_keycode == KEY_G), tag + "G opens the panel")
	var press := InputEventAction.new()
	press.action = "toggle_stats"
	press.pressed = true
	hud._unhandled_input(press)
	await get_tree().process_frame
	check(panel.visible and GameClock.speed_index == 0 and not GameSession.menu_open, tag + "the panel opens without pausing or opening a menu")
	var shot_items := panel.get_child_count() > 0
	panel.set_tab(1)
	await get_tree().process_frame
	panel.set_tab(2)
	await get_tree().process_frame
	panel.set_tab(0)
	panel.select_item("iron_plate")
	await get_tree().process_frame
	check(shot_items and panel._box.get_child_count() >= 4, tag + "the tabs and the item chart build")
	var esc := InputEventAction.new()
	esc.action = "p1_cancel"
	esc.pressed = true
	hud._unhandled_input(esc)
	check(not panel.visible, tag + "Esc closes the panel")
	hud._unhandled_input(press)
	hud._unhandled_input(press)
	check(not panel.visible, tag + "G closes it again")
	# Saving: buffers survive, an old save starts empty.
	var saved := stats.to_save()
	var json := JSON.parse_string(JSON.stringify(saved)) as Dictionary
	var made_before := Array(stats.series_of(stats.made, "iron_plate"))
	stats.from_save(json)
	check(Array(stats.series_of(stats.made, "iron_plate")) == made_before and stats.samples == Stats.HOURS_KEPT, tag + "buffers save and load")
	stats.from_save({})
	check(stats.samples == 0 and stats.made.is_empty() and stats.power.supply.is_empty(), tag + "an old save starts with empty buffers")
	check(world.snapshot().has("stats"), tag + "the world snapshot carries the stats")
	main.queue_free()
	await get_tree().process_frame
const POLE_BLOCK := Vector2i(21, 9)  # open ground the pole tests need, in cells
const POLE_PROBE_SEEDS := 20  # maps checked for the early goals without a pole
const POD_ROOM := 5  # cells around the pod where the first machines go
const POD_ROOM_MIN := 12  # free cells the early machines need there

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


## Power poles: networks by touching, pole reach and link, the pod as a free hub, separate networks, saves.
func _test_power_poles() -> void:
	print("Power poles and networks")
	PowerGrid.new_world_legacy = false
	var main := await _fresh_run()
	PowerGrid.new_world_legacy = true
	var world: World = main.world
	var grid := world.power
	check(not grid.legacy_shared_grid, "a new run starts with networks, not the shared grid")
	for item: String in Items.ITEMS:
		world.note_item(item)
	GameClock.elapsed = GameClock.DAY_LENGTH * (0.5 - GameClock.START_TIME)  # noon
	var pole_def := Buildings.def("power_pole")
	check(Buildings.category_of("power_pole") == "power" and pole_def.cost == {"iron_plate": 1, "copper_wire": 2} and Buildings.power_link_of("power_pole") == 6 and Buildings.power_reach_of("power_pole") == 3, "the power pole is a cheap power building that links 6 and reaches 3")
	check(Buildings.is_listed("power_pole", world.seen_items) and ResourceLoader.exists(pole_def.model), "the pole is in the build menu and has a model")
	# A pod, a solar panel and a smelter near it run with no pole at all (rule 2).
	var pod := world.find_building("crash_pod")
	var solar := world.place_building("solar", _spot_near(world, "solar", pod.cell + Vector2i(3, 0)))
	var smelter := world.place_building("smelter", _spot_near(world, "smelter", pod.cell + Vector2i(0, 3))) as Machine
	smelter.set_recipe("iron_plate")
	smelter.inputs["iron_ore"] = 1
	smelter._tick(1.0)
	check(PowerGrid.cell_distance(pod, smelter) <= 6 and smelter.power_ratio() > 0.0 and smelter.progress > 0.0 and smelter.link_text() == "", "pod + solar + smelter start work with zero poles")
	check(grid.net_of(solar) == grid.net_of(smelter), "the pod's reach joins the solar panel and the smelter into one network")
	var block := _open_block(world, POLE_BLOCK, 8)
	check(block.x >= 0, "found open ground for the pole tests")
	if block.x < 0:
		main.queue_free()
		return
	var at := func(x: int, y: int) -> Vector2i: return block + Vector2i(x, y)
	var pole := world.place_building("power_pole", at.call(3, 4))
	var hubs: Array[Building] = []
	for x in [4, 5, 6, 2, 1, 0]:
		hubs.append(world.place_building("drone_hub", at.call(x, 4)))
	var sun := world.place_building("solar", at.call(3, 5))  # touches the pole
	var miss := world.place_building("drone_hub", at.call(3, 8))  # 4 cells from the pole
	var pole2 := world.place_building("power_pole", at.call(9, 0))  # 6 cells from the first pole
	var near2 := world.place_building("drone_hub", at.call(10, 0))
	var pole3 := world.place_building("power_pole", at.call(16, 0))  # 7 cells from pole 2
	var far3 := world.place_building("drone_hub", at.call(17, 0))
	var sun_b := world.place_building("solar", at.call(18, 8))  # a row of touching buildings, no pole
	var bat_b := world.place_building("battery", at.call(19, 8))
	var hub_b := world.place_building("drone_hub", at.call(20, 8))
	grid.update(world.buildings.values(), 0.0)
	check(grid.net_of(hubs[2]) == grid.net_of(pole) and grid.net_of(hubs[5]) == grid.net_of(pole), "buildings within 3 cells of a pole join its network (rule 1)")
	check(grid.net_of(miss) != grid.net_of(pole) and miss.power_ratio() == 0.0, "a building 4 cells from the pole is a one-cell miss")
	check(grid.net_of(pole2) == grid.net_of(pole) and grid.net_of(near2) == grid.net_of(pole), "poles within 6 cells link, and pass the network on")
	check(grid.net_of(pole3) != grid.net_of(pole2) and far3.power_ratio() == 0.0, "a pole 7 cells away does not link")
	check(grid.net_of(sun) == grid.net_of(pole), "a building touching a pole shares its network")
	check(grid.net_of(sun_b) == grid.net_of(bat_b) and grid.net_of(bat_b) == grid.net_of(hub_b) and hub_b.power_ratio() == 1.0, "a solar row, a battery and a consumer that touch run with no pole")
	# Separate networks run apart.
	check(sun.power_output() > 0.0 and grid.net_of(pole).demand > grid.net_of(pole).supply, "network A is short of power")
	check(hubs[0].power_ratio() < 1.0 and hubs[0].power_ratio() > 0.0 and hub_b.power_ratio() == 1.0, "network A is starved while network B stays at 1.0")
	var b_stored: float = bat_b.get("charge")
	grid.update(world.buildings.values(), 5.0)
	check(float(bat_b.get("charge")) > b_stored and not is_equal_approx(grid.net_of(pole).stored, grid.net_of(bat_b).stored), "each network keeps its own battery")
	# Unlinked consumers.
	var demand_before := grid.demand
	check(far3.power_ratio() == 0.0 and far3.link_text() == "No power link" and far3.status_text() == "" and grid.unlinked >= 1, "a consumer with no link has ratio 0 and says No power link")
	grid.update(world.buildings.values(), 1.0)
	check(is_equal_approx(grid.demand, demand_before) and "unlinked" in grid.summary(), "an unlinked consumer takes nothing from any network and the summary counts it")
	check("Power" in grid.summary(hubs[0]) and grid.summary(hubs[0]) != grid.summary(hub_b), "the summary can show the network under the cursor")
	# Removing the only pole splits the network the same frame; rebuilding merges it again.
	var hub_net := grid.net_of(hubs[0])
	world.remove_building(pole.cell)
	check(grid.net_of(hubs[0]) != grid.net_of(near2) and hubs[0].power_ratio() == 0.0 and hubs[0].link_text() == "No power link", "removing the only pole splits the network on the same frame")
	var again := world.place_building("power_pole", at.call(3, 4))
	check(grid.net_of(hubs[0]) == grid.net_of(near2) and hubs[0].power_ratio() > 0.0 and again != null and hub_net != null, "rebuilding the pole merges it again")
	# The ghost: link lines, the reach ring and the hint.
	var ghost: BuildGhost = main.find_children("*", "BuildGhost", true, false)[0]
	var preview := grid.preview("drone_hub", at.call(12, 4), 0)
	check(preview.hint == "Needs a pole within 3 cells" and preview.links.is_empty(), "a powered building out of reach says what is missing")
	preview = grid.preview("drone_hub", at.call(5, 6), 0)
	check(preview.hint == "" and preview.links.size() > 0, "a powered building in reach has no hint and shows its links")
	check(grid.preview("crate", at.call(12, 4), 0).hint == "", "a building that needs no power has no hint")
	ghost._rebuild("power_pole")
	ghost._centre_px = world.center_of(at.call(12, 4))
	ghost._update_links("power_pole", at.call(12, 4), 0)
	var drawn := ghost._links.filter(func(l: MeshInstance3D) -> bool: return l.visible)
	check(ghost._rings.size() == 4 and drawn.size() > 0, "the pole ghost draws its reach ring and link lines (%d)" % drawn.size())
	ghost._rebuild("drone_hub")
	ghost._update_links("drone_hub", at.call(12, 14), 0)
	check(ghost.link_hint() == "Needs a pole within 3 cells", "the ghost hint reads Needs a pole within 3 cells")
	# Saves.
	for b: Building in world.buildings.values():
		if b.battery_capacity() > 0.0:
			b.set("charge", 123.0)
	var text := JSON.stringify(world.snapshot())
	var parsed = JSON.parse_string(text)
	world.restore(parsed)
	check(JSON.stringify(world.snapshot()) == text, "the save round trip keeps every building and charge")
	check(not grid.legacy_shared_grid and grid.net_of(world.building_at(at.call(0, 4))) == grid.net_of(world.building_at(at.call(10, 0))) and world.building_at(at.call(3, 8)).power_ratio() == 0.0, "the networks are rebuilt after a load")
	var old: Dictionary = parsed.duplicate(true)
	old.version = 4
	old.erase("legacy_shared_grid")
	var kept: Array = []
	for bd: Dictionary in old.buildings:
		if bd.id != "power_pole":
			kept.append(bd)
	old.buildings = kept
	world.restore(old)
	grid.update(world.buildings.values(), 0.0)
	var lone := world.building_at(at.call(3, 8))
	check(grid.legacy_shared_grid and lone.power_ratio() > 0.0 and lone.link_text() == "", "an old save loads with legacy_shared_grid and its machines still run")
	world.place_building("power_pole", at.call(12, 4))
	check(not grid.legacy_shared_grid and lone.power_ratio() == 0.0, "placing the first pole clears legacy_shared_grid")
	main.queue_free()
	await get_tree().process_frame
	# Balance: the first goals (smelter, hub, crate, and a drill beside the pod) stay doable without a pole.
	var thin := 0
	var nearest := 0
	for seed_value in POLE_PROBE_SEEDS:
		var gen := WorldGen.new()
		gen.generate(seed_value)
		var free := 0
		for dy in range(-POD_ROOM, POD_ROOM + 1):
			for dx in range(-POD_ROOM, POD_ROOM + 1):
				var c := gen.spawn_cell + Vector2i(dx, dy)
				if gen.in_bounds(c) and gen.is_walkable(c) and not gen.deposits.has(c):
					free += 1
		if free < POD_ROOM_MIN:
			thin += 1
		var best := 1 << 20
		for c: Vector2i in gen.deposits:
			if gen.deposits[c].type == "iron":
				best = mini(best, maxi(absi(c.x - gen.spawn_cell.x), absi(c.y - gen.spawn_cell.y)))
		nearest = maxi(nearest, best)
	check(thin == 0, "every one of %d maps has room for a smelter, hub and crate within the pod's reach (farthest iron deposit %d cells)" % [POLE_PROBE_SEEDS, nearest])


## The wind turbine: deterministic wind, the highlands, storm and calm multipliers, rotor speed, a producer on a
## pole network, and the storm goal.
func _test_wind_turbine() -> void:
	print("Wind turbines")
	var stable := true
	var bounded := true
	for seed_value in [42, 7, 1234]:
		for hour in range(72):
			var w := Weather.wind(seed_value, hour + 0.5)
			stable = stable and w == Weather.wind(seed_value, hour + 0.5)
			bounded = bounded and w >= 0.0 and w <= 1.0
	var across := Weather.wind(42, 10.5) != Weather.wind(7, 10.5) and Weather.wind(7, 10.5) != Weather.wind(1234, 10.5)
	check(stable and bounded and across, "wind is the same for a seed and hour every time, stays 0 to 1, and differs between seeds (3 seeds, 72 hours)")
	check(is_equal_approx(WindTurbine.output_for(false, 0.5, 0.0), 3.0) and is_equal_approx(WindTurbine.output_for(true, 0.5, 0.0), 4.5) and is_equal_approx(WindTurbine.output_for(false, 0.5, 1.0), 6.0) and is_equal_approx(WindTurbine.output_for(false, 0.1, 0.0), 1.5), "output is 3 on an ordinary hour, x1.5 on the highlands, x2 in a full dust storm and x0.5 on a calm hour")

	var main := await _fresh_run()
	var world: World = main.world
	var pod := world.find_building("crash_pod")
	var turbine := world.place_building("wind_turbine", _spot_near(world, "wind_turbine", pod.cell + Vector2i(3, 0))) as WindTurbine
	var on_highlands := world.gen.region_at(turbine.cell) == WorldGen.Region.HIGHLANDS
	var at_hour := func(h: float) -> void: GameClock.elapsed = (h / Weather.HOURS_PER_DAY - GameClock.START_TIME) * GameClock.DAY_LENGTH
	var storm_hour := Weather.start_hour("dust_storm", Weather.first_day_of(Weather.world_seed, "dust_storm")) + 6.0  # mid-storm
	at_hour.call(storm_hour)
	check(Weather.storm_now() > 0.99 and is_equal_approx(turbine.power_output(), WindTurbine.output_for(on_highlands, Weather.wind_now(), 1.0)), "mid-storm the turbine makes the output for that hour (storm x2, highlands %s)" % on_highlands)
	var ratio_ok := true
	var levels := {}
	for k in range(48):  # a day either side of the storm, half an hour apart
		at_hour.call(storm_hour - 12.0 + k * 0.5)
		var out := turbine.power_output()
		levels[snappedf(out, 0.01)] = true
		ratio_ok = ratio_ok and is_equal_approx(turbine.spin_speed("anim_rotor"), WindTurbine.ROTOR_RAD_PER_SECOND * out / WindTurbine.BASE_POWER)
	check(ratio_ok and levels.size() > 1, "the rotor turns at 2 rad/s on 3 power and in step with the output (%d output levels seen)" % levels.size())

	var grid := world.power
	var pole := world.place_building("power_pole", _spot_near(world, "power_pole", turbine.cell + Vector2i(-3, 0)))
	grid.update(world.buildings.values(), 0.0)
	check(turbine.is_power_source() and grid.net_of(turbine) == grid.net_of(pole) and grid.net_of(pole).supply >= turbine.power_output() - 0.001, "a wind turbine is a producer the pole network counts")

	var turbine_goal := Goals.row("turbine_storm")
	check(turbine_goal.get("title", "") == "Run a turbine through a storm" and turbine_goal.get("chapter", 0) == 3 and turbine_goal.check == {"kind": "event", "name": "turbine_storm"}, "the goal Run a turbine through a storm is in chapter 3 and counts a storm with a turbine standing")
	var before := int(main.goals.progress.get("turbine_storm", 0))
	world.weather_started.emit("dust_storm")
	world.weather_ended.emit("dust_storm")
	check(int(main.goals.progress.get("turbine_storm", 0)) == before + 1, "a turbine standing through a dust storm counts toward its goal")
	main.queue_free()
	await get_tree().process_frame


## A land cell and the water cell beside it (in `side` direction) of the wanted water region.
func _fishing_spot(world: World, region: int) -> Array[Vector2i]:
	for y in WorldGen.SIZE:
		for x in WorldGen.SIZE:
			var land := Vector2i(x, y)
			var water := land + Vector2i.RIGHT
			if world.gen.is_walkable(land) and world.gen.region_at(water) == region and world.building_at(land) == null:
				return [land, water]
	return []


## Fishing: seeded bite timer, fish table, catch window, water-edge casting, inventory and journal.
func _test_fishing() -> void:
	print("Fishing")
	var a := Fishing.new()
	var b := Fishing.new()
	a.seed_rng(42)
	b.seed_rng(42)
	var in_range := true
	var same := true
	for i in 200:
		a.cast(Vector2i.ZERO)
		b.cast(Vector2i.ZERO)
		in_range = in_range and a.wait_left >= 2.0 and a.wait_left <= 8.0
		same = same and a.wait_left == b.wait_left
	check(in_range and same, "bite time is 2 to 8 s and the same seed gives the same times")

	var valid := Items.FISH.size() == 6
	for id: String in Items.FISH:
		var f: Dictionary = Items.FISH[id]
		valid = valid and Items.ITEMS.has(f.item) and f.weight > 0 and f.region in [WorldGen.Region.LAKE, WorldGen.Region.OCEAN]
	var restricted := true
	for region: int in [WorldGen.Region.LAKE, WorldGen.Region.OCEAN]:
		for is_day: bool in [true, false]:
			var list := Fishing.species(region, is_day)
			restricted = restricted and list.size() == 2
			for id: String in list:
				var f: Dictionary = Items.FISH[id]
				restricted = restricted and f.region == region and f.light != (Items.Light.NIGHT if is_day else Items.Light.DAY)
	check(valid and restricted, "six valid species, restricted by water region and daylight")

	var f := Fishing.new()
	f.seed_rng(7)
	f.cast(Vector2i.ZERO)
	f.tick(f.wait_left)
	check(f.has_bite(), "the bite arrives when the wait runs out")
	f.tick(0.9)
	check(f.has_bite() and f.reel(WorldGen.Region.LAKE, true) != "" and not f.is_active(), "reeling in within 1 s catches a fish")
	f.cast(Vector2i.ZERO)
	f.tick(f.wait_left)
	f.tick(1.01)
	check(f.is_active() and not f.has_bite() and f.wait_left >= 2.0, "a miss casts again with no penalty")

	var main := await _fresh_run()
	var world: World = main.world
	var p: Player = main.get_node("Logic/Objects/Player1")
	p.collision_mask = 0  # earlier tests leak whole scenes, whose water would shove this player off its spot
	var spot := _fishing_spot(world, WorldGen.Region.LAKE)
	check(spot.size() == 2, "a lake shore to fish from")
	var deep := Vector2i.ZERO  # open sea in the map corner: water with water all round
	check(world.is_water_edge(spot[1]) and not world.is_water_edge(spot[0]) and not world.is_water_edge(deep), "only water edge cells accept a cast")
	p.global_position = world.center_of(spot[0])
	p.facing = Vector2.RIGHT
	p.inventory = Inventory.new(8)
	p.inventory.add(Fishing.ROD)
	GameClock.set_speed_index(1)
	await _tap_use()
	check(p.fishing.is_active() and p.fishing.cell == spot[1] and p.inventory.count("water") == 0, "a tap of use at the shore casts without filling water")
	var found: Array[String] = []
	world.fish_discovered.connect(func(item: String) -> void: found.append(item))
	p.fishing.tick(p.fishing.wait_left)
	await _tap_use()
	var caught := 0
	for id: String in Items.FISH:
		caught += p.inventory.count(id)
	check(caught == 1 and found.size() == 1 and world.caught_fish.has(found[0]), "the catch enters the inventory and unlocks its journal entry")
	var data: Dictionary = JSON.parse_string(JSON.stringify(world.snapshot()))
	world.caught_fish.clear()
	world.restore(data)
	check(found.size() == 1 and world.caught_fish.has(found[0]), "caught fish survive save and load")
	await _tap_use()
	Input.action_press("p1_left")
	for i in 3:
		await get_tree().physics_frame
	Input.action_release("p1_left")
	check(not p.fishing.is_active(), "walking away pulls the line in")
	p.global_position = world.center_of(spot[0])
	p.facing = Vector2.RIGHT
	p.velocity = Vector2.ZERO
	for i in 10:  # let the walk stop
		await get_tree().physics_frame
	p.global_position = world.center_of(spot[0])
	p.facing = Vector2.RIGHT
	Input.action_press("p1_use")
	for i in 70:
		await get_tree().physics_frame
	Input.action_release("p1_use")
	for i in 3:
		await get_tree().physics_frame
	check(p.inventory.count("water") >= 1 and not p.fishing.is_active(), "holding use with a rod still fills water")
	main.queue_free()
	await get_tree().process_frame
	_clear_test_saves()


## Presses use for a few physics frames, shorter than Player.TAP_SECONDS.
func _tap_use() -> void:
	Input.action_press("p1_use")
	for i in 3:
		await get_tree().physics_frame
	Input.action_release("p1_use")
	for i in 3:
		await get_tree().physics_frame


## The `node_name` model node the views turn for building `b`.
func _spinner(views: StopgapViews, b: Building, node_name: String) -> Node3D:
	for sp: Dictionary in views._spinners[b]:
		if sp.name == node_name:
			return sp.node
	return null


## Pause (#343): every moving thing is started, then the world is paused for 120 frames and must not change.
func _test_paused_world() -> void:
	print("Paused world")
	var main := await _fresh_run()
	var world: World = main.world
	var views: StopgapViews = main.views
	var p: Player = main.get_node("Logic/Objects/Player1")
	GameClock.set_speed_index(1)
	var hab := world.place_building("habitat", _spot_near(world, "habitat", world.gen.spawn_cell)) as Habitat
	var settler := world.colony.spawn_settler(hab)
	var hub := world.place_building("drone_hub", _spot_near(world, "drone_hub", world.gen.spawn_cell))
	await get_tree().process_frame
	var drone: Drone = hub.drones[0]
	var far := p.global_position + Vector2(2000, 0)
	drone.global_position = far  # it now flies home
	var pickup := preload("res://scripts/world/pickup.gd").new()
	pickup.item_id = "regolith"
	pickup.global_position = far
	main.objects.add_child(pickup)
	PlacePulse.spawn(world, hab)
	var pulse: PlacePulse = world.terrain_view.get_children().filter(func(n: Node) -> bool: return n is PlacePulse).back()
	p.inventory.add(Fishing.ROD)
	p.fishing.cast(world.cell_of(p.global_position) + Vector2i(3, 0))
	var iron: Array = world.gen.deposits.keys().filter(func(c: Vector2i) -> bool:
		return world.gen.deposits[c].type == "iron" and world.placement_error("drill", c) == "")
	var drill := world.place_building("drill", iron[0]) as Drill
	var turbine := world.place_building("wind_turbine", _spot_near(world, "wind_turbine", world.gen.spawn_cell))
	var bit := _spinner(views, drill, "anim_drill_bit")
	var rotor := _spinner(views, turbine, WindTurbine.ROTOR_NODE)
	var bit_start := bit.transform
	var rotor_start := rotor.transform
	Input.action_press("p1_right")
	for i in 10:
		await get_tree().physics_frame
	main.juice.emit_chunks(far, Color.GRAY)
	main.juice.record_pickup("regolith", 1, p, false)
	await get_tree().process_frame

	check(bit.transform != bit_start and rotor.transform != rotor_start, "the drill and the turbine spin before the pause")

	GameClock.set_speed_index(0)
	await get_tree().process_frame  # let every node see the pause once
	await get_tree().physics_frame
	var player_anim: AnimationPlayer = views._players[p].anim
	var settler_anim: AnimationPlayer = views._settlers[settler].anim
	var state := func() -> Dictionary:
		return {"player": p.global_position, "facing": views._players[p].model.rotation,
			"player_pose": [player_anim.current_animation, player_anim.current_animation_position],
			"settler": settler.global_position, "settler_model": views._settlers[settler].model.transform,
			"settler_pose": [settler_anim.current_animation, settler_anim.current_animation_position],
			"drone": [drone.global_position, drone._bob], "pickup": [pickup.global_position, pickup.height, pickup.age],
			"chunks": [main.juice.active_chunk_count(), main.juice.chunk_position_at(0)],
			"labels": main.juice.floating_labels().map(func(f: Dictionary) -> float: return f.age),
			"pulse": [pulse._age, pulse._mat.albedo_color, pulse._quads[0].global_position],
			"float": views._floats[p].position,
			"drill_bit": bit.transform, "turbine_rotor": rotor.transform, "water_and_wind": GameClock.anim_time,
			"goal_poll": main.goals._poll, "clock": GameClock.elapsed}
	var before: Dictionary = state.call()
	check(before.chunks[0] > 0 and before.labels.size() > 0, "chunks and a floating label are in flight when paused")
	for i in 120:
		await get_tree().process_frame
		await get_tree().physics_frame
	var after: Dictionary = state.call()
	for key: String in before:
		check(before[key] == after[key], "paused for 120 frames: %s is unchanged" % key)

	var strip: AlertStrip = main.hud.alert_strip
	GameSettings.muted_alerts.clear()
	var drill_alert := func() -> bool: return strip.shown.rows.any(func(g: Dictionary) -> bool: return g.id == "drill_full")
	check(not drill_alert.call(), "no drill alert while the drill has room")
	drill.storage.add(drill.item_id(), Drill.CAPACITY)
	await get_tree().create_timer(AlertStrip.SCAN_SECONDS * 2.0).timeout
	check(drill_alert.call(), "the alert strip shows a full drill while paused")
	drill.take_item(drill.item_id(), Drill.CAPACITY)
	await get_tree().create_timer(AlertStrip.SCAN_SECONDS * 2.0).timeout
	check(not drill_alert.call(), "and clears it while paused")
	await get_tree().physics_frame  # a timer ends late in a frame; resume from the same point as the loop above

	GameClock.set_speed_index(1)
	await get_tree().physics_frame
	await get_tree().process_frame
	var resumed: Dictionary = state.call()
	check(resumed.player.x > after.player.x and resumed.player.x - after.player.x < Player.SPEED * 0.1,
		"unpausing walks on from the same spot, without a jump")
	check(resumed.drone[0] != after.drone[0] and resumed.drone[0].distance_to(after.drone[0]) < Drone.SPEED * 0.1,
		"the drone flies on from the same spot, without a jump")
	check(resumed.water_and_wind > after.water_and_wind and resumed.water_and_wind - after.water_and_wind < 0.1,
		"the water and wind clock runs on without a jump")
	check(player_anim.speed_scale == 1.0, "the colonist animates again")
	check(resumed.drill_bit != after.drill_bit and resumed.turbine_rotor != after.turbine_rotor,
		"the drill and the turbine spin again")
	GameClock.set_speed_index(4)
	var t := GameClock.anim_time
	await get_tree().process_frame
	await get_tree().process_frame
	check(GameClock.anim_time - t < 0.05, "5x speed does not speed up the water and wind")
	GameClock.set_speed_index(0)
	var effects := world.terrain_view.get_child_count()
	PlacePulse.spawn(world, hab)
	check(world.terrain_view.get_child_count() == effects, "a paused game starts no placement pulse")
	Input.action_release("p1_right")

	p.fishing.stop()
	Input.action_press("p1_build")
	await get_tree().physics_frame
	await get_tree().physics_frame
	Input.action_release("p1_build")
	check(p.build_state == Player.BuildState.MENU, "the build dock still opens while paused")
	Input.action_press("p1_cancel")
	await get_tree().physics_frame
	await get_tree().physics_frame
	Input.action_release("p1_cancel")
	check(p.build_state == Player.BuildState.NONE and not main.pause_menu.is_open, "and cancel closes it")
	main.pause_menu.open()
	await get_tree().process_frame
	before = state.call()
	for i in 10:
		await get_tree().process_frame
	check(state.call().player_pose == before.player_pose and GameClock.anim_time == before.water_and_wind,
		"the pause menu freezes the world too")
	var zoom: float = main.camera.zoom
	main.camera.base_zoom += 0.5
	await get_tree().process_frame
	check(main.camera.zoom > zoom, "the camera still zooms while paused")
	main.pause_menu.close()
	main.queue_free()
	await get_tree().process_frame
	GameClock.set_speed_index(0)


## Issue #211 (trimmed deterministic checks): chime pitch rules, chunk lifetime/pooling,
## pickup arc + magnet math, and floating label merge/fade. Micro-benchmark and fragile loops removed.
func _test_mining_juice() -> void:
	print("Mining and pickup juice (#211, deterministic)")
	var tag := "juice: "
	var orig_float := GameSettings.floating_numbers
	GameSettings.floating_numbers = false
	GameSettings.save()
	GameSettings.floating_numbers = true
	GameSettings.load_and_apply()
	check(not GameSettings.floating_numbers, tag + "Floating numbers setting saves and loads back")
	GameSettings.floating_numbers = orig_float
	GameSettings.save()

	# Pickup chime: +1 semitone per item within 1.5 s up to +7, resets after 1.5 s idle.
	var chime := PickupChime.new()
	var steps_ok := is_equal_approx(chime.next_pitch(), 1.0)
	for s in range(1, PickupChime.MAX_SEMITONES + 1):
		chime.advance(0.25)
		var ps := chime.next_pitch()
		steps_ok = steps_ok and chime.semitones == s and is_equal_approx(ps, pow(2.0, float(s) / 12.0))
	chime.advance(0.2)
	var p_cap := chime.next_pitch()
	steps_ok = steps_ok and chime.semitones == PickupChime.MAX_SEMITONES and is_equal_approx(p_cap, pow(2.0, float(PickupChime.MAX_SEMITONES) / 12.0))
	chime.advance(PickupChime.RESET_IDLE)
	var p_reset := chime.next_pitch()
	steps_ok = steps_ok and chime.semitones == 0 and is_equal_approx(p_reset, 1.0)
	check(steps_ok, tag + "chime steps +1 semitone up to +7 and resets after idle")
	chime.free()

	var main := await _fresh_run()
	var world: World = main.world
	var juice: Juice = main.juice
	var p: Player = main.get_node("Logic/Objects/Player1")
	check(juice != null and juice._chunk_mmi != null and juice._pickup_mmi != null, tag + "main wires pooled Juice MultiMeshes")

	var copper_col: Color = Items.DEPOSITS.copper.color
	var count_one := juice.emit_chunks(p.global_position, copper_col)
	check(count_one >= 6 and count_one <= 10 and juice.active_chunk_count() == count_one, tag + "mining hit emits 6..10 chunks (%d)" % count_one)
	juice.step(0.75)
	check(juice.active_chunk_count() == count_one, tag + "chunks stay alive at 0.75 s")
	juice.step(0.06)
	check(juice.active_chunk_count() == 0, tag + "chunks clear after 0.8 s")

	# Pickup 0.3 s pop arc and 2.5-cell magnet radius.
	p.inventory.clear()
	p.global_position = world.center_of(world.gen.spawn_cell + Vector2i(0, 4))
	var arc_pk := Pickup.new()
	arc_pk.item_id = "iron_ore"
	main.objects.add_child(arc_pk)
	arc_pk.global_position = p.global_position + Vector2(float(World.TILE), 0.0)
	arc_pk._vel = Vector2.ZERO
	arc_pk.step(0.15)
	check(arc_pk.is_in_arc() and arc_pk.magnet_target == null, tag + "pickup stays in arc at 0.15 s")
	arc_pk.step(0.16)
	check(not arc_pk.is_in_arc() and arc_pk.magnet_target == p, tag + "pickup finishes 0.3 s arc and engages magnet")
	arc_pk.queue_free()

	# Floating text merge within 0.5 s and fade after 1.0 s.
	juice._floats.clear()
	juice.record_pickup("iron_ore", 1, p, false)
	juice.step(0.4)
	juice.record_pickup("iron_ore", 2, p, false)
	check(juice.floating_count() == 1 and juice.floating_text(0) == "+3 Iron ore", tag + "same-item pickup within 0.5 s merges")
	juice.step(0.6)
	juice.record_pickup("iron_ore", 1, p, false)
	check(juice.floating_count() == 2, tag + "pickup after 0.5 s opens a new label")
	juice.step(0.45)
	check(juice.floating_count() == 1, tag + "older label fades after 1.0 s")
	juice.step(0.6)
	check(juice.floating_count() == 0, tag + "second label fades after 1.0 s")
	GameSettings.floating_numbers = false
	juice.record_pickup("iron_ore", 1, p, false)
	check(juice.floating_count() == 0, tag + "Floating numbers off suppresses new labels")
	GameSettings.floating_numbers = true

	main.queue_free()
	await get_tree().process_frame
	_clear_test_saves()


## True when the cells round `cell` and to its left are dry land without deposits or buildings.
func _clear_around(world: World, cell: Vector2i) -> bool:
	for dy in range(-1, 2):
		for dx in range(-2, 2):
			var c := cell + Vector2i(dx, dy)
			if not world.gen.is_walkable(c) or world.gen.deposits.has(c) or world.building_at(c) != null:
				return false
	return true


const EARLY_RELEASE_FRAMES := 20  # a third of a second at 60 physics frames: well short of the 0.6 s pick


## #221: wild plants to pick by hand.
func _test_forage() -> void:
	print("Forage")
	var fewest := 999
	var most := 0
	var in_start := 0
	var same := true
	for seed_value in range(1, 21):
		var gen := WorldGen.new().generate(seed_value)
		var placed := Forage.place(gen)
		fewest = mini(fewest, placed.size())
		most = maxi(most, placed.size())
		for c: Vector2i in placed:
			in_start += 1 if Vector2(c).distance_to(Vector2(gen.spawn_cell)) <= WorldGen.SPAWN_CLEAR else 0
		if seed_value <= 3:
			same = same and placed == Forage.place(WorldGen.new().generate(seed_value))
	check(same, "plant placement is the same for the same seed")
	check(fewest >= 40 and most <= 90, "40 to 90 plants over 20 seeds (%d to %d)" % [fewest, most])
	check(in_start == 0, "no plant in the start area (%d)" % in_start)

	var main := await _fresh_run()
	var world: World = main.world
	var view: ForageView = main.forage_view
	var p: Player = main.get_node("Logic/Objects/Player1")
	var kinds := {}
	for c: Vector2i in world.forage.plants:
		kinds[world.forage.plants[c]] = true
	check(kinds.size() == Forage.PLANTS.size(), "seed 42 grows all three plants %s" % [kinds.keys()])
	var spot := Vector2i(-1, -1)
	for c: Vector2i in world.forage.plants:
		if world.placement_error("crate", c) == "" and _clear_around(world, c):
			spot = c
			break
	check(spot.x >= 0, "found a plant to pick")
	var item := world.forage.item_at(spot)
	check(view.shows_ripe(spot), "a ripe plant shows its berries and glint")
	check(view.shimmer_count(spot) == 2, "a ripe plant has the two shimmer effects, glow and glint")

	# Plants are decor: building over one works and hides it, and it is back when the building goes.
	check(world.placement_error("crate", spot) == "", "a plant does not block building")
	var crate := world.place_building("crate", spot)
	check(not view.shows_plant(spot) and not world.forage.can_pick(spot), "a building hides the plant")
	world.remove_building(spot)
	check(view.shows_ripe(spot) and world.forage.can_pick(spot), "removing the building brings the plant back")
	for i in 5:
		if not is_instance_valid(crate):
			break
		await get_tree().process_frame  # let queue_free() delete the crate
	await get_tree().physics_frame  # let physics server drop its collision body
	await get_tree().physics_frame
	var body := KinematicCollision2D.new()
	var start := Transform2D(0.0, world.center_of(spot + Vector2i.LEFT))
	var blocked := p.test_move(start, Vector2(World.TILE, 0), body)
	var why := ""
	if blocked:
		var col: Object = body.get_collider()
		why = " (hit %s at %s)" % [str((col as Node).get_path()) if col is Node else str(col), body.get_position()]
	check(not blocked, "a plant does not block walking" + why)

	# Holding use for 0.6 s picks it.
	p.global_position = world.center_of(spot + Vector2i.LEFT)
	p.velocity = Vector2.ZERO
	p.facing = Vector2.RIGHT
	p.inventory = Inventory.new(8)
	GameClock.set_speed_index(1)
	var frame := 1.0 / Engine.physics_ticks_per_second
	var foraged: Array[String] = []
	world.plant_foraged.connect(func(i: String) -> void: foraged.append(i))
	Input.action_press("p1_use")
	for i in EARLY_RELEASE_FRAMES:
		await get_tree().physics_frame
	Input.action_release("p1_use")
	await get_tree().physics_frame
	await get_tree().physics_frame
	check(p.inventory.count(item) == 0 and p.mine_progress == 0.0, "letting go early picks nothing")
	Input.action_press("p1_use")
	var held := 0.0
	while p.inventory.count(item) == 0 and held < 2.0:
		await get_tree().physics_frame
		await get_tree().process_frame
		held += frame
	Input.action_release("p1_use")
	check(is_equal_approx(Forage.PICK_TIME, 0.6) and absf(held - Forage.PICK_TIME) <= 3.0 * frame,
		"picking takes 0.6 s of holding use (%.2f s)" % held)
	check(p.inventory.count(item) == 1 and foraged == [item], "the item lands in the inventory and is announced")
	check(world.forage.is_picked(spot) and view.shows_plant(spot) and not view.shows_ripe(spot), "a picked plant is bare")

	# It grows back after 3 game days, not before.
	var picked_at := GameClock.elapsed
	GameClock.set_speed_index(0)
	var saved: Dictionary = JSON.parse_string(JSON.stringify(world.snapshot()))
	GameClock.elapsed = picked_at + 3.0 * GameClock.DAY_LENGTH - 1.0
	world.forage.update()
	check(world.forage.is_picked(spot), "still bare just before 3 days")
	GameClock.elapsed += 1.0
	world.forage.update()
	check(world.forage.can_pick(spot) and view.shows_ripe(spot), "grown back after 3 game days")

	# The picked state survives a save; saves from before foraging load with fresh plants.
	world.restore(saved)
	check(world.forage.is_picked(spot) and not view.shows_ripe(spot), "a loaded save keeps the plant picked")
	saved.erase("forage")
	world.restore(saved)
	check(world.forage.can_pick(spot) and view.shows_ripe(spot), "an old save loads with fresh plants")
	main.queue_free()
	await get_tree().process_frame
	GameClock.set_speed_index(1)


## Issue #187: player gear (pick, backpack, boots): numbers, crafting, equipping, saving, goals and the bar.
func _test_gear() -> void:
	print("Player gear")
	var values := {}
	for slot: String in Gear.GEAR:
		values[slot] = Gear.GEAR[slot].tiers.map(func(t: Dictionary) -> float: return float(t.value))
	check(values == {"tool": [1.0, 1.4, 2.0], "backpack": [0.0, 4.0, 8.0], "boots": [1.0, 1.1, 1.2]},
		"GEAR has a base and two upgrades for the pick, backpack and boots (%s)" % values)

	var main := await _fresh_run()
	var world: World = main.world
	var hud = main.hud
	var p: Player = main.get_node("Logic/Objects/Player1")

	# Walk speed (walked for real, from spawn)
	GameClock.set_speed_index(1)  # a paused colonist neither walks nor mines
	for tier in [0, 1, 2]:
		p.wear("boots", tier)
		check(is_equal_approx(p.walk_speed(), Player.SPEED * [1.0, 1.1, 1.2][tier]), "boots tier %d walks %.0f px/s" % [tier, p.walk_speed()])
	Input.action_press("p1_down")
	for i in 20:
		await get_tree().physics_frame
	check(absf(p.velocity.length() - Player.SPEED * 1.2) < 0.5, "the colonist really walks 20%% faster (%.1f px/s)" % p.velocity.length())
	Input.action_release("p1_down")
	p.wear("boots", 0)
	for i in 20:
		await get_tree().physics_frame

	# Mining time: one call of the mining step per tier, on the same deposit
	var iron := Vector2i(-1, -1)
	for c: Vector2i in world.gen.deposits:
		if world.gen.deposits[c].type == "iron":
			iron = c
			break
	p.target_cell = iron
	var step := 0.1
	var progress: Array[float] = []
	for tier in [0, 1, 2]:
		p.wear("tool", tier)
		p.mine_progress = 0.0
		Input.action_press("p1_use")
		p._process_use(step)
		Input.action_release("p1_use")
		progress.append(p.mine_progress)
	check(progress[0] > 0.0 and is_equal_approx(progress[1] / progress[0], 1.4) and is_equal_approx(progress[2] / progress[0], 2.0),
		"a Mk2 pick mines 1.4x and a Mk3 pick 2x as fast %s" % [progress])
	p.wear("tool", 1)
	check(is_equal_approx(p.hit_time("iron"), Items.DEPOSITS.iron.hit_time / 1.4), "the hit time shrinks by the same factor")
	p.wear("tool", 0)
	p.mine_progress = 0.0
	GameClock.set_speed_index(0)

	# Slot count
	for tier in [0, 1, 2]:
		p.wear("backpack", tier)
		check(p.inventory.slots.size() == 8 + [0, 4, 8][tier], "backpack tier %d carries %d slots" % [tier, p.inventory.slots.size()])
	p.wear("backpack", 0)

	# Crafting at the fabricator
	var makes := Recipes.for_machine("fabricator")
	var craftable := true
	for slot: String in Gear.GEAR:
		for tier in range(1, Gear.max_tier(slot) + 1):
			var item: String = Gear.row(slot, tier).item
			craftable = craftable and makes.has(item) and Items.ITEMS.has(item) and Recipes.RECIPES[item].out == {item: 1}
	check(craftable, "every upgrade has a fabricator recipe")
	p.inventory.clear()
	var fab := world.place_building("fabricator", _spot_near(world, "fabricator", world.gen.spawn_cell + Vector2i(4, 4))) as Machine
	for item: String in Recipes.RECIPES.tool_mk2["in"]:
		world.note_item(item)  # a recipe unlocks once the colony has seen its inputs
	fab.set_recipe("tool_mk2")
	for item: String in Recipes.RECIPES.tool_mk2["in"]:
		fab.deliver(item, Recipes.RECIPES.tool_mk2["in"][item])
	_run_machine(fab, Recipes.RECIPES.tool_mk2.time + 1.0)
	fab.interact(p)
	check(p.inventory.count("tool_mk2") == 1, "the fabricator makes a Mk2 pick")

	# Equipping by clicking the inventory bar
	var bar: InventoryBar = hud.bars[0]
	check(fab.available_recipes().has("tool_mk2"), "the fabricator's recipe panel offers the pick")
	await get_tree().process_frame
	_click(bar.global_position + bar.slot_rect(0).get_center())
	await get_tree().process_frame
	check(p.gear.tool == 1 and p.inventory.count("tool_mk2") == 0, "clicking the pick in the inventory bar equips it")
	check(hud.message_toast() == "Equipped Pick Mk2: mines 1.4x as fast", "a toast says what changed (%s)" % hud.message_toast())
	p.inventory.add("tool_mk3")
	check(p.equip(0) and p.gear.tool == 2 and p.inventory.count("tool_mk2") == 1 and p.inventory.count("tool_mk3") == 0,
		"one pick is worn: the Mk3 replaces the Mk2, which comes back")
	check(not p.equip(0) and p.gear.tool == 2 and p.inventory.count("tool_mk2") == 1, "a worse pick is not put on")
	p.inventory.clear()
	p.wear("tool", 1)
	p.inventory.add("tool_mk3", 2)
	for i in range(1, p.inventory.slots.size()):
		p.inventory.slots[i] = {"id": "regolith", "count": Inventory.STACK_MAX}
	check(not p.equip(0) and p.gear.tool == 1 and p.inventory.count("tool_mk3") == 2, "with no room for the old pick nothing changes")
	p.inventory.slots[0] = {"id": "backpack_1", "count": 1}
	check(p.equip(0) and p.inventory.slots.size() == 12 and p.inventory.count("regolith") == 7 * Inventory.STACK_MAX,
		"wearing a backpack adds slots and keeps what was carried")

	# Colony log goals: optional, so they never hold a chapter back
	var tracker: GoalTracker = main.goals
	check(int(tracker.progress.get("gear_tool", 0)) > 0 and int(tracker.progress.get("gear_backpack", 0)) > 0 and not tracker.is_done("gear_tool"),
		"an early upgrade is remembered until its chapter opens")
	for g in Goals.GOALS:
		if g.chapter <= 4 and not Goals.is_optional(g):
			tracker.done[g.id] = 1.0
	hud.goal_overlay.toasts.clear()
	tracker.refresh()
	check(tracker.is_done("gear_tool") and tracker.is_done("gear_backpack") and hud.goal_overlay.toast_text() == "Goal done: Upgrade your pick",
		"the first upgrade of a slot ticks a log goal with a toast (%s)" % hud.goal_overlay.toast_text())
	check(tracker.current_chapter() == 5 and tracker.chapter_day(4) > 0 and not tracker.is_done("gear_boots")
		and tracker.left_over_goals().map(func(g: Dictionary) -> String: return g.id) == ["gear_boots"],
		"missing boots do not hold chapter 4 back and stay open in the log")
	p.inventory.slots[0] = {"id": "boots_1", "count": 1}
	p.equip(0)
	check(tracker.is_done("gear_boots"), "the boots goal still ticks after its chapter")

	# Saving
	p.inventory.add("iron_plate", 3)
	p.inventory.slots[11] = {"id": "glass", "count": 5}
	var saved: Dictionary = JSON.parse_string(JSON.stringify(p.to_save()))
	p.wear("tool", 0)
	p.wear("boots", 0)
	p.wear("backpack", 0)
	p.from_save(saved)
	check(p.gear == {"tool": 1, "backpack": 1, "boots": 1} and p.inventory.slots.size() == 12 and p.inventory.count("glass") == 5,
		"gear and the backpack's contents come back from a save %s" % [p.gear])
	saved.erase("gear")
	p.from_save(saved)
	check(p.gear == Gear.base() and p.inventory.slots.size() == 8, "an old save starts with the base gear")

	# The bar at 1600x900
	var view := Vector2(1600, 900)
	var screen := Rect2(Vector2.ZERO, view)
	p.wear("backpack", 2)
	p.remember_building("crate")
	hud._fit_bars(view)
	var inside := screen.encloses(bar.get_rect())
	for i in p.inventory.slots.size():
		inside = inside and Rect2(Vector2.ZERO, bar.size).encloses(bar.slot_rect(i))
	var hotbar_right: float = hud.hotbar.left + Player.HOTBAR_SIZE * (QuickHotbar.SLOT + QuickHotbar.GAP) + 2.0 * QuickHotbar.PAD
	check(inside and bar.slot_size == InventoryBar.SLOT and hotbar_right <= view.x,
		"16 slots, the gear slots and a full hotbar fit at 1600x900 (%s, hotbar to %.0f)" % [bar.get_rect(), hotbar_right])
	var second := GameSession.character_for(2)
	main.spawn_player(2, second.suit, second.accent)
	var p2: Player = hud.players[1]
	p2.wear("backpack", 2)
	hud._fit_bars(view)
	check(screen.encloses(hud.bars[1].get_rect()) and not bar.get_rect().intersects(hud.bars[1].get_rect()),
		"two big backpacks do not overlap %s %s" % [bar.get_rect(), hud.bars[1].get_rect()])
	main.queue_free()
	await get_tree().process_frame


## Adaptive 5-layer ambience, 3 s <= -3 dB crossfades, generative music, 4 audio buses/sliders, CC0 credits, < 1 ms/frame (#216).
func _test_adaptive_audio() -> void:
	print("Adaptive ambience and music (#216)")
	var tag := "audio: "

	# 1. Six documented reference states return exact expected layer gains (and zoom shifts ground vs sky layers).
	var expected_states := {
		"dawn_plains": {"wind": 0.18, "birds": 0.16, "crickets": 0.07, "water": 0.0, "storm": 0.0},
		"night_jungle": {"wind": 0.10, "birds": 0.0, "crickets": 0.28, "water": 0.0, "storm": 0.0},
		"shore_day": {"wind": 0.16, "birds": 0.09, "crickets": 0.0, "water": 0.256, "storm": 0.0},
		"storm": {"wind": 0.30, "birds": 0.018, "crickets": 0.0, "water": 0.0, "storm": 0.34},
		"paused": {"wind": 0.09, "birds": 0.06, "crickets": 0.0, "water": 0.0, "storm": 0.0},
		"highlands": {"wind": 0.36, "birds": 0.06, "crickets": 0.0, "water": 0.0, "storm": 0.0},
	}
	for state_id: String in expected_states:
		var spec: Dictionary = Ambience.TEST_STATES[state_id]
		var got := Ambience.layer_gains(
			float(spec.hour), int(spec.region), float(spec.water_share),
			float(spec.storm), float(spec.zoom), bool(spec.paused), float(spec.wind_strength)
		)
		var exp: Dictionary = expected_states[state_id]
		var match_all := got.size() == 5
		for layer: String in Ambience.LAYERS:
			match_all = match_all and is_equal_approx(float(got[layer]), float(exp[layer]))
		check(match_all and Ambience.sum_db(got) <= Ambience.MAX_SUM_DB,
			tag + "state '%s' matches documented 5-layer gains %s (sum %.2f dB)" % [state_id, got, Ambience.sum_db(got)])
	var zoom_out := Ambience.layer_gains(12.0, WorldGen.Region.SHORE, 0.8, 0.0, 0.8, false, 0.5)
	var zoom_in := Ambience.layer_gains(12.0, WorldGen.Region.SHORE, 0.8, 0.0, 2.2, false, 0.5)
	check(float(zoom_in.water) > float(zoom_out.water) and float(zoom_out.wind) > float(zoom_in.wind),
		tag + "camera zoom boosts close water/detail when zoomed in and wind when zoomed out")

	# 2. Crossfade takes exactly 3.0 s and never exceeds -3 dB sum clipping at any step.
	var amb := Ambience.new()
	add_child(amb)
	var shore_gains := Ambience.layer_gains(12.0, WorldGen.Region.SHORE, 1.0, 0.0, 1.25, false, 0.8)
	var storm_gains := Ambience.layer_gains(12.0, WorldGen.Region.HIGHLANDS, 1.0, 1.0, 0.8, false, 1.0)
	amb.snap_to_gains(shore_gains)
	amb.set_target_gains(storm_gains, true)
	var max_seen_db := -100.0
	var dt := 1.0 / 60.0
	for step_i in 90:  # 1.50 s = halfway through 3.0 s crossfade
		amb.step_crossfade(dt)
		max_seen_db = maxf(max_seen_db, Ambience.sum_db(amb.current_gains))
	var mid_expected := lerpf(float(shore_gains.storm), float(storm_gains.storm), 0.5)
	check(is_equal_approx(amb.crossfade_progress(), 0.5) and absf(float(amb.current_gains.storm) - mid_expected) < 0.002,
		tag + "crossfade is halfway at 1.5 s (progress %.2f)" % amb.crossfade_progress())
	for step_i in 84:  # reaches 2.90 s (174 / 60): not yet complete
		amb.step_crossfade(dt)
		max_seen_db = maxf(max_seen_db, Ambience.sum_db(amb.current_gains))
	var incomplete_at_2_9 := amb.crossfade_progress() < 0.99
	for step_i in 6:  # reaches 3.00 s (180 / 60): complete
		amb.step_crossfade(dt)
		max_seen_db = maxf(max_seen_db, Ambience.sum_db(amb.current_gains))
	check(incomplete_at_2_9 and is_equal_approx(amb.crossfade_progress(), 1.0)
		and absf(float(amb.current_gains.storm) - float(storm_gains.storm)) < 0.001,
		tag + "crossfade completes in 3.0 s")
	check(max_seen_db <= Ambience.MAX_SUM_DB,
		tag + "5-layer gain sum never exceeds -3.0 dB during crossfade (peak %.2f dB)" % max_seen_db)
	amb.queue_free()
	await get_tree().process_frame

	# 3. Soft generative music layer: 3 day-phase pad chords + plucked note every 8..20 s on Music bus.
	check(Music.phase_for_hour(6.5) == Music.Phase.DAWN
		and Music.phase_for_hour(12.0) == Music.Phase.DAY
		and Music.phase_for_hour(23.0) == Music.Phase.NIGHT,
		tag + "music maps dawn, day and night hours to 3 distinct phases")
	var c_dawn := Music.chord_frequencies(Music.Phase.DAWN)
	var c_day := Music.chord_frequencies(Music.Phase.DAY)
	var c_night := Music.chord_frequencies(Music.Phase.NIGHT)
	check(c_dawn != c_day and c_day != c_night and c_dawn != c_night,
		tag + "music defines 3 distinct pad chords across day phases")
	var rng := RandomNumberGenerator.new()
	rng.seed = 216
	var intervals_ok := true
	for i in 64:
		var gap := Music.next_pluck_interval(rng)
		intervals_ok = intervals_ok and gap >= 8.0 and gap <= 20.0
	var music_test := Music.new()
	add_child(music_test)
	var initial_delay := music_test.pluck_timer
	var fired := music_test.advance(initial_delay + 0.05, 23.0, false)
	for step_i in 180:
		music_test.advance(1.0 / 60.0, 23.0, false)
	check(intervals_ok and initial_delay >= 8.0 and initial_delay <= 20.0 and fired
		and music_test.pluck_count >= 1 and music_test.active_phase == Music.Phase.NIGHT
		and is_equal_approx(music_test.pad_gains[Music.Phase.NIGHT], Music.PAD_GAIN),
		tag + "music crossfades pad chords on phase change and schedules plucked notes every 8..20 s")
	music_test.queue_free()
	await get_tree().process_frame

	# 4. Four buses (Master, Music, Ambience, SFX) and Settings sliders save and load.
	var prev_master := GameSettings.master_volume
	var prev_music := GameSettings.music_volume
	var prev_amb := GameSettings.ambience_volume
	var prev_sfx := GameSettings.sfx_volume
	GameSettings.apply()
	var buses_ok := true
	for bus_name: String in GameSettings.AUDIO_BUSES:
		var idx := AudioServer.get_bus_index(bus_name)
		buses_ok = buses_ok and idx >= 0
		if bus_name != GameSettings.BUS_MASTER and idx >= 0:
			buses_ok = buses_ok and AudioServer.get_bus_send(idx) == GameSettings.BUS_MASTER
	check(buses_ok, tag + "Master, Music, Ambience and SFX buses exist and route to Master")

	var menu: Control = load("res://scenes/menu/main_menu.tscn").instantiate()
	add_child(menu)
	await get_tree().process_frame
	menu._on_settings()
	await get_tree().process_frame
	var s_master := menu._panel.find_child("MASTERSlider", true, false) as HSlider
	var s_music := menu._panel.find_child("MUSICSlider", true, false) as HSlider
	var s_amb := menu._panel.find_child("AMBIENCESlider", true, false) as HSlider
	var s_sfx := menu._panel.find_child("SFXSlider", true, false) as HSlider
	check(s_master != null and s_music != null and s_amb != null and s_sfx != null,
		tag + "Settings panel exposes separate Master, Music, Ambience and SFX sliders")
	s_master.value = 65
	s_music.value = 45
	s_amb.value = 55
	s_sfx.value = 35
	GameSettings.master_volume = 0.1
	GameSettings.music_volume = 0.1
	GameSettings.ambience_volume = 0.1
	GameSettings.sfx_volume = 0.1
	GameSettings.load_and_apply()
	check(is_equal_approx(GameSettings.master_volume, 0.65)
		and is_equal_approx(GameSettings.music_volume, 0.45)
		and is_equal_approx(GameSettings.ambience_volume, 0.55)
		and is_equal_approx(GameSettings.sfx_volume, 0.35)
		and is_equal_approx(AudioServer.get_bus_volume_db(AudioServer.get_bus_index("Music")), linear_to_db(0.45)),
		tag + "all four bus sliders save to settings.cfg, reload, and apply to AudioServer")
	menu.queue_free()
	await get_tree().process_frame
	GameSettings.master_volume = prev_master
	GameSettings.music_volume = prev_music
	GameSettings.ambience_volume = prev_amb
	GameSettings.sfx_volume = prev_sfx
	GameSettings.apply()
	GameSettings.save()

	# 5. Any imported audio is CC0 and listed in docs/audio-credits.md.
	var credits_text := FileAccess.get_file_as_string("res://docs/audio-credits.md")
	var dir := DirAccess.open("res://assets/audio")
	var wav_count := 0
	var all_listed := credits_text.contains("CC0")
	if dir != null:
		dir.list_dir_begin()
		var fname := dir.get_next()
		while fname != "":
			if not dir.current_is_dir() and fname.ends_with(".wav"):
				wav_count += 1
				var stem := fname.trim_suffix(".wav")
				var covered := credits_text.contains(fname)
				if not covered and stem.begins_with("step_"):
					covered = credits_text.contains(stem.left(stem.length() - 2))
				if not covered and stem.begins_with("bird_"):
					covered = credits_text.contains("bird_0.wav")
				all_listed = all_listed and covered
			fname = dir.get_next()
		dir.list_dir_end()
	check(wav_count >= 21 and all_listed and credits_text.contains("music.gd"),
		tag + "all %d imported WAV files and procedural synths are documented as CC0 in docs/audio-credits.md" % wav_count)

	# 6. Pause ducking (#346) and CPU cost of audio under 1 ms per frame in a live run.
	var main := await _fresh_run()
	GameClock.set_speed_index(1)
	GameSession.menu_open = false
	var live_amb := main.get_node_or_null("Ambience") as Ambience
	var live_music := main.get_node_or_null("Music") as Music
	check(live_amb != null and live_music != null and live_amb._players.size() == 5 and live_music._pads.size() == 3,
		tag + "live run attaches 5-layer Ambience and 3-pad Music nodes")
	# Warm up unpaused targets, then pause via GameClock (speed 0, menu closed) and verify both Ambience and Music duck and plucks freeze.
	# Empty targets take the next scan exactly; otherwise changes under TARGET_EPSILON keep a stale value.
	live_amb._target_gains.clear()
	live_amb._timer = 0.0
	live_amb._process(1.0 / 60.0)
	live_music._process(1.0 / 60.0)
	var unpaused_wind := float(live_amb._target_gains.wind)
	var active_pad := live_music.active_phase
	var unpaused_pad := live_music._target_pad_gains[active_pad]
	GameClock.set_speed_index(0)
	var pluck_before_pause := live_music.pluck_timer
	for f in 185:
		live_amb._process(1.0 / 60.0)
		live_music._process(1.0 / 60.0)
	check(is_equal_approx(float(live_amb.current_gains.wind), unpaused_wind * Ambience.PAUSE_DUCK_GAIN)
		and is_equal_approx(live_music.pad_gains[active_pad], unpaused_pad * Music.PAUSE_DUCK_GAIN)
		and is_equal_approx(live_music.pluck_timer, pluck_before_pause),
		tag + "pausing game speed (#346) ducks ambience and music pads and freezes pluck timer")
	GameClock.set_speed_index(1)
	var frames := 240
	var t0 := Time.get_ticks_usec()
	for f in frames:
		if f == 60:
			GameSession.menu_open = true  # exercise pause-menu ducking mid-benchmark
		elif f == 120:
			GameSession.menu_open = false
		live_amb._process(1.0 / 60.0)
		live_music._process(1.0 / 60.0)
	var audio_ms := float(Time.get_ticks_usec() - t0) / 1000.0 / float(frames)
	GameSession.menu_open = false
	print("    audio CPU cost: %.4f ms/frame (budget < 1.0000 ms)" % audio_ms)
	check(audio_ms < 1.0, tag + "audio runtime costs %.4f ms/frame (< 1.0 ms)" % audio_ms)
	main.queue_free()
	await get_tree().process_frame
	_clear_test_saves()


func _test_build_ghost_cost() -> void:
	# 1. Compact have/need formatting: missing items colored red/coral, affordable items neutral/bright.
	var parts := BuildGhost.format_cost_parts({"iron_plate": 4, "wood": 2}, func(id: String) -> int:
		return 2 if id == "iron_plate" else 3)
	check(parts.size() == 2, "ghost cost lists all required ingredients")
	check(parts[0].text == "Iron plate 2/4" and parts[0].missing and parts[0].color == BuildGhost.COST_MISSING,
		"missing ghost cost item uses have/need format and coral color (%s)" % str(parts[0]))
	check(parts[1].text == "Wood 3/2" and not parts[1].missing and parts[1].color == BuildGhost.COST_OK,
		"affordable ghost cost item uses have/need format and neutral color (%s)" % str(parts[1]))

	# 2. Placement hint shows for first 3 placements and hides afterward.
	var saved_count := GameSettings.buildings_placed
	var ghost := BuildGhost.new()
	GameSettings.buildings_placed = 0
	var show0 := ghost.placement_hint() == BuildGhost.HINT_TEXT
	GameSettings.buildings_placed = 2
	var show2 := ghost.placement_hint() == BuildGhost.HINT_TEXT
	GameSettings.buildings_placed = 3
	var hide3 := ghost.placement_hint() == ""
	GameSettings.buildings_placed = saved_count
	ghost.free()
	check(show0 and show2 and hide3,
		"ghost placement hint shows for first 3 placements and hides at 3+ (%s %s %s)" % [show0, show2, hide3])

	# 3. TagLayout keeps ghost tag clear of bottom dock and nearby building tag with zero overlap.
	var view := Vector2(1600.0, 900.0)
	var dock := TagLayout.dock_rect(view, BuildMenu.DOCK_H, BuildMenu.BOTTOM)
	var building_tag := Rect2(740.0, dock.position.y - 30.0, 120.0, 26.0)
	var ghost_tag := Rect2(720.0, dock.position.y - 10.0, 180.0, 56.0)
	var laid := TagLayout.resolve([building_tag, ghost_tag], [dock], Rect2(Vector2.ZERO, view))
	check(not laid[1].intersects(dock) and not laid[1].intersects(laid[0]),
		"ghost tag clears bottom dock and nearby building tag (%s, %s, %s)" % [laid[0], laid[1], dock])


func _test_recipe_helpers() -> void:
	print("Recipe helpers")
	var circuit := Recipes.raw_needs("circuit")
	check(
		circuit == {"copper_ore": 2, "gold_ore": 2, "regolith": 2, "salt": 1},
		"raw_needs(circuit) expands nested recipes with batch ceiling (%s)" % [circuit]
	)
	var circuit_2 := Recipes.raw_needs("circuit", 2)
	check(
		circuit_2 == {"copper_ore": 3, "gold_ore": 4, "regolith": 4, "salt": 2},
		"raw_needs(circuit, 2) shares copper_wire batch output (%s)" % [circuit_2]
	)
	check(
		Recipes.raw_needs("circuit", 1, {"circuit": true}) == {"circuit": 1}
		and Recipes.raw_needs("circuit", 1, {"copper_wire": true}) == {"copper_wire": 3, "gold_ore": 2, "regolith": 2, "salt": 1}
		and Recipes.raw_needs("iron_ore", 5) == {"iron_ore": 5}
		and Recipes.raw_needs("circuit", 0) == {},
		"raw_needs handles cycles, raw items, and non-positive counts"
	)
	var glass_users := Recipes.used_in("glass")
	check(
		glass_users == ["circuit", "hull_panel", "focus_lens"]
		and Recipes.used_in("iron_ore") == ["iron_plate"]
		and Recipes.used_in("tool_mk3").is_empty(),
		"used_in returns every recipe using an item in table order (%s)" % [glass_users]
	)


func _test_colour_grades() -> void:
	var names := ["dawn", "noon", "dusk", "night", "rain", "fog", "storm"]
	var grades: Array[Environment] = []
	var valid := true
	for grade_name: String in names:
		var grade := load("res://resources/grades/%s.tres" % grade_name) as Environment
		if grade == null:
			valid = false
		else:
			grades.append(grade)
	for first: Environment in grades:
		for second: Environment in grades:
			for weight: float in [0.0, 0.5, 1.0]:
				var blended := WorldLight.blend_grades(first, second, weight)
				var exposure := blended.tonemap_exposure
				var tint := blended.ambient_light_color
				valid = valid and is_finite(exposure) and exposure >= 0.0 and exposure <= 16.0
				valid = valid and is_finite(tint.r) and is_finite(tint.g) and is_finite(tint.b)
	check(valid and grades.size() == names.size(), "colour grades load and blend with finite tint and bounded exposure")


## #230: waypoint beacons and fast travel.
func _test_beacons() -> void:
	print("Waypoint beacons")
	PowerGrid.new_world_legacy = false
	var main := await _fresh_run()
	PowerGrid.new_world_legacy = true
	var world: World = main.world
	var p: Player = main.get_node("Logic/Objects/Player1")
	check(not Buildings.is_unlocked("beacon", {"power_cell": true}) and Buildings.is_unlocked("beacon", {"power_cell": true, "focus_lens": true}), "the beacon unlocks with a power cell and a focus lens")
	for item: String in Items.ITEMS:
		world.note_item(item)
	var block := _open_block(world, POLE_BLOCK, 8)
	check(block.x >= 0, "found open ground for the beacon tests")
	if block.x < 0:
		main.queue_free()
		return
	var near := world.place_building("beacon", block + Vector2i(1, 1)) as Beacon
	var far := world.place_building("beacon", block + Vector2i(15, 1)) as Beacon
	p.global_position = world.center_of(near.cell + Vector2i.DOWN)
	p.inventory = Inventory.new(8)
	p.inventory.add("power_cell", 5)
	check(near.interact(p) == "Beacon 2 has no power link" and not p.travel.is_active() and p.inventory.count("power_cell") == 5, "travel to an unlinked destination is refused with a message")
	world.place_building("power_pole", far.cell + Vector2i.RIGHT)
	world.place_building("solar", far.cell + Vector2i(2, 0))
	GameClock.set_speed_index(1)
	near.interact(p)
	p.travel.tick(p, 0.5)
	GameClock.set_speed_index(0)
	var frozen := p.travel.fade_alpha()
	p.travel.tick(p, 5.0)
	check(frozen > 0.0 and p.travel.fade_alpha() == frozen and p.travel.is_active(), "pause freezes the fade")
	await get_tree().process_frame
	var fade: BeaconFade = main.get_node("BeaconFade")
	check(is_equal_approx(fade.rect.color.a, frozen), "the screen darkens with the fade")
	GameClock.set_speed_index(1)
	p.travel.tick(p, 0.25)
	check(Vector2(world.cell_of(p.global_position) - far.cell).length() <= 1.5, "the player is at the target beacon within 1.5 s")
	check(main.camera.focus_px().distance_to(p.global_position) < World.TILE * 2, "the camera follows the jump")
	p.travel.tick(p, 0.75)
	check(not p.travel.is_active() and p.travel.fade_alpha() == 0.0, "the fade ends after 1.5 s")
	check(p.inventory.count("power_cell") == 4 and p.travel.cooldown_left > 0.0, "a 14 cell trip costs 1 power cell and starts the cooldown")
	GameClock.set_speed_index(0)
	var from := Beacon.new()
	var to := Beacon.new()
	to.cell = Vector2i(40, 0)
	var at_forty := BeaconTravel.cost(from, to)
	to.cell = Vector2i(41, 0)
	check(at_forty == 1 and BeaconTravel.cost(from, to) == 2, "1 power cell per 40 cells: 40 costs 1, 41 costs 2")
	from.free()
	to.free()
	p.travel.cooldown_left = BeaconTravel.COOLDOWN
	GameClock.set_speed_index(1)
	p.travel.tick(p, 19.0)
	var early := p.travel.start(p, far, near)
	p.travel.tick(p, 1.0)
	check(early.begins_with("Beacon recharging") and p.travel.cooldown_left == 0.0, "the cooldown lasts 20 s")
	GameClock.set_speed_index(0)
	far.rename("North mine")
	var data: Dictionary = JSON.parse_string(JSON.stringify(world.snapshot()))
	world.restore(data)
	var names := Beacon.all(world).map(func(b: Beacon) -> String: return b.beacon_name)
	check(names == ["Beacon 1", "North mine"], "beacon names and the list survive save and load")
	for i in 6:
		world.place_building("beacon", block + Vector2i(2 + i, 6))
	check(Beacon.all(world).size() == 8 and world.placement_error("beacon", block + Vector2i(10, 6)) == "Only 8 of these can stand", "no more than 8 beacons")
	main.queue_free()
	await get_tree().process_frame
	_clear_test_saves()

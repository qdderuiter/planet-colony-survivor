extends "res://tests/test_base.gd"
## The skippable tutorial level for first-time players (#794), one test per acceptance bullet.

const MAIN_MENU := preload("res://scenes/menu/main_menu.tscn")
const GAME := preload("res://scenes/main.tscn")
const OPTIONS := preload("res://scenes/menu/game_options.tscn")
const TIP_PICKS := 200  # enough random picks to meet the save tip if it could be picked
const PLAYED_SLOT := 2
const PAD := 0  # player 1's pad
const MINE_FRAMES := 600  # 10 s at 60 fps, room for the three items
const SMELT_FRAMES := 300  # 5 s, room for one plate
const SCENE_CHANGE_SECONDS := 10.0
const NEAR_ROCK_CELLS := 8.0
const NORTH_CELLS := 5.0  # a short walk north of the start
const CAMERA_SETTLE_FRAMES := 120  # for the camera to catch up with a moved player


func run() -> bool:
	await _test_tutorial_offered()
	await _test_offer_closed_without_choice()
	await _test_menu_footer_names_connected_devices()
	await _test_tutorial_leaves_to_new_game()
	await _test_tutorial_hidden_after_playing()
	await _test_tutorial_offered_without_playtime()
	await _test_tutorial_teaches_controls()
	await _test_tutorial_places_smelter_only()
	await _test_tutorial_names_bound_controls()
	await _test_tutorial_loads_with_space()
	await _test_tutorial_names_next_cancel()
	await _test_tutorial_leaves_no_save()
	await _test_tutorial_hides_save_tip()
	return true


func _test_tutorial_offered() -> void:
	print("Tutorial (#794)")
	_clear_test_saves()
	var ways: Array[String] = []
	for way: String in ["single", "host"]:
		var menu := await _menu()
		match way:
			"single":
				menu.buttons.single.pressed.emit()
			"host":
				menu._on_multi()
				menu._on_host_new()
		if _button(menu, "PLAY TUTORIAL") != null and _button(menu, "SKIP TUTORIAL") != null:
			ways.append(way)
		menu.free()
	var menu := await _menu()
	menu.buttons.single.pressed.emit()
	var main := await _follow(_button(menu, "PLAY TUTORIAL").pressed.emit)
	var level: Tutorial = main.get("tutorial")
	check(ways.size() == 2 and level != null and level.panel.visible and main.get_node_or_null("IntroPlayback") == null,
		"tutorial: with no saves a new game offers it, and PLAY TUTORIAL opens the level (offered from %s)" % [ways])
	main.free()
	menu.free()
	_reset_session()


## HOST NEW, then BACK, then joining a friend must not host: the flags are set by a choice only.
func _test_offer_closed_without_choice() -> void:
	_clear_test_saves()
	var wrong: Array[String] = []
	for exit: String in ["back", "esc"]:
		var menu := await _menu()
		menu._on_multi()
		menu._on_host_new()
		var offered := _button(menu, "PLAY TUTORIAL") != null
		if exit == "back":
			_button(menu, "BACK").pressed.emit()
		else:
			menu._unhandled_input(_key_event(KEY_ESCAPE))
		if not offered or menu._panel != null or GameSession.host_online:
			wrong.append(exit)
		menu.free()
		_reset_session()
	var kept: Array[String] = []
	for choice: String in ["PLAY TUTORIAL", "SKIP TUTORIAL"]:
		var menu := await _menu()
		menu._on_multi()
		menu._on_host_new()
		var next := await _follow(_button(menu, choice).pressed.emit)
		if GameSession.host_online:
			kept.append(choice)
		next.free()
		menu.free()
		_reset_session()
	check(wrong.is_empty() and kept.size() == 2,
		"tutorial: BACK and Esc on the offer leave no host flag, a choice keeps it (wrong=%s, kept=%s)" % [wrong, kept])


func _test_menu_footer_names_connected_devices() -> void:
	_clear_test_saves()
	var menu := await _menu()
	for pad in Input.get_connected_joypads():  # a real one on this machine
		Input.joy_connection_changed.emit(pad, false)
	menu.buttons.single.pressed.emit()
	var without: String = menu._hint.text
	Input.joy_connection_changed.emit(PAD, true)
	var with_pad: String = menu._hint.text
	Input.joy_connection_changed.emit(PAD, false)
	var unplugged: String = menu._hint.text
	check(menu._hint.is_visible_in_tree() and without == "ARROWS  SELECT     ENTER  CONFIRM     ESC  BACK" and unplugged == without
		and "ENTER / A" in with_pad and "ESC / B" in with_pad,
		"tutorial: the offer's footer names pad buttons only while a controller is connected (%s)" % without)
	menu.free()
	_reset_session()


func _test_tutorial_leaves_to_new_game() -> void:
	_clear_test_saves()
	var menu := await _menu()
	menu.buttons.single.pressed.emit()
	var next := await _follow(_button(menu, "SKIP TUTORIAL").pressed.emit)
	var declined := next.scene_file_path == Tutorial.CHARACTER_SELECT and not GameSession.tutorial
	next.free()
	menu.free()

	var no_way_out: Array[int] = []
	GameSession.apply_preset("cozy")
	var main := await _tutorial_run()
	var level: Tutorial = main.tutorial
	for i in Tutorial.STEPS.size():
		level.step = i
		await get_tree().process_frame
		main.pause_menu.open()
		var in_menu := _button(main.pause_menu, PauseMenu.LEAVE_TUTORIAL_TEXT) != null
		main.pause_menu.close()
		var on_panel := level.panel.find_child("LeaveButton", true, false) as Button
		if not in_menu or not on_panel.is_visible_in_tree():
			no_way_out.append(i)
	level.step = 0
	main.pause_menu.open()
	next = await _follow(_button(main.pause_menu, PauseMenu.LEAVE_TUTORIAL_TEXT).pressed.emit)
	var left := next.scene_file_path == Tutorial.CHARACTER_SELECT
	next.free()
	main.free()
	var rules_kept: bool = GameSession.rules["id"] == "cozy" and not GameSession.menu_open

	var options: Control = OPTIONS.instantiate()
	add_child(options)
	var run := await _follow(options.launch)
	var normal: bool = run.get("tutorial") == null and run.hud.goal_overlay.visible and run.save_to(SaveSystem.AUTOSAVE)
	run.free()
	options.free()
	check(declined and no_way_out.is_empty() and left and rules_kept and normal,
		"tutorial: declining and leaving at any step both lead into a normal new game %s" % [
		{"declined": declined, "no_way_out": no_way_out, "left": left, "rules": rules_kept, "normal": normal}])
	_clear_test_saves()
	_reset_session()


func _test_tutorial_hidden_after_playing() -> void:
	var straight_on: Array[String] = []
	var saves := {"played": {"world": {}, "playtime": SaveSystem.PLAYED_SECONDS}, "from before playtime was kept": {"world": {}}}
	for kind: String in saves:
		_clear_test_saves()
		SaveSystem.write(PLAYED_SLOT, saves[kind])
		var menu := await _menu()
		var next := await _follow(menu.buttons.single.pressed.emit)
		if next.scene_file_path == Tutorial.CHARACTER_SELECT and _button(menu, "PLAY TUTORIAL") == null:
			straight_on.append(kind)
		next.free()
		menu.free()
	check(straight_on.size() == 2, "tutorial: a save with playtime hides it, also one without the field (%s)" % [straight_on])
	_clear_test_saves()


func _test_tutorial_offered_without_playtime() -> void:
	_clear_test_saves()
	var main := await _fresh_run()  # leaves the clock stopped
	var before: float = main.playtime
	for i in 5:
		await get_tree().process_frame
	var stands_still: bool = main.playtime == before
	GameClock.set_speed_index(1)
	for i in 5:
		await get_tree().process_frame
	var counts: bool = main.playtime > before
	main.save_to(SaveSystem.AUTOSAVE)
	var kept := is_equal_approx(SaveSystem.playtime_of(SaveSystem.read(SaveSystem.AUTOSAVE)), main.playtime)
	main.free()
	var menu := await _menu()
	menu.buttons.single.pressed.emit()
	var offered := SaveSystem.has_any() and _button(menu, "PLAY TUTORIAL") != null
	menu.free()
	check(stands_still and counts and kept and offered, "tutorial: a save left right after landing does not hide it %s" % [
		{"stands_still": stands_still, "counts": counts, "kept": kept, "offered": offered}])
	_clear_test_saves()
	_reset_session()


## The whole level with real key events.
func _test_tutorial_teaches_controls() -> void:
	var legacy := PowerGrid.new_world_legacy
	PowerGrid.new_world_legacy = false  # as in the game: machines need a cable
	var main := await _tutorial_run()
	var level: Tutorial = main.tutorial
	var world: World = main.world
	var p: Player = main.get_node("Logic/Objects/Player1")
	var ids := Tutorial.STEPS.map(func(row: Dictionary) -> String: return row.id)
	var rock := _rock_near(world, world.gen.spawn_cell)
	var landed := p.global_position
	var rock_is_near := Vector2(rock).distance_to(Vector2(world.gen.spawn_cell)) <= NEAR_ROCK_CELLS
	var after: Array[int] = [level.step]

	await _key("p1_left", 60)
	after.append(level.step)

	p.facing = Vector2.LEFT
	await _key("camera_rotate_right")
	after.append(level.step)

	var window := get_window()
	var prev_size := window.size
	window.size = Vector2i(1600, 900)  # the size the panels and the hotbar take their share of
	await _key("camera_rotate_left")  # back to the view the run starts with
	var start_position := p.global_position
	p.global_position = landed
	await _key("toggle_zones", CAMERA_SETTLE_FRAMES)
	var one_name_each := _names_each_zone_once(main)  # at the start a vein sits behind the hotbar
	p.global_position += Vector2.UP * NORTH_CELLS * World.TILE  # where the start's veins are all out of view
	for i in CAMERA_SETTLE_FRAMES:
		await get_tree().physics_frame
	var shows_vein := level.step == 2 and "vein" in level.instruction() and _names_a_vein(main) and _names_each_zone_once(main)
	window.size = prev_size
	p.global_position = start_position
	await _key("toggle_zones")
	after.append(level.step)

	await _key("p1_scan")
	after.append(level.step)

	p.global_position = world.center_of(rock + Vector2i.LEFT)
	p.velocity = Vector2.ZERO
	p.facing = Vector2.RIGHT
	await _key("p1_use", MINE_FRAMES)
	after.append(level.step)

	# The smelter goes two cells right of the pod, so the cable runs through the cell between them.
	var pod: Building = world.find_building("crash_pod")
	var site := _find_pod_side(world, pod.cell)
	p.global_position = world.center_of(site + Vector2i.DOWN)
	p.velocity = Vector2.ZERO
	p.facing = Vector2.UP
	await _key("p1_build")
	after.append(level.step)

	await _pick_in_dock(p, Tutorial.PRACTICE_BUILDING)
	var picked := p.placing_id
	await _key("p1_use")
	after.append(level.step)
	var smelter: Machine = world.building_at(site)

	await _frames(3)
	var no_cable := level.step == 7 and "without a cable stops" in level.instruction() and smelter.status_state() == Building.State.NO_POWER
	await _key("p1_cancel")  # back to the dock
	await _pick_in_dock(p, Buildings.CABLE)
	await _click_cell(p, pod.cell)
	await _click_cell(p, smelter.cell)
	after.append(level.step)

	await _key("p1_cancel")
	await _key("p1_cancel")
	p.global_position = world.center_of(site + Vector2i.DOWN)
	p.velocity = Vector2.ZERO
	p.facing = Vector2.UP
	await _frames(3)
	var no_ore := level.step == 8
	await _key("p1_use")  # opens the panel, on Load
	await _key("p1_use")
	after.append(level.step)

	var no_plate := level.step == 9 and p.inventory.count("iron_plate") == 0
	await _frames(SMELT_FRAMES)
	await _key("p1_cancel")
	await _key("p1_use")
	after.append(level.step)

	await _key("game_pause")
	var waits := GameClock.is_paused() and level.step == 10
	var scale := GameSettings.ui_scale
	var window_size := get_window().size
	get_window().size = Vector2i(1600, 900)
	GameSettings.ui_scale = 1.5  # the lesson panel reaches furthest down here
	GameSettings.apply_ui_scale()
	for i in 3:
		await get_tree().process_frame
	var card: Rect2 = main.hud.pause_card.get_global_rect()
	check(main.hud.pause_card.is_visible_in_tree() and not card.intersects(level.panel.get_global_rect()),
		"tutorial: the pause card clears the lesson panel at 150%% UI scale (card %s, panel %s)" % [card, level.panel.get_global_rect()])
	get_window().size = window_size
	GameSettings.ui_scale = scale
	GameSettings.apply_ui_scale()
	await _key("game_pause")
	after.append(level.step)
	check(ids == ["move", "turn", "zones", "scan", "collect", "open_dock", "place", "cable", "load", "take", "pause"] and rock_is_near and shows_vein and one_name_each
		and after == ([0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11] as Array[int])
		and picked == Tutorial.PRACTICE_BUILDING and waits and level.is_finished() and level.card.start_button.is_visible_in_tree(),
		"tutorial: playing it with the keys teaches move, turn, zones, scan, mine, build dock, place, cable, load, collect and pause, then ends (steps %s, picked %s)" % [after, picked])
	check(no_cable and no_ore and no_plate and p.inventory.count("iron_plate") == 1,
		"tutorial: the smelter steps finish on cabling it to the pod, loading ore and collecting the plate (%s)" % [
		{"no_cable": no_cable, "no_ore": no_ore, "no_plate": no_plate, "plates": p.inventory.count("iron_plate")}])
	main.free()
	PowerGrid.new_world_legacy = legacy
	_reset_session()


## A crate spends rock the smelter needs, so the step stays and says how to get it back.
func _test_tutorial_places_smelter_only() -> void:
	var legacy := PowerGrid.new_world_legacy
	PowerGrid.new_world_legacy = false  # or the cable step passes at once
	var main := await _tutorial_run()
	var level: Tutorial = main.tutorial
	var world: World = main.world
	var p: Player = main.get_node("Logic/Objects/Player1")
	var site := _find_block(world, world.cell_of(p.global_position), 3, 3) + Vector2i.RIGHT
	level.step = 6
	p.start_placing("crate")
	await _click_cell(p, site)
	var built_crate := world.building_at(site) != null and world.building_at(site).id == "crate"
	await _key("p1_cancel")
	var after_crate := level.step
	var says_remove := InputSetup.key_name("p1_demolish") in level.instruction()
	await _key("p1_demolish")
	await _key("p1_use")  # yes, remove it
	var removed := world.building_at(site) == null
	p.start_placing(Tutorial.PRACTICE_BUILDING)
	await _click_cell(p, site)
	check(built_crate and after_crate == 6 and says_remove and removed and level.step == 7,
		"tutorial: a crate does not finish the place step and can be removed for its materials, a smelter finishes it (%s)" % [
		{"crate": built_crate, "step_after_crate": after_crate, "says_remove": says_remove, "removed": removed, "step": level.step}])
	main.free()
	PowerGrid.new_world_legacy = legacy
	_reset_session()


func _test_tutorial_names_bound_controls() -> void:
	var saved_bindings := GameSettings.key_bindings.duplicate()
	var actions := {"move": ["p1_up"], "turn": ["camera_rotate_left", "camera_rotate_right"], "zones": ["toggle_zones"], "scan": ["p1_scan"], "collect": ["p1_use"], "open_dock": ["p1_build"],
		"place": ["p1_prev", "p1_next", "p1_use"], "cable": ["p1_build"], "load": ["p1_use"], "take": ["p1_use", "p1_load"], "pause": ["game_pause"]}
	var pad_controls := {"move": ["left stick"], "scan": ["Right trigger"], "collect": [" A."], "open_dock": [" Y "],
		"place": ["LB", "RB", " A"], "cable": [" Y "], "load": [" A."], "take": [" A ", "D-pad down"], "pause": [" B "]}
	var wrong: Array[String] = []
	var main := await _tutorial_run()
	var level: Tutorial = main.tutorial
	var p: Player = main.get_node("Logic/Objects/Player1")
	level.set_process(false)  # the steps are set by hand
	for rebound: bool in [false, true]:
		if rebound:
			var free_keys := [KEY_Y, KEY_J, KEY_O, KEY_F1, KEY_F2, KEY_F4, KEY_F6, KEY_F7, KEY_F8, KEY_I, KEY_K]
			for action: String in ["camera_rotate_left", "camera_rotate_right", "toggle_zones", "p1_scan", "p1_up", "p1_use", "p1_build", "p1_prev", "p1_next", "p1_load", "game_pause"]:
				InputSetup.rebind(action, free_keys.pop_back())
		ControlHints.note(_key_event(KEY_SPACE))
		for i in Tutorial.STEPS.size():
			var id: String = _show_step(level, p, i)
			for action: String in actions[id]:
				if not InputSetup.key_name(action) in level.instruction():
					wrong.append("%s: %s" % [id, level.instruction()])
		_show_step(level, p, 7)  # the cable step while the dock is open and while the cable is being laid
		p.build_state = Player.BuildState.MENU
		var in_dock := level.instruction()
		p.build_state = Player.BuildState.PLACING
		p.placing_id = Buildings.CABLE
		var laying := level.instruction()
		p.placing_id = ""
		for text: String in [in_dock, laying]:
			if not InputSetup.key_name("p1_use") in text or not "without a cable stops" in text or "{" in text:
				wrong.append("cable: %s" % text)
	var with_keys := _all_instructions(level, p)
	ControlHints.note(_pad_event(JOY_BUTTON_A))
	var without_pad := _all_instructions(level, p) == with_keys
	Input.joy_connection_changed.emit(PAD, true)  # plugged in during the tutorial
	ControlHints.note(_key_event(KEY_SPACE))
	var still_keys := _all_instructions(level, p) == with_keys
	ControlHints.note(_pad_event(JOY_BUTTON_A))
	for i in Tutorial.STEPS.size():
		var id: String = _show_step(level, p, i)
		if id in Tutorial.KEYBOARD_ONLY:
			if i in level.available_steps():
				wrong.append("pad keeps %s" % id)
			continue
		for control: String in pad_controls[id]:
			if not control in level.instruction() or "{" in level.instruction() or "mouse" in level.instruction():
				wrong.append("pad %s: %s" % [id, level.instruction()])
	var with_pad := wrong.is_empty()
	InputMap.action_erase_events("p1_build")  # another button on the pad
	InputMap.action_add_event("p1_build", _pad_event(JOY_BUTTON_X))
	_show_step(level, p, 5)
	if not " X " in level.instruction():
		wrong.append("rebound pad: %s" % level.instruction())
	Input.joy_connection_changed.emit(PAD, false)
	main.pause_menu.close()  # losing a pad opens it, and a stopped clock has its own text
	var unplugged := _all_instructions(level, p) == with_keys
	check("mouse" in with_keys[4] and without_pad and unplugged,
		"tutorial: with no controller connected, or once it is unplugged, it names keys and mouse only")
	check(still_keys and with_pad, "tutorial: with a controller connected, it names the pad buttons once the pad is used")
	check(wrong.is_empty(), "tutorial: every step names the bound keys, rebound keys and pad buttons (wrong=%s)" % [wrong])
	main.free()
	GameSettings.key_bindings = saved_bindings
	InputSetup.apply_key_bindings()
	_reset_session()


func _test_tutorial_leaves_no_save() -> void:
	_clear_test_saves()
	var main := await _tutorial_run()
	main.autosave()  # F5, dawn and quitting
	GameClock.day_started.emit(2)
	for slot in range(SaveSystem.AUTOSAVE, SaveSystem.SLOTS + 1):
		main.save_to(slot)
	main.pause_menu.open()
	var no_save_button := _button(main.pause_menu, "SAVE GAME") == null
	main.pause_menu._leave_run()  # what both quit buttons do first
	main.pause_menu.close()
	main.free()
	check(no_save_button and not SaveSystem.has_any(), "tutorial: playing it leaves no save slot behind")
	_reset_session()


func _test_tutorial_hides_save_tip() -> void:
	var main := await _tutorial_run()
	var pm: PauseMenu = main.pause_menu
	var shown := false
	for i in TIP_PICKS:
		pm.open()
		shown = shown or pm._tip.id == Tips.SAVE_TIP
		pm.close()
	pm.open()
	pm._show_tips()
	var quick_save := InputSetup.key_name("quick_save")
	for label: Label in pm.panel.find_children("*", "Label", true, false):
		shown = shown or ("%s quick saves" % quick_save) in label.text
	pm.close()
	main.free()
	var in_normal_run := Tips.unlocked({}).any(func(tip: Dictionary) -> bool: return tip.id == Tips.SAVE_TIP)
	check(not shown and in_normal_run, "tutorial: its pause menu and tips page never show the quick save tip, a normal run does")
	_reset_session()


## #1232: the loading lesson teaches one way, face the smelter, press use and pick the ore in the panel.
func _test_tutorial_loads_with_space() -> void:
	var main := await _tutorial_run()
	var level: Tutorial = main.tutorial
	var world: World = main.world
	var p: Player = main.get_node("Logic/Objects/Player1")
	var site := _find_block(world, world.cell_of(p.global_position), 5, 5) + Vector2i(2, 2)
	var smelter := world.place_building(Tutorial.PRACTICE_BUILDING, site) as Machine
	var said: Array[String] = []
	p.message.connect(func(text: String) -> void: said.append(text))
	var window := get_window()
	var window_size := window.size
	window.size = Vector2i(1600, 900)

	var taught: Array[String] = []
	var ways: Array[String] = []
	for way: String in ["mouse", "keyboard", "gamepad"]:
		var by_pad := way == "gamepad"
		if by_pad:
			Input.joy_connection_changed.emit(PAD, true)  # player 1 listens to connected pads only
		level.step = 8
		smelter.inputs = {}
		p.inventory.remove("iron_ore", p.inventory.count("iron_ore"))
		p.inventory.add("iron_ore", Tutorial.ORE_TO_LOAD)
		_stand(p, site + Vector2i.DOWN, Vector2.UP)
		await _frames(3)
		await _press("left", by_pad)  # so the text knows the device in use
		_stand(p, site + Vector2i.DOWN, Vector2.UP)
		await _frames(3)
		var walking := level.instruction()
		await _press("use", by_pad)
		var open := level.instruction()
		var slot := p.inventory.slots.find_custom(func(s: Variant) -> bool: return s != null and s.id == "iron_ore")
		if way == "mouse":
			var bar: InventoryBar = p.building_panel._bar
			_click(bar.get_global_rect().position + bar.slot_rect(slot).get_center())
			await _frames(3)
		else:
			for step: String in _route_to_slot(p.building_panel, slot):
				await _press(step, by_pad)
			await _press("use", by_pad)
		var use := ControlHints.fill("{use}")
		if "press %s" % use in walking and "iron ore" in open and ("Pick" if by_pad else "Click") in open \
				and smelter.inputs.get("iron_ore", 0) == Tutorial.ORE_TO_LOAD and level.step == 9:
			ways.append(way)
		taught.append_array([walking, open])
		if p.screen != null:
			p.screen.close()
	window.size = window_size
	check(ways == (["mouse", "keyboard", "gamepad"] as Array[String]),
		"tutorial: the load step says to press use at the smelter, then which stack to pick in its panel, and that completes it with mouse, keys and pad (%s, %s)" % [ways, taught])

	ControlHints.pad_in_use = false
	var texts: Array[String] = []
	for row: Dictionary in Goals.GOALS:
		texts.append(String(row.get("hint", "")))
	for tip: Dictionary in Tips.TIPS:
		texts.append(String(tip.text))
	for row: Dictionary in Tutorial.STEPS:
		if row.id != "take":  # the one place that mentions the shortcut (#1232, owner)
			texts.append_array([String(row.text), String(row.get("pad_text", ""))])
	texts.append_array([Tutorial.LOAD_PANEL.text, Tutorial.LOAD_PANEL.pad_text, Tutorial.NOT_FACING_TEXT])
	var named := texts.filter(func(text: String) -> bool: return "{load}" in text)
	for id: String in ["crate", "silo", "burner_gen", "rover"]:
		var b := world.place_building(id, _spot_near(world, id, site + Vector2i(4, 0)))
		p.inventory.add("coal", 1)
		var hint := b.use_hint(p)
		if "%s:" % InputSetup.key_name("p1_load") in hint or "D-pad" in hint:
			named.append(hint)
	check(named.is_empty(), "tutorial: goals, tips, lessons and building prompts name no load key or button where use opens a panel (%s)" % [named])

	level.step = 8
	smelter.inputs = {}
	var face_it := ControlHints.fill("Face the smelter")
	var results: Array = []
	for by_pad: bool in [false, true]:
		for case: Array in [[site + Vector2i(1, 1), Vector2.UP, true], [site + Vector2i.DOWN, Vector2.DOWN, true],
				[site + Vector2i.DOWN, Vector2.UP, false], [site + Vector2i(0, Tutorial.NEAR_CELLS + 4), Vector2.DOWN, false]]:
			_stand(p, case[0], case[1])
			await _frames(3)
			said.clear()
			await _press("use", by_pad)
			results.append(said.any(func(text: String) -> bool: return text.begins_with(face_it)) == case[2])
			if p.screen != null:
				p.screen.close()
	check(results.all(func(ok: bool) -> bool: return ok),
		"tutorial: in the load step, use beside the smelter without facing it says to face it, and not when facing it or far away (%s)" % [results])

	Input.joy_connection_changed.emit(PAD, false)
	main.pause_menu.close()  # losing a pad opens it
	level.set_process(false)
	var key := InputSetup.key_name("p1_load")
	ControlHints.pad_in_use = false
	p.screen = null
	level.step = 8
	var load_texts: Array[String] = [level.instruction()]
	level.step = 9
	var take_texts: Array[String] = [level.instruction()]
	MachineScreen.open(p, smelter)
	take_texts.append(level.instruction())
	level.step = 8
	load_texts.append(level.instruction())
	p.screen = null
	var says := func(text: String) -> bool: return "%s loads" % key in text
	check(take_texts.all(says) and not load_texts.any(func(text: String) -> bool: return "%s " % key in text),
		"tutorial: the take step names the load shortcut and the load step does not (%s | %s)" % [take_texts, load_texts])
	main.free()
	_reset_session()


## #1233: the text says what the next cancel does.
func _test_tutorial_names_next_cancel() -> void:
	var main := await _tutorial_run()
	var level: Tutorial = main.tutorial
	var p: Player = main.get_node("Logic/Objects/Player1")
	ControlHints.pad_in_use = false
	level.set_process(false)  # the steps are set by hand
	var seen := {}
	for step: int in [8, 9, 10]:
		level.step = step
		p.start_placing(Buildings.CABLE, true)  # as after laying it from the dock
		var held := level.instruction()
		await _key("p1_cancel")
		var dock := level.instruction()
		var state := p.build_state
		await _key("p1_cancel")
		seen[step] = [held, dock, state == Player.BuildState.MENU, p.build_state == Player.BuildState.NONE, level.instruction()]
	var put_away := ControlHints.fill(Tutorial.PUT_AWAY_TEXT)
	var close_dock := ControlHints.fill(Tutorial.CLOSE_DOCK_TEXT)
	var right := func(step: int) -> bool:
		var row: Array = seen[step]
		return row[0] == put_away and row[1] == close_dock and row[2] and row[3] and row[4] != put_away and row[4] != close_dock
	check(put_away != close_dock and right.call(8), "tutorial: after the cable, the load step has one text while a building is held and another while the dock is open (%s)" % [seen[8]])
	check(right.call(9) and right.call(10), "tutorial: the take and pause steps use the same texts (%s | %s)" % [seen[9], seen[10]])
	main.free()
	_reset_session()

	var normal := await _fresh_run()
	var player: Player = normal.get_node("Logic/Objects/Player1")
	player.start_placing("crate", true)
	await _key("p1_cancel")
	var to_dock := player.build_state == Player.BuildState.MENU
	await _key("p1_cancel")
	var closed: bool = player.build_state == Player.BuildState.NONE and not normal.pause_menu.is_open
	player.start_placing("crate")  # picked without the dock
	await _key("p1_cancel")
	check(to_dock and closed and player.build_state == Player.BuildState.NONE,
		"tutorial: outside it cancel still goes back to the dock, then closes it, and puts away a building picked without it")
	normal.free()
	_reset_session()


# --- Helpers ------------------------------------------------------------------

func _stand(p: Player, cell: Vector2i, facing: Vector2) -> void:
	p.global_position = p.world.center_of(cell)
	p.velocity = Vector2.ZERO
	p.facing = facing


## One press of "left", "right", "up", "down" or "use", on the keys or on the pad.
func _press(action: String, by_pad: bool) -> void:
	const TILTS := {"left": [JOY_AXIS_LEFT_X, -1.0], "right": [JOY_AXIS_LEFT_X, 1.0], "up": [JOY_AXIS_LEFT_Y, -1.0], "down": [JOY_AXIS_LEFT_Y, 1.0]}
	if not by_pad:
		await _key("p1_" + action)
		return
	for down: bool in [true, false]:
		if TILTS.has(action):
			var tilt := InputEventJoypadMotion.new()
			tilt.device = PAD
			tilt.axis = TILTS[action][0]
			tilt.axis_value = TILTS[action][1] if down else 0.0
			Input.parse_input_event(tilt)
		else:
			var button := _pad_event(JOY_BUTTON_A)
			button.pressed = down
			Input.parse_input_event(button)
		await _frames(2)


## The direction presses that take the panel's focus to bag slot `slot`, found on the panel itself.
func _route_to_slot(panel: BuildingPanel, slot: int) -> Array:
	const WAYS := {Vector2i.LEFT: "left", Vector2i.RIGHT: "right", Vector2i.UP: "up", Vector2i.DOWN: "down"}
	var start: Variant = panel.focused if panel.focused_slot == BuildingPanel.NO_SLOT else panel.focused_slot
	var routes := {start: []}
	var open: Array = [start]
	var put := func(place: Variant) -> void:
		if place is int:
			panel._set_focus(null, place)
		else:
			panel.focus_on(place)
	while not open.is_empty():
		var from: Variant = open.pop_front()
		for way: Vector2i in WAYS:
			put.call(from)
			panel.move_focus(way)
			var to: Variant = panel.focused if panel.focused_slot == BuildingPanel.NO_SLOT else panel.focused_slot
			if not routes.has(to):
				routes[to] = routes[from] + [WAYS[way]]
				open.append(to)
	put.call(start)
	return routes.get(slot, [])

func _menu() -> Control:
	var menu: Control = MAIN_MENU.instantiate()
	add_child(menu)
	await get_tree().process_frame
	return menu


func _button(under: Node, text: String) -> NeonButton:
	for button: NeonButton in under.find_children("*", "NeonButton", true, false):
		if button.text == text and not button.is_queued_for_deletion():
			return button
	return null


func _tutorial_run() -> Node:
	GameSession.tutorial = true
	var main: Node = GAME.instantiate()
	add_child(main)
	await get_tree().process_frame
	return main


## Runs `action` and returns the scene it changes to, with the test runner put back as the current scene.
func _follow(action: Callable) -> Node:
	var tree := get_tree()
	var runner := tree.current_scene
	var stand_in := Node.new()  # the scene change frees the current scene, which must not be the runner
	tree.root.add_child(stand_in)
	tree.current_scene = stand_in
	action.call()
	var deadline := Time.get_ticks_msec() + int(SCENE_CHANGE_SECONDS * 1000.0)
	while Time.get_ticks_msec() < deadline and (tree.current_scene == null or is_instance_valid(stand_in)):
		await tree.process_frame
	while is_instance_valid(Transition.loading):  # a run is still being built
		await tree.process_frame
	var next := tree.current_scene
	tree.current_scene = runner
	return next


## Shows step `i` in the state that has its own text: the dock is open for the building step only.
func _show_step(level: Tutorial, p: Player, i: int) -> String:
	level.step = i
	var id: String = Tutorial.STEPS[i].id
	p.build_state = Player.BuildState.MENU if id == "place" else Player.BuildState.NONE
	return id


func _all_instructions(level: Tutorial, p: Player) -> Array[String]:
	var out: Array[String] = []
	for i in Tutorial.STEPS.size():
		_show_step(level, p, i)
		out.append(level.instruction())
	return out


func _reset_session() -> void:
	GameSession.tutorial = false
	GameSession.host_online = false
	GameSession.play_intro = false
	GameSession.apply_preset(GameRules.DEFAULT_PRESET)
	ControlHints.pad_in_use = false
	InputSetup.set_menu_pad(false)
	GameClock.set_speed_index(1)


## True when a vein zone's name is in the part of the screen no panel covers.
func _names_a_vein(main: Node) -> bool:
	var hud: Node = main.hud
	var view := get_viewport().get_visible_rect()
	var clear := view.grow_individual(0.0, -hud.ZONE_PIN_TOP, 0.0, -hud.ZONE_PIN_BOTTOM)
	return hud.zone_tags(get_viewport().get_camera_3d(), main.world).any(
		func(tag: Dictionary) -> bool: return tag.type == "vein" and clear.has_point(tag.at))


func _names_each_zone_once(main: Node) -> bool:
	var names := {}
	var tags: Array[Dictionary] = main.hud.zone_tags(get_viewport().get_camera_3d(), main.world)
	for tag in tags:
		names[tag.text.trim_suffix(", off screen")] = true
	return names.size() == tags.size()


## The rock nearest to `near` with open ground on its left.
func _rock_near(world: World, near: Vector2i) -> Vector2i:
	var best := Vector2i(-1, -1)
	for cell: Vector2i in world.gen.deposits:
		var beside := cell + Vector2i.LEFT
		if not Items.is_tree(world.gen.deposits[cell].type) and world.gen.is_walkable(beside) \
				and not world.gen.deposits.has(beside) and world.building_at(beside) == null \
				and Vector2(cell).distance_to(Vector2(near)) < Vector2(best).distance_to(Vector2(near)):
			best = cell
	return best


func _frames(count: int) -> void:
	for i in count:
		await get_tree().physics_frame


func _pick_in_dock(p: Player, id: String) -> void:
	await _frames(2)  # the dock opens on its next frame
	for i in Buildings.CATEGORIES.size():
		if p.menu.active_group() == Buildings.def(id).category:
			break
		await _key("p1_next")
	for i in p.menu.card_ids().size():
		if p.menu.card_ids()[p.menu.focus] == id:
			break
		await _key("p1_right")
	await _key("p1_use")


## Presses use with the placing cursor on `cell`, by standing below it and facing up.
func _click_cell(p: Player, cell: Vector2i) -> void:
	var world: World = p.world
	p.global_position = world.center_of(cell + Vector2i.DOWN)
	p.velocity = Vector2.ZERO
	p.facing = Vector2.UP
	await _frames(2)
	await _key("p1_use")


## A free cell two to the side of the pod with room for the cable, the player and the way between.
func _find_pod_side(world: World, pod: Vector2i) -> Vector2i:
	for side: Vector2i in [Vector2i.RIGHT, Vector2i.LEFT]:
		var open := true
		for offset: Vector2i in [side, side * 2, Vector2i.DOWN, side + Vector2i.DOWN, side * 2 + Vector2i.DOWN]:
			var c := pod + offset
			open = open and world.gen.is_walkable(c) and not world.gen.deposits.has(c) and world.building_at(c) == null
		if open:
			return pod + side * 2
	return Vector2i(-1, -1)


func _key(action: String, frames := 2) -> void:
	var event := _key_event(InputSetup.keys_of(action)[0])
	Input.parse_input_event(event)
	for i in frames:
		await get_tree().physics_frame
	event = event.duplicate()
	event.pressed = false
	Input.parse_input_event(event)
	for i in 3:
		await get_tree().physics_frame
	await get_tree().process_frame


func _key_event(code: int) -> InputEventKey:
	var event := InputEventKey.new()
	event.physical_keycode = code as Key
	event.keycode = code as Key
	event.pressed = true
	return event


func _pad_event(button: JoyButton) -> InputEventJoypadButton:
	var event := InputEventJoypadButton.new()
	event.device = PAD
	event.button_index = button
	event.pressed = true
	return event

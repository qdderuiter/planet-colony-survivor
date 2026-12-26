extends "res://tests/test_base.gd"
## Colonist perks and character select without a dossier (#848, #1001).

const EXPECTED := {
	"nova": {"ore_sense": 1.2, "long_sweep": 10.0},
	"kael": {"field_tune": 1.25, "long_reach": 11.0},
	"mira": {"green_hands": 1.0, "seed_saver": 1.0},
	"juno": {"light_step": 1.1, "hotshot": 1.25},
}


func run() -> bool:
	await _test_perk_cards()
	await _test_perk_effects()
	await _test_no_dossier()
	return true


func _test_perk_cards() -> void:
	print("Colonist perks (#848)")
	var values := {}
	var complete := true
	for c: Dictionary in Characters.PRESETS:
		values[c.id] = {}
		for row: Dictionary in c.perks:
			values[c.id][row.id] = row.value
			complete = complete and row.name != "" and row.text != ""
	var sel: Control = load("res://scenes/menu/character_select.tscn").instantiate()
	add_child(sel)
	await get_tree().process_frame
	var on_cards: bool = sel.cards.all(func(card: CharacterCard) -> bool:
		return card.shown_perks().size() == (2 if card == sel.selected else 0))
	var other: CharacterCard = sel.cards[2]
	var at := other.get_global_rect().get_center()
	_mouse(at, false)
	await get_tree().process_frame
	var hover_keeps: bool = other.shown_perks().is_empty() and sel.selected != other
	var chosen_before := GameSession.character_ids.duplicate()  # launching would change it
	_mouse(at, true)
	_mouse(at, false, true)
	await get_tree().process_frame
	check(hover_keeps and sel.selected == other and other.shown_perks().size() == 2 and GameSession.character_ids == chosen_before,
		"hovering a card shows no perks, one click selects it and shows them without launching")
	check(values == EXPECTED and complete and on_cards, "every colonist has 2 named perks, and only the selected card lists them (%s)" % values)
	sel.queue_free()


func _act(action: String) -> void:
	var event := InputEventAction.new()
	event.action = action
	event.pressed = true
	Input.parse_input_event(event)
	Input.flush_buffered_events()


## A real mouse event at `at`: a move, or the left button going down (`press`) or up (`release`).
func _mouse(at: Vector2, press: bool, release := false) -> void:
	var event: InputEventMouse = InputEventMouseButton.new() if press or release else InputEventMouseMotion.new()
	if event is InputEventMouseButton:
		event.button_index = MOUSE_BUTTON_LEFT
		event.pressed = press
	event.position = get_viewport().get_final_transform() * at
	Input.parse_input_event(event)
	Input.flush_buffered_events()


func _test_perk_effects() -> void:
	GameSession.set_character(1, "nova")
	var main := await _fresh_run()
	var world: World = main.world
	var p: Player = main.get_node("Logic/Objects/Player1")
	var got := {}

	got.ore = is_equal_approx(p.hit_time("iron"), Items.DEPOSITS.iron.hit_time / 1.2) \
		and is_equal_approx(p.hit_time("tree_palm"), Items.DEPOSITS.tree_palm.hit_time)
	p.inventory.add(Scanner.ITEM, 1)
	p.trigger_scan()
	got.sweep = p.scanner.pulse_range == Scanner.BASE_RANGE + 10

	GameSession.set_character(1, "juno")
	got.step = is_equal_approx(p.walk_speed(), Player.SPEED * 1.1)
	got.hotshot = is_equal_approx(p.perk("hotshot", 1.0), 1.25)
	got.others = is_equal_approx(p.hit_time("iron"), Items.DEPOSITS.iron.hit_time) and p.build_range() == Player.BUILD_RANGE

	GameSession.set_character(1, "kael")
	got.reach = p.build_range() == 11.0
	var block := _find_block(world, world.cell_of(p.global_position), 4, 4)
	var smelter := world.place_building("smelter", block)
	p.global_position = world.center_of(block + Vector2i(-1, 0))
	var tuned := smelter.tend_mult()
	var says := smelter.tended_text()
	p.global_position = world.center_of(block + Vector2i(-3, 0))
	got.tune = is_equal_approx(tuned, 1.25) and says.begins_with("Tuned by") and smelter.tend_mult() == 1.0

	GameSession.set_character(1, "mira")
	var bed: GardenPlot = world.place_building("garden_plot", _find_block(world, block + Vector2i(30, 0), 2, 2))
	bed.crop = Crops.CROPS.keys()[0]
	bed.growth = 1000.0
	var row: Dictionary = Crops.CROPS[bed.crop]
	var item: String = row.yield.keys()[0]
	p.inventory.clear()
	bed.interact(p)
	got.harvest = p.inventory.count(item) == int(row.yield[item]) + 1
	got.saplings = p.perk("seed_saver", 0.0) > 0.0

	var missed: Array = got.keys().filter(func(k: String) -> bool: return not got[k])
	check(missed.is_empty(), "each perk changes the game by its number, only for its colonist (missed: %s)" % [missed])
	await _free_run(main)
	GameSession.character_ids.clear()


func _test_no_dossier() -> void:
	var sel: Control = load("res://scenes/menu/character_select.tscn").instantiate()
	add_child(sel)
	await get_tree().process_frame
	sel.cards[2].grab_focus()
	var children := sel.get_child_count()
	var key := InputEventKey.new()
	key.keycode = KEY_I
	var pad := InputEventJoypadButton.new()
	pad.button_index = JOY_BUTTON_Y
	for event: InputEvent in [key, pad]:
		event.pressed = true
		Input.parse_input_event(event)
		Input.flush_buffered_events()
		await get_tree().process_frame
	check(sel.find_child("DossierButton", true, false) == null and sel.get_child_count() == children and sel.selected == sel.cards[2],
		"character select has no dossier button, and I or gamepad Y opens nothing and keeps the selected colonist")
	var stray: Array[String] = []
	for card: CharacterCard in sel.cards:
		card.grab_focus()
		_act("ui_down")
		if not sel.launch_button.has_focus():
			stray.append("down from %s" % card.character.id)
		_act("ui_up")
		if not card.has_focus() or sel.selected != card:
			stray.append("back up to %s" % card.character.id)
	check(stray.is_empty(), "down from every card goes to Launch, and up returns to the selected card (strayed: %s)" % [stray])
	sel.queue_free()

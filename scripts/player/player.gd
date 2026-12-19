class_name Player
extends CharacterBody2D
## A colonist controlled by one player. Input comes from actions with this
## player's prefix ("p1_up", "p2_use" ...), so two players can share a screen.

signal message(text: String)
signal machine_panel_changed
signal settler_card_requested(s: Settler)  # a settler was used: the HUD opens its card

## NONE: walking and mining. MENU: the build panel is open (the player stands still).
## PLACING: a building is chosen and follows the cursor.
enum BuildState { NONE, MENU, PLACING }

const SPEED := 240.0
const ACCEL := 1800.0
const REACH := 56.0  # how far in front of the feet the target cell is picked
const SWING_IMPACT := 5.5 / 8.0  # swing phase of the pick hitting the ground
const BUILD_RANGE := 8.0  # cells from the colonist within which the mouse can place
const MOUSE_IDLE := 1.5  # seconds after the last mouse move during which the mouse picks the cell
const DAY_LIGHT_MIN := 0.5  # daylight above this counts as day for the power advice
const NO_CELL := Vector2i(-1, -1)
const TAP_SECONDS := 0.25  # a use press on water shorter than this casts the rod; holding fills water
const DRAG_MAX_CELLS := 64  # most cells one drag step walks over (a mouse flick across the screen)
const HOTBAR_SIZE := 5  # recently placed buildings kept for Ctrl+1..5

## What one try at placing a building came to.
enum PlaceResult { PLACED, BLOCKED, BROKE }

@export var player_index := 1
@export var suit_color := Color(0.95, 0.92, 0.85):
	set(v):
		suit_color = v
		if sprite:
			sprite.suit_color = v
@export var accent_color := Color(0.25, 0.75, 0.85):
	set(v):
		accent_color = v
		if sprite:
			sprite.accent_color = v

var world: World
var inventory := Inventory.new(Gear.BASE_SLOTS)
var gear := Gear.base()  # slot -> tier worn (see Gear)
var facing := Vector2.DOWN
var target_cell := Vector2i.ZERO
var mine_progress := 0.0  # 0..1 for the current hit
var build_state := BuildState.NONE
var placing_id := ""
var placing_rot := 0  # quarter turns of the building being placed
var recent_buildings: Array[String] = []  # building ids placed, newest first, no duplicates
var cursor_cell := Vector2i.ZERO  # the cell the placement cursor is on (mouse or facing)
var menu: BuildMenu  # set by the HUD
var panel_machine: Machine = null  # the machine whose recipe panel is open (blocks movement)
var panel_index := 0
var _card_turn := -1  # which resident of a habitat the next E shows
var log_open := false  # the colony log is open (player 1 only): blocks movement and mining
var sprite: ColonistSprite
var fishing := Fishing.new()
var scanner := Scanner.new()
var _water_press := 0.0  # seconds the use key has been held on water (0 = no press started there)
var _prefix := "p1_"
var _mouse_age := MOUSE_IDLE  # seconds since the mouse last moved
var _marker: Node2D
var _steps: Footsteps
var _scan_ping: ScannerPing
var _undo: Dictionary = {}  # the last build or removal: {kind, epoch, entries}; one step deep, per player
var _stroke_open := false  # a drag-place stroke is going on (the place key or button is held)
var _drag_cell := NO_CELL  # the cursor cell the stroke has handled up to


func _ready() -> void:
	_prefix = "p%d_" % player_index
	if world:
		fishing.seed_rng(world.gen.seed_value + player_index)
	motion_mode = CharacterBody2D.MOTION_MODE_FLOATING
	var shape := CollisionShape2D.new()
	var circle := CircleShape2D.new()
	circle.radius = 14
	shape.shape = circle
	add_child(shape)
	var shadow := preload("res://scripts/player/contact_shadow.gd").new()
	shadow.show_behind_parent = true
	add_child(shadow)
	sprite = ColonistSprite.new()
	sprite.scale = Vector2.ONE * ColonistSprite.GAME_SCALE
	sprite.show_behind_parent = true  # keep the mining bar drawn on top
	sprite.suit_color = suit_color
	sprite.accent_color = accent_color
	add_child(sprite)
	_steps = Footsteps.new()
	add_child(_steps)
	_scan_ping = ScannerPing.new()
	add_child(_scan_ping)
	scanner.pulsed.connect(_on_scanner_pulsed)
	scanner.deposit_pinged.connect(_on_scanner_deposit_pinged)
	_marker = preload("res://scripts/player/target_marker.gd").new()
	_marker.player = self
	add_child(_marker)


## The colonist as JSON-safe data (build state, panels and mining progress are not saved).
func to_save() -> Dictionary:
	return {"character": GameSession.character_for(player_index).id, "x": global_position.x, "y": global_position.y,
		"facing": [facing.x, facing.y], "inventory": inventory.to_save(), "recent_buildings": recent_buildings.duplicate(),
		"gear": gear.duplicate(), "scanner_upgraded": scanner.upgraded}


## Puts the colonist back as `to_save` described it.
func from_save(d: Dictionary) -> void:
	global_position = Vector2(float(d.get("x", global_position.x)), float(d.get("y", global_position.y)))
	var f: Array = d.get("facing", [facing.x, facing.y])
	facing = _snap_facing(Vector2(float(f[0]), float(f[1])))
	var worn: Dictionary = d.get("gear", {})  # older saves have none: base tier
	for slot: String in Gear.GEAR:
		wear(slot, clampi(int(worn.get(slot, 0)), 0, Gear.max_tier(slot)))  # before the inventory, so it has room
	inventory.from_save(d.get("inventory", []))
	recent_buildings.clear()
	var saved: Array = d.get("recent_buildings", [])  # older saves have none
	for id: String in saved:
		if Buildings.DEFS.has(id) and not recent_buildings.has(id) and recent_buildings.size() < HOTBAR_SIZE:
			recent_buildings.append(id)
	scanner.upgraded = bool(d.get("scanner_upgraded", false))
	scanner.reset_active()
	fishing.stop()
	velocity = Vector2.ZERO
	if sprite:
		sprite.face(facing)


func _physics_process(delta: float) -> void:
	if GameSession.menu_open:  # the pause menu is up: ignore every key, keep the state for resuming
		return
	if GameClock.is_paused():  # nobody walks or mines, but planning works: recipes, the build dock, placing
		if panel_machine != null:
			_process_panel()
		elif not log_open:
			_process_build_input(delta)
		return
	var panel_open := panel_machine != null  # a panel opened or closed this frame does not also trigger use
	var blocked := panel_open or log_open
	var dir := Vector2.ZERO
	if build_state != BuildState.MENU and not blocked:  # in the menu the movement keys move the focus instead
		dir = Input.get_vector(_prefix + "left", _prefix + "right", _prefix + "up", _prefix + "down")
	if panel_open:
		_process_panel()
	if world:
		for slot in inventory.slots:
			if slot != null:
				world.note_item(slot.id)
	if dir.length() > 0.1:
		facing = _snap_facing(dir)
	velocity = velocity.move_toward(dir * walk_speed(), ACCEL * delta)
	var before := global_position
	move_and_slide()
	var moved := global_position.distance_to(before)
	if world and moved > 0.5:
		_steps.walk(moved, world.gen.region_at(world.cell_of(global_position)))
	if dir.length() > 0.1:
		sprite.face(dir)
	target_cell = world.cell_of(global_position + facing * REACH) if world else Vector2i.ZERO
	_process_fishing(delta, dir.length() > 0.1 or blocked or build_state != BuildState.NONE)
	scanner.tick(GameClock.scaled(delta), world)
	if blocked:
		mine_progress = 0.0
	else:
		_process_build_input(delta)
	if is_swinging():
		# Impact (frame 5 of 8) lands exactly when a hit completes.
		sprite.swing(fposmod(mine_progress + SWING_IMPACT, 1.0), facing)
	else:
		sprite.move(moved if moved > 0.5 else 0.0)
	queue_redraw()


## True while the pickaxe is out: mining a deposit (not collecting water).
func is_swinging() -> bool:
	return build_state == BuildState.NONE and mine_progress > 0.0 and world != null \
		and not world.deposit_at(target_cell).is_empty()


## Puts on `tier` of a gear slot; its numbers apply at once.
func wear(slot: String, tier: int) -> void:
	gear[slot] = tier
	if slot == "backpack":
		inventory.set_slot_count(Gear.BASE_SLOTS + int(Gear.value(slot, tier)))


func walk_speed() -> float:
	return SPEED * Gear.value("boots", gear.boots)


## Seconds of game time one hit on `deposit_type` takes with the tool worn.
func hit_time(deposit_type: String) -> float:
	return Items.DEPOSITS[deposit_type].hit_time / Gear.value("tool", gear.tool)


## Wears the piece of gear in inventory slot `index`, handing the piece it replaces back to the inventory.
## Only an upgrade is put on. Returns false when the slot holds no gear or nothing changed.
func equip(index: int) -> bool:
	var stack = inventory.slots[index]
	if stack == null or Gear.slot_of(stack.id) == "":
		return false
	var item: String = stack.id
	var slot := Gear.slot_of(item)
	var tier := Gear.tier_of(slot, item)
	var worn: int = gear[slot]
	if tier <= worn:
		message.emit("You already wear this or better")
		return false
	inventory.remove(item, 1)
	wear(slot, tier)
	var old: String = Gear.row(slot, worn).item
	if old != "" and inventory.add(old) != 0:  # a bigger backpack always has room, so this is a tool or boots
		wear(slot, worn)
		inventory.add(item)
		message.emit("Inventory full, no room for the %s" % Items.item_name(old))
		return false
	message.emit("Equipped %s: %s" % [Items.item_name(item), Gear.row(slot, tier).effect])
	if world != null:
		world.goal_event.emit(Gear.GOAL_EVENT + slot, 1)
	return true


## Opens the build panel (and stops mining).
func open_menu() -> void:
	build_state = BuildState.MENU
	mine_progress = 0.0


## Opens the recipe panel of a machine; movement and use drive the panel until it closes.
func open_panel(m: Machine) -> void:
	panel_machine = m
	var list := m.available_recipes()
	panel_index = maxi(0, list.find(m.recipe))
	machine_panel_changed.emit()


func close_panel() -> void:
	panel_machine = null
	machine_panel_changed.emit()


func _process_panel() -> void:
	if not is_instance_valid(panel_machine) or panel_machine.world == null:
		close_panel()
		return
	var list := panel_machine.available_recipes()
	var n := list.size()
	var next := Input.is_action_just_pressed(_prefix + "next")  # E is "next" and "use" for player 1: the move wins
	if next or Input.is_action_just_pressed(_prefix + "down"):
		panel_index = (panel_index + 1) % n
	if Input.is_action_just_pressed(_prefix + "prev") or Input.is_action_just_pressed(_prefix + "up"):
		panel_index = (panel_index - 1 + n) % n
	if Input.is_action_just_pressed(_prefix + "use") and not next:
		panel_machine.set_recipe(list[panel_index], self)
		message.emit("%s: %s" % [panel_machine.display_name(), Recipes.recipe_name(list[panel_index])])
		close_panel()
	elif Input.is_action_just_pressed(_prefix + "build") or Input.is_action_just_pressed(_prefix + "demolish") \
			or Input.is_action_just_pressed(_prefix + "cancel"):
		close_panel()


## Closes the panel or ends placement; back to walking and mining.
func close_build() -> void:
	build_state = BuildState.NONE
	placing_id = ""
	_update_zone_hint()


## Starts placing `id` (chosen from the panel).
func start_placing(id: String) -> void:
	placing_id = id
	placing_rot = 0
	build_state = BuildState.PLACING
	mine_progress = 0.0
	_update_zone_hint()


## Moves `id` to the front of the recent buildings, dropping the oldest past HOTBAR_SIZE.
func remember_building(id: String) -> void:
	recent_buildings.erase(id)
	recent_buildings.push_front(id)
	if recent_buildings.size() > HOTBAR_SIZE:
		recent_buildings.pop_back()


## Starts placing the building in hotbar slot `slot` (0-based). One the player can't pay for still
## starts placing, as in the build dock, and says what is missing.
func use_hotbar(slot: int) -> void:
	if GameSession.menu_open or log_open or panel_machine != null or slot >= recent_buildings.size():
		return
	var id := recent_buildings[slot]
	start_placing(id)
	var missing := Buildings.missing_text(id, inventory)
	if missing != "":
		message.emit(missing)


## Fades the zone overlay in while placing a building that cares about zones, and out again after.
func _update_zone_hint() -> void:
	if world == null or world.terrain_view == null:
		return
	var zoned: bool = placing_id != "" and (Buildings.place_rule(placing_id) == "zone_vein" \
		or not Buildings.def(placing_id).get("zone_bonus", {}).is_empty())
	world.terrain_view.zone_overlay_hint = zoned


## One frame of build input: B and cancel, the panel, placing and removing, or normal use and mining.
func _process_build_input(delta: float) -> void:
	var was := build_state
	if Input.is_action_just_pressed(_prefix + "build"):
		if was == BuildState.NONE:
			open_menu()
		else:
			close_build()
		return
	if build_state != BuildState.NONE and Input.is_action_just_pressed(_prefix + "cancel"):
		close_build()
		return
	if build_state != BuildState.MENU and Input.is_action_just_pressed(_prefix + "undo"):
		undo_last()
		return
	match build_state:
		BuildState.MENU:
			if menu != null:
				var id := menu.handle_input(_prefix)
				if id != "":
					start_placing(id)
		BuildState.PLACING:
			_process_placing(delta)
		_:
			if not GameClock.is_paused():  # walking up to use, mine or remove is part of the frozen world
				_process_normal(delta)


## Walking off, opening a panel or losing the rod pulls the line in; otherwise the bite timers run.
func _process_fishing(delta: float, interrupted: bool) -> void:
	if not fishing.is_active():
		return
	if interrupted or inventory.count(Fishing.ROD) == 0:
		fishing.stop()
	elif GameClock.speed() > 0.0:  # pause freezes the line; game speed does not shorten the catch window
		var had_bite := fishing.has_bite()
		fishing.tick(delta)
		if fishing.has_bite() and not had_bite:
			message.emit("A bite! Press use")


## Use while the line is out: land the fish in the window, or cast again if pressed too early.
func _reel_in() -> void:
	var item := fishing.reel(world.gen.region_at(fishing.cell), GameClock.daylight() > DAY_LIGHT_MIN)
	if item == "":
		message.emit("Too soon, casting again")
	elif inventory.can_add(item):
		inventory.add(item)
		world.note_item(item)
		world.discover_fish(item)
		message.emit("Caught a %s" % Items.item_name(item))
	else:
		message.emit("Inventory full, the fish got away")


## A short tap of use on the water's edge casts the rod; a longer hold is left to water collecting.
func _process_cast_tap(delta: float) -> void:
	var use := _prefix + "use"
	var on_edge := world.is_water_edge(target_cell) and inventory.count(Fishing.ROD) > 0
	if Input.is_action_just_pressed(use) and on_edge:
		_water_press = delta
	elif _water_press > 0.0 and Input.is_action_pressed(use):
		_water_press += delta
	elif _water_press > 0.0:  # released
		if on_edge and _water_press < TAP_SECONDS:
			fishing.cast(target_cell)
			message.emit("Line cast")
		_water_press = 0.0


func _process_normal(delta: float) -> void:
	if Input.is_action_just_pressed(_prefix + "scan"):
		trigger_scan()
	if fishing.is_active():
		mine_progress = 0.0
		if Input.is_action_just_pressed(_prefix + "use"):
			_reel_in()
		return
	if Input.is_action_just_pressed(_prefix + "demolish"):
		demolish_at(target_cell)
	if world and world.building_at(target_cell) != null:
		mine_progress = 0.0
		if Input.is_action_just_pressed(_prefix + "use"):
			var b := world.building_at(target_cell)
			var msg := b.interact(self)
			if msg != "":
				message.emit(msg)
			elif b is Machine:
				open_panel(b)
				message.emit("Pick a recipe, Esc closes")
		elif Input.is_action_just_pressed(_prefix + "next"):
			var target := world.building_at(target_cell)
			var alt := target.request_interact(self) if Input.is_key_pressed(KEY_SHIFT) else target.alt_interact(self)
			if alt != "":
				message.emit(alt)
			elif target is Habitat and not (target as Habitat).residents.is_empty():  # E on a habitat: the residents' cards
				_card_turn = (_card_turn + 1) % (target as Habitat).residents.size()
				settler_card_requested.emit((target as Habitat).residents[_card_turn])
		elif Input.is_action_just_pressed(_prefix + "prev"):
			var prio := world.building_at(target_cell).prev_interact(self)
			if prio != "":
				message.emit(prio)
	elif world and world.colony.settler_at(target_cell) != null and world.deposit_at(target_cell).is_empty():
		mine_progress = 0.0
		if Input.is_action_just_pressed(_prefix + "use"):
			var who := world.colony.settler_at(target_cell)
			message.emit(who.status_text())
			settler_card_requested.emit(who)
	else:
		_process_use(delta)


func _process_placing(delta: float) -> void:
	_mouse_age += delta
	var mouse := NO_CELL
	var cam := get_viewport().get_camera_3d()
	if player_index == 1 and _mouse_age < MOUSE_IDLE and cam != null and world != null:
		mouse = CameraRig.mouse_cell(cam, world, get_viewport().get_mouse_position(), global_position)
	cursor_cell = pick_cursor(mouse)
	if Input.is_action_just_pressed(_prefix + "rotate"):
		rotate_placing()
	if Input.is_action_just_pressed(_prefix + "demolish"):
		demolish_at(cursor_cell)
	var held := Input.is_action_pressed(_prefix + "use") or (player_index == 1 and Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT))
	if Input.is_action_just_pressed(_prefix + "use"):
		place_here()
	elif held and _stroke_open and cursor_cell != _drag_cell:
		drag_place_to(cursor_cell)  # holding the button and moving lays a row
	elif not held:
		_stroke_open = false


## The mouse cell if it is on the map and within BUILD_RANGE of the colonist, else the cell it faces.
func pick_cursor(mouse: Vector2i) -> Vector2i:
	if mouse != NO_CELL and world != null and Vector2(mouse - world.cell_of(global_position)).length() <= BUILD_RANGE:
		return mouse
	return target_cell


## A quarter turn of the building being placed, if its shape allows it.
func rotate_placing() -> void:
	if placing_id != "" and Buildings.is_rotatable(placing_id):
		placing_rot = (placing_rot + 1) % 4


## Top-left cell of the building being placed, so the cursor sits in the middle of its footprint.
func ghost_anchor() -> Vector2i:
	return cursor_cell - (Buildings.size_of(placing_id, placing_rot) - Vector2i.ONE) / 2


## Why the building can't go at the cursor ("" when it can): the placement rule, then the cost.
func ghost_error() -> String:
	if world == null or placing_id == "":
		return "Nothing chosen"
	var err := world.placement_error(placing_id, ghost_anchor(), placing_rot)
	return err if err != "" else _cost_error(ghost_anchor())


## The crates and silos that may help pay for the chosen building at `anchor`, nearest first.
func _storages_near(anchor: Vector2i) -> Array[Building]:
	var footprint := Buildings.footprint(placing_id, anchor, placing_rot)
	return Logistics.build_storages(world, footprint, GameSettings.storage_radius)


## Where a cost is drawn from, in order: the player, then `storages`.
func _pay_sources(storages: Array[Building]) -> Array[Inventory]:
	var sources: Array[Inventory] = [inventory]
	for b in storages:
		sources.append(b.storage)
	return sources


## "Need 2 more Iron plate" for the first cost item the player and nearby storage are short of at `anchor`,
## "" when the building can be paid for. Says so when a storage further away does hold the item.
func _cost_error(anchor: Vector2i) -> String:
	return _short_text(Buildings.def(placing_id).cost, _pay_sources(_storages_near(anchor)))


func _short_text(cost: Dictionary, sources: Array[Inventory]) -> String:
	for item: String in cost:
		var short: int = cost[item] - Inventory.total_in(sources, item)
		if short <= 0:
			continue
		var text := "Need %d more %s" % [short, Items.item_name(item)]
		var stored_elsewhere := world.buildings.values().any(func(b: Building) -> bool:
			return Logistics.BUILD_STORAGE_IDS.has(b.id) and b.storage.count(item) > 0 and not sources.has(b.storage))
		if stored_elsewhere:
			text += " (no crate or silo within %d cells has enough)" % GameSettings.storage_radius
		return text
	return ""


## Pays `cost` for work on the standing building `b`, from this player first and then nearby storage.
## Storage shares are remembered on `b`, so removing it returns them there. "" when paid, else what is missing.
func pay_for(b: Building, cost: Dictionary) -> String:
	var storages := Logistics.build_storages(world, b.cells(), GameSettings.storage_radius)
	var sources := _pay_sources(storages)
	var short := _short_text(cost, sources)
	if short != "":
		return short
	for share in Inventory.take_across(sources, cost):
		if share.source > 0:  # source 0 is the player
			b.drawn.append({"cell": storages[share.source - 1].cell, "item": share.item, "count": share.count})
	return ""


func ghost_valid() -> bool:
	return ghost_error() == ""


## Can this one cell of the ghost's footprint hold the building (water, other buildings, deposits in the way)?
## The ghost paints the blocked cells red, so the reason can be seen as well as read.
func ghost_cell_ok(c: Vector2i) -> bool:
	if world == null or placing_id == "":
		return false
	if not world.gen.in_bounds(c) or world.gen.is_water(c) or world.building_at(c) != null:
		return false
	var rule := Buildings.place_rule(placing_id)
	if world.gen.deposits.has(c):
		var tree := Items.is_tree(world.gen.deposits[c].type)
		return rule == "deposit" and not tree or rule == "zone_vein" and not tree
	return rule != "deposit"


## Ctrl+1..5 picks from the hotbar; L toggles the colony log and Esc closes it (player 1). While placing: move wakes the mouse cursor, left places, right cancels.
func _unhandled_input(event: InputEvent) -> void:
	if player_index == 1 and not GameSession.menu_open:
		if event.is_action_pressed("toggle_log"):
			log_open = not log_open
			mine_progress = 0.0
			get_viewport().set_input_as_handled()
			return
		if log_open and event.is_action_pressed(_prefix + "cancel"):
			log_open = false
			get_viewport().set_input_as_handled()
			return
		for i in HOTBAR_SIZE:
			if event.is_action_pressed("hotbar_%d" % (i + 1)):
				use_hotbar(i)
				get_viewport().set_input_as_handled()
				return
	if build_state != BuildState.PLACING or player_index != 1:
		return
	if event is InputEventMouseMotion:
		_mouse_age = 0.0
	elif event is InputEventMouseButton and event.pressed:
		if event.button_index == MOUSE_BUTTON_LEFT:
			_mouse_age = 0.0
			_process_placing(0.0)  # refresh the cursor under the click
			place_here()
			get_viewport().set_input_as_handled()
		elif event.button_index == MOUSE_BUTTON_RIGHT:
			close_build()
			get_viewport().set_input_as_handled()
	elif event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		_stroke_open = false  # released: the next click starts a new undo step


## Removes the building covering `cell` and refunds its cost to where it came from, as far as it fits
## (the crash pod stays). One undo step.
func demolish_at(cell: Vector2i) -> void:
	var b := world.building_at(cell)
	if b and b.id == "crash_pod":
		message.emit("The crash pod stays")
	elif b:
		var state := b.to_save()
		var paid := _paid_for(b)
		world.remove_building(cell)  # first, so a removed crate is not refunded into itself
		var refund := _give_back(paid)
		_set_undo("remove", [{"id": b.id, "anchor": b.cell, "rot": b.rot, "state": state, "money": refund.given}])
		message.emit("Removed %s%s" % [b.display_name(), " (some refund lost, inventory full)" if refund.lost else ""])


## The cost of `b` as shares {cell, item, count}: what storage paid, the rest from the player (NO_CELL).
func _paid_for(b: Building) -> Array[Dictionary]:
	var shares: Array[Dictionary] = b.drawn.duplicate(true)
	var cost := b.build_cost()
	for item: String in cost:
		var rest: int = cost[item]
		for d in b.drawn:
			if d.item == item:
				rest -= d.count
		if rest > 0:
			shares.append({"cell": NO_CELL, "item": item, "count": rest})
	return shares


## The crate or silo anchored at `cell`, null when there is none (any more).
func _storage_at(cell: Vector2i) -> Building:
	var b := world.building_at(cell) if cell != NO_CELL else null
	return b if b != null and b.cell == cell and Logistics.BUILD_STORAGE_IDS.has(b.id) else null


## Returns shares to the storage they came from, and what does not fit there to the player.
## {given: the shares as they actually landed, lost: true when the player had no room either}.
func _give_back(shares: Array[Dictionary]) -> Dictionary:
	var given: Array[Dictionary] = []
	var lost := false
	for share in shares:
		var left: int = share.count
		var store := _storage_at(share.cell)
		if store != null:
			var spill := store.storage.add(share.item, left)
			if spill < left:
				given.append({"cell": share.cell, "item": share.item, "count": left - spill})
			left = spill
		if left > 0:
			var spill := inventory.add(share.item, left)
			if spill < left:
				given.append({"cell": NO_CELL, "item": share.item, "count": left - spill})
			lost = lost or spill > 0
	return {"given": given, "lost": lost}


## Takes refunded shares again, the player covering what a storage no longer holds. All or nothing:
## returns "" when done, else why not.
func _reclaim(shares: Array[Dictionary]) -> String:
	var from_player := {}  # item -> count
	var from_storage: Array[Dictionary] = []
	for share in shares:
		var store := _storage_at(share.cell)
		var taken := mini(share.count, store.storage.count(share.item)) if store != null else 0
		if taken > 0:
			from_storage.append({"inventory": store.storage, "item": share.item, "count": taken})
		if share.count > taken:
			from_player[share.item] = from_player.get(share.item, 0) + share.count - taken
	for item: String in from_player:
		if inventory.count(item) < from_player[item]:
			return "Need %d more %s" % [from_player[item] - inventory.count(item), Items.item_name(item)]
	for t in from_storage:
		(t.inventory as Inventory).remove(t.item, t.count)
	for item: String in from_player:
		inventory.remove(item, from_player[item])
	return ""


## Places the chosen building at the ghost if it is allowed and paid for; placement stays active.
## Pressing starts a drag stroke: holding and moving then lays more of the same.
func place_here() -> void:
	_stroke_open = true
	_drag_cell = cursor_cell
	var res := _place_at(ghost_anchor(), true)
	if res == PlaceResult.PLACED:
		_announce_built(1)
	else:
		message.emit(ghost_error())


## Tries one placement at `anchor`: placement rule first, then the cost. Pays (own inventory first, then
## nearby crates and silos), builds and records the undo step.
func _place_at(anchor: Vector2i, new_step: bool) -> PlaceResult:
	var id := placing_id
	if world == null or id == "" or world.placement_error(id, anchor, placing_rot) != "":
		return PlaceResult.BLOCKED
	if _cost_error(anchor) != "":
		return PlaceResult.BROKE
	var storages := _storages_near(anchor)  # found before placing, so a new crate never pays for itself
	var shares := Inventory.take_across(_pay_sources(storages), Buildings.def(id).cost)
	var b := world.place_building(id, anchor, placing_rot)
	for share in shares:
		if share.source > 0:  # source 0 is the player
			b.drawn.append({"cell": storages[share.source - 1].cell, "item": share.item, "count": share.count})
	remember_building(id)
	var entry := {"id": id, "anchor": anchor, "rot": placing_rot}
	if new_step or _undo.get("kind", "") != "place" or int(_undo.get("epoch", -1)) != world.restore_count:
		_set_undo("place", [entry])
	else:
		_undo.entries.append(entry)
	PlacePulse.spawn(world, b)
	return PlaceResult.PLACED


func _announce_built(count: int) -> void:
	world.power.update(world.buildings.values(), 0.0)  # so the new building counts in the load
	var warning := world.power.shortage_hint(GameClock.daylight() > DAY_LIGHT_MIN)
	var text: String = "Built " + Buildings.def(placing_id).name + (" x%d" % count if count > 1 else "")
	message.emit(text + ("  " + warning if warning != "" else ""))


## The cells a drag walks from `from` (left out) to `to` (included): a straight 4-connected line, so fast
## mouse moves do not leave gaps.
static func drag_cells(from: Vector2i, to: Vector2i) -> Array[Vector2i]:
	var out: Array[Vector2i] = []
	var d := to - from
	var nx := absi(d.x)
	var ny := absi(d.y)
	var ix := 0
	var iy := 0
	var at := from
	while (ix < nx or iy < ny) and out.size() < DRAG_MAX_CELLS:
		# step the axis that is less far along its way, so the line stays straight
		if iy >= ny or (ix < nx and (ix * 2 + 1) * ny <= (iy * 2 + 1) * nx):
			ix += 1
			at.x += signi(d.x)
		else:
			iy += 1
			at.y += signi(d.y)
		out.append(at)
	return out


## Drag step: builds on every free valid cell from the last handled cursor cell to `cell`, one per cell, and
## stops at the first one that cannot be paid for. Returns how many were built.
func drag_place_to(cell: Vector2i) -> int:
	var built := 0
	var broke_at := NO_CELL  # the anchor that could not be paid for
	var from := _drag_cell if _drag_cell != NO_CELL else cell
	for c in drag_cells(from, cell):
		var anchor := c - (Buildings.size_of(placing_id, placing_rot) - Vector2i.ONE) / 2
		var res := _place_at(anchor, false)
		if res == PlaceResult.PLACED:
			built += 1
		elif res == PlaceResult.BROKE:
			broke_at = anchor
			break
	_drag_cell = cell
	if built > 0:
		_announce_built(_undo.entries.size() if _undo.get("kind", "") == "place" else built)
	if broke_at != NO_CELL:
		message.emit(_cost_error(broke_at))
		_stroke_open = false  # out of materials: the stroke ends until the key is pressed again
	return built


func _set_undo(kind: String, entries: Array) -> void:
	_undo = {"kind": kind, "entries": entries, "epoch": world.restore_count if world != null else 0}


## Is there a build or removal to take back?
func can_undo() -> bool:
	return not _undo.is_empty() and world != null and int(_undo.epoch) == world.restore_count


## Takes back the last placement (or whole drag stroke) or the last removal. A placement gives the exact cost
## back to where it came from (what the building held comes to the player when it fits); a removal builds the
## same building again with its contents and charges exactly what the removal refunded. Returns true when something was undone.
func undo_last() -> bool:
	if not can_undo():
		message.emit("Nothing to undo")
		return false
	var undo := _undo
	var count := 0
	var lost := false
	var name := ""
	var entries: Array = undo.entries
	if undo.kind == "place":
		for i in range(entries.size() - 1, -1, -1):
			var e: Dictionary = entries[i]
			var b := world.building_at(e.anchor)
			if b == null or b.id != e.id or b.cell != e.anchor:
				continue  # changed since: leave it alone
			if b.storage != null:
				b.storage.transfer_all_to(inventory)
				lost = lost or b.storage.stacks().any(func(s): return s != null)
			var paid := _paid_for(b)
			world.remove_building(e.anchor)
			lost = _give_back(paid).lost or lost
			name = Buildings.def(e.id).name
			count += 1
		if count == 0:
			message.emit("Nothing left to undo")
			_undo = {}
			return false
		message.emit("Undid %s%s%s" % [name, " x%d" % count if count > 1 else "", " (some items lost, inventory full)" if lost else ""])
	else:
		var e: Dictionary = entries[0]
		var err := world.placement_error(e.id, e.anchor, e.rot)
		if err == "":
			err = _reclaim(e.money)
		if err != "":
			message.emit("Can't undo: " + err)
			return false
		var b := world.place_building(e.id, e.anchor, e.rot)
		b.from_save(e.state)
		PlacePulse.spawn(world, b)
		message.emit("Restored %s" % Buildings.def(e.id).name)
	_undo = {}
	return true


func _snap_facing(dir: Vector2) -> Vector2:
	if abs(dir.x) > abs(dir.y):
		return Vector2(sign(dir.x), 0)
	return Vector2(0, sign(dir.y))


func can_mine_target() -> bool:
	if world == null:
		return false
	return not world.deposit_at(target_cell).is_empty() or world.is_water(target_cell) \
		or world.building_at(target_cell) != null or world.forage.can_pick(target_cell)


func _process_use(delta: float) -> void:
	if world:
		_process_cast_tap(delta)
	if not Input.is_action_pressed(_prefix + "use") or not can_mine_target():
		mine_progress = 0.0
		return
	if world.forage.can_pick(target_cell):
		_process_pick(delta)
		return
	var deposit := world.deposit_at(target_cell)
	var item: String = "water" if deposit.is_empty() else Items.DEPOSITS[deposit.type].item
	if not inventory.can_add(item):
		mine_progress = 0.0
		if Input.is_action_just_pressed(_prefix + "use"):
			message.emit("Inventory full")
		return
	var seconds: float = Items.WATER_COLLECT_TIME if deposit.is_empty() else hit_time(deposit.type)  # the tool only speeds up mining
	var dt := GameClock.scaled(delta)
	if dt <= 0.0:
		return
	mine_progress += dt / seconds
	if mine_progress < 1.0:
		return
	mine_progress = 0.0
	if deposit.is_empty():
		collect_pickup("water")
	else:
		var dropped := world.hit_deposit(target_cell)
		if dropped != "":
			_spawn_pickup(dropped, world.center_of(target_cell))


## Holding use on a ripe wild plant picks it by hand, straight into the inventory.
func _process_pick(delta: float) -> void:
	if not inventory.can_add(world.forage.item_at(target_cell)):
		mine_progress = 0.0
		if Input.is_action_just_pressed(_prefix + "use"):
			message.emit("Inventory full")
		return
	mine_progress += GameClock.scaled(delta) / Forage.PICK_TIME
	if mine_progress < 1.0:
		return
	mine_progress = 0.0
	collect_pickup(world.pick_plant(target_cell))


## Stores a collected pickup in this player's inventory and announces it for chime and floating numbers.
func collect_pickup(item: String, count := 1) -> bool:
	if inventory.add(item, count) != 0:
		return false
	if world != null:
		world.item_picked_up.emit(self, item, count)
	return true


func _spawn_pickup(item: String, at: Vector2) -> void:
	var p := preload("res://scripts/world/pickup.gd").new()
	p.item_id = item
	p.global_position = at
	get_parent().add_child(p)


# --- Overlay: mining progress bar (the colonist itself is ColonistSprite) ---

func _draw() -> void:
	if mine_progress > 0.0:
		draw_rect(Rect2(-20, -92, 40, 5), Color(0, 0, 0, 0.5))
		draw_rect(Rect2(-20, -92, 40 * mine_progress, 5), accent_color)


## Fires the handheld resource scanner if carried and off cooldown (fitting a carried focus lens first).
func trigger_scan() -> bool:
	if world == null or inventory.count(Scanner.ITEM) <= 0:
		return false
	if scanner.cooldown_left > 0.0:
		message.emit("Scanner recharging (%d s)" % maxi(1, ceili(scanner.cooldown_left)))
		return false
	var fitted := not scanner.upgraded and inventory.count(Scanner.LENS_ITEM) > 0
	var found := scanner.pulse(world, world.cell_of(global_position), inventory, global_position)
	if _scan_ping != null:
		_scan_ping.play_pulse()
	if fitted:
		message.emit("Focus lens fitted (45 cells)  -  %d deposits pinged" % found.size())
	elif found.is_empty():
		message.emit("No deposits within %d cells" % scanner.pulse_range)
	else:
		message.emit("Pinged %d %s" % [found.size(), "deposit" if found.size() == 1 else "deposits"])
	return true


func _on_scanner_pulsed(_origin: Vector2i, range_cells: int, _found: Array[Vector2i], _arrow: Vector2i) -> void:
	if world != null and world.terrain_view != null:
		world.terrain_view.spawn_scan_ring(scanner.pulse_pos_px, range_cells, Scanner.RING_DURATION)


func _on_scanner_deposit_pinged(_cell: Vector2i, deposit_type: String) -> void:
	if _scan_ping != null:
		_scan_ping.play_find(Scanner.is_rare_mineral(deposit_type))

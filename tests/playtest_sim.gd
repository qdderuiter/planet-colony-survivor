class_name PlaytestSim
extends Node
## Scripted first-ten-minutes playthrough on seed 42, played like a new player through the real
## Player and World paths (Space to mine, to use machines and to place; the build menu's own card list).
## It prints the game second of each milestone and of every colony log goal, and when each build menu
## card shows up and becomes affordable. Walking is simulated: the colonist waits the walking time
## (distance / SPEED) and is then put next to the target.
##   godot --headless --path . res://tests/playtest_sim.tscn --fixed-fps 60
## Exits 0 when every milestone lands inside its budget (the same checks run in the main test runner).
##
## Spire run: add `-- mode=spire` to play on past the ten minutes until the Signal spire sends its signal.
## It hand-carries items between the machines the real recipes ask for (it loads exactly what a batch
## needs instead of everything carried), accepts visitors, and runs at 5x. It exits 1 when the signal is not out
## within SPIRE_DAYS game days or when a step stalls (printed as STALL with the reason).

const SEED := 42
const WALK_DETOUR := 1.3  # real paths bend around water and deposits
const LATE_CARDS: Array[String] = ["silo"]  # mid game cards the scripted player never saves for
const PLATES_WANTED := 8  # plates the bot takes out of a crate at a time
const NEAR_CELLS := 15  # the report counts deposits this close to the crash pod
const SAMPLE_EVERY := 1.0  # game seconds between menu snapshots
const FULL_RUN := 600.0  # the first ten game minutes
const MILESTONE_MAX := {  # game seconds: the budget of each milestone for a player who knows what to do
	"10 regolith": 60.0, "6 iron ore": 120.0, "smelter built": 150.0, "first iron plate": 200.0,
	"drill built": 330.0, "first solar": 420.0, "second solar": 480.0, "drone hub": 560.0,
}
const MENU_AFFORD_MAX := 420.0  # a card the menu lists is affordable within this many game seconds of showing up
const SPIRE_DAYS := 10  # the signal must be out before this game day ends
const SPIRE_SPEED_INDEX := 4  # 5x
const SPIRE_SOLARS := 8  # panels standing before the spire charges (the first two come from the ten minutes)
const SPIRE_BATTERIES := 4
const SPIRE_CRATES := 4
# Built after the collection tour, so their raw materials come along on it.
const TOUR_BUILDINGS: Array[String] = ["fabricator", "refinery", "habitat", "habitat", "grow_dome", "wind_turbine",
	"vein_extractor", "solar", "solar", "solar", "solar", "battery", "battery", "burner_gen", "signal_spire"]
const BATCHES_PER_LOAD := 5  # a machine buffers five batches of an input (Machine.INPUT_CAP_BATCHES)
const WAIT_STEP := 5.0  # game seconds between looks while waiting for something
const MACHINE_SLACK := 120.0  # game seconds a batch load may overrun four times its recipe time
const CHARGE_STALL := 600.0  # game seconds (one day) without any spire charge counts as a power dead end
const FUEL_LOW := 10  # coal in the burner under which the bot tops it up

@export var autorun := true

var failures := 0
var main: Node
var world: World
var player: Player
var t0 := 0.0
var milestones := {}  # name -> game second
var goal_times := {}  # goal id -> game second
var listed_at := {}  # building id -> game second its card first showed
var affordable_at := {}  # building id -> game second it was first affordable
var run_seconds := FULL_RUN  # a shorter run stops early (the main test runner plays the first two minutes)
var verbose := false
var mined := {}  # item -> hits made by the colonist
var min_power_ratio := 1.0
var spire_mode := false
var stalls: Array[String] = []  # steps the spire run could not finish
var _next_sample := 0.0
var _site := Vector2i.ZERO


func _ready() -> void:
	if not autorun:
		return
	spire_mode = OS.get_cmdline_user_args().has("mode=spire")
	await run()
	get_tree().quit(1 if failures > 0 else 0)


func check(cond: bool, what: String) -> void:
	if cond:
		print("  ok   ", what)
	else:
		failures += 1
		printerr("  FAIL ", what)


func now() -> float:
	return GameClock.elapsed - t0


func mark(what: String) -> void:
	if not milestones.has(what):
		milestones[what] = now()
		print("    %5.0f s  %s" % [now(), what])


## Runs the whole playthrough and checks the budgets.
func run(seconds := FULL_RUN) -> void:
	run_seconds = seconds
	print("Playtest: %s (seed %d)" % ["crash landing to Signal spire" if spire_mode else "the first ten game minutes", SEED])
	verbose = OS.get_cmdline_user_args().has("verbose")
	main = load("res://scenes/main.tscn").instantiate()
	main.world_seed = SEED
	add_child(main)
	await get_tree().process_frame
	world = main.world
	player = main.get_node("Logic/Objects/Player1")
	GameClock.set_speed_index(1)
	t0 = GameClock.elapsed
	world.deposit_mined.connect(func(_c: Vector2i, item: String) -> void: mined[item] = mined.get(item, 0) + 1)
	main.goals.goal_done.connect(_on_goal_done)
	_site = _nearest_deposit("iron")
	await _play()
	if spire_mode:
		await _play_spire()
		_report_spire()
	else:
		_report()
	main.queue_free()
	await get_tree().process_frame


func _play() -> void:
	await _gather("regolith", 15)
	if _count("regolith") >= 10:
		mark("10 regolith")
	await _gather("iron_ore", 6)
	mark("6 iron ore")
	var smelter := await _build("smelter", _site)
	if smelter == null:
		return
	mark("smelter built")
	await _gather("iron_ore", 10)  # the smelter ate 5; plates for a drill and a solar panel are next
	await _feed(smelter)
	await _gather("regolith", 24)
	await _collect(smelter, "iron_plate")
	mark("first iron plate")
	while _count("iron_plate") < 4 and now() < run_seconds:
		await _wait(3.0)
		await _collect(smelter, "iron_plate")
	var drill := await _build("drill", _nearest_deposit("iron"))
	if drill != null:
		mark("drill built")
	await _feed(smelter)
	await _wait(12.0)
	await _collect(smelter, "iron_plate")
	await _gather("regolith", 12)
	for n in ["first solar", "second solar"]:
		while _count("iron_plate") < 6 and now() < run_seconds:
			await _feed(smelter)
			await _gather("iron_ore", 6)
			await _feed(smelter)
			await _wait(20.0)
			await _collect(smelter, "iron_plate")
		if await _build("solar", _site) != null:
			mark(n)
	await _gather("regolith", 12)
	while _count("iron_plate") < 8 and now() < run_seconds:
		await _gather("iron_ore", 8)
		await _feed(smelter)
		await _wait(24.0)
		await _collect(smelter, "iron_plate")
	if await _build("drone_hub", _site) != null:
		mark("drone hub")
	await _gather("regolith", 8)
	if await _build("crate", _site) != null:
		mark("crate")
	while _count("iron_plate") < 4 and now() < run_seconds:
		await _gather("iron_ore", 4)
		await _feed(smelter)
		await _wait(14.0)
		await _collect(smelter, "iron_plate")
	await _gather("crystal", 4)
	if _count("crystal") >= 4:
		mark("4 crystal")
	if await _build("battery", _site) != null:
		mark("battery")
	if now() < run_seconds:
		await _wait(run_seconds - now())


func _on_goal_done(g: Dictionary, _reward: Dictionary) -> void:
	goal_times[g.id] = now()
	if not spire_mode:
		return
	print("    %s  goal %s (chapter %d)" % [GameClock.clock_text(), g.id, g.chapter])
	if main.goals.chapter_day(g.chapter) > 0 and not Goals.is_optional(g):
		print("  Chapter %d \"%s\" complete on day %d" % [g.chapter, Goals.CHAPTERS[g.chapter - 1], main.goals.chapter_day(g.chapter)])


# --- Spire run ------------------------------------------------------------------

## Carries on from the ten minutes: industry, homes, the spire, its parts and the charge.
func _play_spire() -> void:
	GameClock.set_speed_index(SPIRE_SPEED_INDEX)
	var handoff := GameSettings.adjacent_handoff
	# GameClock starts at START_TIME of day 1, so this is the end of day SPIRE_DAYS.
	run_seconds = (SPIRE_DAYS - GameClock.START_TIME) * GameClock.DAY_LENGTH - t0
	_check_reachable()
	var zones := InputEventAction.new()
	zones.action = "toggle_zones"
	zones.pressed = true
	Input.parse_input_event(zones)
	await _wait(1.0)
	Input.parse_input_event(zones)  # and close it again
	# Chapter 2 is done, and the drones would carry batch inputs off to whichever machine asks first.
	for b: Building in world.buildings.values():
		if b is DroneHub:
			player.demolish_at(b.cell)
	GameSettings.adjacent_handoff = false
	# Power first: every later machine draws from the pod's network.
	await _ensure("solar", SPIRE_SOLARS / 2)
	await _ensure("battery", SPIRE_BATTERIES / 2)
	await _ensure("crate", SPIRE_CRATES)  # room for the collection tour: the colonist has 8 slots
	await _stock_up()
	await _ensure("fabricator", 1)
	await _ensure("refinery", 1)
	await _ensure("habitat", 2)
	await _stock_habitats()
	await _ensure("grow_dome", 1)
	await _feed_dome()
	await _ensure("wind_turbine", 1)
	await _ensure("vein_extractor", 1)
	await _ensure("solar", SPIRE_SOLARS)
	await _ensure("battery", SPIRE_BATTERIES)
	await _ensure("burner_gen", 1)
	await _fuel_burner()
	await _obtain("circuit", 1)  # the spire card stays locked until a first circuit is made
	await _ensure("signal_spire", 1)
	var spire := world.find_building("signal_spire") as SignalSpire
	if spire == null:
		_stall("the Signal spire was never built")
		GameSettings.adjacent_handoff = handoff
		return
	for part: String in SignalSpire.NEEDS:
		if await _obtain(part, spire.remaining().get(part, 0)):
			await _use_machine(spire)
			print("    %s  delivered %s (%d/%d parts)" % [GameClock.clock_text(), part, spire.parts_done(), spire.parts_total()])
	await _wait_for_signal(spire)
	GameSettings.adjacent_handoff = handoff


## One walk round the map for every raw item the rest of the run needs, dropped off in crates, so
## far deposits (salt, lithium, uranium) are visited once and not once per machine batch.
func _stock_up() -> void:
	var needs := ProductionSim.spire_requirements()
	for id in TOUR_BUILDINGS:
		var cost: Dictionary = Buildings.def(id).cost
		for item: String in cost:
			ProductionSim.expand(item, cost[item], needs)
	needs.raw["coal"] = needs.raw.get("coal", 0.0) + BurnerGen.MAX_FUEL
	var left: Array = needs.raw.keys().filter(func(item: String) -> bool: return item != "water")
	while not left.is_empty() and now() < run_seconds:
		var here := world.cell_of(player.global_position)
		var next: String = left[0]
		for item: String in left:
			if here.distance_to(_nearest_deposit(item)) < here.distance_to(_nearest_deposit(next)):
				next = item
		left.erase(next)
		await _make_room()
		var amount := mini(ceili(needs.raw[next]) - _stored(next), Inventory.STACK_MAX)
		if amount > 0:
			await _gather(next, amount)
		print("    %s  collected %s (%d in hand, %d stored)" % [GameClock.clock_text(), next, _count(next), _stored(next)])
	for b in _storages():
		await _walk_near(b.cell, _stand_for(b.cell))
		player.inventory.transfer_all_to(b.storage)


## Every raw resource the run needs must be reachable over land (deposits can be mined out of the way).
func _check_reachable() -> void:
	var land := {world.gen.spawn_cell: true}
	var frontier: Array[Vector2i] = [world.gen.spawn_cell]
	while not frontier.is_empty():
		var c: Vector2i = frontier.pop_back()
		for dir in [Vector2i.LEFT, Vector2i.RIGHT, Vector2i.UP, Vector2i.DOWN]:
			var n: Vector2i = c + dir
			if not land.has(n) and world.gen.in_bounds(n) and not world.gen.is_water(n):
				land[n] = true
				frontier.append(n)
	var nearest := {}  # item -> cells to the closest reachable deposit
	for c: Vector2i in world.gen.deposits:
		if land.has(c):
			var item: String = Items.DEPOSITS[world.gen.deposits[c].type].item
			nearest[item] = mini(nearest.get(item, WorldGen.SIZE * 2), roundi(Vector2(c - world.gen.spawn_cell).length()))
	var missing: Array[String] = []
	for type: String in Items.DEPOSITS:
		var item: String = Items.DEPOSITS[type].item
		if not nearest.has(item) and not missing.has(item):
			missing.append(item)
	print("  nearest reachable deposit (cells from the crash pod): ", nearest)
	check(missing.is_empty(), "spire: every deposit resource is reachable on land (missing: %s)" % ", ".join(missing))


func _stall(why: String) -> void:
	stalls.append(why)
	print("  STALL %s  %s" % [GameClock.clock_text(), why])


func _storages() -> Array[Building]:
	var out: Array[Building] = []
	for b: Building in world.buildings.values():
		if b.is_storage():
			out.append(b)
	return out


func _stored(item: String) -> int:
	var n := 0
	for b in _storages():
		n += b.storage.count(item)
	return n


## Takes up to `amount` (in total held) of `item` out of crates and the pod.
func _withdraw(item: String, amount: int) -> void:
	for b in _storages():
		if _count(item) >= amount:
			return
		if b.storage.count(item) > 0:
			await _walk_near(b.cell, _stand_for(b.cell))
			b.storage.transfer_to(player.inventory, item, amount - _count(item))


## Puts everything into storage when fewer than two slots are free.
func _make_room() -> void:
	if player.inventory.slots.count(null) >= 2:
		return
	for b in _storages():
		if player.inventory.slots.count(null) == player.inventory.slots.size():
			return
		await _walk_near(b.cell, _stand_for(b.cell))
		player.inventory.transfer_all_to(b.storage)


## Gets `amount` of `item` into the colonist's hands: from storage, else mined, pumped or made.
func _obtain(item: String, amount: int) -> bool:
	if _count(item) >= amount:
		return true
	await _make_room()
	await _withdraw(item, amount)
	if _count(item) >= amount:
		return true
	if item == "water":
		await _collect_water(amount)
	elif Items.DEPOSITS.values().any(func(d: Dictionary) -> bool: return d.item == item):
		await _gather(item, amount)
	else:
		await _craft(item, amount)
	if _count(item) < amount:
		_stall("could not get %d %s (holding %d)" % [amount, item, _count(item)])
		return false
	return true


## Holds every item of `cost` at once (fetching one may have stored another, so it goes round twice).
func _obtain_all(cost: Dictionary) -> bool:
	for attempt in 2:
		for item: String in cost:
			if not await _obtain(item, cost[item]):
				return false
		if cost.keys().all(func(item: String) -> bool: return _count(item) >= cost[item]):
			return true
	_stall("cannot hold %s at once" % [cost])
	return false


## Runs the recipe for `item` in its machine until the colonist holds `amount`.
func _craft(item: String, amount: int) -> void:
	var id := ""
	for r: String in Recipes.RECIPES:
		if Recipes.RECIPES[r].out.has(item):
			id = r
			break
	if id == "":
		_stall("no recipe or deposit gives %s" % item)
		return
	var recipe: Dictionary = Recipes.RECIPES[id]
	while _count(item) < amount and now() < run_seconds:
		await _ensure(recipe.machine, 1)
		var machine := world.find_building(recipe.machine) as Machine
		if machine == null:
			return
		var batches := mini(BATCHES_PER_LOAD, ceili(float(amount - _count(item)) / recipe.out[item]))
		# Leftovers of earlier batches can fill both output slots, which stops the next recipe.
		if machine.storage.slots.any(func(slot) -> bool: return slot != null):
			await _make_room()
			await _walk_near(machine.cell, _stand_for(machine.cell))
			machine.storage.transfer_all_to(player.inventory)
		var cost := {}
		for need: String in recipe["in"]:
			cost[need] = batches * recipe["in"][need]
		if not await _obtain_all(cost):
			return
		await _walk_near(machine.cell, _stand_for(machine.cell))
		if not Recipes.is_unlocked(id, world.seen_items):
			_stall("recipe %s is still locked" % id)
			return
		machine.set_recipe(id, player)
		for need: String in cost:
			var short: int = cost[need] - machine.inputs.get(need, 0)
			if short > 0:
				var taken := player.inventory.remove(need, short)
				player.inventory.add(need, machine.deliver(need, taken))
		# Output already moved to a crate or the pod counts as made, too.
		var goal := mini(amount, _count(item) + batches * recipe.out[item])
		var give_up: float = now() + batches * recipe.time * 4.0 + MACHINE_SLACK
		while _count(item) + machine.storage.count(item) + _stored(item) < goal and now() < minf(give_up, run_seconds):
			await _wait(WAIT_STEP)
		await _make_room()
		await _walk_near(machine.cell, _stand_for(machine.cell))
		machine.storage.transfer_to(player.inventory, item, amount - _count(item))
		await _withdraw(item, amount)
		if _count(item) < goal and now() >= give_up:
			_stall("%s made no %s: %s" % [recipe.machine, item, machine.info_text()])
			return


## Holds use on the nearest lake or sea cell.
func _collect_water(amount: int) -> void:
	var here := world.cell_of(player.global_position)
	for r in range(1, WorldGen.SIZE):
		for dy in range(-r, r + 1):
			for dx in range(-r, r + 1):
				var c := here + Vector2i(dx, dy)
				if maxi(absi(dx), absi(dy)) != r or not world.gen.is_water(c) or _stand_for(c) == Vector2i(-1, -1):
					continue
				var stand := _stand_for(c)
				await _walk_near(c, stand)
				await _face(stand, c)
				var give_up: float = now() + amount * Items.WATER_COLLECT_TIME * 3.0
				Input.action_press("p1_use")
				while _count("water") < amount and now() < minf(give_up, run_seconds):
					await get_tree().physics_frame
					_observe()
				Input.action_release("p1_use")
				await get_tree().physics_frame
				return


## Builds `id` until `count` of them stand, fetching the cost first.
func _ensure(id: String, count: int) -> void:
	var have := world.buildings.values().filter(func(b: Building) -> bool: return b.id == id).size()
	for i in range(have, count):
		if now() >= run_seconds or not await _obtain_all(Buildings.def(id).cost):
			return
		var near := world.gen.spawn_cell
		if Buildings.place_rule(id) == "zone_vein":
			near = _vein_anchor(id)
		if Buildings.place_rule(id) == "land" and _free_cell(id, near) == Vector2i(-1, -1):
			await _clear_site(id)
		var b := await _build(id, near)
		if b == null:
			_stall("no place to build %s" % id)
			return
		print("    %s  built %s" % [GameClock.clock_text(), id])
		if b.power_use() > 0.0 and Buildings.place_rule(id) == "land" and not world.power.is_linked(b):
			_stall("power dead end: %s has no power link" % id)


## No free powered spot is left: mines the deposits off the one that needs the fewest.
func _clear_site(id: String) -> void:
	var size := Buildings.size_of(id, 0)
	var best: Array[Vector2i] = []
	var fewest := 1000  # deposits on the best site so far
	for dy in range(-Buildings.POD_REACH - size.y, Buildings.POD_REACH + size.y):
		for dx in range(-Buildings.POD_REACH - size.x, Buildings.POD_REACH + size.x):
			var anchor := world.gen.spawn_cell + Vector2i(dx, dy)
			var cells := Buildings.footprint(id, anchor, 0)
			if not _pod_linked(id, anchor) or not _keeps_access(id, anchor) or cells.any(func(c: Vector2i) -> bool: return world.gen.is_water(c) or world.building_at(c) != null):
				continue
			var blocked: Array[Vector2i] = []
			blocked.assign(cells.filter(func(c: Vector2i) -> bool: return world.gen.deposits.has(c)))
			if blocked.size() < fewest:
				fewest = blocked.size()
				best = blocked
	print("    %s  clearing %d deposits for the %s" % [GameClock.clock_text(), best.size(), id])
	for cell in best:
		await _mine_out(cell)


func _mine_out(cell: Vector2i) -> void:
	await _make_room()
	var stand := _stand_for(cell)
	if stand == Vector2i(-1, -1):
		return
	await _walk_near(cell, stand)
	await _face(stand, cell)
	var give_up: float = now() + Items.DEPOSITS[world.deposit_at(cell).type].hit_time * world.deposit_at(cell).hits * 3.0
	Input.action_press("p1_use")
	while not world.deposit_at(cell).is_empty() and now() < give_up:
		await get_tree().physics_frame
		_observe()
	Input.action_release("p1_use")
	await get_tree().physics_frame


## The closest spot to the crash pod where the vein extractor fits.
func _vein_anchor(id: String) -> Vector2i:
	var best := Vector2i(-1, -1)
	var best_d := 1e9
	for y in WorldGen.SIZE:
		for x in WorldGen.SIZE:
			var c := Vector2i(x, y)
			var d := Vector2(c - world.gen.spawn_cell).length()
			if d < best_d and world.gen.zone_at(c).get("type", "") == "vein" and world.placement_error(id, c) == "" and _stand_for(c) != Vector2i(-1, -1):
				best = c
				best_d = d
	return best


func _stock_habitats() -> void:
	for b: Building in world.buildings.values():
		if b is Habitat and b.pantry < Habitat.PANTRY_MAX / 2:
			if await _obtain(Habitat.FOOD, Habitat.PANTRY_MAX - b.pantry):
				await _use_machine(b)


func _feed_dome() -> void:
	var dome := world.find_building("grow_dome") as Machine
	if dome != null and await _obtain("water", dome.input_cap("water")):
		await _use_machine(dome)


func _fuel_burner() -> void:
	var burner := world.find_building("burner_gen") as BurnerGen
	if burner != null and burner.fuel_count() < FUEL_LOW:
		if await _obtain("coal", BurnerGen.MAX_FUEL - burner.fuel_count()):
			await _use_machine(burner)


## Waits out the charge (and any goal still open), keeping the burner and the pantries filled.
func _wait_for_signal(spire: SignalSpire) -> void:
	var last_charge := spire.charge
	var last_gain := now()
	while (not spire.signal_sent or not main.goals.is_done("send_signal")) and now() < run_seconds:
		await _fuel_burner()
		await _stock_habitats()
		await _wait(WAIT_STEP * 4.0)
		if spire.signal_sent:
			continue
		if spire.charge > last_charge:
			last_charge = spire.charge
			last_gain = now()
		elif now() - last_gain > CHARGE_STALL:
			_stall("spire not charging: %s, %s" % [spire.info_text(), world.power.summary(spire)])
			return


func _report_spire() -> void:
	var spire := world.find_building("signal_spire") as SignalSpire
	var sent := spire != null and spire.signal_sent
	print("  %s  %s" % [GameClock.clock_text(), spire.info_text() if spire != null else "no spire"])
	print("  lowest power ratio %.2f, power %s" % [min_power_ratio, world.power.summary()])
	for chapter in range(1, 7):
		var day: int = main.goals.chapter_day(chapter)
		print("  Chapter %d \"%s\": %s" % [chapter, Goals.CHAPTERS[chapter - 1], "day %d" % day if day > 0 else "open"])
	var open: Array[String] = []
	for g in Goals.GOALS:
		if g.chapter <= 6 and not main.goals.is_done(g.id):
			open.append(g.id)
	print("  open goals of chapters 1-6: ", open)
	check(stalls.is_empty(), "spire: no unreachable resource, stall or power dead end (%s)" % "; ".join(stalls))
	check(sent and GameClock.day_number() <= SPIRE_DAYS, "spire: signal sent within %d game days (day %d)" % [SPIRE_DAYS, GameClock.day_number()])


# --- Bot helpers ----------------------------------------------------------------

func _count(item: String) -> int:
	return player.inventory.count(item)


func _wait(seconds: float) -> void:
	var frames := int(seconds * 60.0 / maxf(GameClock.speed(), 1.0))  # `seconds` are game seconds
	for i in frames:
		await get_tree().physics_frame
		_observe()


func _observe() -> void:
	min_power_ratio = minf(min_power_ratio, world.power.ratio)
	if spire_mode and world.colony.visitor != null:
		world.colony.accept_visitor()  # the player's "welcome" button
	if now() < _next_sample:
		return
	_next_sample = now() + SAMPLE_EVERY
	for e in player.menu.entries():
		if not listed_at.has(e.id):
			listed_at[e.id] = now()
		if e.affordable and not affordable_at.has(e.id):
			affordable_at[e.id] = now()


## Waits for the walk from where the colonist is to `cell`, then puts the colonist beside it.
func _walk_near(cell: Vector2i, stand: Vector2i) -> void:
	var dist := Vector2(world.cell_of(player.global_position) - cell).length()
	await _wait(dist * World.TILE / Player.SPEED * WALK_DETOUR)
	if stand == Vector2i(-1, -1):
		_stall("no free cell next to %s to stand on" % cell)
		return
	player.global_position = world.center_of(stand)


func _nearest_deposit(type: String, from := Vector2i(-1, -1), skipped := {}) -> Vector2i:
	var origin := world.cell_of(player.global_position) if from == Vector2i(-1, -1) else from
	var best := Vector2i(-1, -1)
	var best_d := 1e9
	for c in world.gen.deposits:
		if skipped.has(c) or world.building_at(c) != null:
			continue
		if world.gen.deposits[c].type != type and Items.DEPOSITS[world.gen.deposits[c].type].item != type:
			continue
		if _stand_for(c) == Vector2i(-1, -1):
			continue
		var d := origin.distance_to(c)
		if d < best_d:
			best_d = d
			best = c
	return best


## A free walkable cell next to `cell` (the one nearest the colonist), or (-1, -1).
func _stand_for(cell: Vector2i) -> Vector2i:
	var here := world.cell_of(player.global_position)
	var best := Vector2i(-1, -1)
	var best_d := 1e9
	for dir in [Vector2i.LEFT, Vector2i.RIGHT, Vector2i.UP, Vector2i.DOWN]:
		var s: Vector2i = cell + dir
		if world.gen.is_walkable(s) and world.building_at(s) == null and here.distance_to(s) < best_d:
			best_d = here.distance_to(s)
			best = s
	return best


func _face(from: Vector2i, to: Vector2i) -> void:
	player.facing = Vector2(to - from)
	await get_tree().physics_frame


func _press_use(frames := 2) -> void:
	Input.action_press("p1_use")
	for i in frames:
		await get_tree().physics_frame
	Input.action_release("p1_use")
	await get_tree().physics_frame


## Mines the nearest deposit of the item until the colonist holds `amount`.
func _gather(item: String, amount: int) -> void:
	var skipped := {}
	while _count(item) < amount and now() < run_seconds:
		var cell := _nearest_deposit(item, Vector2i(-1, -1), skipped)
		if cell == Vector2i(-1, -1):
			print("    no reachable %s deposit left" % item)
			return
		var hit_time: float = Items.DEPOSITS[world.deposit_at(cell).type].hit_time
		var stand := _stand_for(cell)
		if verbose:
			print("      %5.0f s  walking to %s at %s (%.0f cells)" % [now(), item, cell, Vector2(world.cell_of(player.global_position) - cell).length()])
		await _walk_near(cell, stand)
		await _face(stand, cell)
		var stalled_limit := ceili((hit_time + 1.0) * Engine.physics_ticks_per_second)
		var last_hit := int(mined.get(item, 0))
		var stalled := 0
		Input.action_press("p1_use")
		while not world.deposit_at(cell).is_empty() and _count(item) < amount and now() < run_seconds and stalled < stalled_limit:
			await get_tree().physics_frame
			_observe()
			var current_hits := int(mined.get(item, 0))
			stalled = stalled + 1 if current_hits == last_hit else 0
			last_hit = current_hits
		if stalled >= stalled_limit:
			# Try another deposit if this stance never lands a hit.
			skipped[cell] = true
			if verbose:
				print("    skipping %s at %s after a stalled mining attempt" % [item, cell])
		Input.action_release("p1_use")
		await _wait(0.6 * maxf(GameClock.speed(), 1.0))  # the last pickup flies to the colonist (real time)


## Builds `id` on the free cell nearest `near` (the deposit itself for a drill) through the build menu and Space.
func _build(id: String, near: Vector2i) -> Building:
	if not Buildings.can_afford(id, player.inventory):
		print("    cannot afford %s yet: %s" % [id, Buildings.missing_text(id, player.inventory)])
		return null
	var cell := near if Buildings.place_rule(id) != "land" and near != Vector2i(-1, -1) else _free_cell(id, near)
	if cell == Vector2i(-1, -1):
		return null
	if spire_mode and Buildings.size_of(id, 0) != Vector2i.ONE:
		return await _build_with_mouse(id, cell)
	var stand := _stand_for(cell)
	if stand == Vector2i(-1, -1):
		return null
	await _walk_near(cell, stand)
	await _face(stand, cell)
	player.open_menu()
	await get_tree().physics_frame
	if not id in player.menu.card_ids():
		print("    the build menu does not list %s" % id)
		player.close_build()
		return null
	player.start_placing(id)
	await get_tree().physics_frame
	# A synthetic Space edge can be missed when the render and physics frames split.
	# Retry the same valid ghost only until the expected tile becomes occupied.
	for attempt in range(3):
		if player.ghost_anchor() != cell or player.ghost_error() != "":
			print("    cannot place %s at %s: ghost at %s (%s)" % [id, cell, player.ghost_anchor(), player.ghost_error()])
			break
		await _press_use()
		if world.building_at(cell) != null:
			break
	player.close_build()
	return world.building_at(cell)


## Places a footprint bigger than one cell the way a mouse player does: standing outside it, with the
## cursor on its middle. Facing it cannot work for 3x3 (see `_probe_keyboard_aim`).
func _build_with_mouse(id: String, anchor: Vector2i) -> Building:
	var stand := _stand_outside(anchor, Buildings.size_of(id, 0))
	if stand == Vector2i(-1, -1):
		return null
	await _walk_near(anchor, stand)
	if id == "signal_spire":
		await _probe_keyboard_aim(id, anchor)
		player.global_position = world.center_of(stand)
	await get_tree().physics_frame
	player.open_menu()
	if not id in player.menu.card_ids():
		print("    the build menu does not list %s" % id)
		player.close_build()
		return null
	player.start_placing(id)
	# Set and place within one frame, or the next physics frame moves the cursor back to the faced cell.
	player.cursor_cell = anchor + (Buildings.size_of(id, 0) - Vector2i.ONE) / 2
	var error := player.ghost_error()
	if error != "":
		print("    cannot place %s at %s: %s" % [id, anchor, error])
	player.place_here()
	player.close_build()
	return world.building_at(anchor)


## A walkable free cell touching the footprint from outside, or (-1, -1).
func _stand_outside(anchor: Vector2i, size: Vector2i) -> Vector2i:
	for edge in Logistics.edge_cells(anchor, size):
		if world.gen.is_walkable(edge.cell) and world.building_at(edge.cell) == null:
			return edge.cell
	return Vector2i(-1, -1)


## Aims by facing from all four sides, as a keyboard or gamepad player must, and logs what the ghost says.
func _probe_keyboard_aim(id: String, anchor: Vector2i) -> void:
	var size := Buildings.size_of(id, 0)
	var middle := anchor + (size - Vector2i.ONE) / 2
	var covered := 0
	for dir: Vector2i in [Vector2i.LEFT, Vector2i.RIGHT, Vector2i.UP, Vector2i.DOWN]:
		# From the nearest cell outside the footprint on that side, looking back at the middle.
		var stand := middle + dir * (size.x / 2 + 1)
		player.global_position = world.center_of(stand)
		await _face(stand, stand - dir)  # one cell long, like a real player's facing
		player.start_placing(id)
		# Two frames: the signal fires before the player moves the cursor to the faced cell.
		await get_tree().physics_frame
		await get_tree().physics_frame
		if Buildings.footprint(id, player.ghost_anchor(), 0).has(world.cell_of(player.global_position)):
			covered += 1
		player.close_build()
	print("    keyboard aim at the %s: the ghost covers the colonist from %d of 4 sides" % [id, covered])


func _free_cell(id: String, near: Vector2i) -> Vector2i:
	for r in range(1, 12):
		for dy in range(-r, r + 1):
			for dx in range(-r, r + 1):
				var c := near + Vector2i(dx, dy)
				if (absi(dx) == r or absi(dy) == r) and world.placement_error(id, c) == "" and _stand_for(c) != Vector2i(-1, -1) and (not spire_mode or (_pod_linked(id, c) and _keeps_access(id, c))):
					return c
	return Vector2i(-1, -1)


## Would `id` at `anchor` stand within the crash pod's power reach (every spire-run building should)?
func _pod_linked(id: String, anchor: Vector2i) -> bool:
	var pod := world.find_building("crash_pod")
	var size := Buildings.size_of(id, 0)
	var gap_x := maxi(pod.cell.x - (anchor.x + size.x - 1), anchor.x - (pod.cell.x + pod.size.x - 1))
	var gap_y := maxi(pod.cell.y - (anchor.y + size.y - 1), anchor.y - (pod.cell.y + pod.size.y - 1))
	return maxi(gap_x, gap_y) <= Buildings.POD_REACH


## Would every building, the new one included, still have a free cell beside it to be used from?
func _keeps_access(id: String, anchor: Vector2i) -> bool:
	var taken := Buildings.footprint(id, anchor, 0)
	var spots: Array[Array] = [Logistics.edge_cells(anchor, Buildings.size_of(id, 0))]
	for b: Building in world.buildings.values():
		spots.append(Logistics.edge_cells(b.cell, b.size))
	return spots.all(func(edges: Array) -> bool:
		return edges.any(func(edge: Dictionary) -> bool:
			return world.gen.is_walkable(edge.cell) and world.building_at(edge.cell) == null and not taken.has(edge.cell)))


## Loads what the colonist carries into the machine (Space on it).
func _feed(machine: Building) -> void:
	await _use_machine(machine)


## Takes finished goods from the machine and, once drones run, from the crate and the crash pod (empty hands take it all out).
func _collect(machine: Building, item: String) -> void:
	await _use_machine(machine)
	for b: Building in world.buildings.values():
		if b.is_storage() and b.storage.count(item) > 0 and _count(item) < PLATES_WANTED:
			var stand := _stand_for(b.cell)
			await _walk_near(b.cell, stand)
			b.storage.transfer_to(player.inventory, item, PLATES_WANTED)  # Space with full hands would store them instead


func _use_machine(machine: Building) -> void:
	var cell: Vector2i = machine.cell
	var stand := _stand_for(cell)
	await _walk_near(cell, stand)
	await _face(stand, cell)
	await _press_use()
	if player.panel_machine != null:
		player.close_panel()


# --- Report ---------------------------------------------------------------------

func _report() -> void:
	var near := {}
	var count := {}
	var ring := {}
	for c in world.gen.deposits:
		var t: String = world.gen.deposits[c].type
		var d := Vector2(c).distance_to(Vector2(world.gen.spawn_cell))
		near[t] = minf(near.get(t, 1e9), d)
		if d < NEAR_CELLS:
			count[t] = count.get(t, 0) + 1
		for r in [25, 40]:
			if d < r and t in ["rock", "iron"]:
				ring["%s<%d" % [t, r]] = ring.get("%s<%d" % [t, r], 0) + 1
	print("  nearest deposit of each type (cells from the crash pod): ", near)
	print("  rocks and iron by radius: ", ring)
	print("  deposits within %d cells: %s" % [NEAR_CELLS, count])
	print("  Milestones (game seconds): ", milestones)
	print("  Goals done: ", goal_times)
	print("  Items mined by hand: ", mined)
	print("  Menu: card listed / first affordable (s)")
	for id: String in listed_at:
		print("    %-15s %5.0f / %s" % [id, listed_at[id], ("%5.0f" % affordable_at[id]) if affordable_at.has(id) else "never"])
	print("  lowest power ratio %.2f, power %s" % [min_power_ratio, world.power.summary()])
	for m: String in MILESTONE_MAX:
		if MILESTONE_MAX[m] > run_seconds:
			continue
		check(milestones.has(m) and milestones[m] <= MILESTONE_MAX[m], "playtest: %s within %.0f game s (%s)" % [m, MILESTONE_MAX[m], "%.0f" % milestones[m] if milestones.has(m) else "not reached"])
	for id: String in listed_at if run_seconds >= FULL_RUN else []:
		if id in LATE_CARDS:
			continue
		var wait: float = affordable_at.get(id, run_seconds) - listed_at[id]
		check(wait <= MENU_AFFORD_MAX, "playtest: the %s card is affordable within %.0f s of showing up (%.0f)" % [id, MENU_AFFORD_MAX, wait])

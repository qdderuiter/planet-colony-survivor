extends "res://tests/test_base.gd"
## Power poles and networks.


func run() -> bool:
	await _test_power_poles()
	await _test_cables_required()
	await _test_sums_count_every_building()
	await _test_networks_follow_connects()
	await _test_spare_power_charges_spire()
	await _test_power_returns()
	return true


const POD_POWER := 6.0  # what the crash pod makes
const BOOST_STEP := 10.0  # game seconds the spire is ticked
const SCATTER_IDS: Array[String] = ["power_pole", "power_pole", "cable", "cable", "smelter", "solar", "battery", "silo"]
const SCATTER_SEED := 7
const SCATTER_TRIES := 220
const SCATTER_REACH := 30  # cells round the pod
const SCATTER_MIN_NETS := 10  # fewer would test little
const STEP := 0.25  # game seconds per step of a colony run by hand
const WORK_SECONDS := 20.0  # long enough for every powered building to get something done
const BURNERS := 6  # enough to feed one of every powered building at full speed
const SPINE := 4  # the row of the pole block that the cable runs along


## Power poles: networks by cable, pole reach and link, separate networks, saves.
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
	var sun_b := world.place_building("solar", at.call(18, 8))  # a row along one cable, no pole
	var bat_b := world.place_building("battery", at.call(19, 8))
	var hub_b := world.place_building("drone_hub", at.call(20, 8))
	for x in [18, 19, 20]:
		world.place_building(Buildings.CABLE, at.call(x, 7))
	grid.update(world.buildings.values(), 0.0)
	check(grid.net_of(hubs[2]) == grid.net_of(pole) and grid.net_of(hubs[5]) == grid.net_of(pole), "buildings within 3 cells of a pole join its network (rule 1)")
	check(grid.net_of(miss) != grid.net_of(pole) and miss.power_ratio() == 0.0, "a building 4 cells from the pole is a one-cell miss")
	check(grid.net_of(pole2) == grid.net_of(pole) and grid.net_of(near2) == grid.net_of(pole), "poles within 6 cells link, and pass the network on")
	check(grid.net_of(pole3) != grid.net_of(pole2) and far3.power_ratio() == 0.0, "a pole 7 cells away does not link")
	check(grid.net_of(sun) == grid.net_of(pole), "a building touching a pole shares its network")
	check(grid.net_of(sun_b) == grid.net_of(bat_b) and grid.net_of(bat_b) == grid.net_of(hub_b) and hub_b.power_ratio() == 1.0, "a solar panel, a battery and a consumer on one cable run with no pole")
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
	check(grid.net_of(hubs[0]) != grid.net_of(near2) and near2.power_ratio() == 0.0 and near2.link_text() == "No power link", "removing the only pole splits the network on the same frame")
	var again := world.place_building("power_pole", at.call(3, 4))
	check(grid.net_of(hubs[0]) == grid.net_of(near2) and hubs[0].power_ratio() > 0.0 and again != null and hub_net != null, "rebuilding the pole merges it again")
	# The ghost: link lines, the reach ring and the hint.
	var ghost: BuildGhost = main.find_children("*", "BuildGhost", true, false)[0]
	var preview := grid.preview("drone_hub", at.call(12, 4), 0)
	check(preview.hint == PowerGrid.NO_POWER_HINT and preview.links.is_empty(), "a powered building out of reach says what is missing")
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
	check(ghost.link_hint() == PowerGrid.NO_POWER_HINT, "the ghost hint asks for power or a cable")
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
	await _free_run(main)


## #861: power from a generator travels only by cable (or pole).
func _test_cables_required() -> void:
	print("Power needs cables")
	PowerGrid.new_world_legacy = false
	var main := await _fresh_run(["world", "players", "goals"])
	PowerGrid.new_world_legacy = true
	var world: World = main.world
	var player: Player = get_tree().get_nodes_in_group("players")[0]
	for item: String in Items.ITEMS:
		world.note_item(item)
	var block := _open_block(world, POLE_BLOCK, 8)
	check(block.x >= 0, "found open ground for the cable test")
	if block.x < 0:
		main.queue_free()
		return
	var at := func(x: int, y: int) -> Vector2i: return block + Vector2i(x, y)
	var grid := world.power
	var burner := world.place_building("burner_gen", at.call(2, 2))  # 2x1
	var touching := world.place_building("drone_hub", at.call(4, 2))
	var one_gap := world.place_building("drone_hub", at.call(2, 4))
	var pod := world.find_building("crash_pod")
	var by_pod := world.place_building("drone_hub", _spot_near(world, "drone_hub", pod.cell + Vector2i(pod.size.x, 0)))
	check(PowerGrid.cell_distance(burner, touching) == 1 and grid.net_of(burner) != grid.net_of(touching)
		and grid.net_of(burner) != grid.net_of(one_gap) and grid.net_of(pod) != grid.net_of(by_pod) and not grid.is_linked(by_pod),
		"a machine touching or a tile from a generator or the pod has no power without a cable")
	var route := CableRoute.plan(world, touching, burner.cell)
	var laid := route.error == "" and route.cells.size() > 0
	world.lay_cable(route.cells)
	check(laid and grid.net_of(touching) == grid.net_of(burner), "two structures that touch can still be joined by a cable")
	world.place_building(Buildings.CABLE, at.call(2, 3))
	check(grid.net_of(one_gap) == grid.net_of(burner), "a cable against both joins a machine one tile from a generator")
	check(player.inventory.count("cable") == 0 and Recipes.RECIPES["cable"]["in"] == {"wood": 1} and Recipes.RECIPES["cable"]["out"] == {"cable": 4},
		"a new run starts with no cables, and 1 wood makes 4")
	check(world.placement_error("solar", at.call(14, 6)) == "" and world.placement_error("wind_turbine", at.call(16, 4)) == "",
		"solar panels and wind turbines go anywhere they fit, to be cabled afterwards")
	check(grid.preview("drone_hub", at.call(12, 12), 0).hint == "No power: run a cable to it from a generator or the crash pod",
		"a structure with nothing to connect to says what to do")
	await _free_run(main)


## #525: a network asks only the members that can make, draw or store power, so none may be missed.
func _test_sums_count_every_building() -> void:
	print("Power sums count every building")
	var main := await _fresh_run(["world", "players", "goals"])
	var world: World = main.world
	for item: String in Items.ITEMS:
		world.note_item(item)
	world.note_item(Buildings.SIGNAL_SENT)  # unlocks the trade pad
	GameClock.elapsed = GameClock.DAY_LENGTH * (0.5 - GameClock.START_TIME)  # noon, so solar panels work
	var pod := world.find_building("crash_pod")
	var unplaced: Array[String] = []
	for id: String in Buildings.DEFS:
		if id == Roads.ID or Buildings.is_reward(id):  # a road is no building, and reward decor must be earned first
			continue
		var on_vent: bool = Buildings.place_rule(id) in ["vent", "near_vent"]
		var spot := _spot_near(world, id, world.vents.spots.keys()[0] if on_vent else pod.cell)
		if spot.x >= 0:
			world.place_building(id, spot)
		elif world.find_building(id) == null:
			unplaced.append(id)
	world.find_building("burner_gen").deliver("coal", 1)
	(world.find_building("signal_spire") as SignalSpire).from_save({"delivered": SignalSpire.NEEDS})  # full: it charges
	(world.find_building("smelter") as Machine).crystal = Items.CRYSTAL_AZURE  # draws less than its definition says
	world.power.legacy_shared_grid = true  # the pole ended it; one network makes every sum count
	world.power.rebuild(world.buildings.values())
	world.power.update(world.buildings.values(), 0.0)
	var made := 0.0
	var used := 0.0
	var held := 0.0
	var consumers := 0
	for b: Building in world.buildings.values():
		made += b.power_output()
		used += b.power_use()
		held += b.battery_capacity()
		consumers += 1 if b.power_use() > 0.0 else 0
	check(unplaced.is_empty(), "every kind of building stands on the map (missing: %s)" % ", ".join(unplaced))
	check(made > 0.0 and is_equal_approx(world.power.supply, made), "supply counts everything that makes power (%.1f of %.1f)" % [world.power.supply, made])
	check(used > 0.0 and is_equal_approx(world.power.demand, used), "demand counts everything that draws power (%.1f of %.1f)" % [world.power.demand, used])
	check(held > 0.0 and is_equal_approx(world.power.capacity, held), "capacity counts every battery (%.0f of %.0f)" % [world.power.capacity, held])
	check(consumers == world.power.net_of(pod).consumers, "every running consumer is counted (%d)" % consumers)
	await _free_run(main)


## The networks are found by looking round each building (#525). They must be the ones `connects` gives when it is asked
## about every pair: scattered poles, cables and machines of all sizes make many networks at every distance.
func _test_networks_follow_connects() -> void:
	print("Networks follow connects")
	PowerGrid.new_world_legacy = false
	var main := await _fresh_run(["world", "players", "goals"])
	PowerGrid.new_world_legacy = true
	var world: World = main.world
	var rng := RandomNumberGenerator.new()
	rng.seed = SCATTER_SEED
	world.power.defer = true
	for _i in SCATTER_TRIES:
		var cell := world.gen.spawn_cell + Vector2i(rng.randi_range(-SCATTER_REACH, SCATTER_REACH), rng.randi_range(-SCATTER_REACH, SCATTER_REACH))
		var id := SCATTER_IDS[rng.randi_range(0, SCATTER_IDS.size() - 1)]
		if world.placement_error(id, cell) == "":
			world.place_building(id, cell)
	world.power.defer = false
	world.power.rebuild(world.buildings.values())
	var left := {}  # buildings no expected network holds yet
	for b: Building in world.buildings.values():
		left[b] = true
	var expected := 0
	var wrong := 0
	while not left.is_empty():
		var first: Building = left.keys()[0]
		left.erase(first)
		var group: Array[Building] = [first]
		for b in group:  # grows while it is walked
			for other: Building in left.keys():
				if PowerGrid.connects(b, other):
					left.erase(other)
					group.append(other)
		expected += 1
		var net := world.power.net_of(first)
		if net.members.size() != group.size() or not group.all(func(b: Building) -> bool: return world.power.net_of(b) == net):
			wrong += 1
	check(expected > SCATTER_MIN_NETS and world.power.nets.size() == expected and wrong == 0,
		"%d scattered buildings form the %d networks `connects` gives (%d wrong)" % [world.buildings.size(), expected, wrong])
	await _free_run(main)


## #860: spare power charges the spire up to twice as fast.
func _test_spare_power_charges_spire() -> void:
	print("Spare power charges the spire")
	var main := await _fresh_run()
	var world: World = main.world
	GameClock.elapsed = GameClock.DAY_LENGTH * (0.5 - GameClock.START_TIME)  # noon
	var pod := world.find_building("crash_pod")
	var spire := world.find_building("signal_spire") as SignalSpire
	var solar := world.place_building("solar", _spot_near(world, "solar", pod.cell + Vector2i(4, 0)))
	spire.from_save({"delivered": SignalSpire.NEEDS})
	# Scales the one solar panel so the network makes exactly `supply`.
	var make := func(supply: float) -> void:
		solar.zone_mult = 1.0
		solar.zone_mult = (supply - POD_POWER) / solar.power_output()
		world.power.update(world.buildings.values(), 0.0)
	var gained := func() -> float:
		var before := spire.charge
		spire._tick(BOOST_STEP)
		return spire.charge - before

	make.call(SignalSpire.CHARGE_POWER + 20.0)
	var fast: float = gained.call()
	make.call(SignalSpire.CHARGE_POWER + 50.0)
	var capped: float = gained.call()
	spire.charge = 0.0
	spire._tick(GameClock.DAY_LENGTH)
	check(is_equal_approx(fast, 2.0 * BOOST_STEP) and is_equal_approx(capped, 2.0 * BOOST_STEP) and spire.signal_sent,
		"20 or more spare power charges at 2x, done in 1 game day (%.1f, %.1f)" % [fast, capped])
	spire.signal_sent = false
	spire.charge = 0.0

	make.call(SignalSpire.CHARGE_POWER + 10.0)
	var half_boost: float = gained.call()
	check(is_equal_approx(half_boost, 1.5 * BOOST_STEP), "10 spare power charges at 1.5x (%.1f)" % half_boost)

	make.call(SignalSpire.CHARGE_POWER)
	var even: float = gained.call()
	var even_text := spire.info_text()
	make.call(SignalSpire.CHARGE_POWER / 2.0)
	var short: float = gained.call()
	check(is_equal_approx(even, BOOST_STEP) and not "(x" in even_text and is_equal_approx(short, BOOST_STEP / 2.0) and spire.info_text().ends_with("[Low power]"),
		"no spare power charges at 1x and a shortage slows it as before (%.1f, %.1f)" % [even, short])

	var battery := world.place_building("battery", _spot_near(world, "battery", pod.cell + Vector2i(0, 4)))
	make.call(SignalSpire.CHARGE_POWER + 20.0)
	var filling: float = gained.call()
	world.power.update(world.buildings.values(), 1.0)
	var filled: float = battery.get("charge")
	battery.set("charge", battery.battery_capacity())
	world.power.update(world.buildings.values(), 1.0)
	var boosted: float = gained.call()
	check(is_equal_approx(filling, BOOST_STEP) and is_equal_approx(filled, 20.0) and is_equal_approx(boosted, 2.0 * BOOST_STEP)
		and battery.get("charge") == battery.battery_capacity() and is_equal_approx(world.power.demand, SignalSpire.CHARGE_POWER) and world.power.ratio == 1.0,
		"the boost waits for full batteries, never drains them and adds no demand (%.1f, %.1f, %.1f)" % [filling, filled, boosted])

	make.call(SignalSpire.CHARGE_POWER + 10.0)
	spire.charge = 0.4 * spire.charge_seconds()
	check(spire.info_text() == "Signal spire: charging 40% (x1.5)", "the info text shows the boosted speed (%s)" % spire.info_text())

	var host_speed := spire.charge_speed()
	world.power.mirror(world.buildings.values(), world.power.legacy_shared_grid, world.power.numbers())
	var client_speed := spire.charge_speed()
	var client_before := spire.charge
	spire._run_clocks(BOOST_STEP)
	var client_gain := spire.charge - client_before
	var saved_charge := spire.charge
	world.restore(JSON.parse_string(JSON.stringify(world.snapshot())))
	var loaded := world.find_building("signal_spire") as SignalSpire
	check(is_equal_approx(client_speed, host_speed) and is_equal_approx(client_gain, host_speed * BOOST_STEP) and is_equal_approx(loaded.charge, saved_charge),
		"a co-op client charges at the host's speed (%.2f, %.2f) and a save keeps the charge" % [client_speed, host_speed])
	await _free_run(main)


## #1259: after a power cut everything goes on by itself, without a press.
func _test_power_returns() -> void:
	print("Buildings go on when the power comes back")
	PowerGrid.new_world_legacy = false
	var main := await _fresh_run()
	PowerGrid.new_world_legacy = true
	var world: World = main.world
	for item: String in Items.ITEMS:
		world.note_item(item)
	var block := _open_block(world, POLE_BLOCK, 8)
	check(block.x >= 0, "found open ground for the power cut test")
	if block.x < 0:
		main.queue_free()
		return
	var at := func(x: int, y: int) -> Vector2i: return block + Vector2i(x, y)
	GameClock.set_speed_index(1)  # drones stand still while paused
	var handoff := GameSettings.adjacent_handoff
	GameSettings.adjacent_handoff = false  # only drones may fill the crate

	# A burner, a cable and a smelter with ore.
	var burner := world.place_building("burner_gen", at.call(0, 0)) as BurnerGen
	var cut: Vector2i = at.call(burner.size.x, 0)
	for x in range(burner.size.x, 6):
		world.place_building(Buildings.CABLE, at.call(x, 0))
	var smelter := world.place_building("smelter", at.call(6, 0)) as Machine
	smelter.inputs = {"iron_ore": 10}
	burner.deliver("coal", 1)
	_run_colony(world, STEP)
	burner._left = 1.0  # the unit burning now is nearly gone and the hopper is empty
	_run_colony(world, WORK_SECONDS)
	var stopped := smelter.status_state() == Building.State.NO_POWER and smelter.made == 0
	burner.deliver("coal", 5)
	_run_colony(world, WORK_SECONDS)
	check(stopped and smelter.made > 0 and smelter.status() == "",
		"a smelter with ore that stopped without power goes on when the grid has power again (%d made)" % smelter.made)

	# A cut cable, then a battery that runs empty and charges again.
	smelter.inputs = {"iron_ore": 10}
	world.remove_building(cut)
	var made := smelter.made
	_run_colony(world, WORK_SECONDS)
	var unlinked := smelter.link_text() == Building.NO_LINK_TEXT and smelter.made == made
	world.lay_cable([cut] as Array[Vector2i])
	_run_colony(world, WORK_SECONDS)
	var relaid := smelter.made > made
	smelter.inputs = {"iron_ore": 10}
	var battery := world.place_building("battery", at.call(burner.size.x, 1))
	burner.fuel = {}
	burner._left = 0.0
	battery.set("charge", 2.0)
	_run_colony(world, WORK_SECONDS)
	var drained: bool = battery.get("charge") == 0.0 and smelter.status_state() == Building.State.NO_POWER
	made = smelter.made
	burner.deliver("coal", 5)
	_run_colony(world, WORK_SECONDS)
	check(unlinked and relaid and drained and float(battery.get("charge")) > 0.0 and smelter.made > made,
		"it goes on after its cable is cut and laid again, and after an empty battery charges again (%s)" % [[unlinked, relaid, drained]])

	# One of every building that uses power, on a second cable. Placement rules don't matter to power.
	for b: Building in world.buildings.values():
		if Rect2i(block, POLE_BLOCK).has_point(b.cell):
			world.remove_building(b.cell)
	var burners: Array[BurnerGen] = []
	for i in BURNERS:
		burners.append(world.place_building("burner_gen", at.call(i * 2, SPINE + 1)) as BurnerGen)
	for x in POLE_BLOCK.x:
		world.place_building(Buildings.CABLE, at.call(x, SPINE))
	var users: Array[Building] = []
	var iron: Dictionary = world.gen.deposits.values().filter(func(d: Dictionary) -> bool: return d.type == "iron")[0]
	var x := 0
	var under := BURNERS * 2  # x of the next building below the cable
	for id: String in ["smelter", "refinery", "fabricator", "grow_dome", "drill_mk3", "vein_extractor", "shore_pump", "drone_hub", "habitat", "signal_spire"]:
		var size := Buildings.size_of(id, 0)
		var below := x + size.x > POLE_BLOCK.x
		var spot: Vector2i = at.call(under, SPINE + 1) if below else at.call(x, SPINE - size.y)
		if below:
			under += size.x
		else:
			x += size.x
		if id == "drill_mk3":
			world.gen.deposits[spot] = iron.duplicate()
		var b := world.place_building(id, spot)
		users.append(b)
		if b is VeinExtractor:
			(b as VeinExtractor).ore = "iron"  # off a vein zone it has no ore
		if b is Machine:
			var takes: Dictionary = Recipes.RECIPES[(b as Machine).recipe]["in"]
			for item: String in takes:
				(b as Machine).inputs[item] = int(takes[item]) * 40
		if b is SignalSpire:
			(b as SignalSpire).from_save({"delivered": SignalSpire.NEEDS})
	var hub: Building = users.filter(func(b: Building) -> bool: return b is DroneHub)[0]
	var crate := world.place_building("crate", _spot_near(world, "crate", hub.cell))  # where the drones take the ore
	var tested: Array = users.map(func(b: Building) -> Script: return b.get_script())
	var untested: Array = Buildings.DEFS.keys().filter(func(id: String) -> bool:
		return Buildings.def(id).get("power", 0) > 0 and not load(Buildings.def(id).script) in tested)
	for gen in burners:
		gen.deliver("coal", 5)
	_run_colony(world, WORK_SECONDS)
	for gen in burners:
		gen.fuel = {}
		gen._left = 0.0
	_run_colony(world, STEP)
	var before := users.map(func(b: Building) -> String: return _work_of(b, crate))
	_run_colony(world, WORK_SECONDS)
	var during := users.map(func(b: Building) -> String: return _work_of(b, crate))
	var lit := users.filter(func(b: Building) -> bool: return b.power_ratio() > 0.0)
	for gen in burners:
		gen.deliver("coal", 5)
	_run_colony(world, WORK_SECONDS)
	var stuck: Array[String] = []
	for i in users.size():
		if _work_of(users[i], crate) == during[i]:
			stuck.append(users[i].id)
	check(untested.is_empty() and lit.is_empty() and before == during and stuck.is_empty(),
		"every other building that uses power stops in a cut and goes on after it (stuck: %s, untested: %s)" % [stuck, untested])
	GameSettings.adjacent_handoff = handoff
	GameClock.set_speed_index(0)
	await _free_run(main)


## Runs the grid, every building and every drone for `seconds` of game time, as their frames do.
func _run_colony(world: World, seconds: float) -> void:
	for _i in ceili(seconds / STEP):
		world.power.update(world.buildings.values(), STEP)
		for b: Building in world.buildings.values():
			b._step(STEP)
			if b is DroneHub:
				for drone: Drone in (b as DroneHub).drones:
					drone._process(STEP)


## Everything that moves while `b` works. A habitat makes nothing, so for it that is its power.
func _work_of(b: Building, crate: Building) -> String:
	if b is Machine:
		return str([(b as Machine).made, (b as Machine).progress])
	if b is SignalSpire:
		return str((b as SignalSpire).charge)
	if b is DroneHub:
		return str([crate.storage.to_save(), (b as DroneHub).drones.map(func(d: Drone) -> Vector2: return d.global_position)])
	if b is Habitat:
		return str(b.power_ratio())
	return str([b.storage.to_save(), b.get("_timer")])

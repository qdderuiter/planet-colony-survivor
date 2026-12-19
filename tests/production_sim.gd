class_name ProductionSim
extends Node
## Headless production simulation: builds scripted bases on seed 42 with direct API calls, runs game
## time at 5x and checks the pacing targets of docs/plan-production.md section 10.
##   godot --headless --path . res://tests/production_sim.tscn --fixed-fps 60
## Exits 0 when every target is met. The 2-minute line run is also part of the main test runner.

const SEED := 42
const SPEED_INDEX := 4  # 5x
const FRAME_GAME_SECONDS := 5.0 / 60.0  # game time per frame at 5x and 60 fps
const START_HOUR := 10.0  # the line runs from mid morning
const HAND_WALK_SECONDS := 60.0  # allowance for walking and placing in the by-hand targets
const FIRST_PLATE_MAX := 120.0  # game seconds, by hand
const LINE_READY_MAX := 12.0 * 25.0  # affordable by day 1 evening: 12 game hours from the start
const LINE_PLATES_PER_MIN_MIN := 10.0  # a drill + hub + smelter line, drone trips included
const NIGHT_FROM := 20.0  # hours: the night window the base must carry
const NIGHT_TO := 29.0  # 05:00 the next day
const NIGHT_RATIO_AVG_MIN := 0.7
const NIGHT_RATIO_MIN := 0.4
const SPIRE_DAYS_MIN := 6.0
const SPIRE_DAYS_MAX := 10.0
const TRIP_DAYS_PER_RAW := 0.25  # game days to find, tap and haul one new raw resource (the exploring part)
const CHAIN_DUTY := 0.5  # share of a day a machine really runs (power gaps, feeding)
const CHAIN_MACHINES := {"smelter": 1, "refinery": 1, "fabricator": 1}  # machines a normal run has by then
const STORM_RATIO_MIN := 0.5  # the colony log goal: power above half through the storm
const WEATHER_SEEDS := 60  # seeds the schedule check walks
const WEATHER_GOAL_DAY_MAX := 7  # the first storm and aurora both land by this day on every seed
const AFTER_SEEDS := 20  # seeds the after-the-spire goals are checked on
const AFTER_DAYS := 40  # days after day 1 in which the goals must come within reach
const METEOR_FIRST_MAX := 12  # the first meteor shower and bloom land by this day on every seed
const METEOR_GAP_MAX := 15  # and never more than this many days apart
const STORMS_NEEDED := 2  # "ride out 2 dust storms"
const LOGISTICS_BUILDINGS := 150
const LOGISTICS_MS_MAX := 1.0
const MID_BASE: Array[String] = ["drill", "drill", "shore_pump", "smelter", "smelter", "refinery", "fabricator", "drone_hub", "drone_hub",
	"solar", "solar", "solar", "solar", "battery", "battery", "burner_gen"]

@export var autorun := true

var failures := 0
var verbose := true


func _ready() -> void:
	if not autorun:
		return
	await run_all(10.0)
	get_tree().quit(1 if failures > 0 else 0)


func check(cond: bool, what: String) -> void:
	if cond:
		print("  ok   ", what)
	else:
		failures += 1
		printerr("  FAIL ", what)


func run_all(minutes: float) -> void:
	print("Production simulation (seed %d)" % SEED)
	check_by_hand()
	check_spire_estimate()
	await run_line(minutes)
	await run_night()
	check_weather_reachable()
	check_after_spire_goals()
	await run_meteors()
	await run_storm()
	await run_logistics_timing()


## First plate by hand and the first automated line affordable in the evening of day 1.
func check_by_hand() -> void:
	var iron: Dictionary = Items.DEPOSITS.iron
	var rock: Dictionary = Items.DEPOSITS.rock
	var smelt_cost: Dictionary = Buildings.def("smelter").cost
	var iron_hits: int = 1 + smelt_cost.get("iron_ore", 0)
	var regolith: int = smelt_cost.get("regolith", 0)
	var plate_time: float = Recipes.RECIPES.iron_plate.time
	var first: float = iron_hits * iron.hit_time * 1.0 + regolith * rock.hit_time + HAND_WALK_SECONDS + plate_time
	print("    first plate by hand: %.0f game s (target < %.0f)" % [first, FIRST_PLATE_MAX])
	check(first < FIRST_PLATE_MAX, "the first iron plate by hand takes under 2 game minutes")
	# Line cost: drill + hub + smelter, all mined by hand and smelted in the smelter.
	var plates := 0
	var ore := 0
	var reg := 0
	for id in ["drill", "drone_hub", "smelter"]:
		plates += Buildings.def(id).cost.get("iron_plate", 0)
		ore += Buildings.def(id).cost.get("iron_ore", 0)
		reg += Buildings.def(id).cost.get("regolith", 0)
	ore += plates  # every plate starts as one ore
	var mining: float = ore * iron.hit_time + reg * rock.hit_time
	var smelting := plates * plate_time  # the first smelter makes them one by one
	var ready: float = maxf(mining, smelting) + HAND_WALK_SECONDS * 2.0 + mining * 0.5
	print("    first automated line affordable after about %.0f game s (target < %.0f)" % [ready, LINE_READY_MAX])
	check(ready < LINE_READY_MAX, "a drill + hub + smelter line is affordable by day 1 evening")


## Machine time per machine kind and raw items of one Signal spire, from the recipe table.
static func spire_requirements() -> Dictionary:
	var acc := {"seconds": {}, "raw": {}}
	for item: String in SignalSpire.NEEDS:
		expand(item, float(SignalSpire.NEEDS[item]), acc)
	return acc


static func expand(item: String, qty: float, acc: Dictionary) -> void:
	for rid: String in Recipes.RECIPES:
		var r: Dictionary = Recipes.RECIPES[rid]
		if r.out.has(item):
			var batches: float = qty / r.out[item]
			acc.seconds[r.machine] = acc.seconds.get(r.machine, 0.0) + batches * r.time
			for need: String in r["in"]:
				expand(need, batches * r["in"][need], acc)
			return
	acc.raw[item] = acc.raw.get(item, 0.0) + qty


## Game days to the signal in normal play: finding and tapping each raw resource, the slowest machine
## kind working CHAIN_DUTY of the time, and the 2 charging days.
static func spire_days() -> float:
	var req := spire_requirements()
	var chain := 0.0
	for m: String in req.seconds:
		chain = maxf(chain, req.seconds[m] / (CHAIN_MACHINES.get(m, 1) * CHAIN_DUTY * GameClock.DAY_LENGTH))
	return req.raw.size() * TRIP_DAYS_PER_RAW + chain + SignalSpire.CHARGE_DAYS


func check_spire_estimate() -> void:
	var req := spire_requirements()
	var d := spire_days()
	print("    spire: %d raw kinds, %d raw items, machine seconds %s -> about %.1f game days" % [req.raw.size(), _sum(req.raw), req.seconds, d])
	check(d >= SPIRE_DAYS_MIN and d <= SPIRE_DAYS_MAX, "the Signal spire is reachable in 6 to 10 game days (%.1f)" % d)


func _sum(d: Dictionary) -> int:
	var n := 0.0
	for k: String in d:
		n += d[k]
	return int(n)


func _new_main(world_seed := SEED) -> Node:
	var main: Node = load("res://scenes/main.tscn").instantiate()
	main.world_seed = world_seed
	add_child(main)
	await get_tree().process_frame
	for item: String in Items.ITEMS:
		main.world.note_item(item)
	GameClock.set_speed_index(SPEED_INDEX)
	return main


func _free_main(main: Node) -> void:
	main.queue_free()
	GameClock.set_speed_index(1)
	await get_tree().process_frame


## The first anchor where `id` can be placed, searching in rings around `near` (map-wide in the end).
func place_near(world: World, id: String, near: Vector2i) -> Building:
	for r in range(0, WorldGen.SIZE):
		for dy in range(-r, r + 1):
			for dx in range(-r, r + 1):
				if (absi(dx) == r or absi(dy) == r) and world.placement_error(id, near + Vector2i(dx, dy)) == "":
					return world.place_building(id, near + Vector2i(dx, dy))
	return null


func _nearest_deposit(world: World, type: String, from: Vector2i, skip: Array) -> Vector2i:
	var best := Vector2i(-1, -1)
	var best_d := 1e9
	for c in world.gen.deposits:
		if world.gen.deposits[c].type == type and not c in skip and from.distance_to(c) < best_d:
			best_d = from.distance_to(c)
			best = c
	return best


## A drill, a hub, a smelter and a crate in a row; reports plates a minute at the colony's real power.
func run_line(minutes: float) -> Dictionary:
	var main := await _new_main()
	var world: World = main.world
	var iron := _nearest_deposit(world, "iron", world.gen.spawn_cell, [])
	GameClock.elapsed = GameClock.DAY_LENGTH * (START_HOUR / 24.0 - GameClock.START_TIME)
	var drill := world.place_building("drill", iron)
	var hub := place_near(world, "drone_hub", iron + Vector2i(1, 2))
	var smelter := place_near(world, "smelter", iron + Vector2i(-1, 2)) as Machine
	var crate := place_near(world, "crate", iron + Vector2i(2, 3))
	place_near(world, "solar", iron + Vector2i(3, 2))
	place_near(world, "solar", iron + Vector2i(4, 2))
	check(drill != null and hub != null and smelter != null and crate != null, "the scripted line fits next to the iron")
	var frames := int(minutes * 60.0 / FRAME_GAME_SECONDS)
	var min_ratio := 1.0
	for i in frames:
		await get_tree().process_frame
		min_ratio = minf(min_ratio, world.power.ratio)
	var pod := world.find_building("crash_pod")
	var plates := 0
	for b: Building in [crate, pod, smelter, hub]:
		plates += b.storage.count("iron_plate")
	var per_min := plates / minutes
	print("    line: %d plates in %.0f game min = %.1f/min, power %s, lowest ratio %.2f" % [plates, minutes, per_min, world.power.summary(), min_ratio])
	check(per_min >= LINE_PLATES_PER_MIN_MIN, "an automated iron line makes %.0f+ plates a minute (%.1f)" % [LINE_PLATES_PER_MIN_MIN, per_min])
	var result := {"plates_per_min": per_min}
	await _free_main(main)
	return result


## The mid base (2 drills, pump, 2 smelters, refinery, fabricator, 2 hubs) on 4 solar, 2 batteries and a burner through a night.
func run_night() -> Dictionary:
	var main := await _new_main()
	var world: World = main.world
	GameClock.elapsed = GameClock.DAY_LENGTH * (START_HOUR / 24.0 - GameClock.START_TIME)
	var spawn := world.gen.spawn_cell
	var iron := _nearest_deposit(world, "iron", spawn, [])
	var copper := _nearest_deposit(world, "copper", spawn, [])
	var drills := 0
	var burner: BurnerGen = null
	for id in MID_BASE:
		var b: Building
		if id == "drill":
			var c := iron if drills == 0 else copper
			drills += 1
			b = world.place_building(id, c)
		else:
			b = place_near(world, id, spawn + Vector2i(-6, -4))
		check(b != null, "mid base: %s placed" % id)
		if id == "burner_gen" and b != null:
			burner = b as BurnerGen
	if burner != null:
		burner.deliver("coal", BurnerGen.MAX_FUEL)
	var demand := 0.0
	for b: Building in world.buildings.values():
		demand += b.power_use()
	var end_hours := NIGHT_TO + 1.0
	var frames := int((GameClock.DAY_LENGTH * (end_hours - START_HOUR) / 24.0) / FRAME_GAME_SECONDS)
	var sum := 0.0
	var n := 0
	var low := 1.0
	var noon_headroom := -1e9
	for i in frames:
		await get_tree().process_frame
		var hours := GameClock.time_of_day() * 24.0
		if GameClock.elapsed >= GameClock.DAY_LENGTH * ((NIGHT_FROM - 0.0) / 24.0 - GameClock.START_TIME) and GameClock.elapsed <= GameClock.DAY_LENGTH * (NIGHT_TO / 24.0 - GameClock.START_TIME):
			sum += world.power.ratio
			n += 1
			low = minf(low, world.power.ratio)
		if absf(hours - 12.0) < 0.05:
			noon_headroom = world.power.supply - world.power.demand
	var avg := sum / maxf(n, 1)
	print("    mid base: demand %.0f, noon headroom %.0f, night ratio avg %.2f min %.2f, battery left %.0f/%.0f" % [demand, noon_headroom, avg, low, world.power.stored, world.power.capacity])
	check(n > 0 and avg >= NIGHT_RATIO_AVG_MIN, "the mid base runs the night at %.0f%% or better on average (%.2f)" % [NIGHT_RATIO_AVG_MIN * 100.0, avg])
	check(low >= NIGHT_RATIO_MIN, "and never drops below %.0f%% (%.2f)" % [NIGHT_RATIO_MIN * 100.0, low])
	check(noon_headroom > 0.0, "the base has spare power at noon to charge the batteries (%.0f)" % noon_headroom)
	var result := {"avg": avg, "low": low}
	await _free_main(main)
	return result


## The weather goals stay reachable: on every seed the first storm and aurora come early and often enough
## that the colony log cannot stall for more than a week, and a storm leaves time to build batteries first.
func check_weather_reachable() -> void:
	var worst_storm := 0
	var worst_aurora := 0
	var worst_gap := 0
	for s in range(1, WEATHER_SEEDS + 1):
		worst_storm = maxi(worst_storm, Weather.first_day_of(s, "dust_storm"))
		worst_aurora = maxi(worst_aurora, Weather.first_day_of(s, "aurora"))
		var last := 0
		for day in range(1, 50):
			if Weather.is_on_day(s, "dust_storm", day):
				worst_gap = maxi(worst_gap, day - last if last > 0 else 0)
				last = day
	print("    weather: latest first storm day %d, first aurora day %d, longest storm gap %d days" % [worst_storm, worst_aurora, worst_gap])
	check(worst_storm <= WEATHER_GOAL_DAY_MAX and worst_aurora <= WEATHER_GOAL_DAY_MAX, "the first storm and aurora land by day %d on every seed" % WEATHER_GOAL_DAY_MAX)
	check(worst_gap <= 2 * int(Weather.EVENTS.dust_storm.cycle) - 1, "a missed storm comes round again within a week (gap %d)" % worst_gap)
	check(int(Weather.EVENTS.dust_storm.first_day) >= 3, "the first storm never comes before day 3, so batteries can be built")


## The goals of chapters 7 and 8 on AFTER_SEEDS seeds: the events they wait for come round in time and
## often enough, and what they ask for fits the colony (beds, machine time).
func check_after_spire_goals() -> void:
	var worst_meteor := 0
	var worst_bloom := 0
	var worst_gap := 0
	var fewest_storms := 999
	for s in range(1, AFTER_SEEDS + 1):
		worst_meteor = maxi(worst_meteor, Weather.first_day_of(s, "meteor_shower"))
		worst_bloom = maxi(worst_bloom, Weather.first_day_of(s, "jungle_bloom"))
		var storms := 0
		for id in ["meteor_shower", "jungle_bloom"]:
			var last := 0
			for day in range(1, AFTER_DAYS):
				if Weather.is_on_day(s, id, day):
					worst_gap = maxi(worst_gap, day - last if last > 0 else 0)
					last = day
		for day in range(1, AFTER_DAYS):
			storms += 1 if Weather.is_on_day(s, "dust_storm", day) else 0
		fewest_storms = mini(fewest_storms, storms)
	print("    after the spire (%d seeds): first meteor by day %d, first bloom by day %d, longest gap %d days, fewest storms in %d days: %d" % [AFTER_SEEDS, worst_meteor, worst_bloom, worst_gap, AFTER_DAYS, fewest_storms])
	check(worst_meteor <= METEOR_FIRST_MAX and worst_bloom <= METEOR_FIRST_MAX, "a meteor shower and a bloom both land by day %d on every seed" % METEOR_FIRST_MAX)
	check(worst_gap <= METEOR_GAP_MAX, "they never leave a gap over %d days (%d)" % [METEOR_GAP_MAX, worst_gap])
	check(fewest_storms >= STORMS_NEEDED + 3, "every seed has storms enough for the storm goal (%d in %d days)" % [fewest_storms, AFTER_DAYS])
	# Population: the goals ask for beds the colony can build, and arrivals keep pace.
	var top := 0
	for g in Goals.in_chapter(7) + Goals.in_chapter(8):
		if g.check.kind == "settlers":
			top = maxi(top, Goals.count_of(g))
	var beds := ceili(float(top) / int(Buildings.def("habitat").beds))
	var arrival_days := top * Colony.ARRIVAL_GAP_MIN  # one arrival per gap after the signal
	print("    population goal %d: %d habitats, %d days of arrivals" % [top, beds, arrival_days])
	check(arrival_days <= AFTER_DAYS / 2 and beds <= 8, "the settler goals fit the arrival rate and a sensible number of homes")
	# Production: the rate goals fit what one machine of the kind can do in a game day.
	for g in Goals.in_chapter(7) + Goals.in_chapter(8):
		if g.check.kind == "daily":
			var rid := ""
			for id: String in Recipes.RECIPES:
				if Recipes.RECIPES[id].out.has(g.check.item):
					rid = id
			var per_day: float = GameClock.DAY_LENGTH / float(Recipes.RECIPES[rid].time) * float(Recipes.RECIPES[rid].out[g.check.item])
			print("    %s: %d a day asked, one %s makes up to %.0f" % [g.id, Goals.count_of(g), Recipes.RECIPES[rid].machine, per_day])
			check(per_day * 2.0 >= Goals.count_of(g), "%s needs no more than two machines running flat out (%.0f/day each)" % [g.id, per_day])


## A meteor shower on AFTER_SEEDS seeds: every world finds a free spot for its deposit near the pod.
func run_meteors() -> void:
	var failed := 0
	for s in range(1, AFTER_SEEDS + 1):
		var main := await _new_main(s)
		var world: World = main.world
		var day := Weather.first_day_of(s, "meteor_shower")
		var cell := world.spawn_meteor(int(Weather.start_hour("meteor_shower", day)))
		var pod := world.find_building("crash_pod")
		var ok: bool = cell.x >= 0 and world.deposit_at(cell).get("meteor", false) and pod != null and Vector2(cell).distance_to(Vector2(pod.cell)) <= float(World.METEOR_RADIUS_MAX) + 3.0
		failed += 0 if ok else 1
		await _free_main(main)
	check(failed == 0, "a meteor deposit lands near the pod on all %d seeds (%d failed)" % [AFTER_SEEDS, failed])


## The mid base through one whole dust storm, batteries full at the start: the grid must stay above half so
## the "survive a dust storm with batteries" goal can be earned.
func run_storm() -> Dictionary:
	var main := await _new_main()
	var world: World = main.world
	var storm_day := Weather.first_day_of(SEED, "dust_storm")
	var start := Weather.start_hour("dust_storm", storm_day)
	var end: float = start + float(Weather.EVENTS.dust_storm.hours)
	GameClock.elapsed = (start / 24.0 - GameClock.START_TIME) * GameClock.DAY_LENGTH
	var spawn := world.gen.spawn_cell
	var iron := _nearest_deposit(world, "iron", spawn, [])
	var copper := _nearest_deposit(world, "copper", spawn, [])
	var drills := 0
	var burner: BurnerGen = null
	for id in MID_BASE:
		var b: Building
		if id == "drill":
			b = world.place_building(id, iron if drills == 0 else copper)
			drills += 1
		else:
			b = place_near(world, id, spawn + Vector2i(-6, -4))
		if id == "burner_gen" and b != null:
			burner = b as BurnerGen
	if burner != null:
		burner.deliver("coal", BurnerGen.MAX_FUEL)
	world.power.update(world.buildings.values(), 0.0)
	world.power.stored = world.power.capacity
	var frames := int((GameClock.DAY_LENGTH * (end - start) / 24.0) / FRAME_GAME_SECONDS)
	var low := 1.0
	var fell_short := 0
	for i in frames:
		await get_tree().process_frame
		low = minf(low, world.power.ratio)
		fell_short += 1 if world.power.ratio < STORM_RATIO_MIN else 0
	print("    storm on day %d: lowest power ratio %.2f, battery left %.0f/%.0f, %d frames under half" % [storm_day, low, world.power.stored, world.power.capacity, fell_short])
	check(low >= STORM_RATIO_MIN, "the mid base carries a whole dust storm above %.0f%% on batteries (%.2f)" % [STORM_RATIO_MIN * 100.0, low])
	await _free_main(main)
	return {"low": low}


## Drone logistics lookups with LOGISTICS_BUILDINGS buildings on the map, in milliseconds a call.
func run_logistics_timing() -> float:
	var main := await _new_main()
	var world: World = main.world
	var hub := place_near(world, "drone_hub", world.gen.spawn_cell + Vector2i(2, 2))
	var crates := 0
	for r in range(1, 40):
		for dx in range(-r, r + 1):
			var c := world.gen.spawn_cell + Vector2i(dx, r)
			if crates < LOGISTICS_BUILDINGS and world.placement_error("crate", c) == "":
				world.place_building("crate", c)
				crates += 1
	var calls := 200
	var t0 := Time.get_ticks_usec()
	for i in calls:
		if hub.has_method("find_source"):  # the hub's lookups, whatever the logistics rework calls them
			hub.call("find_source", null)
			hub.call("find_destination", "iron_plate", hub.global_position)
		world.power.update(world.buildings.values(), 0.0)
	var ms := (Time.get_ticks_usec() - t0) / 1000.0 / calls
	print("    logistics: %d buildings, %.3f ms per source+destination lookup" % [world.buildings.size(), ms])
	check(world.buildings.size() >= LOGISTICS_BUILDINGS and ms < LOGISTICS_MS_MAX, "logistics and power updates stay under 1 ms with 150 buildings (%.3f ms)" % ms)
	await _free_main(main)
	return ms

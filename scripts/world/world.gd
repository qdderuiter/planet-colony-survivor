class_name World
extends Node2D
## Builds the map from WorldGen data and answers questions about it
## (what is at this cell, mine this deposit, can I collect water here).
## This is game logic only (it lives in the hidden 2D Logic layer); TerrainView and StopgapViews draw it in 3D.

## One hit on a deposit dropped `item_id` (the colony log counts what the players gather).
signal deposit_mined(cell: Vector2i, item_id: String)
## A player picked up `count` of `item_id` (drives the pickup chime and floating "+N Item" numbers).
signal item_picked_up(player: Player, item_id: String, count: int)
signal deposit_depleted(cell: Vector2i)
## A deposit was put back or changed by loading a save.
signal deposit_restored(cell: Vector2i)
signal building_placed(b: Building)
signal building_removed(b: Building)
signal building_upgrading(b: Building)  # about to grow: it still has its old id and footprint
signal building_upgraded(b: Building)
signal item_seen(item: String)
## A species was caught for the first time (hook for a field journal).
signal fish_discovered(item: String)
## A wild plant was picked by hand (hook for a field journal).
signal plant_foraged(item: String)
## A machine finished a batch: `n` of `item` went to its output.
signal item_made(item: String, n: int)
## Something happened that the colony log may be waiting for (see GoalTracker.note).
signal goal_event(event: String, n: int)
## A weather event (see Weather.EVENTS) began or ran its course.
signal weather_started(id: String)
signal weather_ended(id: String)
## A colony log goal was finished (not while an old save is loaded).
signal goal_finished
## A deposit was pinged by a scan. Hook for the scanner pulse (#223) to emit.
signal scanned(cell: Vector2i)

const TILE := 64
const WATER_SOURCE := 0
const SAVE_VERSION := 5  # format of `snapshot` (1 had no deposits and pickups, 2 no weather tally, 3 no meteor deposits, 4 one shared power grid); older versions still load
const METEOR_TYPES: Array[String] = ["crystal", "gold", "uranium"]  # the rare minerals a meteor can leave
const GIFT_SPREAD := 28.0  # px between gifted pickups that did not fit in the pod
const METEOR_RADIUS_MIN := 5  # cells from the colony centre
const METEOR_RADIUS_MAX := 9
const METEOR_TRIES := 60  # random spots tried before scanning the rings
const NEIGHBOURS: Array[Vector2i] = [Vector2i.LEFT, Vector2i.RIGHT, Vector2i.UP, Vector2i.DOWN]
## Deposits and trees are Blender renders (tools/blender/resource_sprites.py),
## drawn at the colonist's scale. Trees: render pixels x 0.4 = world pixels.
## Deposits are rendered at 2x for surface detail: render pixels x 0.2.
const RES_SCALE := 0.4
const RES_TILE := 160  # TILE / RES_SCALE
const DEPOSIT_SCALE := 0.2
const DEPOSIT_TILE := 320  # TILE / DEPOSIT_SCALE
const DEPOSIT_SHEET := preload("res://assets/resources/deposits.png")
const TREE_SHEET := preload("res://assets/resources/trees.png")
const DEPOSIT_CELL := Vector2i(448, 512)
const DEPOSIT_ANCHOR := Vector2i(224, 392)  # ground point under the deposit, in its cell
const TREE_CELL := Vector2i(448, 640)
const TREE_ANCHOR := Vector2i(224, 560)
const GROUND_DROP := 20  # tree render px the ground point sits below the cell centre
const DEPOSIT_GROUND_DROP := 40  # same for deposit render px (2x)
## Sub-cell offsets in world px, indexed by a deposit's `jitter`, so sprites never line up on the grid.
const JITTERS: Array[Vector2] = [Vector2(0, 0), Vector2(9, -4), Vector2(-10, 3), Vector2(5, 7),
	Vector2(-6, -7), Vector2(11, 5), Vector2(-3, 8), Vector2(7, -8)]
const RESOURCE_SHADER := preload("res://scripts/world/resource_sprite.gdshader")

@export var objects_parent: Node2D  # y-sorted node shared with players

var gen: WorldGen
var terrain: TileMapLayer
var terrain_view: TerrainView
var deposit_layer: TileMapLayer
var tree_layer: TileMapLayer
var _deposit_source_id := 0
var _tree_source_id := 1
var buildings := {}  # anchor Vector2i -> Building (each building once)
var _occupied := {}  # every covered Vector2i -> Building
var _pristine := {}  # Vector2i -> deposit dictionary as generated, to tell what a save changed
var restore_count := 0  # how many times a save was loaded into this world
var _drilled := {}  # Vector2i -> the deposit dictionary a building replaced, restored on removal
var _variant_rank := {}  # type -> sheet rows ordered small, medium, big (by sprite area)
var power := PowerGrid.new()
var weather_seen := {}  # event id -> how many times it ran its course (saved)
var _weather_active: Array[String] = []
var _rain_hour := -1  # last whole game hour whose rain has been delivered; -1 = not looked yet
var _meteors := {}  # cell -> true for the meteor deposits that fell this run (saved)
var colony := Colony.new()
var logistics := Logistics.new()
var forage := Forage.new()  # wild plants to pick by hand
var stats: Stats  # production and power statistics, set by main.gd (saved with the snapshot)
var goals: GoalTracker  # the colony log, set by main.gd (saved with the snapshot)
var caught_fish := {}  # fish item -> true, once caught (saved; the journal's fish entries)
var prospected := {}  # cell -> deposit type, the deposits prospectors have marked
var seen_items := {}  # item -> true, once the colony has held or made it (unlocks recipes and buildings)


func build(p_gen: WorldGen) -> void:
	gen = p_gen
	Weather.world_seed = gen.seed_value
	colony.setup(self)
	_build_water_collision()
	terrain_view = TerrainView.new()  # a Node3D: the 3D scene (main.gd) adds it
	terrain_view.setup(gen)

	_variant_rank.clear()
	for type in Items.DEPOSITS:
		var tree := Items.is_tree(type)
		_variant_rank[type] = _rank_variants(TREE_SHEET if tree else DEPOSIT_SHEET, \
			TREE_CELL if tree else DEPOSIT_CELL, (Items.TREE_SHEET if tree else Items.DEPOSIT_SHEET).find(type))

	deposit_layer = _make_resource_layer("Deposits", DEPOSIT_SCALE, _make_deposit_tileset(), true)
	tree_layer = _make_resource_layer("Trees", RES_SCALE, _make_tree_tileset(), false)

	for c in gen.deposits:
		_set_deposit_tile(c)
	_pristine = gen.deposits.duplicate(true)
	forage.setup(self)


func _exit_tree() -> void:
	if terrain_view != null and terrain_view.get_parent() == null:
		terrain_view.free()


func cell_of(world_pos: Vector2) -> Vector2i:
	return terrain.local_to_map(terrain.to_local(world_pos))


func center_of(cell: Vector2i) -> Vector2:
	return terrain.to_global(terrain.map_to_local(cell))


## Everything a 3D view needs to draw the deposit or tree at `cell` as a sprite (stop-gap until the models):
## the sheet texture, the cell's region in it, the ground point in that region, the world px per sheet px
## and how far (sheet px) that ground point sits below the cell centre. Empty if nothing is there.
func sprite_info(cell: Vector2i) -> Dictionary:
	var d: Dictionary = gen.deposits.get(cell, {})
	if d.is_empty():
		return {}
	var tree := Items.is_tree(d.type)
	var size := TREE_CELL if tree else DEPOSIT_CELL
	var col := (Items.TREE_SHEET if tree else Items.DEPOSIT_SHEET).find(d.type)
	var row := _variant_for(d.type, cell, d.size)
	return {
		"texture": TREE_SHEET if tree else DEPOSIT_SHEET,
		"region": Rect2(col * size.x, row * size.y, size.x, size.y),
		"anchor": Vector2(TREE_ANCHOR if tree else DEPOSIT_ANCHOR),
		"scale": RES_SCALE if tree else DEPOSIT_SCALE,
		"drop": GROUND_DROP if tree else DEPOSIT_GROUND_DROP,
		"jitter": JITTERS[d.jitter],
	}


func map_rect() -> Rect2:
	return Rect2(global_position, Vector2.ONE * WorldGen.SIZE * TILE)


func deposit_at(cell: Vector2i) -> Dictionary:
	return gen.deposits.get(cell, {})


func is_water(cell: Vector2i) -> bool:
	return gen.is_water(cell)


## Water with land on at least one of its four sides: the only cells a fishing line can be cast into.
func is_water_edge(cell: Vector2i) -> bool:
	return gen.in_bounds(cell) and gen.is_water(cell) \
		and NEIGHBOURS.any(func(d: Vector2i) -> bool: return not gen.is_water(cell + d))


## Records a catch; only the first of each species is announced.
func discover_fish(item: String) -> void:
	if not caught_fish.has(item):
		caught_fish[item] = true
		fish_discovered.emit(item)


## Name tag of the deposit at `cell`, e.g. "Iron deposit (rich)". Trees have no purity.
func deposit_label(cell: Vector2i) -> String:
	var type: String = gen.deposits[cell].type
	if Items.is_tree(type):
		return Items.deposit_name(type)
	return "%s (%s)" % [Items.deposit_name(type), gen.purity_at(cell)]


## One hit on a deposit. Returns the item it drops, or "" if nothing is there.
func hit_deposit(cell: Vector2i) -> String:
	var d: Dictionary = gen.deposits.get(cell, {})
	if d.is_empty():
		return ""
	var item: String = Items.DEPOSITS[d.type].item
	d.hits -= 1
	deposit_mined.emit(cell, item)
	if d.hits <= 0:
		gen.deposits.erase(cell)
		_erase_resource(cell)
		terrain_view.update_deposit(cell)
		if d.get("meteor", false):
			goal_event.emit("meteor_mined", 1)
		deposit_depleted.emit(cell)
	return item


func _process(delta: float) -> void:
	power.update(buildings.values(), GameClock.scaled(delta))
	colony.update()
	forage.update()
	_track_weather()
	_track_rain()
	if terrain_view:
		var light := GameClock.daylight()
		terrain_view.set_daylight(light)


## Gifts ({item: count}, goal rewards and festival treats) go into the crash pod, or onto the ground beside it when it is full.
func give_items(items: Dictionary) -> void:
	var pod := find_building("crash_pod")
	for item: String in items:
		var left: int = items[item]
		if pod != null and pod.storage != null:
			left = pod.storage.add(item, left)
		for i in left:
			var p := preload("res://scripts/world/pickup.gd").new()
			p.item_id = item
			var parent := objects_parent if objects_parent else self
			parent.add_child(p)
			var base := pod.global_position + Vector2(0, TILE) if pod != null else Vector2.ZERO
			p.global_position = base + Vector2((i % 5 - 2) * GIFT_SPREAD, 0)
			p.settle()


## Tells the colony log when a weather event starts or ends, and tallies the ones that ended.
func _track_weather() -> void:
	var now := Weather.active_now()
	for id in _weather_active:
		if not id in now:
			weather_seen[id] = int(weather_seen.get(id, 0)) + 1
			weather_ended.emit(id)
	for id in now:
		if not id in _weather_active:
			if id == "meteor_shower":
				spawn_meteor(int(Weather.event_start(Weather.world_seed, id, GameClock.absolute_hours())))
			weather_started.emit(id)
	_weather_active = now


## Once per game hour, rain tops up everything that takes water. Not saved: a load starts at its own hour.
func _track_rain() -> void:
	var hour := int(floorf(GameClock.absolute_hours()))
	if _rain_hour >= 0:
		var water := Weather.water_between(Weather.world_seed, _rain_hour, hour)
		if water > 0:
			for b: Building in buildings.values():
				b.rain_refill(water)
	_rain_hour = hour


## Picks the wild plant at `cell`. Returns the item it gives, or "" when there is nothing to pick.
func pick_plant(cell: Vector2i) -> String:
	var item := forage.pick(cell)
	if item != "":
		plant_foraged.emit(item)
	return item


## The whole run as JSON-safe data: seed, time, buildings, what the colony has seen, stored power,
## the settlers, changed deposits, loose pickups and the colony log. Zones and logistics jobs are rebuilt from the
## seed and the buildings, not saved.
func snapshot() -> Dictionary:
	var list: Array[Dictionary] = []
	for b: Building in buildings.values():
		list.append(b.to_save())
	var drops: Array[Dictionary] = []
	if is_inside_tree():
		for p in get_tree().get_nodes_in_group("pickups"):
			drops.append(p.to_save())
	return {"version": SAVE_VERSION, "seed": gen.seed_value, "elapsed": GameClock.elapsed, "buildings": list,
		"seen_items": seen_items.keys(), "power_stored": power.stored, "legacy_shared_grid": power.legacy_shared_grid, "colony": colony.to_save(),
		"purity": not gen.flat_purity,  # saves without this key are from before purity: all normal
		"deposits": _deposit_changes(), "pickups": drops, "goals": goals.to_save() if goals != null else {},
		"stats": stats.to_save() if stats != null else {},
		"weather": {"seen": weather_seen.duplicate(), "meteors": _meteor_list()},
		"caught_fish": caught_fish.keys(), "forage": forage.to_save(),
		"prospected": prospected.keys().map(func(c: Vector2i) -> Array: return [c.x, c.y, prospected[c]])}


## A meteor lands: a rare-mineral deposit on a free cell 5 to 9 cells from the colony centre (the crash pod).
## The spot and mineral follow from the world seed and `salt` (the event's start hour), so a run repeats.
## Returns the cell, or (-1, -1) when nothing fits.
func spawn_meteor(salt: int) -> Vector2i:
	var centre := gen.spawn_cell
	var pod := find_building("crash_pod")
	if pod != null:
		centre = pod.cell
	var rng := RandomNumberGenerator.new()
	rng.seed = gen.seed_value * 7919 + salt
	var type: String = METEOR_TYPES[rng.randi() % METEOR_TYPES.size()]
	var spot := Vector2i(-1, -1)
	for i in METEOR_TRIES:
		var r := rng.randf_range(METEOR_RADIUS_MIN, METEOR_RADIUS_MAX)
		var a := rng.randf() * TAU
		var c := centre + Vector2i(roundi(cos(a) * r), roundi(sin(a) * r))
		if _meteor_fits(c):
			spot = c
			break
	if spot.x < 0:  # crowded or watery: scan the rings in order
		for r in range(METEOR_RADIUS_MIN, WorldGen.SIZE):
			for dy in range(-r, r + 1):
				for dx in range(-r, r + 1):
					if spot.x < 0 and maxi(absi(dx), absi(dy)) == r and _meteor_fits(centre + Vector2i(dx, dy)):
						spot = centre + Vector2i(dx, dy)
			if spot.x >= 0:
				break
	if spot.x >= 0:
		_put_meteor(spot, type, Items.DEPOSITS[type].hits, rng.randi_range(0, WorldGen.JITTER_COUNT - 1))
	return spot


func _meteor_fits(c: Vector2i) -> bool:
	return gen.in_bounds(c) and not gen.is_water(c) and not gen.deposits.has(c) and not _occupied.has(c) and not _drilled.has(c)


## Puts one meteor deposit on `c` (a big, rare one) and tells the views.
func _put_meteor(c: Vector2i, type: String, hits: int, jitter: int) -> void:
	gen.deposits[c] = {"type": type, "hits": hits, "size": 2, "jitter": jitter, "meteor": true}
	gen.purity.erase(c)  # a meteor is normal, whatever was mined out here before
	_meteors[c] = true
	_set_deposit_tile(c)
	terrain_view.update_deposit(c)
	deposit_restored.emit(c)


## Meteor deposits that still stand, as [x, y, type, hits, jitter].
func _meteor_list() -> Array:
	var out := []
	for c: Vector2i in _meteors:
		var d: Dictionary = gen.deposits.get(c, {})
		if d.get("meteor", false):
			out.append([c.x, c.y, d.type, d.hits, d.jitter])
	return out


## Replaces the meteor deposits with the saved ones (old saves have none).
func _restore_meteors(list: Array) -> void:
	for c: Vector2i in _meteors.keys():
		if gen.deposits.get(c, {}).get("meteor", false):
			gen.deposits.erase(c)
			_erase_resource(c)
			terrain_view.update_deposit(c)
			deposit_restored.emit(c)
	_meteors.clear()
	for m: Array in list:
		var c := Vector2i(int(m[0]), int(m[1]))
		var type := str(m[2])
		if Items.DEPOSITS.has(type) and not gen.deposits.has(c) and not _occupied.has(c):
			_put_meteor(c, type, int(m[3]), int(m[4]))


## Deposits that differ from the generated map as [x, y, hits] (hits 0 = used up). A deposit under a
## building counts as it was when the building went on.
func _deposit_changes() -> Array:
	var changes := []
	for c: Vector2i in _pristine:
		var now: Dictionary = gen.deposits.get(c, _drilled.get(c, {}))
		var hits: int = now.get("hits", 0)
		if hits != _pristine[c].hits:
			changes.append([c.x, c.y, hits])
	return changes


## Rebuilds the run from `snapshot` data: removes every building, settler and pickup, then puts the
## saved deposits, buildings and pickups back. Version 1 data has no deposits or pickups and leaves them as they are.
func restore(d: Dictionary) -> void:
	restore_count += 1  # players' undo steps from before the load no longer apply
	if goals != null:
		goals.paused = true  # putting buildings back must not tick goals or pay rewards
	power.defer = true  # networks are worked out once, after every building is back
	gen.flat_purity = not bool(d.get("purity", false))
	for b: Building in buildings.values().duplicate():
		remove_building(b.cell)
	colony.from_save({})
	seen_items.clear()
	for item: String in d.get("seen_items", []):
		seen_items[item] = true
	caught_fish.clear()  # older saves have none
	for item: String in d.get("caught_fish", []):
		caught_fish[item] = true
	prospected.clear()  # older saves have none
	for p: Array in d.get("prospected", []):
		prospected[Vector2i(int(p[0]), int(p[1]))] = str(p[2])
	GameClock.elapsed = float(d.get("elapsed", 0.0))
	if d.has("deposits"):
		_restore_deposits(d.deposits)
	_restore_meteors(d.get("weather", {}).get("meteors", []))
	forage.from_save(d.get("forage", []))  # older saves have none: all plants are fresh
	for bd: Dictionary in d.get("buildings", []):
		if not Buildings.DEFS.has(str(bd.id)):  # a building removed from the game (the old oxygen generator)
			continue
		var b := place_building(bd.id, Vector2i(int(bd.cell[0]), int(bd.cell[1])), int(bd.rot))
		b.from_save(bd)
	power.defer = false
	power.legacy_shared_grid = bool(d.get("legacy_shared_grid", int(d.get("version", 1)) < 5))  # old saves keep one shared grid
	power.rebuild(buildings.values())
	if int(d.get("version", 1)) < 5:
		power.stored = float(d.get("power_stored", 0.0))
	weather_seen.clear()  # version 2 and older saves have no tally
	var saved_seen: Dictionary = d.get("weather", {}).get("seen", {})
	for id: String in saved_seen:
		if Weather.EVENTS.has(id):
			weather_seen[id] = int(saved_seen[id])
	_rain_hour = -1
	_weather_active = Weather.active_now()  # a save made mid-storm resumes it without a second start
	colony.from_save(d.get("colony", {}))
	if d.has("pickups"):
		_restore_pickups(d.pickups)
	if stats != null:
		stats.from_save(d.get("stats", {}))
	if goals != null:
		goals.paused = false
		goals.from_save(d.get("goals", {}))


## Sets every deposit to the generated map plus the saved `changes` ([x, y, hits] lists).
func _restore_deposits(changes: Array) -> void:
	var target := {}
	for ch: Array in changes:
		target[Vector2i(int(ch[0]), int(ch[1]))] = int(ch[2])
	for c: Vector2i in _pristine:
		var hits: int = target.get(c, _pristine[c].hits)
		var had := gen.deposits.has(c)
		if hits <= 0:
			if had:
				gen.deposits.erase(c)
				_erase_resource(c)
				terrain_view.update_deposit(c)
				deposit_restored.emit(c)
			continue
		if not had:
			gen.deposits[c] = _pristine[c].duplicate()
			_set_deposit_tile(c)
			terrain_view.update_deposit(c)
		gen.deposits[c].hits = hits
		if not had:
			deposit_restored.emit(c)


func _restore_pickups(list: Array) -> void:
	for p in get_tree().get_nodes_in_group("pickups"):
		p.queue_free()
		p.remove_from_group("pickups")
	var parent := objects_parent if objects_parent else self
	for pd: Dictionary in list:
		var p := preload("res://scripts/world/pickup.gd").new()
		p.item_id = str(pd.item)
		p.position = parent.to_local(Vector2(float(pd.x), float(pd.y)))
		parent.add_child(p)
		p.settle()


func find_building(id: String) -> Building:
	for b in buildings.values():
		if b.id == id:
			return b
	return null


## The building covering `cell` (any cell of its footprint), or null.
func building_at(cell: Vector2i) -> Building:
	return _occupied.get(cell)


## Returns "" if the building can go here, otherwise the reason it can't. `anchor` is the top-left cell.
func placement_error(id: String, anchor: Vector2i, rot := 0) -> String:
	var rule := Buildings.place_rule(id)
	var cells := Buildings.footprint(id, anchor, rot)
	for c in cells:
		if not gen.in_bounds(c) or gen.is_water(c):
			return "Can't build on water"
		if _occupied.has(c):
			return "Something is already here"
	if Buildings.is_unique(id) and find_building(id) != null:
		return "Only one spire"
	var limit := Buildings.max_of(id)
	if limit > 0 and buildings.values().filter(func(b: Building) -> bool: return b.id == id).size() >= limit:
		return "Only %d of these can stand" % limit
	if not Buildings.is_unlocked(id, seen_items):
		return Buildings.unlock_hint(id, seen_items)
	for c in cells:
		if rule == "deposit":
			if not gen.deposits.has(c):
				return "Place it on a deposit"
			if Items.is_tree(gen.deposits[c].type):
				return "Chop the tree instead"
		elif rule == "zone_vein":
			if gen.deposits.has(c) and Items.is_tree(gen.deposits[c].type):
				return "Chop the tree instead"  # other deposits are covered, not an obstacle
		elif gen.deposits.has(c):
			return "Clear the deposit first"
	if rule == "water_edge" and not cells.any(_touches_water):
		return "Needs water next to it"
	if rule == "zone_vein" and not _one_vein_zone(cells):
		return "Needs a vein zone"
	var size := Buildings.size_of(id, rot)
	var rect := Rect2(center_of(anchor) - Vector2.ONE * TILE / 2.0, Vector2(size) * TILE).grow(-2)
	for p in get_tree().get_nodes_in_group("players"):
		if rect.has_point(p.global_position):
			return "Step out of the way"
	return ""


## "" if `b` can grow into its `upgrade` tier, else why not. Only the cells it does not cover yet must be free.
func upgrade_error(b: Building) -> String:
	for c in Buildings.footprint(Buildings.upgrade_of(b.id).to, b.cell, b.rot):
		if _occupied.get(c) == b:
			continue
		if not gen.in_bounds(c) or gen.is_water(c):
			return "Can't build on water"
		if _occupied.has(c):
			return "Something is already here"
		if gen.deposits.has(c):
			return "Clear the deposit first"
		var rect := Rect2(center_of(c) - Vector2.ONE * TILE / 2.0, Vector2.ONE * TILE).grow(-2)
		for p in get_tree().get_nodes_in_group("players"):
			if rect.has_point(p.global_position):
				return "Step out of the way"
	return ""


## Grows `b` into its next tier in place (check `upgrade_error` and pay first). It stays the same node,
## so residents, pantry and contents are untouched.
func upgrade_building(b: Building) -> void:
	building_upgrading.emit(b)
	b.change_id(Buildings.upgrade_of(b.id).to)
	var centre := center_of(b.cell) + Vector2(b.size - Vector2i.ONE) * TILE / 2.0
	b.position = (objects_parent if objects_parent else self).to_local(centre)
	for c in b.cells():
		_occupied[c] = b
	power.rebuild(buildings.values())
	building_upgraded.emit(b)


## Marks an item as seen; recipes and buildings that need it unlock.
func note_item(item: String) -> void:
	if not seen_items.has(item):
		seen_items[item] = true
		item_seen.emit(item)


func _touches_water(c: Vector2i) -> bool:
	for d in NEIGHBOURS:
		if gen.is_water(c + d):
			return true
	return false


## Do all `cells` lie in the same vein zone?
func _one_vein_zone(cells: Array[Vector2i]) -> bool:
	var first := gen.zone_at(cells[0])
	if first.get("type", "") != "vein":
		return false
	return cells.all(func(c: Vector2i) -> bool: return gen.zone_at(c).get("id", -1) == first.id)


func place_building(id: String, anchor: Vector2i, rot := 0) -> Building:
	var b: Building = load(Buildings.def(id).script).new()
	var size := Buildings.size_of(id, rot)
	var centre := center_of(anchor) + Vector2(size - Vector2i.ONE) * TILE / 2.0
	b.position = (objects_parent if objects_parent else self).to_local(centre)
	if Buildings.place_rule(id) == "deposit":
		b.set("deposit_type", gen.deposits[anchor].type)
		_drilled[anchor] = gen.deposits[anchor].duplicate()
		gen.deposits.erase(anchor)
		_erase_resource(anchor)
		terrain_view.update_deposit(anchor)
	elif Buildings.place_rule(id) == "zone_vein":  # an extractor covers deposits under it
		for c in Buildings.footprint(id, anchor, rot):
			if gen.deposits.has(c):
				_drilled[c] = gen.deposits[c].duplicate()
				gen.deposits.erase(c)
				_erase_resource(c)
				terrain_view.update_deposit(c)
	b.setup(id, anchor, self, rot)
	buildings[anchor] = b
	for c in b.cells():
		_occupied[c] = b
	(objects_parent if objects_parent else self).add_child(b)
	if id == "power_pole" and not power.defer:
		power.legacy_shared_grid = false  # the first pole ends the old shared grid
	power.rebuild(buildings.values())
	building_placed.emit(b)
	return b


## Removes the building covering `cell` (any of its cells) and frees all of them.
func remove_building(cell: Vector2i) -> Building:
	var b: Building = _occupied.get(cell)
	if b == null:
		return null
	buildings.erase(b.cell)
	for c in b.cells():
		_occupied.erase(c)
	power.rebuild(buildings.values())
	logistics.forget(b)
	if Buildings.place_rule(b.id) == "zone_vein":
		for c in b.cells():
			if _drilled.has(c):
				gen.deposits[c] = _drilled[c]
				_drilled.erase(c)
				_set_deposit_tile(c)
				terrain_view.update_deposit(c)
	if "deposit_type" in b:
		var t: String = b.get("deposit_type")
		gen.deposits[b.cell] = _drilled.get(b.cell, {"type": t, "hits": Items.DEPOSITS[t].hits, "size": 1, "jitter": 0})
		_drilled.erase(b.cell)
		_set_deposit_tile(b.cell)
		terrain_view.update_deposit(b.cell)
	building_removed.emit(b)
	b.collision_layer = 0
	b.collision_mask = 0
	b.queue_free()
	if b.get_parent() != null:
		b.get_parent().remove_child(b)  # drop its StaticBody2D from physics right away
	return b


func _set_deposit_tile(c: Vector2i) -> void:
	var d: Dictionary = gen.deposits[c]
	var type: String = d.type
	var variant := _variant_for(type, c, d.size)
	if Items.is_tree(type):
		tree_layer.set_cell(c, _tree_source_id, Vector2i(Items.TREE_SHEET.find(type), variant), d.jitter)
	else:
		deposit_layer.set_cell(c, _deposit_source_id, Vector2i(Items.DEPOSIT_SHEET.find(type), variant), d.jitter)


## Sheet row for a deposit of this size: the cluster anchor gets the biggest sprite.
func _variant_for(type: String, c: Vector2i, size: int) -> int:
	var rank: Array = _variant_rank[type]
	if size >= 2:
		return rank[2]
	if size == 1:
		return rank[1]
	return rank[posmod(hash(c), 2)]


## Sheet rows of one column ordered by painted area, smallest first.
func _rank_variants(tex: Texture2D, cell: Vector2i, col: int) -> Array:
	var img := tex.get_image()
	var areas := []
	for row in Items.VARIANTS:
		var used := img.get_region(Rect2i(col * cell.x, row * cell.y, cell.x, cell.y)).get_used_rect()
		areas.append([used.get_area(), row])
	areas.sort()
	return areas.map(func(a: Array) -> int: return a[1])


func _erase_resource(c: Vector2i) -> void:
	deposit_layer.erase_cell(c)
	tree_layer.erase_cell(c)


## One y-sorted layer of rendered sprites; deposits and trees differ in scale and ground handling.
func _make_resource_layer(layer_name: String, layer_scale: float, ts: TileSet, baked_ground: bool) -> TileMapLayer:
	var layer := TileMapLayer.new()
	layer.name = layer_name
	layer.y_sort_enabled = true
	layer.scale = Vector2.ONE * layer_scale
	layer.texture_filter = CanvasItem.TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
	layer.tile_set = ts
	var mat := ShaderMaterial.new()
	mat.shader = RESOURCE_SHADER
	mat.set_shader_parameter("baked_ground", baked_ground)
	mat.set_shader_parameter("cell_h", DEPOSIT_CELL.y if baked_ground else TREE_CELL.y)
	mat.set_shader_parameter("ground", DEPOSIT_ANCHOR.y if baked_ground else TREE_ANCHOR.y)
	mat.set_shader_parameter("reach_px", 45.0 if baked_ground else 70.0)
	layer.material = mat
	(objects_parent if objects_parent else self).add_child(layer)
	return layer


func _build_water_collision() -> void:
	# The atlas needs a texture even though TerrainView draws the entire ground.
	var source := TileSetAtlasSource.new()
	source.texture = ImageTexture.create_from_image(Image.create(1, 1, false, Image.FORMAT_RGBA8))
	source.texture_region_size = Vector2i.ONE
	var tiles := TileSet.new()
	tiles.tile_size = Vector2i(TILE, TILE)
	tiles.add_physics_layer()
	tiles.add_source(source, WATER_SOURCE)
	source.create_tile(Vector2i.ZERO)
	var tile := source.get_tile_data(Vector2i.ZERO, 0)
	var half := TILE / 2.0
	var square := PackedVector2Array([Vector2(-half, -half), Vector2(half, -half),
		Vector2(half, half), Vector2(-half, half)])
	tile.add_collision_polygon(0)
	tile.set_collision_polygon_points(0, 0, square)

	terrain = TileMapLayer.new()
	terrain.name = "Terrain"
	terrain.tile_set = tiles
	terrain.visible = false
	add_child(terrain)
	for y in WorldGen.SIZE:
		for x in WorldGen.SIZE:
			var cell := Vector2i(x, y)
			if gen.is_water(cell):
				terrain.set_cell(cell, WATER_SOURCE, Vector2i.ZERO)


func _make_deposit_tileset() -> TileSet:
	var ts := TileSet.new()
	ts.tile_size = Vector2i(DEPOSIT_TILE, DEPOSIT_TILE)
	ts.add_physics_layer()
	# Rocks block most of their cell (shape in deposit render px).
	var blob := PackedVector2Array()
	for k in 8:
		var dir := Vector2.from_angle(k * TAU / 8.0)
		blob.append(dir * Vector2(120, 80) + Vector2(0, DEPOSIT_GROUND_DROP - 16))
	_deposit_source_id = _add_sheet(ts, DEPOSIT_SHEET, Items.DEPOSIT_SHEET.size(), DEPOSIT_CELL, DEPOSIT_ANCHOR, blob, DEPOSIT_GROUND_DROP, DEPOSIT_SCALE)
	return ts


func _make_tree_tileset() -> TileSet:
	var ts := TileSet.new()
	ts.tile_size = Vector2i(RES_TILE, RES_TILE)
	ts.add_physics_layer()
	# Trees only block at the trunk.
	var trunk := PackedVector2Array()
	for k in 8:
		var dir := Vector2.from_angle(k * TAU / 8.0)
		trunk.append(dir * Vector2(30, 20) + Vector2(0, GROUND_DROP))
	_tree_source_id = _add_sheet(ts, TREE_SHEET, Items.TREE_SHEET.size(), TREE_CELL, TREE_ANCHOR, trunk, GROUND_DROP, RES_SCALE)
	return ts


## Adds one sheet (columns = types, rows = variants) as an atlas source.
## Each tile is shifted so the rendered ground point lands just below the cell centre.
## Alternative tile j is the same sprite moved by JITTERS[j] (world px, converted by the layer scale).
func _add_sheet(ts: TileSet, tex: Texture2D, cols: int, cell: Vector2i, anchor: Vector2i, shape: PackedVector2Array, ground_drop: int, layer_scale: float) -> int:
	var src := TileSetAtlasSource.new()
	src.texture = tex
	src.texture_region_size = cell
	var id := ts.add_source(src)
	var origin := Vector2i(0, anchor.y - cell.y / 2 - ground_drop)
	for col in cols:
		for row in Items.VARIANTS:
			var coords := Vector2i(col, row)
			src.create_tile(coords)
			for j in JITTERS.size():
				if j > 0:
					src.create_alternative_tile(coords, j)
				var off := JITTERS[j] / layer_scale  # render px
				var td := src.get_tile_data(coords, j)
				td.texture_origin = origin - Vector2i(off)  # positive origin moves the sprite up/left
				td.y_sort_origin = ground_drop + int(off.y)
				td.add_collision_polygon(0)
				var moved := PackedVector2Array()
				for pt in shape:
					moved.append(pt + off * 0.5)  # half shift keeps the blob mostly in its own cell
				td.set_collision_polygon_points(0, 0, moved)
	return id

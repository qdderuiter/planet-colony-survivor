extends Node
## Building definitions. Autoloaded as `Buildings`.
## Optional fields (read them through the helpers below, never index a missing key):
## category (menu group, "" = not in the menu), reveal (item id: the menu lists it once the colony has seen that item), size (Vector2i footprint in cells before rotation),
## place ("land", "deposit", "water_edge" or "zone_vein"), machine (recipe group), unlock ({"item": id} or {"items": [ids]}),
## rotatable (bool), zone_bonus ({"zone": id, "mult": float}), power (draw while running),
## power_make (power added to the grid), unique (only one may stand), max (how many may stand),
## power_link (cells to another pole or the pod, 0 = not a hub) and power_reach (cells to any other building),
## upgrade ({"to": id, "cost": {...}}: the building grows into `to` in place), beds and furniture_slots (homes),
## tier (short home name), tint and model_scale (stopgap look of a tier without its own model).

## Build menu groups, in display order (four plain groups on one flat panel).
const CATEGORIES: Array[String] = ["gather", "make", "power", "base"]
const CATEGORY_NAMES := {"gather": "Gather", "make": "Make", "power": "Power", "base": "Base"}
## Order of the cards inside a group: the early game first, later buildings after.
const MENU_ORDER: Array[String] = [
	"drill", "shore_pump", "vein_extractor",
	"smelter", "refinery", "fabricator", "grow_dome",
	"solar", "wind_turbine", "burner_gen", "battery", "power_pole",
	"crate", "silo", "drone_hub", "habitat", "bonfire", "beacon", "signal_spire",
]
const DEFAULT_PLACE := "land"
const POLE_LINK := 6  # cells between two poles (or a pole and the pod) that still join
const POLE_REACH := 3  # cells from a pole to a building it powers
const POD_REACH := 6  # the crash pod is a free hub

## Extra definitions that only tests add (DEFS is const), looked up before DEFS by `def()`.
var test_defs := {}

const DEFS := {
	"crate": {
		"category": "base",
		"name": "Storage crate",
		"cost": {"regolith": 8},
		"script": "res://scripts/buildings/crate.gd",
		"model": "res://assets/models/buildings/crate.glb",
		"color": Color(0.70, 0.55, 0.38),
		"info": "Stores items. Use to drop everything in; use with empty hands to take it all out.",
	},
	"smelter": {
		"category": "make",
		"name": "Smelter",
		"cost": {"regolith": 15, "iron_ore": 5},
		"script": "res://scripts/buildings/smelter.gd",
		"model": "res://assets/models/buildings/smelter.glb",
		"power": 3,
		"machine": "smelter",
		"color": Color(0.45, 0.42, 0.48),
		"info": "Heats ore into plates, wire, glass, bars. Example: 1 iron ore makes 1 iron plate. Use to load and collect; use again to pick a recipe.",
	},
	"refinery": {
		"category": "make",
		"name": "Refinery",
		"cost": {"iron_plate": 12, "glass": 4, "copper_wire": 6},
		"script": "res://scripts/buildings/refinery.gd",
		"model": "res://assets/models/buildings/refinery.glb",
		"power": 6,
		"machine": "refinery",
		"size": Vector2i(2, 2),
		"unlock": {"item": "glass"},
		"color": Color(0.62, 0.70, 0.40),
		"info": "Wet chemistry: acid, biofuel, lithium, isotope pellets. Use to load inputs and collect goods; use again to pick a recipe.",
	},
	"fabricator": {
		"category": "make",
		"name": "Fabricator",
		"cost": {"iron_plate": 10, "copper_wire": 10, "glass": 2},
		"script": "res://scripts/buildings/fabricator.gd",
		"model": "res://assets/models/buildings/fabricator.glb",
		"power": 5,
		"machine": "fabricator",
		"size": Vector2i(2, 2),
		"unlock": {"item": "copper_wire"},
		"color": Color(0.45, 0.60, 0.75),
		"info": "Parts: frames, circuits, hull panels, power cells, lenses. Use to load inputs and collect goods; use again to pick a recipe.",
	},
	"vein_extractor": {
		"category": "gather",
		"name": "Vein extractor",
		"cost": {"iron_plate": 10, "aluminium": 4, "copper_wire": 6},
		"script": "res://scripts/buildings/vein_extractor.gd",
		"model": "res://assets/models/buildings/vein_extractor.glb",
		"power": 6,
		"place": "zone_vein",
		"size": Vector2i(2, 2),
		"unlock": {"item": "aluminium"},
		"color": Color(0.80, 0.62, 0.30),
		"info": "Place inside a vein zone (press Z). Mines that vein's ore forever into its own storage. Use to collect.",
	},
	"grow_dome": {
		"category": "make",
		"name": "Grow dome",
		"cost": {"glass": 8, "iron_plate": 4, "regolith": 6},
		"script": "res://scripts/buildings/grow_dome.gd",
		"model": "res://assets/models/buildings/grow_dome.glb",
		"power": 3,
		"machine": "grow_dome",
		"size": Vector2i(2, 2),
		"unlock": {"item": "glass"},
		"zone_bonus": {"zone": "fertile", "mult": 1.5},
		"color": Color(0.45, 0.75, 0.50),
		"info": "Turns water into biomass for food and fuel. Grows 50% faster in fertile ground.",
	},
	"drill": {
		"category": "gather",
		"reveal": "iron_plate",
		"name": "Drill",
		"cost": {"regolith": 10, "iron_plate": 4},
		"needs_deposit": true,
		"script": "res://scripts/buildings/drill.gd",
		"model": "res://assets/models/buildings/drill.glb",
		"power": 3,
		"color": Color(0.85, 0.70, 0.30),
		"info": "Place on a deposit. Mines it forever into its own storage. Use to collect.",
	},
	"silo": {
		"category": "base",
		"reveal": "iron_plate",
		"name": "Silo",
		"cost": {"regolith": 20, "iron_plate": 10},
		"size": Vector2i(2, 2),
		"script": "res://scripts/buildings/silo.gd",
		"model": "res://assets/models/buildings/silo.glb",
		"color": Color(0.62, 0.70, 0.62),
		"info": "Bulk storage for 24 stacks. Use to drop everything in; use with empty hands to take it all out. Drones deliver here before crates.",
	},
	"shore_pump": {
		"category": "gather",
		"reveal": "iron_plate",
		"name": "Shore pump",
		"cost": {"regolith": 6, "iron_plate": 4},
		"place": "water_edge",
		"script": "res://scripts/buildings/shore_pump.gd",
		"model": "res://assets/models/buildings/shore_pump.glb",
		"power": 2,
		"zone_bonus": {"zone": "spring", "mult": 1.5},
		"color": Color(0.30, 0.62, 0.70),
		"info": "Place on land next to water. Pumps 1 water every 2 seconds into its own tank, 50% faster in a spring. Use to collect.",
	},
	"drone_hub": {
		"category": "base",
		"reveal": "iron_plate",
		"name": "Drone hub",
		"cost": {"regolith": 12, "iron_plate": 8},
		"script": "res://scripts/buildings/drone_hub.gd",
		"model": "res://assets/models/buildings/drone_hub.glb",
		"power": 2,
		"color": Color(0.55, 0.70, 0.78),
		"info": "3 drones carry items between drills, machines and crates within 10 tiles: producers to machines that need them, the rest to storage.",
	},
	"solar": {
		"category": "power",
		"reveal": "iron_plate",
		"name": "Solar panel",
		"cost": {"regolith": 4, "iron_plate": 6},
		"script": "res://scripts/buildings/solar.gd",
		"model": "res://assets/models/buildings/solar.glb",
		"zone_bonus": {"zone": "sunny", "mult": 1.25},
		"color": Color(0.25, 0.35, 0.60),
		"power_make": 8,
		"info": "Makes up to 8 power in daylight, nothing at night. 25% more on a sunny flat.",
	},
	"wind_turbine": {
		"category": "power",
		"reveal": "crystal",
		"name": "Wind turbine",
		"cost": {"iron_plate": 6, "frame": 2, "copper_wire": 4},
		"size": Vector2i(2, 2),
		"script": "res://scripts/buildings/wind_turbine.gd",
		"color": Color(0.80, 0.84, 0.86),
		"power_make": 3,
		"info": "Makes 3 power day and night, 50% more on the highlands and up to double in a dust storm. Calm hours make half.",
	},
	"battery": {
		"category": "power",
		"reveal": "crystal",
		"name": "Crystal battery",
		"cost": {"crystal": 4, "iron_plate": 4},
		"script": "res://scripts/buildings/battery.gd",
		"model": "res://assets/models/buildings/battery.glb",
		"color": Color(0.85, 0.65, 0.25),
		"info": "Stores 600 spare power for the night.",
	},
	"power_pole": {
		"category": "power",
		"reveal": "copper_wire",
		"name": "Power pole",
		"cost": {"iron_plate": 1, "copper_wire": 2},
		"script": "res://scripts/buildings/power_pole.gd",
		"model": "res://assets/models/buildings/power_pole.glb",
		"power_link": POLE_LINK,
		"power_reach": POLE_REACH,
		"color": Color(0.55, 0.55, 0.58),
		"info": "Joins buildings into a power network. Links to poles within 6 cells and powers buildings within 3. Machines with no link idle.",
	},
	"burner_gen": {
		"category": "power",
		"reveal": "iron_plate",
		"name": "Burner generator",
		"cost": {"regolith": 10, "iron_plate": 6},
		"size": Vector2i(2, 1),
		"script": "res://scripts/buildings/burner_gen.gd",
		"model": "res://assets/models/buildings/burner_gen.glb",
		"power_make": 10,
		"color": Color(0.75, 0.45, 0.25),
		"info": "Burns coal, wood or biofuel for 10 power, day and night. Use to load fuel. It burns whenever it has fuel.",
	},
	"habitat": {
		"category": "base",
		"name": "Habitat dome",
		"tier": "Habitat",
		"beds": 2,
		"upgrade": {"to": "cottage", "cost": {"glass": 6, "iron_plate": 10}},
		"cost": {"wood": 12, "regolith": 12, "glass": 4, "frame": 2},
		"size": Vector2i(2, 2),
		"script": "res://scripts/buildings/habitat.gd",
		"model": "res://assets/models/buildings/habitat.glb",
		"power": 1,
		"unlock": {"item": "frame"},
		"color": Color(0.85, 0.82, 0.74),
		"info": "2 beds, pantry for 10 biomass. Use to stock it. Q upgrades to a Cottage, then a Lodge.",
	},
	# Home tiers above the habitat: not in the build menu, reached only through `upgrade`.
	# TODO(#292): swap the tinted habitat stopgap for the Cottage and Lodge models.
	"cottage": {
		"name": "Cottage",
		"tier": "Cottage",
		"beds": 3,
		"upgrade": {"to": "lodge", "cost": {"frame": 6, "circuit": 4}},
		"cost": {},
		"size": Vector2i(2, 2),
		"script": "res://scripts/buildings/habitat.gd",
		"model": "res://assets/models/buildings/habitat.glb",
		"tint": Color(1.0, 0.72, 0.50),
		"model_scale": Vector3(1.0, 1.2, 1.0),
		"power": 1,
		"color": Color(0.88, 0.66, 0.48),
		"info": "3 beds and a pantry for 10 biomass.",
	},
	"lodge": {
		"name": "Lodge",
		"tier": "Lodge",
		"beds": 4,
		"furniture_slots": 1,
		"cost": {},
		"size": Vector2i(3, 2),
		"script": "res://scripts/buildings/habitat.gd",
		"model": "res://assets/models/buildings/habitat.glb",
		"tint": Color(0.62, 0.86, 0.80),
		"model_scale": Vector3(1.5, 1.2, 1.0),  # x: the 2 cell model stretched over 3 cells
		"power": 1,
		"color": Color(0.55, 0.76, 0.70),
		"info": "4 beds, a pantry for 10 biomass and one furniture slot.",
	},
	"bonfire": {
		"category": "base",
		"reveal": "iron_plate",
		"name": "Bonfire",
		"cost": {"wood": 8, "regolith": 6},
		"script": "res://scripts/buildings/bonfire.gd",
		"color": Color(1.0, 0.62, 0.22),
		"info": "Settlers gather round it for a festival every 10th day at 18:00. Needs 3 settlers. Use during a festival to send them back to work.",
	},
	"beacon": {
		"category": "base",
		"name": "Waypoint beacon",
		"cost": {"iron_plate": 6, "glass": 2, "copper_wire": 4},
		"script": "res://scripts/buildings/beacon.gd",
		"max": 8,
		"unlock": {"items": ["power_cell", "focus_lens"]},
		"color": Color(0.45, 0.90, 0.95),
		"info": "Travel between up to 8 beacons for power cells. Arrival needs a power link. Q picks where.",
	},
	"signal_spire": {
		"category": "base",
		"name": "Signal spire",
		"cost": {"frame": 6, "titanium_bar": 6},
		"size": Vector2i(3, 3),
		"script": "res://scripts/buildings/signal_spire.gd",
		"model": "res://assets/models/buildings/signal_spire.glb",
		"power": 20,
		"unique": true,
		"unlock": {"item": "circuit"},
		"color": Color(0.85, 0.72, 0.40),
		"info": "The goal. Deliver frames, circuits, hull panels, power cells, lenses and isotope pellets, then it charges for 2 days and sends the signal. Only one.",
	},
	# Not in the build menu: placed at the crash site when a run starts.
	"crash_pod": {
		"name": "Crash pod",
		"cost": {},
		"script": "res://scripts/buildings/crash_pod.gd",
		"model": "res://assets/models/buildings/crash_pod.glb",
		"power_link": POD_REACH,
		"power_reach": POD_REACH,
		"color": Color(0.88, 0.88, 0.90),
		"info": "Home. Stores items, makes 6 power and links buildings within 6 cells.",
	},
}

## Model of the delivery drone (not a building).
const DRONE_MODEL := "res://assets/models/buildings/drone.glb"


## The definition of a building id (tests may add ids through `test_defs`).
func def(id: String) -> Dictionary:
	return test_defs[id] if test_defs.has(id) else DEFS[id]


func category_of(id: String) -> String:
	return def(id).get("category", "")


## Menu ids of one group, in MENU_ORDER (ids missing from it follow in DEFS order).
func in_category(cat: String) -> Array[String]:
	var out: Array[String] = []
	for id in MENU_ORDER:
		if category_of(id) == cat:
			out.append(id)
	for id: String in DEFS:
		if category_of(id) == cat and not id in out:
			out.append(id)
	return out


## Every building the build menu offers (tab order, then DEFS order).
func menu_ids() -> Array[String]:
	var out: Array[String] = []
	for cat in CATEGORIES:
		out.append_array(in_category(cat))
	return out


## Footprint in cells after `rot` quarter turns (odd turns swap x and y).
func size_of(id: String, rot: int) -> Vector2i:
	var size: Vector2i = def(id).get("size", Vector2i.ONE)
	return Vector2i(size.y, size.x) if posmod(rot, 2) == 1 else size


## Every cell the building covers; `anchor` is the top-left cell.
func footprint(id: String, anchor: Vector2i, rot: int) -> Array[Vector2i]:
	var size := size_of(id, rot)
	var cells: Array[Vector2i] = []
	for y in size.y:
		for x in size.x:
			cells.append(anchor + Vector2i(x, y))
	return cells


func place_rule(id: String) -> String:
	return def(id).get("place", "deposit" if def(id).get("needs_deposit", false) else DEFAULT_PLACE)


## Only one of these may stand at a time (the Signal spire).
func is_unique(id: String) -> bool:
	return def(id).get("unique", false)


func machine_of(id: String) -> String:
	return def(id).get("machine", "")


func unlock_of(id: String) -> Dictionary:
	return def(id).get("unlock", {})


func zone_bonus_of(id: String) -> Dictionary:
	return def(id).get("zone_bonus", {})


## Rotation with R is allowed for non-square footprints unless the def says otherwise.
func is_rotatable(id: String) -> bool:
	var size: Vector2i = def(id).get("size", Vector2i.ONE)
	return def(id).get("rotatable", size.x != size.y)


## Cells within which a hub (pole, crash pod) joins another hub, 0 for a building that is not a hub.
func power_link_of(id: String) -> int:
	return def(id).get("power_link", 0)


## Cells within which a hub joins any other building.
func power_reach_of(id: String) -> int:
	return def(id).get("power_reach", 0)


## Net power on the grid: positive makes power, negative draws it.
func power_of(id: String) -> float:
	return float(def(id).get("power_make", 0)) - float(def(id).get("power", 0))


func cost_text(id: String, inv: Inventory) -> String:
	var parts: PackedStringArray = []
	for line in cost_lines(id, inv):
		parts.append("%s %d/%d" % [line.name, line.have, line.need])
	return ", ".join(parts)


## One entry per cost item: {item, name, have, need, ok} for the build menu.
func cost_lines(id: String, inv: Inventory) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for item: String in def(id).cost:
		var have := inv.count(item) if inv else 0
		var need: int = def(id).cost[item]
		out.append({"item": item, "name": Items.item_name(item), "have": have, "need": need, "ok": have >= need})
	return out


## "Need 2 more Iron plate" for the first missing cost item, "" when everything is there.
func missing_text(id: String, inv: Inventory) -> String:
	for line in cost_lines(id, inv):
		if not line.ok:
			return "Need %d more %s" % [line.need - line.have, line.name]
	return ""


func can_afford(id: String, inv: Inventory) -> bool:
	for item in def(id).cost:
		if inv.count(item) < def(id).cost[item]:
			return false
	return true


func pay(id: String, inv: Inventory) -> void:
	for item in def(id).cost:
		inv.remove(item, def(id).cost[item])


## The `upgrade` row of a building ({"to": id, "cost": {...}}), {} when it cannot grow.
func upgrade_of(id: String) -> Dictionary:
	return def(id).get("upgrade", {})


## Is `id` the building `base`, or an upgrade of it? A Lodge still counts as a habitat.
func counts_as(id: String, base: String) -> bool:
	var at := base
	while at != id:
		var up := upgrade_of(at)
		if up.is_empty():
			return false
		at = up.to
	return true


## Everything spent to get this building standing: its own cost plus every tier and upgrade below it.
func total_cost(id: String) -> Dictionary:
	var out: Dictionary = def(id).cost.duplicate()
	for prev: String in DEFS:
		var up := upgrade_of(prev)
		if up.get("to", "") != id:
			continue
		for part: Dictionary in [total_cost(prev), up.cost]:
			for item: String in part:
				out[item] = out.get(item, 0) + part[item]
	return out


## "6 Glass + 10 Iron plate"
func list_text(cost: Dictionary) -> String:
	var parts: PackedStringArray = []
	for item: String in cost:
		parts.append("%d %s" % [cost[item], Items.item_name(item)])
	return " + ".join(parts)


## Returns how many items did not fit in the inventory.
func refund(id: String, inv: Inventory) -> int:
	var cost: Dictionary = def(id).cost
	var left := 0
	for item: String in cost:
		left += inv.add(item, cost[item])
	return left


## Has the colony seen the item that unlocks this building? `seen` is World.seen_items.
func is_unlocked(id: String, seen: Dictionary) -> bool:
	return _unseen_unlocks(id, seen).is_empty()


## The unlock items the colony has not seen yet.
func _unseen_unlocks(id: String, seen: Dictionary) -> Array:
	var u := unlock_of(id)
	var needed: Array = u.get("items", [u.item] if u.has("item") else [])
	return needed.filter(func(item: String) -> bool: return not seen.has(item))


## How many of this building may stand at once, 0 for no limit.
func max_of(id: String) -> int:
	return def(id).get("max", 0)


## Does the build menu list this building now? Unlocked, and its `reveal` item (if any) has been seen.
## Placing is only ever blocked by `is_unlocked`; `reveal` just keeps the early menu short.
func is_listed(id: String, seen: Dictionary) -> bool:
	return is_unlocked(id, seen) and (not def(id).has("reveal") or seen.has(def(id).reveal))


## "Make Glass to unlock" for a locked building, "" otherwise.
func unlock_hint(id: String, seen: Dictionary) -> String:
	if is_unlocked(id, seen):
		return ""
	var names := _unseen_unlocks(id, seen).map(func(item: String) -> String: return Items.item_name(item))
	return "Make %s to unlock" % " and ".join(PackedStringArray(names))


## Output multiplier of a building whose footprint covers `cells`: its `zone_bonus` applies when
## most of the cells lie in that zone type, otherwise 1.0.
func zone_mult(id: String, gen: WorldGen, cells: Array[Vector2i]) -> float:
	var bonus := zone_bonus_of(id)
	if bonus.is_empty() or cells.is_empty():
		return 1.0
	var inside := 0
	for c in cells:
		if gen.zone_at(c).get("type", "") == bonus.zone:
			inside += 1
	return bonus.mult if inside * 2 > cells.size() else 1.0


## Short tag such as "+25% sunny flat" for the zone bonus a building gets on `cells`, "" when none.
func zone_bonus_text(id: String, gen: WorldGen, cells: Array[Vector2i]) -> String:
	var mult := zone_mult(id, gen, cells)
	if mult == 1.0:
		return ""
	return "+%d%% %s" % [roundi((mult - 1.0) * 100.0), WorldGen.ZONES[zone_bonus_of(id).zone].name]

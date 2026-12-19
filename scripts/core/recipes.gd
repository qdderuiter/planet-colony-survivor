extends Node
## Machine recipes. Autoloaded as `Recipes`. Adding content means adding a row here.
## machine: which building group runs it. in/out: item -> count. time: game seconds per batch.
## unlock: optional {"item": id}; without it a recipe unlocks once the colony has seen all its inputs.

const RECIPES := {
	"iron_plate": {"machine": "smelter", "in": {"iron_ore": 1}, "out": {"iron_plate": 1}, "time": 3.0},
	"copper_wire": {"machine": "smelter", "in": {"copper_ore": 1}, "out": {"copper_wire": 2}, "time": 3.0},
	"glass": {"machine": "smelter", "in": {"regolith": 2, "salt": 1}, "out": {"glass": 1}, "time": 4.0},
	"gold_bar": {"machine": "smelter", "in": {"gold_ore": 2}, "out": {"gold_bar": 1}, "time": 5.0},
	"aluminium": {"machine": "smelter", "in": {"bauxite": 2, "coal": 1}, "out": {"aluminium": 1}, "time": 5.0},
	"titanium_bar": {"machine": "smelter", "in": {"titanium_ore": 2, "coal": 1}, "out": {"titanium_bar": 1}, "time": 6.0},
	"acid": {"machine": "refinery", "in": {"sulfur": 1, "water": 2}, "out": {"acid": 1}, "time": 4.0},
	"biofuel": {"machine": "refinery", "in": {"biomass": 3, "water": 1}, "out": {"biofuel": 1}, "time": 5.0},
	"lithium": {"machine": "refinery", "in": {"lithium_ore": 2, "acid": 1}, "out": {"lithium": 1}, "time": 6.0},
	"isotope_pellet": {"machine": "refinery", "in": {"uranium_ore": 2, "acid": 1, "water": 1}, "out": {"isotope_pellet": 1}, "time": 10.0},
	"frame": {"machine": "fabricator", "in": {"iron_plate": 2, "aluminium": 1}, "out": {"frame": 1}, "time": 6.0},
	"circuit": {"machine": "fabricator", "in": {"copper_wire": 3, "gold_bar": 1, "glass": 1}, "out": {"circuit": 1}, "time": 8.0},
	"hull_panel": {"machine": "fabricator", "in": {"titanium_bar": 2, "glass": 1}, "out": {"hull_panel": 1}, "time": 8.0},
	"power_cell": {"machine": "fabricator", "in": {"lithium": 1, "copper_wire": 2, "aluminium": 1}, "out": {"power_cell": 1}, "time": 8.0},
	"biomass": {"machine": "grow_dome", "in": {"water": 1}, "out": {"biomass": 2}, "time": 8.0},
	"focus_lens": {"machine": "fabricator", "in": {"crystal": 2, "glass": 1}, "out": {"focus_lens": 1}, "time": 6.0},
	# Gear the colonist wears (see Gear).
	"tool_mk2": {"machine": "fabricator", "in": {"iron_plate": 4, "copper_wire": 4}, "out": {"tool_mk2": 1}, "time": 8.0},
	"tool_mk3": {"machine": "fabricator", "in": {"titanium_bar": 3, "circuit": 1}, "out": {"tool_mk3": 1}, "time": 12.0},
	"backpack_1": {"machine": "fabricator", "in": {"wood": 4, "iron_plate": 2}, "out": {"backpack_1": 1}, "time": 8.0},
	"backpack_2": {"machine": "fabricator", "in": {"frame": 2, "biomass": 6}, "out": {"backpack_2": 1}, "time": 12.0},
	"boots_1": {"machine": "fabricator", "in": {"biomass": 4, "iron_plate": 2}, "out": {"boots_1": 1}, "time": 8.0},
	"boots_2": {"machine": "fabricator", "in": {"aluminium": 3, "biofuel": 2}, "out": {"boots_2": 1}, "time": 12.0},
	# Last so it does not shift the smelter's other panel rows.
	"fishing_rod": {"machine": "smelter", "in": {"wood": 3, "iron_plate": 1}, "out": {"fishing_rod": 1}, "time": 3.0},
	"buddy_bot": {"machine": "fabricator", "in": {"circuit": 1, "iron_plate": 2}, "out": {"buddy_bot": 1}, "time": 10.0,
		"unlock": {"item": "circuit"}},
}


## Recipe ids a machine type can run, in table order.
func for_machine(machine: String) -> Array[String]:
	var out: Array[String] = []
	for id: String in RECIPES:
		if RECIPES[id].machine == machine:
			out.append(id)
	return out


func recipe_name(id: String) -> String:
	var outs: Dictionary = RECIPES[id].out
	return Items.item_name(outs.keys()[0])


## Has the colony seen what this recipe needs? `seen` is World.seen_items (item -> true).
func is_unlocked(id: String, seen: Dictionary) -> bool:
	var r: Dictionary = RECIPES[id]
	if r.has("unlock"):
		return seen.has(r.unlock.item)
	for item: String in r["in"]:
		if not seen.has(item):
			return false
	return true


## "2 Rock + 1 Salt -> 1 Glass (4 s)".
func describe(id: String) -> String:
	var r: Dictionary = RECIPES[id]
	return "%s -> %s  (%d s)" % [_list(r["in"]), _list(r.out), roundi(r.time)]


func _list(d: Dictionary) -> String:
	var parts: PackedStringArray = []
	for item: String in d:
		parts.append("%d %s" % [d[item], Items.item_name(item)])
	return " + ".join(parts)


## Expand nested recipes down to raw resource totals (item_id -> total needed).
## Rounds intermediate batches up and stops on cycles by treating a revisited item as raw.
func raw_needs(item_id: String, count := 1, _seen: Dictionary = {}) -> Dictionary:
	if count <= 0:
		return {}
	if _seen.has(item_id):
		return {item_id: count}
	var r := _recipe_for(item_id)
	if r.is_empty():
		return {item_id: count}
	var next_seen := _seen.duplicate()
	next_seen[item_id] = true
	var per_batch := maxi(int(r.out.get(item_id, 1)), 1)
	var batches := int((count + per_batch - 1) / per_batch)
	var totals: Dictionary = {}
	for inp: String in r["in"]:
		var sub := raw_needs(inp, int(r["in"][inp]) * batches, next_seen)
		for k: String in sub:
			totals[k] = int(totals.get(k, 0)) + int(sub[k])
	return totals


## Recipe ids that use item_id as an input, in table order.
func used_in(item_id: String) -> Array[String]:
	var out: Array[String] = []
	for id: String in RECIPES:
		if RECIPES[id]["in"].has(item_id):
			out.append(id)
	return out


func _recipe_for(item_id: String) -> Dictionary:
	if RECIPES.has(item_id) and RECIPES[item_id].out.has(item_id):
		return RECIPES[item_id]
	for id: String in RECIPES:
		if RECIPES[id].out.has(item_id):
			return RECIPES[id]
	return {}

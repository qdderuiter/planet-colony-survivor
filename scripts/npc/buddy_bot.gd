class_name BuddyBot
extends Node2D
## A player's small flying companion: it follows with a little lag, carries a few stacks, picks up
## what the player's full hands cannot take, empties into a nearby crate and reacts to goals, storms
## and scans. It has no collision shape and ignores terrain, so it can neither block nor get stuck.
## It is made by crafting the kit item (see Recipes); the drawing lives in StopgapViews.

## A reaction began ("goal", "storm" or "scan"). Hook for audio and VFX.
signal reacted(kind: String)

enum Mode { FETCH, HOLD }  # FETCH follows and collects, HOLD stays where it was told

const KIT_ITEM := "buddy_bot"  # crafted item that turns into the bot in a player's hands
const DEFAULT_NAME := "Buddy"
const BAG_SLOTS := 4
const MAX_SPEED := 300.0  # px/s, above the fastest walk (Player.SPEED with swift boots) so it can catch up
const ACCEL := 1800.0  # px/s^2, the same as the player, so it turns as smartly
const REST_DISTANCE := World.TILE  # px it hangs back; the lag at full walk keeps it within 2 cells
const FOLLOW_GAIN := 6.0  # px/s of speed per px still to go (240 px/s walking means 40 px of lag)
const FETCH_RANGE := World.TILE * 2  # px from the player a stray drop may lie to be fetched
const FETCH_TOUCH := 14.0  # px at which a drop goes into the bag
const CRATE_RANGE := 6  # cells to a crate it can empty into
const USE_REACH := World.TILE * 1.5  # px within which a player facing it can use it
const USE_FACING := 0.5  # cosine of the widest angle off the facing that still counts (60 degrees)
const HAPPY_SECONDS := 2.5  # how long it celebrates a goal
const SCAN_SECONDS := 3.0  # how long it flies out to a scanned deposit

var player: Player
var world: World
var bag := Inventory.new(BAG_SLOTS)
var mode := Mode.FETCH
var buddy_name := DEFAULT_NAME
var velocity := Vector2.ZERO
var _hold_point := Vector2.ZERO
var _scan_point := Vector2.ZERO
var _scan_left := 0.0
var _happy_left := 0.0
var _storming := false


## Call before adding it to the tree.
func setup(p_player: Player, p_world: World) -> void:
	player = p_player
	world = p_world


func _ready() -> void:
	global_position = player.global_position + Vector2(-REST_DISTANCE, 0)
	_hold_point = global_position
	world.goal_finished.connect(_on_goal_finished)
	world.weather_started.connect(_on_weather_started)
	world.weather_ended.connect(_on_weather_ended)
	world.scanned.connect(_on_scanned)
	_storming = "dust_storm" in Weather.active_now()  # a save made mid-storm sends no start


func _physics_process(delta: float) -> void:
	if not GameSession.menu_open and not GameClock.is_paused():
		step(delta)


## One movement and pickup tick.
func step(delta: float) -> void:
	_scan_left = maxf(_scan_left - delta, 0.0)
	_happy_left = maxf(_happy_left - delta, 0.0)
	var drop: Node2D = null
	var target := player.global_position
	var rest := float(REST_DISTANCE)
	if _scan_left > 0.0:
		target = _scan_point
		rest = 0.0
	elif mode == Mode.HOLD:
		target = _hold_point
		rest = 0.0
	else:
		drop = _stray_drop()
		if drop != null:
			target = drop.global_position
			rest = 0.0
	var to := target - global_position
	var speed := minf(MAX_SPEED, maxf(to.length() - rest, 0.0) * FOLLOW_GAIN)
	velocity = velocity.move_toward(to.normalized() * speed, ACCEL * delta)
	global_position += velocity * delta
	if drop != null and global_position.distance_to(drop.global_position) <= FETCH_TOUCH:
		_collect(drop)


## The nearest drop close to the player that only the bag has room for, or null.
func _stray_drop() -> Node2D:
	var best: Node2D = null
	for p: Node2D in get_tree().get_nodes_in_group("pickups"):
		if player.inventory.can_add(p.item_id) or not bag.can_add(p.item_id):
			continue
		if player.global_position.distance_to(p.global_position) > FETCH_RANGE:
			continue
		if best == null or global_position.distance_to(p.global_position) < global_position.distance_to(best.global_position):
			best = p
	return best


func _collect(drop: Node2D) -> void:
	if bag.add(drop.item_id) == 0:
		drop.remove_from_group("pickups")  # gone for saves and other collectors before it is freed
		drop.queue_free()


# --- Player commands ----------------------------------------------------------

## True when `by` stands close and looks at it.
func is_faced_by(by: Player) -> bool:
	var offset := global_position - by.global_position
	return offset.length() <= USE_REACH and by.facing.dot(offset.normalized()) >= USE_FACING


## Use: takes the bag's load into the player's hands, or fills an empty bag from them.
func use_bag(by: Player) -> String:
	if _is_empty():
		var stored := by.inventory.transfer_all_to(bag)
		return "%s carries %d items" % [buddy_name, stored] if stored > 0 else "%s's bag is empty" % buddy_name
	var taken := bag.transfer_all_to(by.inventory)
	return "Took %d items from %s" % [taken, buddy_name] if taken > 0 else "Your hands are full"


func toggle_mode() -> String:
	mode = Mode.HOLD if mode == Mode.FETCH else Mode.FETCH
	_hold_point = global_position
	return "%s: %s" % [buddy_name, "hold here" if mode == Mode.HOLD else "follow and fetch"]


## Puts the bag into the crates within CRATE_RANGE cells, nearest first.
func empty_into_crate() -> String:
	if _is_empty():
		return "%s's bag is empty" % buddy_name
	var here: Array[Vector2i] = [world.cell_of(global_position)]
	var moved := 0
	for b in Logistics.build_storages(world, here, CRATE_RANGE):
		if b.id == "crate":
			moved += bag.transfer_all_to(b.storage)
	return "%s dropped %d items into a crate" % [buddy_name, moved] if moved > 0 else "No crate with room within %d cells" % CRATE_RANGE


func _is_empty() -> bool:
	return bag.slots.all(func(slot: Variant) -> bool: return slot == null)


# --- Reactions ----------------------------------------------------------------

## What it is reacting to right now: "scan", "storm", "goal" or "".
func reaction() -> String:
	if _scan_left > 0.0:
		return "scan"
	if _storming:
		return "storm"
	return "goal" if _happy_left > 0.0 else ""


func _on_goal_finished() -> void:
	_happy_left = HAPPY_SECONDS
	reacted.emit("goal")


func _on_weather_started(id: String) -> void:
	if id == "dust_storm":
		_storming = true
		reacted.emit("storm")


func _on_weather_ended(id: String) -> void:
	if id == "dust_storm":
		_storming = false


func _on_scanned(cell: Vector2i) -> void:
	_scan_point = world.center_of(cell)
	_scan_left = SCAN_SECONDS
	reacted.emit("scan")


# --- Saving -------------------------------------------------------------------

func to_save() -> Dictionary:
	return {"name": buddy_name, "x": global_position.x, "y": global_position.y, "mode": mode,
		"hold": [_hold_point.x, _hold_point.y], "bag": bag.to_save()}


func from_save(d: Dictionary) -> void:
	buddy_name = str(d.get("name", DEFAULT_NAME))
	global_position = Vector2(float(d.get("x", global_position.x)), float(d.get("y", global_position.y)))
	mode = Mode.HOLD if int(d.get("mode", Mode.FETCH)) == Mode.HOLD else Mode.FETCH
	var hold: Array = d.get("hold", [global_position.x, global_position.y])
	_hold_point = Vector2(float(hold[0]), float(hold[1]))
	bag.from_save(d.get("bag", []))
	velocity = Vector2.ZERO

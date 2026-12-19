class_name Scanner
extends RefCounted
## Handheld resource scanner: fires an expanding 1.2 s ground pulse every 6 s, reveals deposits within
## 30 cells (45 once upgraded with a focus lens), lights up floating icons for 20 s, and points to the
## nearest unseen mineral. Pure state and queries, no scene nodes.

signal pulsed(origin: Vector2i, range_cells: int, found: Array[Vector2i], arrow: Vector2i)
signal deposit_pinged(cell: Vector2i, deposit_type: String)

const ITEM := "scanner"  # crafted at the fabricator from circuit + glass
const LENS_ITEM := "focus_lens"  # focus lens upgrade extending scan range to 45 cells
const BASE_RANGE := 30  # cells revealed per pulse before lens upgrade
const LENS_RANGE := 45  # cells revealed per pulse after lens upgrade
const COOLDOWN := 6.0  # game seconds between pulses
const RING_DURATION := 1.2  # game seconds over which the ground ring expands to full range
const PING_DURATION := 20.0  # game seconds each revealed deposit keeps its floating icon
const NO_CELL := Vector2i(-1, -1)
const MIN_DIR_LEN_SQ := 0.001  # minimum squared px distance for a valid direction vector
const RARE_MINERALS: Array[String] = ["crystal", "gold", "uranium", "titanium", "lithium"]  # highlighted finds

var upgraded := false  # true once a focus lens has been fitted
var cooldown_left := 0.0  # game seconds remaining until the next pulse
var ring_age := -1.0  # 0..RING_DURATION while the ring is expanding; < 0 when finished
var pulse_origin := Vector2i.ZERO  # cell from which the active or last pulse fired
var pulse_pos_px := Vector2.ZERO  # 2D world position (px) of the pulse centre
var pulse_range := BASE_RANGE  # radius in cells of the active or last pulse
var pings := {}  # Vector2i -> {type: String, time_left: float, delay: float, chimed: bool}
var arrow_target := NO_CELL  # cell of the nearest unseen mineral
var arrow_time_left := 0.0  # game seconds remaining on the faint direction arrow
var last_revealed: Array[Vector2i] = []  # sorted deposit cells revealed by the most recent pulse


## True for every ground deposit except trees.
static func is_scannable_deposit(deposit_type: String) -> bool:
	return Items.DEPOSITS.has(deposit_type) and not Items.is_tree(deposit_type)


## True for ore and mineral deposits (excludes trees, bio plants and plain regolith rocks).
static func is_mineral(deposit_type: String) -> bool:
	return is_scannable_deposit(deposit_type) and deposit_type != "plant" and deposit_type != "rock"


## True for high-tier / rare mineral types that get a brighter sonar chime.
static func is_rare_mineral(deposit_type: String) -> bool:
	return deposit_type in RARE_MINERALS


## Deterministic cell order tie-breaker when two deposits sit at the exact same squared distance.
static func _cell_before(a: Vector2i, b: Vector2i) -> bool:
	return a.y < b.y if a.y != b.y else a.x < b.x


## Every scannable deposit cell in `world` within `reach` cells (Euclidean) of `origin`, nearest first.
static func deposits_in_range(world: World, origin: Vector2i, reach: int) -> Array[Vector2i]:
	var out: Array[Vector2i] = []
	if world == null or world.gen == null:
		return out
	var max_d2 := reach * reach
	for c: Vector2i in world.gen.deposits:
		var dep: Dictionary = world.gen.deposits[c]
		var dtype: String = dep.type
		if not is_scannable_deposit(dtype):
			continue
		var diff := c - origin
		if diff.x * diff.x + diff.y * diff.y <= max_d2:
			out.append(c)
	out.sort_custom(func(a: Vector2i, b: Vector2i) -> bool:
		var da := (a - origin).length_squared()
		var db := (b - origin).length_squared()
		return da < db if da != db else _cell_before(a, b))
	return out


## Nearest unrevealed mineral deposit from `origin`: prefers mineral types whose dropped item is not yet in
## `world.seen_items` (undiscovered/rare ores), falling back to the nearest unprospected mineral cell.
static func nearest_unseen_mineral(world: World, origin: Vector2i) -> Vector2i:
	if world == null or world.gen == null:
		return NO_CELL
	var best_unseen := NO_CELL
	var best_unseen_d2 := -1
	var best_unmarked := NO_CELL
	var best_unmarked_d2 := -1
	for c: Vector2i in world.gen.deposits:
		var dep: Dictionary = world.gen.deposits[c]
		var dtype: String = dep.type
		if not is_mineral(dtype) or world.prospected.has(c):
			continue
		var diff := c - origin
		var d2 := diff.x * diff.x + diff.y * diff.y
		if best_unmarked == NO_CELL or d2 < best_unmarked_d2 or (d2 == best_unmarked_d2 and _cell_before(c, best_unmarked)):
			best_unmarked = c
			best_unmarked_d2 = d2
		var item_id: String = Items.DEPOSITS[dtype].item
		if not world.seen_items.has(item_id):
			if best_unseen == NO_CELL or d2 < best_unseen_d2 or (d2 == best_unseen_d2 and _cell_before(c, best_unseen)):
				best_unseen = c
				best_unseen_d2 = d2
	return best_unseen if best_unseen != NO_CELL else best_unmarked


## Effective scan radius in cells (45 once upgraded or while holding a focus lens, else 30).
func range_cells(inv: Inventory = null) -> int:
	if upgraded or (inv != null and inv.count(LENS_ITEM) > 0):
		return LENS_RANGE
	return BASE_RANGE


## Consumes one focus lens from `inv` to permanently upgrade the scanner to 45 cells.
func upgrade(inv: Inventory) -> bool:
	if upgraded or inv == null or inv.count(LENS_ITEM) <= 0:
		return false
	inv.remove(LENS_ITEM, 1)
	upgraded = true
	return true


## True when off cooldown and (when an inventory is supplied) carrying a scanner.
func can_pulse(inv: Inventory = null) -> bool:
	return cooldown_left <= 0.0 and (inv == null or inv.count(ITEM) > 0)


## Fires a scan pulse from `origin`, recording every revealed deposit into `world.prospected` and starting
## the 6 s cooldown, 1.2 s ring expansion, 20 s floating icons, and direction arrow.
func pulse(world: World, origin: Vector2i, inv: Inventory = null, origin_px := Vector2(-1.0, -1.0)) -> Array[Vector2i]:
	var empty: Array[Vector2i] = []
	if world == null or cooldown_left > 0.0:
		return empty
	if inv != null:
		if inv.count(ITEM) <= 0:
			return empty
		if not upgraded and inv.count(LENS_ITEM) > 0:
			upgrade(inv)
	var reach := range_cells(inv)
	cooldown_left = COOLDOWN
	ring_age = 0.0
	pulse_origin = origin
	pulse_pos_px = world.center_of(origin) if origin_px.x < 0.0 else origin_px
	pulse_range = reach
	var found := deposits_in_range(world, origin, reach)
	for c in found:
		var dtype: String = world.gen.deposits[c].type
		world.prospected[c] = dtype
		var dist := Vector2(c - origin).length()
		var delay := clampf(dist / float(maxi(reach, 1)), 0.0, 1.0) * RING_DURATION
		pings[c] = {"type": dtype, "time_left": PING_DURATION, "delay": delay, "chimed": false}
		if delay <= 0.0:
			pings[c].chimed = true
			deposit_pinged.emit(c, dtype)
	last_revealed = found
	arrow_target = nearest_unseen_mineral(world, origin)
	arrow_time_left = PING_DURATION if arrow_target != NO_CELL else 0.0
	pulsed.emit(origin, reach, found, arrow_target)
	return found


## Advances cooldown, ring expansion, staggered deposit pings, and 20 s icon/arrow lifetimes in game seconds.
func tick(dt: float, world: World = null) -> void:
	if dt <= 0.0:
		return
	cooldown_left = maxf(0.0, cooldown_left - dt)
	if ring_age >= 0.0:
		ring_age += dt
		if ring_age >= RING_DURATION:
			ring_age = -1.0
	for c: Vector2i in pings.keys():
		if world != null and world.deposit_at(c).is_empty():
			pings.erase(c)
			continue
		var p: Dictionary = pings[c]
		var delay := float(p.delay)
		if delay > 0.0:
			var step := minf(delay, dt)
			delay -= step
			p.delay = delay
			var leftover := dt - step
			if delay <= 0.0 and not bool(p.chimed):
				p.chimed = true
				deposit_pinged.emit(c, str(p.type))
			if leftover > 0.0:
				p.time_left = float(p.time_left) - leftover
		else:
			if not bool(p.chimed):
				p.chimed = true
				deposit_pinged.emit(c, str(p.type))
			p.time_left = float(p.time_left) - dt
		if float(p.time_left) <= 0.0:
			pings.erase(c)
	if arrow_time_left > 0.0:
		arrow_time_left = maxf(0.0, arrow_time_left - dt)
		if arrow_time_left <= 0.0 or (world != null and arrow_target != NO_CELL and world.deposit_at(arrow_target).is_empty()):
			arrow_target = NO_CELL
			arrow_time_left = 0.0


func is_ring_active() -> bool:
	return ring_age >= 0.0 and ring_age < RING_DURATION


func ring_progress() -> float:
	return clampf(ring_age / RING_DURATION, 0.0, 1.0) if is_ring_active() else 0.0


func ring_radius_cells() -> float:
	return ring_progress() * float(pulse_range)


## True once the expanding wave has reached `cell` and its 20 s floating icon has not yet expired.
func is_ping_lit(cell: Vector2i) -> bool:
	if not pings.has(cell):
		return false
	var p: Dictionary = pings[cell]
	return float(p.delay) <= 0.0 and float(p.time_left) > 0.0


## Normalized 2D world direction from `from_px` toward `arrow_target`, or Vector2.ZERO when no arrow is active.
func arrow_direction(from_px: Vector2, world: World) -> Vector2:
	if world == null or arrow_target == NO_CELL or arrow_time_left <= 0.0:
		return Vector2.ZERO
	var diff := world.center_of(arrow_target) - from_px
	return diff.normalized() if diff.length_squared() > MIN_DIR_LEN_SQ else Vector2.ZERO


## Clears active visual timers (used on load so stale rings from an earlier run do not linger).
func reset_active() -> void:
	cooldown_left = 0.0
	ring_age = -1.0
	pings.clear()
	arrow_target = NO_CELL
	arrow_time_left = 0.0
	last_revealed.clear()

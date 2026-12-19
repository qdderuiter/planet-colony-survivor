class_name GoalTracker
extends Node
## Ticks off the colony log's goals (see `Goals`). Owned by main.gd; it listens to the world
## (mining, buildings, machine output, settlers) and to `World.goal_event` for the rest. After
## `setup`, call `refresh()` (new run) or `from_save()` (loaded run).
## Event and make/collect counters count for every unfinished goal, so nothing done early is lost;
## a goal can only finish once its chapter is open. Optional goals never hold a chapter back.

## A goal finished. `reward` is what was handed out ({} for none); not emitted while loading an old save.
signal goal_done(goal: Dictionary, reward: Dictionary)
signal changed

const NIGHT_START := 20.0  # hour the night check starts
const NIGHT_END := 5.0  # hour it ends and the check is made
const NIGHT_MIN_POWER := 0.5  # grid ratio that must hold in between
const STORM_STOCK_MIN := 0.33  # share of battery capacity left when a storm ends, for "storm_stocked"
const POLL_SECONDS := 1.0  # real seconds between checks of goals that watch stock (nothing signals when it changes)

var world: World
var done := {}  # goal id -> day it was finished (day number plus fraction of the day)
var progress := {}  # goal id -> counter of collect/make/event goals
var _night_min := 1.0
var _night_full := false  # the night being watched began at dusk (not a load in the middle of it)
var _was_night := false
var _weather_full := {}  # weather event id -> its start was watched (not a load in the middle of it)
var _weather_min := 1.0  # lowest grid ratio since the running event began
var _weather_battery := false  # a battery existed while it ran
var _bloom_dome := false  # a grow dome stood the whole running bloom (not a load in the middle of it)
var _storm_turbine := false  # a wind turbine stood the whole running storm (not a load in the middle of it)
var _poll := 0.0
var paused := false  # the world is being restored: ignore everything
var _silent := false  # finishing goals while loading: no toast, no reward


func setup(p_world: World) -> void:
	world = p_world
	world.deposit_mined.connect(_on_mined)
	world.item_made.connect(_on_made)
	world.building_placed.connect(_on_building_changed)
	world.building_removed.connect(_on_building_changed)
	world.building_upgraded.connect(_on_building_changed)
	world.goal_event.connect(note)
	world.colony.settler_added.connect(_on_settler_added)
	world.terrain_view.zones_opened.connect(note.bind("zones_opened"))
	world.weather_started.connect(_on_weather_started)
	world.weather_ended.connect(_on_weather_ended)
	_was_night = _is_night()


func _process(delta: float) -> void:
	if world == null:
		return
	if not GameClock.is_paused():
		_poll += delta
	if _poll >= POLL_SECONDS:
		_poll = 0.0
		refresh()
	if not _weather_full.is_empty():
		_weather_min = minf(_weather_min, world.power.ratio)
		_weather_battery = _weather_battery or world.power.capacity > 0.0
	var night := _is_night()
	if night:
		if not _was_night:
			_night_full = true
			_night_min = 1.0
		_night_min = minf(_night_min, world.power.ratio)
	elif _was_night:
		if _night_full and _night_min >= NIGHT_MIN_POWER:
			note("night_powered")
		_night_full = false
	_was_night = night


static func _is_night() -> bool:
	var hour := GameClock.time_of_day() * 24.0
	return hour >= NIGHT_START or hour < NIGHT_END


## A storm or aurora began: from here on the grid is watched (a goal needs the whole event).
func _on_weather_started(id: String) -> void:
	if _weather_full.is_empty():
		_weather_min = 1.0
		_weather_battery = false
	_weather_full[id] = true
	if id == "jungle_bloom":
		_bloom_dome = _built(["grow_dome"]) > 0
	if id == "dust_storm":
		_storm_turbine = _built(["wind_turbine"]) > 0


## A storm counts when the grid held above half with a battery in it; an aurora when a battery was there to charge.
func _on_weather_ended(id: String) -> void:
	if _weather_full.has(id):
		if id == "dust_storm" and _weather_battery and _weather_min >= NIGHT_MIN_POWER:
			note("storm_survived")
			if world.power.capacity > 0.0 and world.power.stored >= world.power.capacity * STORM_STOCK_MIN:
				note("storm_stocked")
		elif id == "jungle_bloom" and _bloom_dome and _built(["grow_dome"]) > 0:
			note("bloom_seen")
		elif id == "aurora" and _weather_battery:
			note("aurora_seen")
		if id == "dust_storm" and _storm_turbine and _built(["wind_turbine"]) > 0:
			note("turbine_storm")
	_weather_full.erase(id)


# --- Questions ----------------------------------------------------------------

## The chapter being worked on (1-based); chapter_count() + 1 once every goal is done.
func current_chapter() -> int:
	for c in range(1, Goals.chapter_count() + 1):
		for g in Goals.in_chapter(c):
			if not done.has(g.id) and not Goals.is_optional(g):
				return c
	return Goals.chapter_count() + 1


## Unfinished goals of the open chapter in table order, then optional ones left open by earlier chapters.
func active_goals() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for g in Goals.in_chapter(current_chapter()):
		if not done.has(g.id):
			out.append(g)
	out.append_array(left_over_goals())
	return out


## Unfinished optional goals of the chapters already finished.
func left_over_goals() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for c in range(1, current_chapter()):
		for g in Goals.in_chapter(c):
			if not done.has(g.id):
				out.append(g)
	return out


## The goal the HUD line shows, or {} when everything is done.
func next_goal() -> Dictionary:
	var list := active_goals()
	return list[0] if not list.is_empty() else {}


func is_done(id: String) -> bool:
	return done.has(id)


## How far along a goal is (capped at its count).
func progress_of(g: Dictionary) -> int:
	if done.has(g.id):
		return Goals.count_of(g)
	return mini(_measure(g), Goals.count_of(g))


## Day number the goal was finished on (0 when it is not done).
func day_done(id: String) -> int:
	return int(floorf(float(done[id]))) if done.has(id) else 0


## Day the last goal of a chapter was finished on (0 while it is open).
func chapter_day(chapter: int) -> int:
	var last := 0.0
	for g in Goals.in_chapter(chapter):
		if Goals.is_optional(g):
			continue
		if not done.has(g.id):
			return 0
		last = maxf(last, float(done[g.id]))
	return int(floorf(last))


# --- Events -------------------------------------------------------------------

## Something happened that a goal may be waiting for (`GoalTracker.note("settler_arrived")`).
func note(event: String, n := 1) -> void:
	_count_where(func(c: Dictionary) -> bool: return c.kind == "event" and c.name == event, n)


func _on_mined(_cell: Vector2i, item: String) -> void:
	_count_where(func(c: Dictionary) -> bool: return c.kind == "collect" and c.item == item, 1)


func _on_made(item: String, n: int) -> void:
	_count_where(func(c: Dictionary) -> bool: return c.kind == "make" and c.item == item, n)
	if paused:
		return
	# "Made N in one day": the best total over a sliding game day (counted by `Stats`), kept as the goal's counter.
	var total := world.stats.made_within(item, GameClock.DAY_LENGTH) if world.stats != null else 0
	for g in Goals.GOALS:
		if not done.has(g.id) and g.check.kind == "daily" and g.check.item == item:
			progress[g.id] = maxi(int(progress.get(g.id, 0)), total)
	refresh()


func _on_building_changed(_b: Building) -> void:
	refresh()


func _on_settler_added(_s: Settler) -> void:
	note("settler_arrived")
	refresh()


## Adds `n` to the counter of every unfinished goal whose check `match_check` accepts.
func _count_where(match_check: Callable, n: int) -> void:
	if paused:
		return
	for g in Goals.GOALS:
		if not done.has(g.id) and match_check.call(g.check):
			progress[g.id] = int(progress.get(g.id, 0)) + n
	refresh()


## The current value of a goal's counter.
func _measure(g: Dictionary) -> int:
	var c: Dictionary = g.check
	match c.kind:
		"build":
			return _built([c.id])
		"build_any":
			return _built(c.ids)
		"settlers":
			return world.colony.settlers.size() if world != null else 0
		"stock":
			return _stored(c.item)
		_:
			return int(progress.get(g.id, 0))


## How many of `item` sit in crates, silos and the crash pod.
func _stored(item: String) -> int:
	var n := 0
	if world == null:
		return 0
	for b: Building in world.buildings.values():
		if b.is_storage() and b.storage != null:
			n += b.storage.count(item)
	return n


func _built(ids: Array) -> int:
	var n := 0
	if world == null:
		return 0
	for b: Building in world.buildings.values():
		if ids.any(func(id: String) -> bool: return Buildings.counts_as(b.id, id)):
			n += 1
	return n


## Finishes every goal of the open chapter that is met, and opens the next chapter when it is done.
func refresh() -> void:
	if world == null or paused:
		return
	var any := false
	var again := true
	while again:
		again = false
		for g in active_goals():
			if _measure(g) >= Goals.count_of(g):
				_finish(g)
				any = true
				again = true  # may have opened a chapter whose goals are already true
	if any:
		changed.emit()


func _finish(g: Dictionary) -> void:
	done[g.id] = float(GameClock.day_number()) + GameClock.time_of_day()
	var reward: Dictionary = {} if _silent else g.get("reward", {})
	if not reward.is_empty():
		world.give_items(reward)
	if not _silent:
		goal_done.emit(g, reward)
		world.goal_finished.emit()


# --- Saving -------------------------------------------------------------------

func to_save() -> Dictionary:
	return {"done": done.duplicate(), "progress": progress.duplicate()}


## Restores the log. Without saved data (an old save) the log starts empty and the goals that are
## already true (buildings, settlers) are ticked off quietly.
func from_save(d: Dictionary) -> void:
	done.clear()
	progress.clear()
	var saved: Dictionary = d.get("done", {})
	for id: String in saved:
		if not Goals.row(id).is_empty():
			done[id] = float(saved[id])
	var counts: Dictionary = d.get("progress", {})
	for id: String in counts:
		if not Goals.row(id).is_empty():  # ids from an older version (stay_alive) are dropped
			progress[id] = int(counts[id])
	_silent = d.is_empty()
	refresh()
	_silent = false
	changed.emit()

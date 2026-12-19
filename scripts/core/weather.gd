class_name Weather
extends RefCounted
## Planet weather and sky events: rows in `EVENTS`, no state. Which day an event falls on is a pure function
## of the world seed, so a save only needs the seed (and the small `seen` tally the world keeps).
## Every `cycle` days one day is picked per event at random, never before `first_day`, so a storm is never
## more than 2 * cycle - 1 days away. Hours are absolute game hours: 0 is the first midnight, day N starts at
## hour (N - 1) * 24 (see `GameClock.absolute_hours`). Nothing here hurts anything: machines just slow down.
## Row: name, first_day, cycle (days), start (hour of day), hours (duration), warn (hours of warning, 0 = none),
## solar (multiplier on solar output), trickle (battery charge per game second as a share of capacity),
## haze (tint colour) and haze_strength (0..1 at full effect), good (a positive event), note (HUD line),
## tip (what the warning adds), grow (optional multiplier on grow domes, default 1), water (optional units of water
## per game hour that reach shore pump tanks and machines that run on water, default 0).

const EVENTS := {
	"dust_storm": {"name": "Dust storm", "first_day": 3, "cycle": 4, "start": 6.0, "hours": 13.0, "warn": 12.0,
		"solar": 0.3, "trickle": 0.0, "haze": Color(0.78, 0.46, 0.22), "haze_strength": 0.75, "good": false,
		"note": "solar down 70%", "tip": "Charge your batteries!"},
	"aurora": {"name": "Aurora night", "first_day": 2, "cycle": 5, "start": 21.0, "hours": 8.0, "warn": 0.0,
		"solar": 1.0, "trickle": 0.0025, "haze": Color(0.45, 0.95, 0.75), "haze_strength": 0.0, "good": true,
		"note": "batteries charge from the sky", "tip": ""},
	# A few hours after dusk: shooting stars, and a rare deposit lands near the base (World.spawn_meteor). Harmless.
	"meteor_shower": {"name": "Meteor shower", "first_day": 4, "cycle": 8, "start": 22.0, "hours": 3.0, "warn": 6.0,
		"solar": 1.0, "trickle": 0.0, "haze": Color(0.95, 0.8, 0.6), "haze_strength": 0.0, "good": true,
		"note": "a rare deposit lands near the base", "tip": "Watch the night sky."},
	# Two days of lush growth: grow domes run faster.
	"jungle_bloom": {"name": "Jungle bloom", "first_day": 5, "cycle": 8, "start": 6.0, "hours": 48.0, "warn": 12.0,
		"solar": 1.0, "trickle": 0.0, "haze": Color(0.55, 0.9, 0.5), "haze_strength": 0.0, "good": true,
		"note": "grow domes grow 50% faster", "tip": "Keep your grow domes watered.", "grow": 1.5},
	# Soft daytime rain: dimmer solar, lusher crops, and tanks slowly fill.
	"rain": {"name": "Rain", "first_day": 2, "cycle": 3, "start": 10.0, "hours": 8.0, "warn": 6.0,
		"solar": 0.6, "trickle": 0.0, "haze": Color(0.55, 0.64, 0.76), "haze_strength": 0.3, "good": true,
		"note": "water tanks refill, crops grow 25% faster", "tip": "Solar will dip.", "grow": 1.25, "water": 1},
	# From first light: looks only (WeatherFx hides the far map, lamps glow).
	"fog": {"name": "Morning fog", "first_day": 2, "cycle": 4, "start": 5.0, "hours": 6.0, "warn": 0.0,
		"solar": 1.0, "trickle": 0.0, "haze": Color.WHITE, "haze_strength": 0.5, "good": false,
		"note": "hard to see far", "tip": ""},
	"clear_spell": {"name": "Clear spell", "first_day": 2, "cycle": 5, "start": 8.0, "hours": 9.0, "warn": 0.0,
		"solar": 1.15, "trickle": 0.0, "haze": Color(1.0, 0.95, 0.8), "haze_strength": 0.0, "good": true,
		"note": "solar up 15%", "tip": ""},
}

const RAMP_HOURS := 1.0  # an event fades in and out over this long
const HOURS_PER_DAY := 24.0
const MID_HOUR := 0.5  # game hours into an hour where `water_between` asks whether it rained
const WIND_LEVELS := 1000  # distinct wind values an hour can take before they are scaled to 0..1

## The world seed, set when a world is built (World.build); the `_now` helpers read it and the game clock.
static var world_seed := 0


# --- Schedule -------------------------------------------------------------------

## True when event `id` falls on day `day` (1-based) of a world with this seed.
static func is_on_day(seed_value: int, id: String, day: int) -> bool:
	var e: Dictionary = EVENTS[id]
	var first: int = e.first_day
	if day < first:
		return false
	var cycle: int = e.cycle
	var window := (day - first) / cycle
	var pick := _mix(seed_value, id, window) % cycle
	return day == first + window * cycle + pick


## Hours into the run the event of day `day` starts at (the event must be on that day).
static func start_hour(id: String, day: int) -> float:
	return (day - 1) * HOURS_PER_DAY + float(EVENTS[id].start)


## First day (1-based) on which event `id` happens, searching up to `limit` days.
static func first_day_of(seed_value: int, id: String, limit := 40) -> int:
	for day in range(1, limit + 1):
		if is_on_day(seed_value, id, day):
			return day
	return 0


## Strength 0..1 of event `id` at absolute hour `hours`: fades in and out over RAMP_HOURS.
static func intensity(seed_value: int, id: String, hours: float) -> float:
	var e: Dictionary = EVENTS[id]
	var today := int(floorf(hours / HOURS_PER_DAY)) + 1
	for day in _days_back(id, today):  # an event that began earlier may run past midnight
		if day < 1 or not is_on_day(seed_value, id, day):
			continue
		var begin := start_hour(id, day)
		var end: float = begin + float(e.hours)
		if hours >= begin and hours <= end:
			return clampf(minf(hours - begin, end - hours) / RAMP_HOURS, 0.0, 1.0)
	return 0.0


## Ids of the events that are on at absolute hour `hours`.
static func active_ids(seed_value: int, hours: float) -> Array[String]:
	var out: Array[String] = []
	for id: String in EVENTS:
		if intensity(seed_value, id, hours) > 0.0:
			out.append(id)
	return out


## The event to warn about: one that has a warning and starts within its warning time, a hard one (storm)
## before a good one, then the soonest. {id, in_hours}, or {}.
static func warning(seed_value: int, hours: float) -> Dictionary:
	var today := int(floorf(hours / HOURS_PER_DAY)) + 1
	var best := {}
	for id: String in EVENTS:
		var warn: float = EVENTS[id].warn
		if warn <= 0.0:
			continue
		for day in [today, today + 1]:
			if not is_on_day(seed_value, id, day):
				continue
			var ahead := start_hour(id, day) - hours
			if ahead <= 0.0 or ahead > warn:
				continue
			var better: bool = best.is_empty() or (not EVENTS[id].good and EVENTS[best.id].good) \
				or (EVENTS[id].good == EVENTS[best.id].good and ahead < float(best.in_hours))
			if better:
				best = {"id": id, "in_hours": ahead}
	return best


# --- Effects --------------------------------------------------------------------

## Multiplier on solar output (1 = clear sky).
static func solar_mult(seed_value: int, hours: float) -> float:
	var m := 1.0
	for id: String in EVENTS:
		var s := intensity(seed_value, id, hours)
		if s > 0.0:
			m *= lerpf(1.0, float(EVENTS[id].solar), s)
	return m


## Multiplier on grow dome speed (1 = no bloom).
static func grow_mult(seed_value: int, hours: float) -> float:
	var m := 1.0
	for id: String in EVENTS:
		var s := intensity(seed_value, id, hours)
		if s > 0.0:
			m *= lerpf(1.0, float(EVENTS[id].get("grow", 1.0)), s)
	return m


## Units of water the rain delivers for the whole game hours after `from_hour` up to `to_hour`. An hour counts
## when the event was on halfway through it, so an 8 h shower gives exactly 8 hours of water.
static func water_between(seed_value: int, from_hour: int, to_hour: int) -> int:
	var total := 0
	for hour in range(from_hour + 1, to_hour + 1):
		for id: String in EVENTS:
			if intensity(seed_value, id, hour - 1 + MID_HOUR) > 0.0:
				total += int(EVENTS[id].get("water", 0))
	return total


## Battery charge per game second as a share of total capacity (the aurora trickle).
static func trickle(seed_value: int, hours: float) -> float:
	var t := 0.0
	for id: String in EVENTS:
		t += float(EVENTS[id].trickle) * intensity(seed_value, id, hours)
	return t


## Wind strength 0..1 at absolute hour `hours`: one value per game hour, a function of the seed, eased between
## neighbouring hours so the wind drifts instead of jumping. Same seed and hour, same wind.
static func wind(seed_value: int, hours: float) -> float:
	var whole := floorf(hours)
	var t := hours - whole
	var eased := t * t * (3.0 - 2.0 * t)  # smoothstep: each hour is flat where its neighbour takes over
	return lerpf(_wind_at_hour(seed_value, int(whole)), _wind_at_hour(seed_value, int(whole) + 1), eased)


## The wind value of one whole hour: `_mix` is 0 or more, so the modulo gives one of WIND_LEVELS steps.
static func _wind_at_hour(seed_value: int, hour: int) -> float:
	return float(_mix(seed_value, "wind", hour) % WIND_LEVELS) / float(WIND_LEVELS - 1)


## Sky tint {color, strength}: the strongest haze among the active events (strength 0 = clear).
static func haze(seed_value: int, hours: float) -> Dictionary:
	var best := {"color": Color.WHITE, "strength": 0.0}
	for id: String in EVENTS:
		var s := intensity(seed_value, id, hours) * float(EVENTS[id].haze_strength)
		if s > float(best.strength):
			best = {"color": EVENTS[id].haze, "strength": s}
	return best


## The HUD line for this moment ("" when the sky is calm): a warning ahead of an event, or what is on now.
static func status_text(seed_value: int, hours: float) -> String:
	for id in active_ids(seed_value, hours):
		var e: Dictionary = EVENTS[id]
		var end := fposmod(event_start(seed_value, id, hours) + float(e.hours), HOURS_PER_DAY)
		return "%s until %02d:%02d: %s" % [e.name, int(end), int((end - floorf(end)) * 60.0), e.note]
	var w := warning(seed_value, hours)
	if not w.is_empty():
		var e: Dictionary = EVENTS[w.id]
		return ("%s in %d h: %s. %s" % [e.name, int(ceilf(float(w.in_hours))), e.note, e.tip]).strip_edges()
	return ""


## Pure forecast for the next `n` days after `day` (day + 1 .. day + n) using `seed_value`.
## Each entry: {day, events: [{id, name, start, hours, solar, grow, water, good, note}], primary_id}.
static func forecast_for(seed_value: int, day: int, n := 3) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for offset in range(1, n + 1):
		var d := day + offset
		var events: Array[Dictionary] = []
		var primary_id := ""
		for id: String in EVENTS:
			if is_on_day(seed_value, id, d):
				var e: Dictionary = EVENTS[id]
				events.append({
					"id": id,
					"name": str(e.name),
					"start": float(e.start),
					"hours": float(e.hours),
					"solar": float(e.solar),
					"grow": float(e.get("grow", 1.0)),
					"water": int(e.get("water", 0)),
					"good": bool(e.good),
					"note": str(e.note),
				})
		if not events.is_empty():
			primary_id = str(events[0].id)
			for ev in events:
				if not bool(ev.good):
					primary_id = str(ev.id)
					break
		out.append({"day": d, "events": events, "primary_id": primary_id})
	return out


## Next `n` days of weather using the current world seed.
static func forecast(day: int, n := 3) -> Array[Dictionary]:
	return forecast_for(world_seed, day, n)


## Hover card text for a forecast day entry, listing start hour and solar/grow effects from the data row.
static func forecast_tooltip(entry: Dictionary) -> String:
	var d := int(entry.get("day", 1))
	var events: Array = entry.get("events", [])
	if events.is_empty():
		return "Day %d: Clear sky (solar 100%%, grow 100%%)" % d
	var lines: Array[String] = ["Day %d:" % d]
	for ev in events:
		var h := int(ev.start)
		var m := int((float(ev.start) - float(h)) * 60.0)
		var solar_pct := roundi(float(ev.solar) * 100.0)
		var grow_pct := roundi(float(ev.grow) * 100.0)
		lines.append("%s at %02d:%02d — solar %d%%, grow %d%% (%s)" % [
			str(ev.name), h, m, solar_pct, grow_pct, str(ev.note)
		])
	return "\n".join(lines)


## Today and the days before it that a run of event `id` could still have begun on.
static func _days_back(id: String, today: int) -> Array[int]:
	var out: Array[int] = []
	for back in range(int(ceilf(float(EVENTS[id].hours) / HOURS_PER_DAY)) + 1):
		out.append(today - back)
	return out


## Start hour of the run of event `id` that contains `hours` (the event must be on).
static func event_start(seed_value: int, id: String, hours: float) -> float:
	var today := int(floorf(hours / HOURS_PER_DAY)) + 1
	for day in _days_back(id, today):
		if day >= 1 and is_on_day(seed_value, id, day):
			var begin := start_hour(id, day)
			if hours >= begin and hours <= begin + float(EVENTS[id].hours):
				return begin
	return 0.0


# --- Now (this world, this clock) ------------------------------------------------

static func solar_mult_now() -> float:
	return solar_mult(world_seed, GameClock.absolute_hours())


static func trickle_now() -> float:
	return trickle(world_seed, GameClock.absolute_hours())


static func grow_mult_now() -> float:
	return grow_mult(world_seed, GameClock.absolute_hours())


static func haze_now() -> Dictionary:
	return haze(world_seed, GameClock.absolute_hours())


static func status_now() -> String:
	return status_text(world_seed, GameClock.absolute_hours())


static func active_now() -> Array[String]:
	return active_ids(world_seed, GameClock.absolute_hours())


static func wind_now() -> float:
	return wind(world_seed, GameClock.absolute_hours())


## Dust storm strength 0..1 right now (wind turbines read it).
static func storm_now() -> float:
	return intensity(world_seed, "dust_storm", GameClock.absolute_hours())


static func intensity_now(id: String) -> float:
	return intensity(world_seed, id, GameClock.absolute_hours())


## Small integer hash of seed, event id and window number (stable across runs and platforms).
static func _mix(seed_value: int, id: String, window: int) -> int:
	var h := seed_value * 73856093 + window * 19349663 + id.hash() % 1000003 * 83492791
	h = (h ^ (h >> 13)) * 1274126177
	return absi(h ^ (h >> 16))

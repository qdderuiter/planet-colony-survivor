class_name Ambience
extends Node
## Adaptive 5-layer ambient soundscape (wind, birds, crickets, water, storm) routed to the Ambience bus,
## plus rain droplets while it rains (#218).
## Layer gains follow the hour of day, region under the camera, nearby water, weather (#134), camera zoom,
## and pause-menu ducking, crossfading linearly in gain space over 3.0 s while keeping total gain <= -3 dB.
## WAV loops in assets/audio/ are procedurally synthesised by tools/audio/make_sounds.py (CC0).
##
## Documented reference gains (zoom = 1.25, wind_strength = 0.5):
## - dawn_plains  (06:00, RED_PLAINS): wind 0.18, birds 0.16, crickets 0.07, water 0.00,  storm 0.00
## - night_jungle (23:00, JUNGLE):     wind 0.10, birds 0.00, crickets 0.28, water 0.00,  storm 0.00
## - shore_day    (12:00, SHORE):      wind 0.16, birds 0.09, crickets 0.00, water 0.256, storm 0.00
## - storm        (12:00, RED_PLAINS): wind 0.30, birds 0.018,crickets 0.00, water 0.00,  storm 0.34
## - paused       (12:00, RED_PLAINS): wind 0.09, birds 0.06, crickets 0.00, water 0.00,  storm 0.00
## - highlands    (12:00, HIGHLANDS):  wind 0.36, birds 0.06, crickets 0.00, water 0.00,  storm 0.00

const DIR := "res://assets/audio/"
const LAYERS: Array[String] = ["wind", "birds", "crickets", "water", "storm"]
const CHECK_INTERVAL := 0.25  # seconds between world/weather scans
const CROSSFADE_SECONDS := 3.0  # seconds for a complete crossfade between target layer states
const TARGET_EPSILON := 0.002  # minimum linear gain delta that triggers a fresh 3 s crossfade
const WATER_RADIUS := 7  # cells scanned around the camera focus for water proximity
const WATER_FULL_CELLS := 40.0  # water cell count within WATER_RADIUS for 100% water proximity
const SHORE_WATER_FLOOR := 0.8  # minimum water share when the camera sits over a SHORE region
const RAIN_DB := -12.0  # droplets at full rain (#218)
const SILENT_DB := -60.0  # dB floor treated as silent on AudioStreamPlayer
const SILENT_GAIN := 0.001  # linear gain at or below which SILENT_DB is applied
const BYTES_PER_SAMPLE := 2  # 16-bit mono PCM bytes per sample
const MIN_SUM_GAIN := 0.0001  # floor passed to linear_to_db in sum_db
const MAX_SUM_DB := -3.0  # combined linear gain of all 5 layers must never exceed -3 dB
const MAX_SUM_GAIN := 0.68  # -3.35 dB linear cap, safely under db_to_linear(-3.0) = 0.7079
const PAUSE_DUCK_GAIN := 0.5  # -6.02 dB duck applied while the pause menu is open
const DEFAULT_ZOOM := 1.25  # reference gameplay zoom where zoom multipliers equal 1.0
const ZOOM_SPAN := 1.25  # normalization span around DEFAULT_ZOOM
const ZOOM_NORM_MIN := -0.36  # normalized zoom at CameraRig.ZOOM_MIN (0.8)
const ZOOM_NORM_MAX := 1.0  # normalized zoom at CameraRig.ZOOM_MAX (2.5)
const DETAIL_ZOOM_SLOPE := 0.16  # ground layers (birds, crickets, water) rise when zoomed in
const SKY_ZOOM_SLOPE := 0.10  # wide layers (wind, storm) open up when zoomed out
const DEFAULT_WIND := 0.5  # neutral Weather.wind value where wind multiplier equals 1.0
const WIND_WEATHER_MIN := 0.75  # wind multiplier on a dead-calm hour (wind_strength = 0)
const WIND_WEATHER_MAX := 1.25  # wind multiplier on a gusty hour (wind_strength = 1)
const STORM_WIND_BOOST := 0.12  # extra linear wind gain at full storm intensity
const STORM_BASE_GAIN := 0.34  # distant thunder and storm rumble gain at full storm intensity
const WATER_BASE_GAIN := 0.32  # lapping water gain at 100% water proximity
const STORM_BIRD_DAMP := 0.85  # share of birdsong suppressed at full storm intensity
const STORM_CRICKET_DAMP := 0.80  # share of crickets suppressed at full storm intensity
const HOURS_PER_DAY := 24.0  # game hours in a full day cycle
const DAWN_START := 5.0  # hour when dawn light and birds begin
const DAWN_PEAK := 6.0  # hour when dawn chorus reaches full strength
const DAY_FULL_START := 7.0  # hour when night crickets finish fading out
const MORNING_END := 9.0  # hour when dawn bird chorus begins settling toward midday
const MIDDAY_START := 11.0  # hour when daytime birds reach steady midday level
const MIDDAY_BIRD_LEVEL := 0.75  # daytime bird factor relative to dawn chorus peak
const DUSK_BIRD_FADE := 18.0  # hour when daytime birds start winding down for evening
const DUSK_START := 19.0  # hour when evening crickets start emerging
const BIRD_NIGHT_START := 20.5  # hour when birds fall completely silent
const NIGHT_FULL_START := 21.0  # hour when night crickets reach full strength

const WIND_BY_REGION := {
	WorldGen.Region.RED_PLAINS: 0.18,
	WorldGen.Region.JUNGLE: 0.10,
	WorldGen.Region.HIGHLANDS: 0.36,
	WorldGen.Region.SHORE: 0.16,
}
const BIRDS_BY_REGION := {
	WorldGen.Region.RED_PLAINS: 0.16,
	WorldGen.Region.JUNGLE: 0.24,
	WorldGen.Region.HIGHLANDS: 0.08,
	WorldGen.Region.SHORE: 0.12,
}
const CRICKETS_BY_REGION := {
	WorldGen.Region.RED_PLAINS: 0.14,
	WorldGen.Region.JUNGLE: 0.28,
	WorldGen.Region.HIGHLANDS: 0.04,
	WorldGen.Region.SHORE: 0.08,
}

## Six documented reference states and their exact expected linear layer gains.
const TEST_STATES := {
	"dawn_plains": {
		"hour": 6.0, "region": WorldGen.Region.RED_PLAINS, "water_share": 0.0,
		"storm": 0.0, "zoom": 1.25, "paused": false, "wind_strength": 0.5,
		"expected": {"wind": 0.18, "birds": 0.16, "crickets": 0.07, "water": 0.0, "storm": 0.0},
	},
	"night_jungle": {
		"hour": 23.0, "region": WorldGen.Region.JUNGLE, "water_share": 0.0,
		"storm": 0.0, "zoom": 1.25, "paused": false, "wind_strength": 0.5,
		"expected": {"wind": 0.10, "birds": 0.0, "crickets": 0.28, "water": 0.0, "storm": 0.0},
	},
	"shore_day": {
		"hour": 12.0, "region": WorldGen.Region.SHORE, "water_share": 0.8,
		"storm": 0.0, "zoom": 1.25, "paused": false, "wind_strength": 0.5,
		"expected": {"wind": 0.16, "birds": 0.09, "crickets": 0.0, "water": 0.256, "storm": 0.0},
	},
	"storm": {
		"hour": 12.0, "region": WorldGen.Region.RED_PLAINS, "water_share": 0.0,
		"storm": 1.0, "zoom": 1.25, "paused": false, "wind_strength": 0.5,
		"expected": {"wind": 0.30, "birds": 0.018, "crickets": 0.0, "water": 0.0, "storm": 0.34},
	},
	"paused": {
		"hour": 12.0, "region": WorldGen.Region.RED_PLAINS, "water_share": 0.0,
		"storm": 0.0, "zoom": 1.25, "paused": true, "wind_strength": 0.5,
		"expected": {"wind": 0.09, "birds": 0.06, "crickets": 0.0, "water": 0.0, "storm": 0.0},
	},
	"highlands": {
		"hour": 12.0, "region": WorldGen.Region.HIGHLANDS, "water_share": 0.0,
		"storm": 0.0, "zoom": 1.25, "paused": false, "wind_strength": 0.5,
		"expected": {"wind": 0.36, "birds": 0.06, "crickets": 0.0, "water": 0.0, "storm": 0.0},
	},
}

var world: World
var player: Node2D
var camera: CameraRig
var current_gains: Dictionary = {}
var _from_gains: Dictionary = {}
var _target_gains: Dictionary = {}
var _players: Dictionary = {}  # layer name -> AudioStreamPlayer
var _rain: AudioStreamPlayer
var _fade_elapsed := CROSSFADE_SECONDS
var _timer := 0.0
var _last_paused := false


func _ready() -> void:
	GameSettings.ensure_buses()
	var init_paused := is_game_paused()
	var init_gains := layer_gains(
		GameClock.time_of_day() * HOURS_PER_DAY,
		WorldGen.Region.RED_PLAINS,
		0.0,
		0.0,
		DEFAULT_ZOOM,
		init_paused,
		DEFAULT_WIND
	)
	current_gains = init_gains.duplicate()
	_from_gains = init_gains.duplicate()
	_target_gains = init_gains.duplicate()
	_fade_elapsed = CROSSFADE_SECONDS
	_last_paused = init_paused
	for layer: String in LAYERS:
		var g: float = current_gains[layer]
		_players[layer] = _loop(layer, gain_to_db(g))
	_rain = _loop("rain", SILENT_DB)


## Loads a looping ambience WAV and starts playback on the Ambience bus.
func _loop(file: String, db: float) -> AudioStreamPlayer:
	var p := AudioStreamPlayer.new()
	var s: AudioStreamWAV = load(DIR + file + ".wav")
	s.loop_mode = AudioStreamWAV.LOOP_FORWARD
	s.loop_end = s.data.size() / BYTES_PER_SAMPLE
	p.stream = s
	p.bus = GameSettings.BUS_AMBIENCE
	p.volume_db = db
	add_child(p)
	p.play()
	return p


func _process(delta: float) -> void:
	if world != null and (player != null or camera != null):
		_timer -= delta
		var paused_now := is_game_paused()
		if _timer <= 0.0 or paused_now != _last_paused:
			_timer = CHECK_INTERVAL
			_last_paused = paused_now
			_look_around()
	step_crossfade(delta)


## True whenever the pause menu is up or game speed is 0 (P / pause button, #346).
static func is_game_paused() -> bool:
	return GameSession.menu_open or GameClock.is_paused()


## Sets a new target gain dictionary and begins a 3.0 s linear crossfade if any layer changed.
func set_target_gains(next_gains: Dictionary, force_restart := false) -> void:
	if current_gains.is_empty():
		for layer: String in LAYERS:
			current_gains[layer] = 0.0
	var changed := force_restart or _target_gains.is_empty()
	if not changed:
		for layer: String in LAYERS:
			if absf(float(next_gains.get(layer, 0.0)) - float(_target_gains.get(layer, 0.0))) > TARGET_EPSILON:
				changed = true
				break
	if not changed:
		return
	_from_gains = current_gains.duplicate()
	_target_gains.clear()
	for layer: String in LAYERS:
		_target_gains[layer] = clampf(float(next_gains.get(layer, 0.0)), 0.0, MAX_SUM_GAIN)
	var capped := _cap_sum(_target_gains)
	_target_gains = capped
	_fade_elapsed = 0.0


## Immediately snaps current_gains and AudioStreamPlayer volumes to `gains` with no fade remaining.
func snap_to_gains(gains: Dictionary) -> void:
	var clean := {}
	for layer: String in LAYERS:
		clean[layer] = clampf(float(gains.get(layer, 0.0)), 0.0, MAX_SUM_GAIN)
	clean = _cap_sum(clean)
	current_gains = clean.duplicate()
	_from_gains = clean.duplicate()
	_target_gains = clean.duplicate()
	_fade_elapsed = CROSSFADE_SECONDS
	_apply_player_volumes()


## Advances the active 3.0 s crossfade by `delta` seconds and updates AudioStreamPlayer volumes.
func step_crossfade(delta: float) -> void:
	if _target_gains.is_empty():
		return
	_fade_elapsed = clampf(_fade_elapsed + maxf(delta, 0.0), 0.0, CROSSFADE_SECONDS)
	var t := 1.0 if CROSSFADE_SECONDS <= 0.0 else (_fade_elapsed / CROSSFADE_SECONDS)
	for layer: String in LAYERS:
		var g0: float = _from_gains.get(layer, 0.0)
		var g1: float = _target_gains.get(layer, 0.0)
		current_gains[layer] = lerpf(g0, g1, t)
	_apply_player_volumes()
	if _rain != null:
		_rain.volume_db = lerpf(SILENT_DB, RAIN_DB, Weather.intensity_now("rain"))
		_rain.stream_paused = GameClock.is_paused()  # drops hang still on pause, so they are silent too


## Progress 0..1 of the current 3.0 s crossfade (1.0 when complete).
func crossfade_progress() -> float:
	return 1.0 if CROSSFADE_SECONDS <= 0.0 else clampf(_fade_elapsed / CROSSFADE_SECONDS, 0.0, 1.0)


func _apply_player_volumes() -> void:
	for layer: String in _players:
		var p: AudioStreamPlayer = _players[layer]
		var g: float = current_gains.get(layer, 0.0)
		p.volume_db = gain_to_db(g)


func _look_around() -> void:
	var cam := _resolve_camera()
	var focus := player.global_position if player != null else Vector2.ZERO
	var zoom := DEFAULT_ZOOM
	if cam != null:
		focus = cam.focus_px()
		zoom = cam.zoom
	var cell := world.cell_of(focus)
	var region := world.gen.region_at(cell)
	var water_cells := 0
	for dy in range(-WATER_RADIUS, WATER_RADIUS + 1):
		for dx in range(-WATER_RADIUS, WATER_RADIUS + 1):
			if world.is_water(cell + Vector2i(dx, dy)):
				water_cells += 1
	var water_share := clampf(float(water_cells) / WATER_FULL_CELLS, 0.0, 1.0)
	var hour := GameClock.time_of_day() * HOURS_PER_DAY
	var next := layer_gains(
		hour,
		region,
		water_share,
		Weather.storm_now(),
		zoom,
		is_game_paused(),
		Weather.wind_now()
	)
	set_target_gains(next)


func _resolve_camera() -> CameraRig:
	if camera != null:
		return camera
	if is_inside_tree() and get_viewport() != null:
		return get_viewport().get_camera_3d() as CameraRig
	return null


## Pure linear gain calculator (0..MAX_SUM_GAIN per layer) for the 5 ambience loops.
static func layer_gains(
	hour: float,
	region: int,
	water_share := 0.0,
	storm := 0.0,
	zoom := DEFAULT_ZOOM,
	paused := false,
	wind_strength := DEFAULT_WIND
) -> Dictionary:
	var h := fposmod(hour, HOURS_PER_DAY)
	var s := clampf(storm, 0.0, 1.0)
	var w_weather := lerpf(WIND_WEATHER_MIN, WIND_WEATHER_MAX, clampf(wind_strength, 0.0, 1.0))
	var z_norm := clampf((zoom - DEFAULT_ZOOM) / ZOOM_SPAN, ZOOM_NORM_MIN, ZOOM_NORM_MAX)
	var detail_zoom := 1.0 + DETAIL_ZOOM_SLOPE * z_norm
	var sky_zoom := 1.0 - SKY_ZOOM_SLOPE * z_norm

	var wind_base: float = WIND_BY_REGION.get(region, WIND_BY_REGION[WorldGen.Region.RED_PLAINS])
	var wind := (wind_base * w_weather + STORM_WIND_BOOST * s) * sky_zoom

	var bird_base: float = BIRDS_BY_REGION.get(region, BIRDS_BY_REGION[WorldGen.Region.SHORE])
	var birds := bird_base * _bird_hour_factor(h) * (1.0 - STORM_BIRD_DAMP * s) * detail_zoom

	var cricket_base: float = CRICKETS_BY_REGION.get(region, CRICKETS_BY_REGION[WorldGen.Region.RED_PLAINS])
	var crickets := cricket_base * _night_factor(h) * (1.0 - STORM_CRICKET_DAMP * s) * detail_zoom

	var eff_water := clampf(water_share, 0.0, 1.0)
	if region == WorldGen.Region.SHORE:
		eff_water = maxf(eff_water, SHORE_WATER_FLOOR)
	var water := WATER_BASE_GAIN * eff_water * detail_zoom

	var storm_gain := STORM_BASE_GAIN * s * sky_zoom

	var duck := PAUSE_DUCK_GAIN if paused else 1.0
	var out := {
		"wind": wind * duck,
		"birds": birds * duck,
		"crickets": crickets * duck,
		"water": water * duck,
		"storm": storm_gain * duck,
	}
	return _cap_sum(out)


## Pure dB volume calculator matching `layer_gains` for each of the 5 ambience loops.
static func layer_volumes_db(
	hour: float,
	region: int,
	water_share := 0.0,
	storm := 0.0,
	zoom := DEFAULT_ZOOM,
	paused := false,
	wind_strength := DEFAULT_WIND
) -> Dictionary:
	var gains := layer_gains(hour, region, water_share, storm, zoom, paused, wind_strength)
	var out := {}
	for layer: String in LAYERS:
		var g: float = gains[layer]
		out[layer] = gain_to_db(g)
	return out


## Converts linear gain (0..1) to dB, clamping near-zero gains to SILENT_DB.
static func gain_to_db(gain: float) -> float:
	if gain <= SILENT_GAIN:
		return SILENT_DB
	return maxf(linear_to_db(gain), SILENT_DB)


## Combined linear amplitude sum across all 5 layers.
static func sum_gain(gains: Dictionary) -> float:
	var total := 0.0
	for layer: String in LAYERS:
		total += maxf(float(gains.get(layer, 0.0)), 0.0)
	return total


## Combined amplitude sum in dB (always <= -3.0 dB for any output of `layer_gains` or `step_crossfade`).
static func sum_db(gains: Dictionary) -> float:
	return linear_to_db(maxf(sum_gain(gains), MIN_SUM_GAIN))


static func _cap_sum(gains: Dictionary) -> Dictionary:
	var total := sum_gain(gains)
	if total <= MAX_SUM_GAIN or total <= 0.0:
		return gains
	var scale := MAX_SUM_GAIN / total
	var capped := {}
	for layer: String in LAYERS:
		capped[layer] = float(gains.get(layer, 0.0)) * scale
	return capped


## Dawn chorus peaks 06:00..09:00 (1.0), settles to 0.75 across midday, and fades out by 20:30.
static func _bird_hour_factor(hour: float) -> float:
	if hour <= DAWN_START or hour >= BIRD_NIGHT_START:
		return 0.0
	if hour < DAWN_PEAK:
		return (hour - DAWN_START) / (DAWN_PEAK - DAWN_START)
	if hour <= MORNING_END:
		return 1.0
	if hour < MIDDAY_START:
		return lerpf(1.0, MIDDAY_BIRD_LEVEL, (hour - MORNING_END) / (MIDDAY_START - MORNING_END))
	if hour <= DUSK_BIRD_FADE:
		return MIDDAY_BIRD_LEVEL
	return MIDDAY_BIRD_LEVEL * (1.0 - (hour - DUSK_BIRD_FADE) / (BIRD_NIGHT_START - DUSK_BIRD_FADE))


## 1.0 at night (21:00..05:00), 0.5 at mid-dawn (06:00) and mid-dusk (20:00), 0.0 during full day (07:00..19:00).
static func _night_factor(hour: float) -> float:
	if hour <= DAWN_START or hour >= NIGHT_FULL_START:
		return 1.0
	if hour < DAY_FULL_START:
		return 1.0 - (hour - DAWN_START) / (DAY_FULL_START - DAWN_START)
	if hour <= DUSK_START:
		return 0.0
	return (hour - DUSK_START) / (NIGHT_FULL_START - DUSK_START)

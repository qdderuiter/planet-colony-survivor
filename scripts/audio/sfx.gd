class_name Sfx
extends Node
## Data-driven UI sound effects and nearest-first positional machine loops routed to the SFX bus.
## All WAV clips in assets/audio/ are procedurally synthesised by tools/audio/make_sounds.py (CC0).

signal played(id: String, pitch: float, volume_db: float)

const PITCH_MIN := 0.95
const PITCH_MAX := 1.05
const MACHINE_RADIUS_CELLS := 8.0
const MAX_MACHINE_LOOPS := 6
const UI_VOICE_POOL := 8
const LOOP_CHECK_INTERVAL := 0.15
const SILENT_DB := -60.0
const MIN_GAIN := 0.001

## The 12 UI / colony feedback sound IDs triggered across menus, HUD, and building actions.
const UI_ACTIONS: Array[String] = [
	"ui_hover",
	"ui_click",
	"ui_back",
	"build_open",
	"build_close",
	"build_focus",
	"build_pick",
	"build_place",
	"build_remove",
	"build_error",
	"goal_chime",
	"alert_chime",
]

## Maps building ids to their positional machine loop sound id in SOUNDS.
const MACHINE_LOOP_IDS := {
	"smelter": "loop_smelter",
	"drill": "loop_drill",
	"vein_extractor": "loop_extractor",
	"solar": "loop_solar",
	"power_pole": "loop_pole",
}

## Central sound table: id -> {path, volume_db, jitter, loop}. Add a new sound with one row.
const SOUNDS := {
	"ui_hover": {"path": "res://assets/audio/ui_hover.wav", "volume_db": -16.0, "jitter": 0.03, "loop": false},
	"ui_click": {"path": "res://assets/audio/ui_click.wav", "volume_db": -12.0, "jitter": 0.04, "loop": false},
	"ui_back": {"path": "res://assets/audio/ui_back.wav", "volume_db": -13.0, "jitter": 0.03, "loop": false},
	"build_open": {"path": "res://assets/audio/build_open.wav", "volume_db": -12.0, "jitter": 0.02, "loop": false},
	"build_close": {"path": "res://assets/audio/build_close.wav", "volume_db": -13.0, "jitter": 0.02, "loop": false},
	"build_focus": {"path": "res://assets/audio/build_focus.wav", "volume_db": -18.0, "jitter": 0.03, "loop": false},
	"build_pick": {"path": "res://assets/audio/build_pick.wav", "volume_db": -12.0, "jitter": 0.04, "loop": false},
	"build_place": {"path": "res://assets/audio/build_place.wav", "volume_db": -9.0, "jitter": 0.05, "loop": false},
	"build_remove": {"path": "res://assets/audio/build_remove.wav", "volume_db": -10.0, "jitter": 0.05, "loop": false},
	"build_error": {"path": "res://assets/audio/build_error.wav", "volume_db": -12.0, "jitter": 0.03, "loop": false},
	"goal_chime": {"path": "res://assets/audio/goal_chime.wav", "volume_db": -10.0, "jitter": 0.0, "loop": false},
	"alert_chime": {"path": "res://assets/audio/alert_chime.wav", "volume_db": -14.0, "jitter": 0.0, "loop": false},
	"loop_smelter": {"path": "res://assets/audio/loop_smelter.wav", "volume_db": -14.0, "jitter": 0.0, "loop": true},
	"loop_drill": {"path": "res://assets/audio/loop_drill.wav", "volume_db": -15.0, "jitter": 0.0, "loop": true},
	"loop_extractor": {"path": "res://assets/audio/loop_extractor.wav", "volume_db": -14.0, "jitter": 0.0, "loop": true},
	"loop_solar": {"path": "res://assets/audio/loop_solar.wav", "volume_db": -22.0, "jitter": 0.0, "loop": true},
	"loop_pole": {"path": "res://assets/audio/loop_pole.wav", "volume_db": -26.0, "jitter": 0.0, "loop": true},
}

static var current: Sfx

var world: World
var listener: Node2D
var active_loops: Array[Dictionary] = []

var _streams := {}
var _ui_voices: Array[AudioStreamPlayer] = []
var _ui_index := 0
var _loop_voices: Array[AudioStreamPlayer] = []
var _loop_timer := 0.0


func _ready() -> void:
	GameSettings.ensure_buses()
	current = self
	for i in UI_VOICE_POOL:
		var p := AudioStreamPlayer.new()
		p.bus = GameSettings.BUS_SFX
		add_child(p)
		_ui_voices.append(p)
	for i in MAX_MACHINE_LOOPS:
		var lp := AudioStreamPlayer.new()
		lp.bus = GameSettings.BUS_SFX
		lp.volume_db = SILENT_DB
		add_child(lp)
		_loop_voices.append(lp)


func _exit_tree() -> void:
	if current == self:
		current = null


func _process(delta: float) -> void:
	if world == null or listener == null:
		return
	_loop_timer += delta
	if _loop_timer < LOOP_CHECK_INTERVAL:
		return
	_loop_timer = 0.0
	update_machine_loops()


## Convenience entry point used by UI and building hooks when an Sfx instance is active.
static func trigger(id: String) -> bool:
	if current == null:
		return false
	return current.play_sound(id)


## Returns the loop sound id for a building id, or "" if the building has no machine loop.
static func loop_id_for(building_id: String) -> String:
	if MACHINE_LOOP_IDS.has(building_id):
		return MACHINE_LOOP_IDS[building_id]
	for key: String in MACHINE_LOOP_IDS:
		if building_id.begins_with(key):
			return MACHINE_LOOP_IDS[key]
	return ""


## Linear volume attenuation in 0..1 across `radius` cells (1.0 at distance 0, 0.0 at >= radius).
static func linear_attenuation(dist_cells: float, radius: float = MACHINE_RADIUS_CELLS) -> float:
	if radius <= 0.0:
		return 0.0
	return clampf(1.0 - dist_cells / radius, 0.0, 1.0)


## Computes a pitch multiplier for `id`, strictly clamped to [PITCH_MIN, PITCH_MAX] (0.95..1.05).
static func sample_pitch(id: String, unit_rand: float = -1.0) -> float:
	if not SOUNDS.has(id):
		return 1.0
	var jitter := float(SOUNDS[id].get("jitter", 0.0))
	if jitter <= 0.0:
		return 1.0
	var r := clampf(unit_rand, 0.0, 1.0) if unit_rand >= 0.0 else randf()
	var pitch := 1.0 + (r * 2.0 - 1.0) * jitter
	return clampf(pitch, PITCH_MIN, PITCH_MAX)


## Filters candidates ({id, cell}) to audible machines within `radius` cells, sorted nearest-first, capped at `max_loops`.
static func select_machine_loops(
	candidates: Array[Dictionary],
	listener_cell: Vector2,
	radius: float = MACHINE_RADIUS_CELLS,
	max_loops: int = MAX_MACHINE_LOOPS
) -> Array[Dictionary]:
	var audible: Array[Dictionary] = []
	for c: Dictionary in candidates:
		var bid := str(c.get("id", ""))
		var lid := loop_id_for(bid)
		if lid == "":
			continue
		var pos: Vector2 = Vector2(c.get("cell", Vector2.ZERO))
		var dist := pos.distance_to(listener_cell)
		var gain := linear_attenuation(dist, radius)
		if gain <= 0.0:
			continue
		var base_db := float(SOUNDS[lid].get("volume_db", -14.0))
		var vol_db := base_db + linear_to_db(maxf(gain, MIN_GAIN))
		audible.append({
			"id": bid,
			"loop_id": lid,
			"cell": pos,
			"dist_cells": dist,
			"gain": gain,
			"volume_db": vol_db,
		})
	audible.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return float(a.dist_cells) < float(b.dist_cells))
	if audible.size() > max_loops:
		audible.resize(max_loops)
	return audible


## Plays a sound id from SOUNDS on the SFX bus and emits `played(id, pitch, volume_db)`.
func play_sound(id: String) -> bool:
	if not SOUNDS.has(id):
		return false
	var entry: Dictionary = SOUNDS[id]
	var pitch := sample_pitch(id)
	var vol_db := float(entry.get("volume_db", -12.0))
	if not _ui_voices.is_empty() and is_inside_tree():
		var voice := _ui_voices[_ui_index]
		_ui_index = (_ui_index + 1) % _ui_voices.size()
		voice.stream = _stream_for(id)
		voice.pitch_scale = pitch
		voice.volume_db = vol_db
		voice.play()
	played.emit(id, pitch, vol_db)
	return true


## Scans `world.buildings` around `listener` and updates up to MAX_MACHINE_LOOPS concurrent voices nearest-first.
func update_machine_loops() -> void:
	if world == null or listener == null:
		return
	var candidates: Array[Dictionary] = []
	for b: Building in world.buildings:
		var center := Vector2(b.cell) + Vector2(b.size) * 0.5
		candidates.append({"id": b.id, "cell": center})
	var listener_cell := listener.global_position / float(World.TILE)
	active_loops = select_machine_loops(candidates, listener_cell, MACHINE_RADIUS_CELLS, MAX_MACHINE_LOOPS)
	if not is_inside_tree():
		return
	for i in _loop_voices.size():
		var voice := _loop_voices[i]
		if i < active_loops.size():
			var item: Dictionary = active_loops[i]
			var stream := _stream_for(str(item.loop_id))
			if voice.stream != stream:
				voice.stream = stream
			voice.volume_db = float(item.volume_db)
			if not voice.playing and stream != null:
				voice.play()
		elif voice.playing:
			voice.stop()


func _stream_for(id: String) -> AudioStream:
	if _streams.has(id):
		return _streams[id]
	if not SOUNDS.has(id):
		return null
	var entry: Dictionary = SOUNDS[id]
	var path := str(entry.get("path", ""))
	if path == "" or not ResourceLoader.exists(path):
		return null
	var stream := load(path) as AudioStream
	if stream is AudioStreamWAV and bool(entry.get("loop", false)):
		var wav := stream as AudioStreamWAV
		wav.loop_mode = AudioStreamWAV.LOOP_FORWARD
		wav.loop_begin = 0
		wav.loop_end = wav.data.size() / 2
	_streams[id] = stream
	return stream

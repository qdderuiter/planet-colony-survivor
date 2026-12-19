class_name Footsteps
extends AudioStreamPlayer
## Plays a footstep every STRIDE pixels walked, with a sound that depends on the
## ground under the colonist (dust, grass, rock, sand).

const DIR := "res://assets/audio/"
const STRIDE := 46.0  # pixels walked per step
const VARIANTS := 3
const STEP_DB := -14.0
const SURFACE := {
	WorldGen.Region.RED_PLAINS: "dust",
	WorldGen.Region.JUNGLE: "grass",
	WorldGen.Region.HIGHLANDS: "rock",
	WorldGen.Region.SHORE: "sand",
}

var _walked := 0.0
var _streams := {}  # "dust_0" -> AudioStreamWAV


func _ready() -> void:
	GameSettings.ensure_buses()
	bus = GameSettings.BUS_SFX
	volume_db = STEP_DB


## Call each physics frame with the distance moved and the region under the feet.
func walk(distance: float, region: int) -> void:
	if GameClock.is_paused() or GameSession.menu_open:
		return
	_walked += distance
	if _walked < STRIDE:
		return
	_walked = 0.0
	stream = _stream_for(surface_for(region))
	pitch_scale = randf_range(0.92, 1.08)
	play()


static func surface_for(region: int) -> String:
	return SURFACE.get(region, "sand")


func _stream_for(surface: String) -> AudioStream:
	var key := "%s_%d" % [surface, randi() % VARIANTS]
	if not _streams.has(key):
		_streams[key] = load(DIR + "step_" + key + ".wav")
	return _streams[key]

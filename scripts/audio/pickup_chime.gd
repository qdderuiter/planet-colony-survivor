class_name PickupChime
extends Node
## Soft rising chime played when items are collected. Each pickup within RESET_IDLE game seconds
## steps the pitch up by one semitone, capped at +MAX_SEMITONES, and resets after RESET_IDLE idle.

const RESET_IDLE := 1.5  # game seconds without a pickup before the pitch streak resets to +0
const MAX_SEMITONES := 7  # maximum pitch rise (+7 semitones, a perfect fifth)
const SEMITONES_PER_OCTAVE := 12.0  # equal-temperament semitones per octave
const BASE_HZ := 587.33  # D5 fundamental frequency for the warm pickup chime
const OCTAVE_MIX := 0.26  # amplitude of the soft octave harmonic relative to the fundamental
const ATTACK_SECONDS := 0.005  # short fade-in to avoid clicks
const DECAY_BASE := 24.0  # exponential decay rate of the fundamental
const DECAY_OCTAVE := 38.0  # faster decay on the upper harmonic for a mellow bell tone
const DURATION := 0.15  # clip length in seconds
const MIX_RATE := 22050  # PCM sample rate in Hz
const PEAK_AMP := 13500.0  # 16-bit PCM peak amplitude (out of 32767)
const VOLUME_DB := -14.0  # playback volume matching footsteps
const VOICE_POOL := 4  # pooled AudioStreamPlayers so rapid pickups overlap cleanly

static var _shared_stream: AudioStreamWAV

var semitones := 0
var idle_time := RESET_IDLE
var _has_streak := false
var _voices: Array[AudioStreamPlayer] = []
var _voice_index := 0


func _ready() -> void:
	GameSettings.ensure_buses()
	var stream := _stream()
	for i in VOICE_POOL:
		var p := AudioStreamPlayer.new()
		p.stream = stream
		p.bus = GameSettings.BUS_SFX
		p.volume_db = VOLUME_DB
		add_child(p)
		_voices.append(p)


func _process(delta: float) -> void:
	if GameSession.menu_open:
		return
	advance(GameClock.scaled(delta))


## Pitch multiplier (1.0 at +0 semitones) for a given semitone step, clamped to 0..MAX_SEMITONES.
static func pitch_for_step(step: int) -> float:
	return pow(2.0, float(clampi(step, 0, MAX_SEMITONES)) / SEMITONES_PER_OCTAVE)


## Advances the idle timer in game seconds; resets the semitone streak once idle reaches RESET_IDLE.
func advance(game_dt: float) -> void:
	if game_dt <= 0.0:
		return
	idle_time += game_dt
	if idle_time >= RESET_IDLE:
		reset()


## Resets the streak immediately back to the base pitch (+0 semitones).
func reset() -> void:
	semitones = 0
	idle_time = RESET_IDLE
	_has_streak = false


## Registers one collected item, stepping +1 semitone if still within RESET_IDLE (max +7), and returns pitch_scale.
func next_pitch() -> float:
	if _has_streak and idle_time < RESET_IDLE:
		semitones = mini(semitones + 1, MAX_SEMITONES)
	else:
		semitones = 0
		_has_streak = true
	idle_time = 0.0
	return pitch_for_step(semitones)


## Steps and plays the pickup chime on the next pooled voice. Returns the pitch_scale played.
func play_pickup() -> float:
	var pitch := next_pitch()
	if not _voices.is_empty() and is_inside_tree():
		var voice := _voices[_voice_index]
		_voice_index = (_voice_index + 1) % _voices.size()
		voice.pitch_scale = pitch
		voice.play()
	return pitch


static func _stream() -> AudioStreamWAV:
	if _shared_stream != null:
		return _shared_stream
	var samples := int(MIX_RATE * DURATION)
	var data := PackedByteArray()
	data.resize(samples * 2)
	for i in samples:
		var t := float(i) / float(MIX_RATE)
		var attack := clampf(t / ATTACK_SECONDS, 0.0, 1.0)
		var tail := 1.0 - float(i) / float(samples)
		var wave := sin(TAU * BASE_HZ * t) * exp(-t * DECAY_BASE) \
			+ sin(TAU * BASE_HZ * 2.0 * t) * OCTAVE_MIX * exp(-t * DECAY_OCTAVE)
		var sample := clampi(roundi(wave * attack * tail * PEAK_AMP), -32767, 32767)
		data.encode_s16(i * 2, sample)
	var wav := AudioStreamWAV.new()
	wav.format = AudioStreamWAV.FORMAT_16_BITS
	wav.mix_rate = MIX_RATE
	wav.data = data
	_shared_stream = wav
	return wav

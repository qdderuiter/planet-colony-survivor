class_name ScannerPing
extends Node
## Synthesised sonar pulse sweep and soft crystalline find ping for the handheld resource scanner.
## Throttles dense deposit clusters into a gentle arpeggiated shimmer instead of overlapping bursts.

const MIX_RATE := 22050  # PCM sample rate in Hz
const PULSE_DURATION := 0.22  # launch sweep length in seconds
const PULSE_HZ_START := 310.0  # sonar sweep start frequency in Hz
const PULSE_HZ_END := 490.0  # sonar sweep end frequency in Hz
const PULSE_DECAY := 9.5  # exponential decay rate of the outward sweep
const PULSE_HARMONIC_MIX := 0.25  # second-harmonic warmth on the outward sweep
const PING_DURATION := 0.14  # deposit find ping length in seconds
const PING_HZ := 784.0  # G5 warm bell tone for standard deposits
const PING_DECAY_BASE := 22.0  # fundamental decay rate of the find ping
const PING_DECAY_OCTAVE := 36.0  # upper-octave decay rate of the find ping
const PING_OCTAVE_MIX := 0.28  # octave harmonic amplitude share
const RARE_PITCH := 1.26  # major-third lift (~C6) for rare mineral finds
const PITCH_STEPS := 5  # arpeggio steps cycled across consecutive finds
const QUARTER_TONES_PER_OCTAVE := 24.0  # gentle quarter-tone shimmer divisor
const ATTACK_SECONDS := 0.006  # soft fade-in to avoid clicks
const PING_GAP := 0.05  # minimum game seconds between find pings so clusters shimmer gently
const VOLUME_DB := -15.0  # soft background-friendly level
const PEAK_AMP := 12000.0  # 16-bit PCM peak amplitude (out of 32767)
const PCM_MAX := 32767  # signed 16-bit PCM ceiling
const BYTES_PER_SAMPLE := 2  # 16-bit mono PCM bytes per frame
const VOICE_POOL := 4  # pooled AudioStreamPlayers for overlapping soft tails

static var _pulse_stream: AudioStreamWAV
static var _ping_stream: AudioStreamWAV

var _pulse_player: AudioStreamPlayer
var _voices: Array[AudioStreamPlayer] = []
var _voice_index := 0
var _cooldown := 0.0
var _step := 0


func _ready() -> void:
	_pulse_player = AudioStreamPlayer.new()
	_pulse_player.stream = _make_pulse_stream()
	_pulse_player.volume_db = VOLUME_DB
	add_child(_pulse_player)
	var stream := _make_ping_stream()
	for i in VOICE_POOL:
		var p := AudioStreamPlayer.new()
		p.stream = stream
		p.volume_db = VOLUME_DB
		add_child(p)
		_voices.append(p)


func _process(delta: float) -> void:
	if not GameSession.menu_open:
		_cooldown = maxf(0.0, _cooldown - GameClock.scaled(delta))


## Plays the warm outward sonar sweep at the start of a scan pulse.
func play_pulse() -> void:
	_step = 0
	_cooldown = 0.0
	if _pulse_player != null and is_inside_tree():
		_pulse_player.play()


## Plays a soft ping as the ring lights up a deposit; rare minerals step higher in pitch.
func play_find(is_rare: bool) -> void:
	if _cooldown > 0.0 and not is_rare:
		return
	_cooldown = PING_GAP
	var pitch := (RARE_PITCH if is_rare else 1.0) * pow(2.0, float(_step % PITCH_STEPS) / QUARTER_TONES_PER_OCTAVE)
	_step += 1
	if not _voices.is_empty() and is_inside_tree():
		var v := _voices[_voice_index]
		_voice_index = (_voice_index + 1) % _voices.size()
		v.pitch_scale = pitch
		v.play()


static func _make_pulse_stream() -> AudioStreamWAV:
	if _pulse_stream != null:
		return _pulse_stream
	var samples := int(MIX_RATE * PULSE_DURATION)
	var data := PackedByteArray()
	data.resize(samples * BYTES_PER_SAMPLE)
	var phase := 0.0
	for i in samples:
		var t := float(i) / float(MIX_RATE)
		var frac := float(i) / float(samples)
		var hz := lerpf(PULSE_HZ_START, PULSE_HZ_END, frac)
		phase += TAU * hz / float(MIX_RATE)
		var env := clampf(t / ATTACK_SECONDS, 0.0, 1.0) * exp(-t * PULSE_DECAY) * (1.0 - frac)
		var wave := sin(phase) + PULSE_HARMONIC_MIX * sin(phase * 2.0)
		var s := clampi(roundi(wave * env * PEAK_AMP), -PCM_MAX, PCM_MAX)
		var u := s & 0xFFFF
		data[i * BYTES_PER_SAMPLE] = u & 0xFF
		data[i * BYTES_PER_SAMPLE + 1] = (u >> 8) & 0xFF
	var wav := AudioStreamWAV.new()
	wav.format = AudioStreamWAV.FORMAT_16_BITS
	wav.mix_rate = MIX_RATE
	wav.data = data
	_pulse_stream = wav
	return wav


static func _make_ping_stream() -> AudioStreamWAV:
	if _ping_stream != null:
		return _ping_stream
	var samples := int(MIX_RATE * PING_DURATION)
	var data := PackedByteArray()
	data.resize(samples * BYTES_PER_SAMPLE)
	for i in samples:
		var t := float(i) / float(MIX_RATE)
		var frac := float(i) / float(samples)
		var env := clampf(t / ATTACK_SECONDS, 0.0, 1.0) * (1.0 - frac)
		var wave := sin(TAU * PING_HZ * t) * exp(-t * PING_DECAY_BASE) + PING_OCTAVE_MIX * sin(TAU * PING_HZ * 2.0 * t) * exp(-t * PING_DECAY_OCTAVE)
		var s := clampi(roundi(wave * env * PEAK_AMP), -PCM_MAX, PCM_MAX)
		var u := s & 0xFFFF
		data[i * BYTES_PER_SAMPLE] = u & 0xFF
		data[i * BYTES_PER_SAMPLE + 1] = (u >> 8) & 0xFF
	var wav := AudioStreamWAV.new()
	wav.format = AudioStreamWAV.FORMAT_16_BITS
	wav.mix_rate = MIX_RATE
	wav.data = data
	_ping_stream = wav
	return wav

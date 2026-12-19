class_name Music
extends Node
## Soft generative music layer routed to the Music bus: 3 warm pad chords that crossfade with the
## day phase (dawn/dusk, day, night) plus a gentle pentatonic plucked note every 8 to 20 seconds.
## Synthesised procedurally in GDScript (original, zero external samples).

enum Phase { DAWN, DAY, NIGHT }

const PAD_CROSSFADE_SECONDS := 3.0  # seconds for pad chords to crossfade on day-phase transitions
const PLUCK_MIN_SECONDS := 8.0  # minimum real seconds between plucked notes
const PLUCK_MAX_SECONDS := 20.0  # maximum real seconds between plucked notes
const PAD_GAIN := 0.18  # steady linear amplitude of the active pad chord (-14.9 dB)
const PAUSE_DUCK_GAIN := 0.6  # gentle linear multiplier while the pause menu is open
const SILENT_DB := -60.0  # floor dB when a pad chord is inactive
const SILENT_GAIN := 0.001  # linear gain threshold below which SILENT_DB is applied
const PLUCK_VOLUME_DB := -16.0  # playback volume of the plucked harp/kalimba voice
const PLUCK_VOICES := 2  # pooled voices so consecutive plucks never cut off tails
const PAD_LOOP_SECONDS := 3.0  # integer-cycle pad loop length for click-free looping
const PAD_MIX_RATE := 12000  # Hz sample rate for warm low-frequency pad synthesis
const PAD_PEAK_AMP := 18000.0  # 16-bit PCM peak amplitude for normalised pad chords
const PAD_HARMONIC_2 := 0.22  # soft octave overtone mix on each pad voice
const PAD_LFO_DEPTH := 0.12  # gentle breathing modulation depth per pad voice
const PLUCK_DURATION := 1.2  # seconds per plucked note waveform
const PLUCK_MIX_RATE := 16000  # Hz sample rate for warm plucked harp synthesis
const PLUCK_BASE_HZ := 261.63  # C4 reference frequency (pitch_scale shifts to target notes)
const PLUCK_ATTACK := 0.006  # 6 ms soft attack to avoid clicks
const PLUCK_DECAY_1 := 3.4  # fundamental exponential decay rate
const PLUCK_DECAY_2 := 7.2  # 2nd harmonic decay rate
const PLUCK_DECAY_3 := 15.0  # 3rd harmonic transient decay rate
const PLUCK_HARM_2 := 0.28  # 2nd harmonic amplitude share
const PLUCK_HARM_3 := 0.09  # 3rd harmonic transient share
const PLUCK_PEAK_AMP := 15500.0  # 16-bit PCM peak amplitude for plucked notes
const PHASE_COUNT := 3  # DAWN, DAY and NIGHT pad chord slots
const VOICE_PHASE_STEP := 0.7  # radians phase offset between chord voices
const LFO_PHASE_STEP := 1.2  # radians phase offset between voice breathing LFOs
const MIN_NORM_PEAK := 0.0001  # minimum peak floor when normalising a pad buffer
const BYTES_PER_SAMPLE := 2  # 16-bit mono PCM bytes per sample
const PCM16_MAX := 32767  # signed 16-bit PCM full-scale amplitude
const HOURS_PER_DAY := 24.0  # game hours in a full 24 h cycle
const DAWN_BEGIN := 5.0  # 05:00..08:00 uses DAWN chord
const DAY_BEGIN := 8.0  # 08:00..18:00 uses DAY chord
const DUSK_BEGIN := 18.0  # 18:00..21:00 uses DAWN/golden-hour chord
const NIGHT_BEGIN := 21.0  # 21:00..05:00 uses NIGHT chord

## Three original warm pad voicings sharing the C-major / A-minor pentatonic collection:
## DAWN (Fmaj7sus), DAY (Cadd9), NIGHT (Am7).
const CHORDS := {
	Phase.DAWN: [174.61, 261.63, 329.63, 392.00],
	Phase.DAY: [130.81, 196.00, 261.63, 293.66, 329.63],
	Phase.NIGHT: [110.00, 164.81, 220.00, 261.63, 329.63],
}

## Pentatonic note pools (Hz) per phase for the sparse plucked melody.
const PLUCK_NOTES := {
	Phase.DAWN: [261.63, 293.66, 329.63, 349.23, 392.00, 440.00, 523.25],
	Phase.DAY: [261.63, 293.66, 329.63, 392.00, 440.00, 523.25, 587.33, 659.25],
	Phase.NIGHT: [220.00, 261.63, 293.66, 329.63, 392.00, 440.00, 523.25],
}

static var _pad_streams: Dictionary = {}  # Phase -> AudioStreamWAV
static var _pluck_stream: AudioStreamWAV

var active_phase: int = Phase.DAY
var pad_gains: Array[float] = [0.0, 0.0, 0.0]
var pluck_timer := PLUCK_MIN_SECONDS  # seconds until next plucked note
var pluck_count := 0  # total plucks triggered in this session
var last_pluck_hz := 0.0
var _from_pad_gains: Array[float] = [0.0, 0.0, 0.0]
var _target_pad_gains: Array[float] = [0.0, 0.0, 0.0]
var _fade_elapsed := PAD_CROSSFADE_SECONDS
var _pads: Array[AudioStreamPlayer] = []
var _plucks: Array[AudioStreamPlayer] = []
var _pluck_voice := 0
var _last_paused := false
var _rng := RandomNumberGenerator.new()


func _ready() -> void:
	GameSettings.ensure_buses()
	_rng.randomize()
	_ensure_streams()
	active_phase = phase_for_hour(GameClock.time_of_day() * HOURS_PER_DAY)
	_last_paused = is_game_paused()
	var duck := PAUSE_DUCK_GAIN if _last_paused else 1.0
	for phase in [Phase.DAWN, Phase.DAY, Phase.NIGHT]:
		var g := (PAD_GAIN * duck) if phase == active_phase else 0.0
		pad_gains[phase] = g
		_from_pad_gains[phase] = g
		_target_pad_gains[phase] = g
		var p := AudioStreamPlayer.new()
		var s: AudioStreamWAV = _pad_streams[phase]
		p.stream = s
		p.bus = GameSettings.BUS_MUSIC
		p.volume_db = _gain_to_db(g)
		add_child(p)
		p.play()
		_pads.append(p)
	for i in PLUCK_VOICES:
		var v := AudioStreamPlayer.new()
		v.stream = _pluck_stream
		v.bus = GameSettings.BUS_MUSIC
		v.volume_db = PLUCK_VOLUME_DB
		add_child(v)
		_plucks.append(v)
	pluck_timer = next_pluck_interval(_rng)


func _process(delta: float) -> void:
	advance(delta, GameClock.time_of_day() * HOURS_PER_DAY, is_game_paused())


## True whenever the pause menu is up or game speed is 0 (P / pause button, #346).
static func is_game_paused() -> bool:
	return GameSession.menu_open or GameClock.is_paused()


## Advances pad chord crossfades and pluck scheduling by `delta` seconds. Returns true if a pluck fired.
func advance(delta: float, hour: float, paused := false) -> bool:
	var phase := phase_for_hour(hour)
	if phase != active_phase or paused != _last_paused:
		active_phase = phase
		_last_paused = paused
		var duck := PAUSE_DUCK_GAIN if paused else 1.0
		for p_idx in PHASE_COUNT:
			_from_pad_gains[p_idx] = pad_gains[p_idx]
			_target_pad_gains[p_idx] = (PAD_GAIN * duck) if p_idx == active_phase else 0.0
		_fade_elapsed = 0.0

	_fade_elapsed = clampf(_fade_elapsed + maxf(delta, 0.0), 0.0, PAD_CROSSFADE_SECONDS)
	var t := 1.0 if PAD_CROSSFADE_SECONDS <= 0.0 else (_fade_elapsed / PAD_CROSSFADE_SECONDS)
	for p_idx in PHASE_COUNT:
		pad_gains[p_idx] = lerpf(_from_pad_gains[p_idx], _target_pad_gains[p_idx], t)
		if p_idx < _pads.size():
			_pads[p_idx].volume_db = _gain_to_db(pad_gains[p_idx])

	if paused or delta <= 0.0:
		return false
	pluck_timer -= delta
	if pluck_timer > 0.0:
		return false
	pluck_timer = next_pluck_interval(_rng)
	_trigger_pluck()
	return true


func _trigger_pluck() -> void:
	var pool: Array = PLUCK_NOTES[active_phase]
	var pick_idx := _rng.randi_range(0, pool.size() - 1)
	var hz: float = float(pool[pick_idx])
	if is_equal_approx(hz, last_pluck_hz) and pool.size() > 1:
		hz = float(pool[(pick_idx + 1) % pool.size()])
	last_pluck_hz = hz
	pluck_count += 1
	if not _plucks.is_empty() and is_inside_tree():
		var voice := _plucks[_pluck_voice]
		_pluck_voice = (_pluck_voice + 1) % _plucks.size()
		voice.pitch_scale = hz / PLUCK_BASE_HZ
		voice.play()


## Maps an hour of day (0..24) to one of the 3 pad chord phases (DAWN, DAY, NIGHT).
static func phase_for_hour(hour: float) -> int:
	var h := fposmod(hour, HOURS_PER_DAY)
	if h >= DAY_BEGIN and h < DUSK_BEGIN:
		return Phase.DAY
	if (h >= DAWN_BEGIN and h < DAY_BEGIN) or (h >= DUSK_BEGIN and h < NIGHT_BEGIN):
		return Phase.DAWN
	return Phase.NIGHT


## Returns the chord frequencies (Hz) for `phase`.
static func chord_frequencies(phase: int) -> PackedFloat32Array:
	var notes: Array = CHORDS.get(phase, CHORDS[Phase.DAY])
	var out := PackedFloat32Array()
	for f in notes:
		out.append(float(f))
	return out


## Picks the next pluck delay in [8.0, 20.0] seconds.
static func next_pluck_interval(rng: RandomNumberGenerator) -> float:
	return rng.randf_range(PLUCK_MIN_SECONDS, PLUCK_MAX_SECONDS)


static func _gain_to_db(gain: float) -> float:
	if gain <= SILENT_GAIN:
		return SILENT_DB
	return maxf(linear_to_db(gain), SILENT_DB)


static func _ensure_streams() -> void:
	if _pad_streams.size() == PHASE_COUNT and _pluck_stream != null:
		return
	for phase in [Phase.DAWN, Phase.DAY, Phase.NIGHT]:
		if not _pad_streams.has(phase):
			_pad_streams[phase] = _build_pad_stream(chord_frequencies(phase))
	if _pluck_stream == null:
		_pluck_stream = _build_pluck_stream()


static func _build_pad_stream(freqs: PackedFloat32Array) -> AudioStreamWAV:
	var samples := int(PAD_MIX_RATE * PAD_LOOP_SECONDS)
	var raw := PackedFloat32Array()
	raw.resize(samples)
	var peak := MIN_NORM_PEAK
	var inv_rate := 1.0 / float(PAD_MIX_RATE)
	var exact_freqs := PackedFloat32Array()
	for f in freqs:
		# Snap to an integer number of cycles in PAD_LOOP_SECONDS so loop wrap is click-free.
		exact_freqs.append(roundf(f * PAD_LOOP_SECONDS) / PAD_LOOP_SECONDS)
	var voice_count := exact_freqs.size()
	for i in samples:
		var t := float(i) * inv_rate
		var lfo_phase := TAU * t / PAD_LOOP_SECONDS
		var sum := 0.0
		for v in voice_count:
			var w := TAU * exact_freqs[v] * t + float(v) * VOICE_PHASE_STEP
			var breath := (1.0 - PAD_LFO_DEPTH) + PAD_LFO_DEPTH * sin(lfo_phase + float(v) * LFO_PHASE_STEP)
			sum += (sin(w) + PAD_HARMONIC_2 * sin(w * 2.0)) * breath
		raw[i] = sum
		var a := absf(sum)
		if a > peak:
			peak = a
	var scale := PAD_PEAK_AMP / peak
	var data := PackedByteArray()
	data.resize(samples * BYTES_PER_SAMPLE)
	for i in samples:
		data.encode_s16(i * BYTES_PER_SAMPLE, clampi(roundi(raw[i] * scale), -PCM16_MAX, PCM16_MAX))
	var wav := AudioStreamWAV.new()
	wav.format = AudioStreamWAV.FORMAT_16_BITS
	wav.mix_rate = PAD_MIX_RATE
	wav.loop_mode = AudioStreamWAV.LOOP_FORWARD
	wav.loop_end = samples
	wav.data = data
	return wav


static func _build_pluck_stream() -> AudioStreamWAV:
	var samples := int(PLUCK_MIX_RATE * PLUCK_DURATION)
	var data := PackedByteArray()
	data.resize(samples * BYTES_PER_SAMPLE)
	var inv_rate := 1.0 / float(PLUCK_MIX_RATE)
	var inv_len := 1.0 / float(samples)
	for i in samples:
		var t := float(i) * inv_rate
		var attack := clampf(t / PLUCK_ATTACK, 0.0, 1.0)
		var tail := 1.0 - float(i) * inv_len
		var phase := TAU * PLUCK_BASE_HZ * t
		var wave := sin(phase) * exp(-t * PLUCK_DECAY_1) \
			+ sin(phase * 2.0) * PLUCK_HARM_2 * exp(-t * PLUCK_DECAY_2) \
			+ sin(phase * 3.0) * PLUCK_HARM_3 * exp(-t * PLUCK_DECAY_3)
		var sample := clampi(roundi(wave * attack * tail * PLUCK_PEAK_AMP), -PCM16_MAX, PCM16_MAX)
		data.encode_s16(i * BYTES_PER_SAMPLE, sample)
	var wav := AudioStreamWAV.new()
	wav.format = AudioStreamWAV.FORMAT_16_BITS
	wav.mix_rate = PLUCK_MIX_RATE
	wav.data = data
	return wav

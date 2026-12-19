class_name WorldLight
extends Node3D
## The sun, procedural sky and environment (sky ambient/reflections, AgX tonemap, SSAO/SSIL, AA)
## of the 3D world. `set_daylight()` follows the game clock: 0 is night, 1 is full day. The sun
## keeps one direction for now; a rotating sun is phase G.
## Grade data lives in res://resources/grades/*.tres (Environment resources). Tune each
## resource's ambient_light_color tint and tonemap_exposure in the inspector. Call
## blend_grades(from_grade, to_grade, weight) with a 0..1 weight; it returns a new
## Environment containing the interpolated tint and exposure. Blend a time grade with
## a weather tint using the weather strength. This does not change the live environment.

const SUN_YAW := -135.0  # light travels toward the lower right of the screen
const SUN_PITCH_DAY := -52.0
const SUN_PITCH_LOW := -14.0
const DAY_SUN := Color(1.0, 0.96, 0.88)  # crisp warm daylight key so ivory hulls stay clean white
const DAWN := preload("res://resources/grades/dawn.tres")
const NOON := preload("res://resources/grades/noon.tres")
const DUSK := preload("res://resources/grades/dusk.tres")
const NIGHT := preload("res://resources/grades/night.tres")
const TWILIGHT := 0.5  # GameClock.daylight traverses each half of its ramp in one hour.
const TWILIGHT_SKY_MIX := 0.72  # retain blue overhead fill while the horizon changes hue
const MIDDAY := 0.5  # fraction of a day
const SUN_FADE_END := 0.7  # daylight above this keeps the sun at full energy; below it the sun eases out
const MOON_COLOR := Color(0.58, 0.68, 1.0)
const MOON_ENERGY := 0.44  # directional moonlight fill at full night; no shadows
const MOON_PITCH := -38.0
const MOON_YAW := 135.0  # from the opposite side of the sun so relief reads from both sides
const MOON_FADE_END := 0.55  # daylight above this has no moon
const SUN_ENERGY := 1.34  # lifts sunlit ivory hulls (~195-208 sRGB) above the meadow midtones
const DAY_SKY := Color(0.16, 0.46, 0.88)  # rich cyan-cerulean zenith so cast shadows cool toward emerald
const DAY_SKY_HORIZON := Color(0.40, 0.68, 0.92)  # cool atmospheric horizon fill and water reflection
const NIGHT_SKY := Color(0.20, 0.29, 0.64)  # moonlit night zenith for readable sky ambient
const NIGHT_SKY_HORIZON := Color(0.30, 0.41, 0.76)  # soft indigo-blue night horizon fill
const DAY_GROUND_HORIZON := Color(0.30, 0.48, 0.36)  # bounced meadow emerald onto vertical walls and foliage
const DAY_GROUND_BOTTOM := Color(0.25, 0.40, 0.31)  # lifted cool-green underside fill so crevices never go black
const NIGHT_GROUND_HORIZON := Color(0.24, 0.33, 0.58)  # moonlit ground bounce at night
const NIGHT_GROUND_BOTTOM := Color(0.19, 0.27, 0.48)  # lifted underside floor at midnight
const SKY_CURVE := 0.15  # horizon-to-zenith blend steepness
const GROUND_CURVE := 0.08  # smooth horizon-to-nadir ground bounce blend
const DAY_SKY_ENERGY := 0.76  # keeps sky fill well below sun key so cast shadows read clearly
const NIGHT_SKY_ENERGY := 1.26  # lifts night sky hemisphere so dark props stay readable
const SKY_CONTRIBUTION := 0.82  # share of ambient light from the 3D sky hemisphere vs flat tint
const SKY_UPDATE_STEP := 0.002  # minimum daylight delta before re-baking the sky radiance cubemap
const DAY_AMBIENT := Color(0.42, 0.68, 0.95)  # cool sky tint (also used by 3D UI icon previews)
const NIGHT_AMBIENT := Color(0.34, 0.44, 0.78)  # moonlight fill, a readable blue-grey
const DAY_AMBIENT_ENERGY := 0.56  # paired with DAY_SKY_ENERGY so shadows read soft blue-green
const NIGHT_AMBIENT_ENERGY := 0.54  # night ambient floor (< 0.6, >= 0.5)
const SHADOW_DISTANCE := 45.0  # metres; the camera sees about 20
const SHADOW_BLUR := 2.2  # wider soft penumbra matching the reference's diffused shadow edges
const SHADOW_OPACITY := 0.82  # distinct cool cast shadows that still show grass detail inside
const SHADOW_BIAS := 0.04  # small: no acne, but feet stay attached (no peter-panning)
const SHADOW_NORMAL_BIAS := 1.2
const TONEMAP_MODE := Environment.TONE_MAPPER_AGX
const TONEMAP_WHITE := 2.15  # AgX white point so sunlit ivory roofs reach ~200 sRGB without clipping
const AGX_CONTRAST := 1.34  # filmic midtone separation in log space (never clips the shadow toe)
const SATURATION := 1.32  # restores rich botanical greens and warm orange accents after AgX inset
# Leave room for debanding noise at both ends of the final display curve.
const SHADOW_FLOOR := Color(0.025, 0.029, 0.04)
const HIGHLIGHT_LIMIT := Color(0.97, 0.97, 0.97)
const GLOW_INTENSITY := 0.35  # subtle bloom on emissive lamps without hazy wash on bright roofs
const SSAO_RADIUS := 1.15  # metres, broad soft contact cushion around foundations and boots
const SSAO_INTENSITY := 1.10  # soft contact grounding without crushing dark slate bases to black
const SSAO_POWER := 1.20  # smooth falloff curve
const SSAO_LIGHT_AFFECT := 0.18  # keeps a subtle grounded contact cushion on sunlit building edges
const SSIL_RADIUS := 3.5  # metres (~2.4 cells) for local meadow and machine colour bounce
const SSIL_INTENSITY := 0.90  # visible indirect bounce under overhangs and between machines
const VIEWPORT_MSAA := Viewport.MSAA_2X  # clean 3D silhouette and solar-grid geometry edges
const SCREEN_SPACE_AA := Viewport.SCREEN_SPACE_AA_SMAA  # smooths shader micro-detail without HUD blur

const CLOUD_WIND := Vector2(0.35, 0.15)  # m per game second; a day is 600 s, so shade drifts about 200 m a day
const CLOUD_WARP := 9.0  # metres of domain warp so the shade edges are not straight bands
const CLOUD_LOW := 0.35  # wave sum below this is open sun, above CLOUD_HIGH full shade
const CLOUD_HIGH := 1.5
const CLOUD_SUN_DIM := 0.16  # share of sun energy full cloud shade takes away at the camera focus (props and machines)
const CLOUD_GROUND_DIM := 0.14  # the terrain shader's own darkening (keep equal to terrain3d.gdshader)

const HAZE_SUN_DIM := 0.6  # share of sun energy a full haze takes away
const HAZE_AMBIENT_MIX := 0.8  # how far a full haze pulls sky and ambient light toward its colour

var sun: DirectionalLight3D
var moon: DirectionalLight3D
var env: Environment
var sky_mat: ProceduralSkyMaterial
var haze_color := Color.WHITE  # weather tint (Weather.haze); strength 0 = clear
var haze_strength := 0.0
var _daylight := 1.0
var _cloud_shade := 0.0  # cloud mask at the camera focus, 0..1
var _sky_twilight: Environment
var _sky_light := -1.0  # last daylight baked into sky_mat
var _sky_haze_color := Color.WHITE
var _sky_haze_strength := -1.0


## Interpolates grade data without mutating either shared resource.
static func blend_grades(from_grade: Environment, to_grade: Environment, weight: float) -> Environment:
	var result := Environment.new()
	_apply_grade(result, from_grade, to_grade, weight)
	return result


static func _apply_grade(result: Environment, from_grade: Environment, to_grade: Environment, weight: float) -> void:
	var blend := clampf(weight, 0.0, 1.0)
	result.ambient_light_color = from_grade.ambient_light_color.lerp(to_grade.ambient_light_color, blend)
	result.tonemap_exposure = lerpf(from_grade.tonemap_exposure, to_grade.tonemap_exposure, blend)


func _ready() -> void:
	sun = DirectionalLight3D.new()
	sun.name = "Sun"
	sun.sky_mode = DirectionalLight3D.SKY_MODE_LIGHT_ONLY
	sun.shadow_enabled = true
	sun.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_2_SPLITS
	sun.directional_shadow_max_distance = SHADOW_DISTANCE
	sun.shadow_blur = SHADOW_BLUR
	sun.shadow_opacity = SHADOW_OPACITY
	sun.shadow_bias = SHADOW_BIAS
	sun.shadow_normal_bias = SHADOW_NORMAL_BIAS
	add_child(sun)
	moon = DirectionalLight3D.new()
	moon.name = "Moon"
	moon.sky_mode = DirectionalLight3D.SKY_MODE_LIGHT_ONLY
	moon.light_color = MOON_COLOR
	moon.rotation_degrees = Vector3(MOON_PITCH, MOON_YAW, 0.0)
	add_child(moon)
	sky_mat = ProceduralSkyMaterial.new()
	sky_mat.sky_curve = SKY_CURVE
	sky_mat.ground_curve = GROUND_CURVE
	var sky := Sky.new()
	sky.sky_material = sky_mat
	sky.radiance_size = Sky.RADIANCE_SIZE_128
	env = Environment.new()
	env.sky = sky
	env.background_mode = Environment.BG_SKY
	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.ambient_light_sky_contribution = SKY_CONTRIBUTION
	env.reflected_light_source = Environment.REFLECTION_SOURCE_SKY
	env.tonemap_mode = TONEMAP_MODE
	env.tonemap_white = TONEMAP_WHITE
	env.tonemap_agx_white = TONEMAP_WHITE
	env.tonemap_agx_contrast = AGX_CONTRAST
	env.adjustment_enabled = true
	env.adjustment_saturation = SATURATION
	var curve := GradientTexture1D.new()
	curve.gradient = Gradient.new()
	curve.gradient.colors = PackedColorArray([SHADOW_FLOOR, HIGHLIGHT_LIMIT])
	env.adjustment_color_correction = curve
	env.glow_enabled = true
	env.glow_intensity = GLOW_INTENSITY
	env.ssao_enabled = true  # Forward+ only; the Compatibility renderer ignores it
	env.ssao_radius = SSAO_RADIUS
	env.ssao_intensity = SSAO_INTENSITY
	env.ssao_power = SSAO_POWER
	env.ssao_light_affect = SSAO_LIGHT_AFFECT
	env.ssil_enabled = true  # Forward+ only
	env.ssil_radius = SSIL_RADIUS
	env.ssil_intensity = SSIL_INTENSITY
	var we := WorldEnvironment.new()
	we.name = "WorldEnvironment"
	we.environment = env
	add_child(we)
	var vp := get_viewport()
	if vp != null:
		vp.msaa_3d = VIEWPORT_MSAA
		vp.screen_space_aa = SCREEN_SPACE_AA
		vp.use_debanding = true
	set_daylight(1.0)


## Cloud shade 0..1 at a world position in metres (x, z) at game time `t` seconds. Same formula as
## `cloud_mask()` in terrain3d.gdshader. Depends only on world position and the game clock, so it
## is deterministic, never screen-locked, and zero at night (`daylight` 0).
static func cloud_mask(p_m: Vector2, t: float, daylight := 1.0) -> float:
	var w := p_m + CLOUD_WIND * t
	var q := w + CLOUD_WARP * Vector2(sin(w.y * 0.07 + 1.3), sin(w.x * 0.06 + 4.1))
	var s := sin(q.x * 0.061 + q.y * 0.023) + sin(-q.x * 0.029 + q.y * 0.054 + 2.1) \
		+ 0.6 * sin(q.x * 0.043 + q.y * 0.047 + 4.4) + 0.5 * sin(q.x * 0.017 - q.y * 0.071 + 0.7)
	return smoothstep(CLOUD_LOW, CLOUD_HIGH, s) * smoothstep(0.0, 0.35, daylight)


## Dims the sun under a cloud at the camera focus (metres x, z) so lit props and machines shade
## together with the terrain shader's ground. One sample per frame; no extra render passes.
func set_clouds(t: float, focus_m: Vector2) -> void:
	var shade := cloud_mask(focus_m, t, _daylight)
	if is_equal_approx(shade, _cloud_shade):
		return
	_cloud_shade = shade
	set_daylight(_daylight)


## Tints sun, sky and ambient light for a dust storm (strength 0..1); 0 puts everything back.
func set_haze(color: Color, strength: float) -> void:
	if is_equal_approx(strength, haze_strength) and color == haze_color:
		return
	haze_color = color
	haze_strength = strength
	set_daylight(_daylight)


func set_daylight(light: float) -> void:
	_daylight = light
	var day := smoothstep(0.0, SUN_FADE_END, light)
	# Morning and evening share a daylight curve. Sample the clock even after a save jump.
	var twilight := DAWN if GameClock.time_of_day() < MIDDAY else DUSK
	if light < TWILIGHT:
		_apply_grade(env, NIGHT, twilight, smoothstep(0.0, TWILIGHT, light))
	else:
		_apply_grade(env, twilight, NOON, smoothstep(TWILIGHT, 1.0, light))
	var tint := env.ambient_light_color
	sun.light_color = DAY_SUN * tint
	sun.light_energy = SUN_ENERGY * day * (1.0 - CLOUD_SUN_DIM * _cloud_shade)
	sun.shadow_enabled = day > 0.02
	sun.rotation_degrees = Vector3(lerpf(SUN_PITCH_LOW, SUN_PITCH_DAY, light), SUN_YAW, 0.0)
	moon.light_energy = MOON_ENERGY * (1.0 - smoothstep(0.0, MOON_FADE_END, light))
	env.background_color = NIGHT_SKY.lerp(DAY_SKY, light)
	env.ambient_light_color = NIGHT_AMBIENT.lerp(DAY_AMBIENT, light) * tint
	env.ambient_light_energy = lerpf(NIGHT_AMBIENT_ENERGY, DAY_AMBIENT_ENERGY, light)
	if haze_strength > 0.0:
		sun.light_color = sun.light_color.lerp(haze_color, haze_strength)
		sun.light_energy *= 1.0 - HAZE_SUN_DIM * haze_strength
		env.background_color = env.background_color.lerp(haze_color, haze_strength * HAZE_AMBIENT_MIX)
		env.ambient_light_color = env.ambient_light_color.lerp(haze_color, haze_strength * HAZE_AMBIENT_MIX)
	_update_sky(light, twilight)


func _update_sky(light: float, twilight: Environment) -> void:
	if absf(light - _sky_light) < SKY_UPDATE_STEP and is_equal_approx(haze_strength, _sky_haze_strength) \
			and haze_color == _sky_haze_color and twilight == _sky_twilight:
		return
	_sky_light = light
	_sky_twilight = twilight
	_sky_haze_color = haze_color
	_sky_haze_strength = haze_strength
	# Keep the calibrated day and night skies at the ends of the two one-hour blends.
	var band := smoothstep(0.0, TWILIGHT, light) - smoothstep(TWILIGHT, 1.0, light)
	var hue := twilight.ambient_light_color
	var top := NIGHT_SKY.lerp(DAY_SKY, light).lerp(hue, band * TWILIGHT_SKY_MIX)
	var horizon := NIGHT_SKY_HORIZON.lerp(DAY_SKY_HORIZON, light).lerp(hue, band)
	var ground_h := NIGHT_GROUND_HORIZON.lerp(DAY_GROUND_HORIZON, light)
	var ground_b := NIGHT_GROUND_BOTTOM.lerp(DAY_GROUND_BOTTOM, light)
	if haze_strength > 0.0:
		var mix_t := haze_strength * HAZE_AMBIENT_MIX
		top = top.lerp(haze_color, mix_t)
		horizon = horizon.lerp(haze_color, mix_t)
		ground_h = ground_h.lerp(haze_color, mix_t)
		ground_b = ground_b.lerp(haze_color, mix_t)
	sky_mat.sky_top_color = top
	sky_mat.sky_horizon_color = horizon
	sky_mat.ground_horizon_color = ground_h
	sky_mat.ground_bottom_color = ground_b
	sky_mat.sky_energy_multiplier = lerpf(NIGHT_SKY_ENERGY, DAY_SKY_ENERGY, light)
	sky_mat.ground_energy_multiplier = lerpf(NIGHT_SKY_ENERGY, DAY_SKY_ENERGY, light)

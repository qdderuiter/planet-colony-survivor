class_name GameSettings
## Player settings, saved to user://settings.cfg and applied on startup.

const PATH := "user://settings.cfg"
const STORAGE_RADIUS_MIN := 6  # cells
const STORAGE_RADIUS_MAX := 20  # cells
const CAMERA_ZOOM_MIN := 0.8
const CAMERA_ZOOM_MAX := 2.4

static var master_volume: float = 0.8
static var fullscreen: bool = true
static var vsync: bool = true
static var always_names: bool = false  # keep name tags of everything near the camera on screen (key N)
static var floating_numbers: bool = true  # "+N Item" labels floating up when items are collected
static var muted_alerts: Array[String] = []  # alert ids the player hid (see Alerts.ALERTS)
static var alert_chime := false  # a soft tone when a new alert appears
static var adjacent_handoff := true  # producers push output into the building next to them
static var storage_radius := 10:  # cells around a new building whose crates and silos help pay for it
	set(value):
		storage_radius = clampi(value, STORAGE_RADIUS_MIN, STORAGE_RADIUS_MAX)
static var camera_zoom := 1.25:
	set(value):
		camera_zoom = clampf(value, CAMERA_ZOOM_MIN, CAMERA_ZOOM_MAX)
static var camera_edge_pan := false  # pan the camera when the mouse nears the screen edge
static var camera_screen_relative_move := true  # WASD follows camera yaw (false = world axes)


static func load_and_apply() -> void:
	var cfg := ConfigFile.new()
	if cfg.load(PATH) == OK:
		master_volume = cfg.get_value("audio", "master_volume", master_volume)
		fullscreen = cfg.get_value("display", "fullscreen", fullscreen)
		vsync = cfg.get_value("display", "vsync", vsync)
		always_names = cfg.get_value("ui", "always_names", always_names)
		floating_numbers = cfg.get_value("ui", "floating_numbers", floating_numbers)
		muted_alerts.clear()
		for id: String in cfg.get_value("alerts", "muted", PackedStringArray()):
			muted_alerts.append(id)
		alert_chime = cfg.get_value("alerts", "chime", alert_chime)
		adjacent_handoff = cfg.get_value("game", "adjacent_handoff", adjacent_handoff)
		storage_radius = cfg.get_value("game", "storage_radius", storage_radius)
		camera_zoom = cfg.get_value("camera", "zoom", camera_zoom)
		camera_edge_pan = cfg.get_value("camera", "edge_pan", camera_edge_pan)
		camera_screen_relative_move = cfg.get_value("camera", "screen_relative_move", camera_screen_relative_move)
	apply()


static func apply() -> void:
	AudioServer.set_bus_volume_db(0, linear_to_db(maxf(master_volume, 0.0001)))
	AudioServer.set_bus_mute(0, master_volume <= 0.001)
	if DisplayServer.get_name() == "headless":
		return
	var mode := DisplayServer.WINDOW_MODE_FULLSCREEN if fullscreen else DisplayServer.WINDOW_MODE_WINDOWED
	if DisplayServer.window_get_mode() != mode:
		DisplayServer.window_set_mode(mode)
	DisplayServer.window_set_vsync_mode(DisplayServer.VSYNC_ENABLED if vsync else DisplayServer.VSYNC_DISABLED)


static func save() -> void:
	var cfg := ConfigFile.new()
	cfg.set_value("audio", "master_volume", master_volume)
	cfg.set_value("display", "fullscreen", fullscreen)
	cfg.set_value("display", "vsync", vsync)
	cfg.set_value("ui", "always_names", always_names)
	cfg.set_value("ui", "floating_numbers", floating_numbers)
	cfg.set_value("alerts", "muted", PackedStringArray(muted_alerts))
	cfg.set_value("alerts", "chime", alert_chime)
	cfg.set_value("game", "adjacent_handoff", adjacent_handoff)
	cfg.set_value("game", "storage_radius", storage_radius)
	cfg.set_value("camera", "zoom", camera_zoom)
	cfg.set_value("camera", "edge_pan", camera_edge_pan)
	cfg.set_value("camera", "screen_relative_move", camera_screen_relative_move)
	cfg.save(PATH)

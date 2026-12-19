class_name GameSettings
## Player settings, saved to user://settings.cfg and applied on startup.

const PATH := "user://settings.cfg"
const STORAGE_RADIUS_MIN := 6  # cells
const STORAGE_RADIUS_MAX := 20  # cells

static var master_volume: float = 0.8
static var fullscreen: bool = true
static var vsync: bool = true
static var always_names: bool = false  # keep name tags of everything near the camera on screen (key N)
static var floating_numbers: bool = true  # "+N Item" labels floating up when items are collected
static var machine_lamps: bool = true  # show status lamps above nearby machines
static var muted_alerts: Array[String] = []  # alert ids the player hid (see Alerts.ALERTS)
static var alert_chime := false  # a soft tone when a new alert appears
static var adjacent_handoff := true  # producers push output into the building next to them
static var buildings_placed := 0  # counts placements so the ghost control hint hides after the first 3
static var storage_radius := 10:  # cells around a new building whose crates and silos help pay for it
	set(value):
		storage_radius = clampi(value, STORAGE_RADIUS_MIN, STORAGE_RADIUS_MAX)


static func load_and_apply() -> void:
	var cfg := ConfigFile.new()
	if cfg.load(PATH) == OK:
		master_volume = cfg.get_value("audio", "master_volume", master_volume)
		fullscreen = cfg.get_value("display", "fullscreen", fullscreen)
		vsync = cfg.get_value("display", "vsync", vsync)
		always_names = cfg.get_value("ui", "always_names", always_names)
		floating_numbers = cfg.get_value("ui", "floating_numbers", floating_numbers)
		machine_lamps = cfg.get_value("ui", "machine_lamps", machine_lamps)
		muted_alerts.clear()
		for id: String in cfg.get_value("alerts", "muted", PackedStringArray()):
			muted_alerts.append(id)
		alert_chime = cfg.get_value("alerts", "chime", alert_chime)
		adjacent_handoff = cfg.get_value("game", "adjacent_handoff", adjacent_handoff)
		buildings_placed = cfg.get_value("game", "buildings_placed", buildings_placed)
		storage_radius = cfg.get_value("game", "storage_radius", storage_radius)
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
	cfg.set_value("ui", "machine_lamps", machine_lamps)
	cfg.set_value("alerts", "muted", PackedStringArray(muted_alerts))
	cfg.set_value("alerts", "chime", alert_chime)
	cfg.set_value("game", "adjacent_handoff", adjacent_handoff)
	cfg.set_value("game", "buildings_placed", buildings_placed)
	cfg.set_value("game", "storage_radius", storage_radius)
	cfg.save(PATH)

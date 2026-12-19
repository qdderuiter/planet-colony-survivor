extends Control
## Title screen: Continue and Load game (when a save exists), Single player, Multiplayer, Settings, Quit.

const VERSION := "PROTOTYPE 0.2"
const CHARACTER_SELECT := "res://scenes/menu/character_select.tscn"
const GAME := "res://scenes/main.tscn"
const MENU_LEFT := 110.0  # x of the button column before the orbit bend
const MENU_TOP := 388.0  # y of the button column, and its gap
const MENU_GAP := 12
const MENU_TOP_SAVES := 330.0  # the same with the two extra buttons, which need the room
const MENU_GAP_SAVES := 6
const LOAD_PANEL_TOP := 322.0  # the slot cards are tall, so their panel sits higher than the other panels
const SETTINGS_PANEL_TOP := 298.0  # settings has four volume sliders, six toggles and the alerts grid, so lift it clear of the footer
const BAR_SIZE := Vector2(260, 4)  # the sunrise bar under the title
const SUBTITLES := {
	"continue": "Back to the newest save", "single": "Land on a new world", "load": "Pick a saved colony",
	"multi": "Soon: bring a friend", "settings": "Sound and screen", "quit": "See you in orbit"}

var buttons: Dictionary = {}  # name -> NeonButton
var _menu: Control
var _title: Control
var _panel: GlassPanel  # the open sub-panel (settings / multiplayer), if any
var _telemetry: Label
var _telemetry_time := 0.0


func _ready() -> void:
	GameSettings.load_and_apply()
	theme = MenuTheme.make()
	set_anchors_preset(PRESET_FULL_RECT)
	add_child(SpaceBackground.new(SpaceBackground.Layout.HERO))
	_build_title()
	_build_menu()
	_build_hud_details()
	_intro()
	(buttons.continue if buttons.has("continue") else buttons.single).grab_focus.call_deferred()


func _build_title() -> void:
	var box := VBoxContainer.new()
	box.position = Vector2(110, 120)
	box.add_theme_constant_override("separation", 0)
	box.add_child(MenuTheme.label("COLONY  LOG  //  UNCHARTED  WORLD", 15, MenuTheme.TEAL, 6))
	var t1 := MenuTheme.label("PLANET COLONY", 74, MenuTheme.TEXT, 8, 0.6)
	t1.add_theme_color_override("font_shadow_color", Color(1.0, 0.6, 0.3, 0.12))
	t1.add_theme_constant_override("shadow_offset_x", 0)
	t1.add_theme_constant_override("shadow_offset_y", 0)
	t1.add_theme_constant_override("shadow_outline_size", 18)
	box.add_child(t1)
	var t2 := MenuTheme.label("S U R V I V O R", 34, MenuTheme.SUN, 10, 0.3)
	t2.add_theme_color_override("font_shadow_color", Color(1.0, 0.7, 0.3, 0.3))
	t2.add_theme_constant_override("shadow_outline_size", 14)
	box.add_child(t2)
	var line := Control.new()
	line.custom_minimum_size = Vector2(BAR_SIZE.x, 26)
	line.draw.connect(func() -> void:
		MenuTheme.draw_gradient_bar(line, Rect2(0, 12, BAR_SIZE.x, BAR_SIZE.y), MenuTheme.SUN, MenuTheme.CORAL))
	box.add_child(line)
	add_child(box)
	_title = box


func _build_menu() -> void:
	var saves := SaveSystem.has_any()
	_menu = Control.new()
	_menu.position = Vector2(MENU_LEFT, MENU_TOP_SAVES if saves else MENU_TOP)
	add_child(_menu)
	var items := []
	if saves:
		items.append(["continue", "CONTINUE", _on_continue])
	items.append(["single", "SINGLE PLAYER", _on_single])
	if saves:
		items.append(["load", "LOAD GAME", _on_load])
	items.append_array([
		["multi", "MULTIPLAYER", _on_multi],
		["settings", "SETTINGS", _on_settings],
		["quit", "QUIT", _on_quit],
	])
	var gap := MENU_GAP_SAVES if saves else MENU_GAP
	var rows: Array[NeonButton] = []
	var orbit := OrbitPath.new()
	_menu.add_child(orbit)
	var n := 1
	for it in items:
		var b := NeonButton.new(it[1], "%02d" % n)
		b.subtitle = SUBTITLES[it[0]]
		b.pressed.connect(it[2])
		var t := float(n - 1) / maxf(float(items.size() - 1), 1.0)
		b.position = Vector2(OrbitPath.offset_at(t), float(n - 1) * (NeonButton.HEIGHT + gap))
		b.size = b.custom_minimum_size
		_menu.add_child(b)
		buttons[it[0]] = b
		rows.append(b)
		n += 1
	buttons.multi.tag = "SOON"
	if saves:
		buttons.continue.subtitle = _continue_subtitle()
	orbit.setup(rows)


## "Back to Day 6, 08:05" for the newest save.
func _continue_subtitle() -> String:
	var info := SaveSystem.summary(SaveSystem.newest_slot())
	if info.has("day"):
		return "Back to Day %d, %02d:%02d" % [info.day, info.minutes / 60, info.minutes % 60]
	return SUBTITLES.continue


func _build_hud_details() -> void:
	var frame := Control.new()
	frame.set_anchors_preset(PRESET_FULL_RECT)
	frame.mouse_filter = MOUSE_FILTER_IGNORE
	frame.draw.connect(func():
		var s := frame.size
		var c := Color(MenuTheme.SUN, 0.4)
		var m := 28.0
		var l := 46.0
		for corner in [Vector2(0, 0), Vector2(1, 0), Vector2(0, 1), Vector2(1, 1)]:
			var p: Vector2 = Vector2(m + corner.x * (s.x - 2 * m), m + corner.y * (s.y - 2 * m))
			var dx: float = l * (1.0 - 2.0 * corner.x)
			var dy: float = l * (1.0 - 2.0 * corner.y)
			frame.draw_line(p, p + Vector2(dx, 0), c, 2.0)
			frame.draw_line(p, p + Vector2(0, dy), c, 2.0))
	add_child(frame)
	var ver := MenuTheme.label(VERSION, 14, MenuTheme.DIM, 4)
	ver.set_anchors_preset(PRESET_BOTTOM_LEFT)
	ver.position = Vector2(60, -64)
	add_child(ver)
	var hint := MenuTheme.label("ARROWS / STICK  SELECT     ENTER / A  CONFIRM     ESC / B  BACK", 13, MenuTheme.DIM, 3)
	hint.set_anchors_preset(PRESET_BOTTOM_LEFT)
	hint.position = Vector2(60, -94)
	add_child(hint)
	_telemetry = MenuTheme.label("", 13, Color(MenuTheme.TEAL, 0.7), 3)
	_telemetry.set_anchors_preset(PRESET_TOP_RIGHT)
	_telemetry.grow_horizontal = GROW_DIRECTION_BEGIN
	_telemetry.position = Vector2(-60, 56)
	_telemetry.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	add_child(_telemetry)


func _process(delta: float) -> void:
	_telemetry_time -= delta
	if _telemetry_time <= 0.0:
		_telemetry_time = 0.5
		_telemetry.text = "ORBIT  %d KM\nATMOS  %.2f BAR\nSURFACE  %d°C\nSIGNAL  %s" % [
			412 + randi() % 3, 1.18 + randf() * 0.02, 27 + randi() % 2,
			"LOCKED" if Time.get_ticks_msec() % 2000 < 1500 else "······"]


func _intro() -> void:
	_title.modulate.a = 0.0
	var tw := create_tween().set_parallel().set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	tw.tween_property(_title, "modulate:a", 1.0, 0.8)
	tw.tween_property(_title, "position:x", _title.position.x, 0.8).from(_title.position.x - 40)
	var i := 0
	for b in _menu.get_children():
		if not b is NeonButton:
			continue
		b.modulate.a = 0.0
		tw.tween_property(b, "modulate:a", 1.0, 0.45).set_delay(0.35 + i * 0.09)
		i += 1


func _unhandled_input(event: InputEvent) -> void:
	if _panel and event.is_action_pressed("ui_cancel"):
		_close_panel()
		get_viewport().set_input_as_handled()


# --- Actions ----------------------------------------------------------------

func _on_single() -> void:
	Transition.go(self, CHARACTER_SELECT)


## Loads the newest save.
func _on_continue() -> void:
	_start_from(SaveSystem.newest_slot())


func _on_load() -> void:
	var box := _open_panel("LOAD GAME", buttons.load)
	_panel.position.y = LOAD_PANEL_TOP
	var list := SaveSlotList.new()
	var slots: Array = range(SaveSystem.AUTOSAVE, SaveSystem.SLOTS + 1)
	list.setup(slots, false)
	list.slot_chosen.connect(_start_from)
	box.add_child(list)
	_add_back(box)
	list.focus_first()


## Starts the game from the save in `slot`.
func _start_from(slot: int) -> void:
	var d := SaveSystem.read(slot)
	if d.is_empty():
		return
	GameSession.pending_load = d
	Transition.go(self, GAME)


func _on_quit() -> void:
	get_tree().quit()


func _on_multi() -> void:
	var box := _open_panel("MULTIPLAYER", buttons.multi)
	var info := MenuTheme.label("Local co-op is on the way: two colonists on one\nscreen, keyboard and gamepads. Online play with\nfriends comes after that.", 18, MenuTheme.TEXT, 1)
	box.add_child(info)
	var local := NeonButton.new("LOCAL CO-OP")
	local.subtitle = "Two colonists, one screen"
	local.disabled = true
	local.tag = "SOON"
	box.add_child(local)
	var online := NeonButton.new("ONLINE")
	online.badge_color = MenuTheme.BADGE_COLORS[3]
	online.disabled = true
	online.tag = "LATER"
	box.add_child(online)
	_add_back(box)


const SETTINGS_GAP := 7  # px between settings rows, tighter than other panels so the list fits the screen
const VOLUME_COLS := 2  # two-column audio mixer grid (Master, Music / Ambience, SFX)
const VOLUME_COL_GAP := 22  # px horizontal separation between mixer columns
const VOLUME_ROW_GAP := 6  # px vertical separation between mixer rows
const VOLUME_LABEL_W := 86.0  # px minimum width for each bus name label
const VOLUME_SLIDER_SIZE := Vector2(138, 26)  # compact slider footprint inside the 2-column grid
const VOLUME_PCT_W := 46.0  # px minimum width for "100%" readout
const VOLUME_CELL_GAP := 8  # px spacing between bus label, slider and percentage readout
const VOLUME_LABEL_FONT := 14  # font size for bus labels in the mixer grid
const VOLUME_LABEL_SPACING := 2  # letter spacing for bus labels
const VOLUME_PCT_FONT := 16  # font size for percentage readout
const VOLUME_MAX_PCT := 100.0  # slider max value representing 1.0 linear volume
const VOLUME_STEP_PCT := 5.0  # slider step percentage


func _on_settings() -> void:
	var box := _open_panel("SETTINGS", buttons.settings)
	_panel.position.y = SETTINGS_PANEL_TOP
	box.add_theme_constant_override("separation", SETTINGS_GAP)
	box.add_child(MenuTheme.label("VOLUME", 15, MenuTheme.DIM, 4))
	var vol_grid := GridContainer.new()
	vol_grid.columns = VOLUME_COLS
	vol_grid.add_theme_constant_override("h_separation", VOLUME_COL_GAP)
	vol_grid.add_theme_constant_override("v_separation", VOLUME_ROW_GAP)
	var master_slider := _add_volume_cell(vol_grid, "MASTER", GameSettings.master_volume, func(v: float): GameSettings.master_volume = v)
	_add_volume_cell(vol_grid, "MUSIC", GameSettings.music_volume, func(v: float): GameSettings.music_volume = v)
	_add_volume_cell(vol_grid, "AMBIENCE", GameSettings.ambience_volume, func(v: float): GameSettings.ambience_volume = v)
	_add_volume_cell(vol_grid, "SFX", GameSettings.sfx_volume, func(v: float): GameSettings.sfx_volume = v)
	box.add_child(vol_grid)
	box.add_child(_toggle("FULLSCREEN", GameSettings.fullscreen, func(on: bool): GameSettings.fullscreen = on))
	box.add_child(_toggle("V-SYNC", GameSettings.vsync, func(on: bool): GameSettings.vsync = on))
	box.add_child(_toggle("ALWAYS SHOW NAMES", GameSettings.always_names, func(on: bool): GameSettings.always_names = on))
	box.add_child(_toggle("FLOATING NUMBERS", GameSettings.floating_numbers, func(on: bool): GameSettings.floating_numbers = on))
	box.add_child(_toggle("SOFT CHIME FOR NEW ALERTS", GameSettings.alert_chime, func(on: bool): GameSettings.alert_chime = on))
	box.add_child(_toggle("ADJACENT HAND-OFF", GameSettings.adjacent_handoff, func(on: bool): GameSettings.adjacent_handoff = on))
	box.add_child(MenuTheme.label("SHOW ALERTS FOR", 15, MenuTheme.DIM, 4))
	var grid := GridContainer.new()
	grid.columns = 3
	grid.add_theme_constant_override("h_separation", 24)
	for id: String in Alerts.ALERTS:
		var shown_now: bool = id not in GameSettings.muted_alerts
		var cb := _toggle(String(Alerts.ALERTS[id].short).to_upper(), shown_now, func(on: bool):
			if on:
				GameSettings.muted_alerts.erase(id)
			elif id not in GameSettings.muted_alerts:
				GameSettings.muted_alerts.append(id))
		cb.add_theme_font_size_override("font_size", 13)
		grid.add_child(cb)
	box.add_child(grid)
	box.add_child(MenuTheme.label("Key rebinding and gamepad settings come later.", 14, MenuTheme.DIM, 1))
	_add_back(box)
	master_slider.grab_focus.call_deferred()


func _add_volume_cell(parent: Control, bus_label: String, current: float, setter: Callable) -> HSlider:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", VOLUME_CELL_GAP)
	var lbl := MenuTheme.label(bus_label, VOLUME_LABEL_FONT, MenuTheme.DIM, VOLUME_LABEL_SPACING)
	lbl.custom_minimum_size.x = VOLUME_LABEL_W
	lbl.size_flags_vertical = SIZE_SHRINK_CENTER
	var slider := HSlider.new()
	slider.name = bus_label + "Slider"
	slider.min_value = 0.0
	slider.max_value = VOLUME_MAX_PCT
	slider.step = VOLUME_STEP_PCT
	slider.value = round(current * VOLUME_MAX_PCT)
	slider.custom_minimum_size = VOLUME_SLIDER_SIZE
	slider.size_flags_vertical = SIZE_SHRINK_CENTER
	var pct := MenuTheme.label("%d%%" % int(slider.value), VOLUME_PCT_FONT)
	pct.custom_minimum_size.x = VOLUME_PCT_W
	pct.size_flags_vertical = SIZE_SHRINK_CENTER
	slider.value_changed.connect(func(v: float):
		pct.text = "%d%%" % int(v)
		setter.call(v / VOLUME_MAX_PCT)
		GameSettings.apply()
		GameSettings.save())
	row.add_child(lbl)
	row.add_child(slider)
	row.add_child(pct)
	parent.add_child(row)
	return slider


func _toggle(text: String, value: bool, setter: Callable) -> CheckButton:
	var cb := CheckButton.new()
	cb.text = text
	cb.button_pressed = value
	cb.add_theme_font_size_override("font_size", 18)
	cb.toggled.connect(func(on: bool):
		setter.call(on)
		GameSettings.apply()
		GameSettings.save())
	return cb


# --- Sub-panels ---------------------------------------------------------------

var _return_focus: Control


## Swaps the main buttons for a panel in the same spot. Returns its content box.
func _open_panel(title: String, from: Control) -> VBoxContainer:
	_return_focus = from
	_panel = GlassPanel.new()
	_panel.position = Vector2(110, 350)
	_panel.custom_minimum_size = Vector2(520, 0)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 14)
	box.add_child(MenuTheme.title_row(title))
	_panel.add_child(box)
	add_child(_panel)
	_menu.visible = false
	_panel.modulate.a = 0.0
	var tw := create_tween().set_parallel().set_trans(Tween.TRANS_CUBIC).set_ease(Tween.EASE_OUT)
	tw.tween_property(_panel, "modulate:a", 1.0, 0.25)
	tw.tween_property(_panel, "position:x", 110.0, 0.25).from(80.0)
	return box


func _add_back(box: VBoxContainer) -> void:
	var back := NeonButton.new("BACK")
	back.subtitle = "Back to the orbit"
	back.badge_color = MenuTheme.BADGE_COLORS[2]
	back.pressed.connect(_close_panel)
	box.add_child(back)
	back.grab_focus.call_deferred()


func _close_panel() -> void:
	if _panel == null:
		return
	_panel.queue_free()
	_panel = null
	_menu.visible = true
	if _return_focus:
		_return_focus.grab_focus()

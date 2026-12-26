extends "res://tests/test_base.gd"
## Main menu, settings, the multiplayer panel and save slots.

const LOOPBACK := "127.0.0.1"
const UNUSED_PORT := 9  # nobody answers there
const TIP_OFF_CENTRE_PX := 2.0  # a tip row has a whole px width and place, and room for letter spacing after its last letter



func run() -> bool:
	await _test_menus()
	await _test_loading_screen()
	await _test_left_cover()
	await _test_brand()
	await _test_loading_tip()
	await _test_frame_rate_limits()
	return true


func _test_menus() -> void:
	check(not SaveSystem.has_any(), "no leftover autosave or save slot from an earlier area")
	print("Colonist sprite")
	var cs := ColonistSprite.new()
	check(cs.hframes * 256 == cs.texture.get_width() and cs.vframes * 256 == cs.texture.get_height(), "sprite sheet is 9x8 cells of 256px")
	cs.direction = 6
	check(cs.frame == 6 * ColonistSprite.COLS, "each direction shows its row's idle frame")
	cs.suit_color = Color.RED
	check((cs.material as ShaderMaterial).get_shader_parameter("suit_color") == Color.RED, "suit color reaches the recolor shader")
	cs.free()

	print("Menus")
	var menu: Control = load("res://scenes/menu/main_menu.tscn").instantiate()
	add_child(menu)
	await get_tree().process_frame
	var labels := []
	for b in menu.buttons.values():
		labels.append(b.text)
	check(labels == ["SINGLE PLAYER", "MULTIPLAYER", "SETTINGS", "QUIT"], "main menu has the four options %s" % [labels])
	check(not menu.buttons.has("continue") and not menu.buttons.has("load"), "no Continue or Load game without a save")
	check(menu.buttons.values().all(func(b: NeonButton) -> bool: return b.subtitle != ""), "every main menu button has a subtitle")
	check(menu._panel == null and menu._menu.get_child(0) is OrbitPath, "the orbit line sits behind the main menu buttons")
	check(InputSetup.ACTIONS.all(func(action: String) -> bool: return InputMap.action_get_events("p2_" + action).is_empty()),
		"no key or pad button drives another player's colonist")
	await _test_multiplayer_gamepad(menu)
	await _test_multiplayer_join_failures(menu)
	await _test_multiplayer_texts(menu)
	_test_spacing_scale()
	_test_radius_scale()
	_test_settings_hover_keeps_text_still()
	menu._on_settings()
	await get_tree().process_frame
	check(menu._panel is GlassPanel and not menu._menu.visible, "settings panel opens in place of the menu")
	# #449: four tabs (Video, Audio, Controls, Gameplay), real control assertions, PauseMenu sharing, helper desc, and full Reset Defaults restore.
	var video_tab: Control = menu._panel.find_child("VideoTab", true, false)
	var audio_tab: Control = menu._panel.find_child("AudioTab", true, false)
	var controls_tab: Control = menu._panel.find_child("ControlsPage", true, false)
	var gameplay_tab: Control = menu._panel.find_child("GameplayTab", true, false)
	check(menu._settings_panel != null and menu._settings_panel.tab_pages.size() == 4 and menu.settings_tab_index() == 0,
		"settings opens on VIDEO tab with 4 tabs")
	check(video_tab.visible and not audio_tab.visible and not controls_tab.visible and not gameplay_tab.visible,
		"VIDEO tab is visible and other tabs are hidden initially")
	# #569 AC1: VIDEO tab lists no gameplay/HUD toggles; the four moved toggles appear in GAMEPLAY with unchanged behaviour.
	var moved_toggles: Array[String] = ["SHOW FPS (F3)", "ALWAYS SHOW NAMES", "FLOATING NUMBERS", "MACHINE LAMPS"]
	var video_labels := video_tab.find_children("*", "CheckButton", true, false).map(func(c: Node) -> String: return (c as CheckButton).text)
	for want: String in ["FULLSCREEN", "V-SYNC"]:
		check(want in video_labels, "VIDEO tab has display toggle: " + want)
	for moved: String in moved_toggles:
		check(moved not in video_labels, "VIDEO tab does not list gameplay/HUD toggle: " + moved)
	# #796: VIDEO keeps only what a player changes; the preset owns the other rendering options.
	var expected_video_controls: Array[String] = [
		"GraphicsPresetOption", "ResolutionOption", "UiScaleSlider", "AdvancedButton",
		"RenderScaleSlider", "ScatterDensitySlider", "FpsCapOption", "HintTextSizeOption",
	]
	var missing_video_controls: Array[String] = []
	for cname: String in expected_video_controls:
		if video_tab.find_child(cname, true, false) == null:
			missing_video_controls.append(cname)
	check(missing_video_controls.is_empty(), "VIDEO tab keeps preset, display rows and the few extra tweaks (missing=%s)" % [missing_video_controls])
	var options := video_tab.find_child("AdvancedOptions", true, false) as Control
	check(options != null and not options.visible and video_tab.find_child("SsaoToggle", true, false) == null,
		"extra tweaks start folded away and the preset-owned options are gone")
	# #569 AC3: Changing a graphics control sets graphics_preset to Custom, as the presets do today.
	var saved_preset := GameSettings.graphics_preset
	var saved_res := GameSettings.resolution
	var graphics_controls: Array[String] = ["RenderScaleSlider", "ScatterDensitySlider", "FpsCapOption"]
	var custom_failed: Array[String] = []
	for cname: String in graphics_controls:
		GameSettings.apply_graphics_preset("High", false, false)
		menu._settings_panel._sync_graphics_ui()
		var ctrl_node := video_tab.find_child(cname, true, false)
		if ctrl_node is OptionButton:
			var ob := ctrl_node as OptionButton
			var next_idx := (ob.selected + 1) % ob.item_count
			ob.select(next_idx)
			ob.item_selected.emit(next_idx)
		elif ctrl_node is CheckButton:
			var cb := ctrl_node as CheckButton
			cb.button_pressed = not cb.button_pressed
		elif ctrl_node is HSlider:
			var sl := ctrl_node as HSlider
			sl.value = sl.min_value if is_equal_approx(sl.value, sl.max_value) else sl.max_value
		if GameSettings.graphics_preset != GameSettings.PRESET_CUSTOM:
			custom_failed.append(cname)
	GameSettings.resolution = saved_res
	GameSettings.apply_graphics_preset(saved_preset if GameSettings.GRAPHICS_PRESETS.has(saved_preset) else GameSettings.DEFAULT_PRESET, true, false)
	menu._settings_panel._sync_graphics_ui()
	check(custom_failed.is_empty(), "changing a graphics control sets graphics_preset to Custom (failed=%s)" % [custom_failed])
	var ui_scale_slider: HSlider = video_tab.find_child("UiScaleSlider", true, false)
	var ui_scale_label: Label = video_tab.find_child("UiScaleSliderValue", true, false)
	var steps_ok := ui_scale_slider != null and is_equal_approx(ui_scale_slider.min_value, 0.8) and is_equal_approx(ui_scale_slider.max_value, 1.5) and is_equal_approx(ui_scale_slider.step, 0.1)
	if steps_ok:
		var saved_ui_scale := GameSettings.ui_scale
		for pct in [80, 90, 100, 110, 120, 130, 140, 150]:
			var target := float(pct) / 100.0
			ui_scale_slider.value = target
			steps_ok = steps_ok and is_equal_approx(GameSettings.ui_scale, target) and ui_scale_label != null and ui_scale_label.text == "%d%%" % pct
		GameSettings.ui_scale = saved_ui_scale
		GameSettings.apply()
	check(steps_ok, "UI scale slider selects 80% to 150% in 10% steps")
	var saved_clamp_scale := GameSettings.ui_scale
	GameSettings.ui_scale = 0.5
	var low_clamped := GameSettings.ui_scale
	GameSettings.ui_scale = 2.0
	var high_clamped := GameSettings.ui_scale
	GameSettings.ui_scale = 1.23
	var mid_snapped := GameSettings.ui_scale
	GameSettings.ui_scale = saved_clamp_scale
	GameSettings.apply()
	check(is_equal_approx(low_clamped, 0.8) and is_equal_approx(high_clamped, 1.5) and is_equal_approx(mid_snapped, 1.2)
		and is_equal_approx(GameSettings.clamp_ui_scale(0.1), 0.8) and is_equal_approx(GameSettings.clamp_ui_scale(3.0), 1.5),
		"UI scale clamps to 80%-150% and snaps to 10% steps")
	var hint_opt: OptionButton = video_tab.find_child("HintTextSizeOption", true, false)
	var hint_items: Array[String] = []
	if hint_opt != null:
		for i in hint_opt.item_count:
			hint_items.append(String(hint_opt.get_item_metadata(i)))
	var hint_ok := hint_opt != null and hint_items == ["small", "normal", "large"]
	if hint_ok:
		var saved_hint_size := GameSettings.hint_text_size
		var overlay := GoalOverlay.new()
		var sizes: Array[int] = []
		for i in hint_opt.item_count:
			hint_opt.select(i)
			hint_opt.item_selected.emit(i)
			hint_ok = hint_ok and GameSettings.hint_text_size == hint_items[i] and overlay.hint_font_size() == int(GameSettings.HINT_TEXT_PX[hint_items[i]])
			sizes.append(overlay.hint_font_size())
		hint_ok = hint_ok and sizes[0] < sizes[1] and sizes[1] < sizes[2]
		GameSettings.hint_text_size = "huge"
		hint_ok = hint_ok and GameSettings.hint_text_size == GameSettings.HINT_TEXT_NORMAL
		overlay.free()
		GameSettings.hint_text_size = saved_hint_size
		GameSettings.apply()
		GameSettings.save()
	check(hint_ok, "Settings offers hint text size small, normal and large, and the hint line follows the choice")
	# #582: Settings panel and Graphics tab keep one fixed width across tabs, presets, longest options and descriptions.
	var saved_width_preset := GameSettings.graphics_preset
	var saved_width_res := GameSettings.resolution
	var saved_width_hint := GameSettings.hint_text_size
	var width_sp: SettingsPanel = menu._settings_panel
	var video_scroll := video_tab.find_child("VideoScroll", true, false) as ScrollContainer
	var preset_opt := video_tab.find_child("GraphicsPresetOption", true, false) as OptionButton
	menu.select_settings_tab(0)
	await get_tree().process_frame
	await get_tree().process_frame
	var base_panel_w: float = menu._panel.size.x
	var base_tab_w: float = video_tab.size.x
	# #805: the settings screen fills the window, inset on both sides
	var width_ok := is_equal_approx(base_panel_w, menu.get_viewport_rect().size.x - 2 * SettingsPanel.SCREEN_INSET)
	var width_reason := ""
	if not width_ok:
		width_reason = "initial panel=%.1f tab=%.1f" % [base_panel_w, base_tab_w]
	for tab_i in width_sp.tab_pages.size():
		menu.select_settings_tab(tab_i)
		await get_tree().process_frame
		if not is_equal_approx(menu._panel.size.x, base_panel_w) or not is_equal_approx(width_sp.tab_pages[tab_i].size.x, base_tab_w):
			width_ok = false
			width_reason = "tab %d panel=%.1f page=%.1f" % [tab_i, menu._panel.size.x, width_sp.tab_pages[tab_i].size.x]
	menu.select_settings_tab(0)
	await get_tree().process_frame
	if preset_opt != null:
		for i in preset_opt.item_count:
			preset_opt.select(i)
			preset_opt.item_selected.emit(i)
			await get_tree().process_frame
			if not is_equal_approx(menu._panel.size.x, base_panel_w) or not is_equal_approx(video_tab.size.x, base_tab_w):
				width_ok = false
				width_reason = "preset %s panel=%.1f tab=%.1f" % [preset_opt.get_item_text(i), menu._panel.size.x, video_tab.size.x]
	(video_tab.find_child("AdvancedButton", true, false) as Button).pressed.emit()
	await get_tree().process_frame
	var readable_ok := true
	var readable_reason := ""
	for ob_node: Node in video_tab.find_children("*", "OptionButton", true, false):
		var ob := ob_node as OptionButton
		var longest_i := 0
		var longest_len := -1
		for i in ob.item_count:
			var t := ob.get_item_text(i)
			if t.length() > longest_len:
				longest_len = t.length()
				longest_i = i
		ob.select(longest_i)
		ob.item_selected.emit(longest_i)
		await get_tree().process_frame
		var full_val := ob.get_item_text(longest_i)
		if not is_equal_approx(menu._panel.size.x, base_panel_w) or not is_equal_approx(video_tab.size.x, base_tab_w) or not ob.clip_text or ob.fit_to_longest_item:
			width_ok = false
			width_reason = "option %s='%s' panel=%.1f tab=%.1f clip=%s fit=%s" % [ob.name, full_val, menu._panel.size.x, video_tab.size.x, str(ob.clip_text), str(ob.fit_to_longest_item)]
		var font := ob.get_theme_font("font")
		var fsize := ob.get_theme_font_size("font_size")
		var text_w: float = font.get_string_size(full_val, HORIZONTAL_ALIGNMENT_LEFT, -1, fsize).x if font != null else 0.0
		if ob.text.is_empty() or ob.tooltip_text != full_val or ob.size.x <= text_w:
			readable_ok = false
			readable_reason = "%s text='%s' tip='%s' w=%.1f text_w=%.1f" % [ob.name, ob.text, ob.tooltip_text, ob.size.x, text_w]
		var row_lbl := ob.get_parent().get_child(0) as Label
		if row_lbl != null and (row_lbl.text.is_empty() or row_lbl.tooltip_text != row_lbl.text):
			readable_ok = false
			readable_reason = "label '%s' tip='%s'" % [row_lbl.text if row_lbl != null else "", row_lbl.tooltip_text if row_lbl != null else ""]
	check(readable_ok, "longest option values and row labels remain readable with full tooltips (%s)" % readable_reason)
	if video_scroll != null and video_scroll.get_h_scroll_bar().visible:
		width_ok = false
		width_reason = "horizontal scrollbar visible"
	for tab_i in width_sp.tab_pages.size():
		menu.select_settings_tab(tab_i)
		await get_tree().process_frame
		for c_node: Node in width_sp.tab_pages[tab_i].find_children("*", "Control", true, false):
			if c_node is Button or c_node is HSlider or c_node is OptionButton or c_node is CheckButton:
				(c_node as Control).focus_entered.emit()
				await get_tree().process_frame
				if not is_equal_approx(menu._panel.size.x, base_panel_w):
					width_ok = false
					width_reason = "focus %s on tab %d panel=%.1f" % [c_node.name, tab_i, menu._panel.size.x]
	GameSettings.resolution = saved_width_res
	GameSettings.hint_text_size = saved_width_hint
	GameSettings.apply_graphics_preset(saved_width_preset if GameSettings.GRAPHICS_PRESETS.has(saved_width_preset) else GameSettings.DEFAULT_PRESET, true, false)
	width_sp._sync_graphics_ui()
	check(width_ok, "settings fill the window and keep one width across tabs, presets and longest options (%s)" % width_reason)
	menu.select_settings_tab(1)
	check(menu.settings_tab_index() == 1 and audio_tab.visible, "switching to AUDIO tab shows AUDIO page")
	var sliders := audio_tab.find_children("*", "HSlider", true, false).map(func(c: Node) -> String: return c.name)
	check(sliders == ["MASTERSlider", "MUSICSlider", "AMBIENCESlider", "SFXSlider"],
		"AUDIO tab exposes the four volume sliders (%s)" % [sliders])
	var audio_cbs := audio_tab.find_children("*", "CheckButton", true, false).map(func(c: Node) -> String: return (c as CheckButton).text)
	check("SOFT CHIME FOR NEW ALERTS" in audio_cbs, "AUDIO tab has SOFT CHIME FOR NEW ALERTS toggle")
	menu.select_settings_tab(2)
	check(controls_tab.visible and controls_tab.find_children("*", "Label", true, false).size() >= ControlsTab.controls_rows().size(),
		"CONTROLS tab lists live action/key pairs from InputSetup")
	# Keyboard tab switching (E / Down forward, Q / Up backward)
	menu.select_settings_tab(0)
	var ev_right := InputEventKey.new()
	ev_right.pressed = true
	ev_right.keycode = KEY_DOWN
	menu._settings_panel.tab_buttons[0].gui_input.emit(ev_right)
	check(menu.settings_tab_index() == 1, "Down arrow advances from VIDEO to AUDIO tab")
	var ev_e := InputEventKey.new()
	ev_e.pressed = true
	ev_e.keycode = KEY_E
	menu._settings_panel.tab_buttons[1].gui_input.emit(ev_e)
	check(menu.settings_tab_index() == 2, "E key advances from AUDIO to CONTROLS tab")
	var ev_q := InputEventKey.new()
	ev_q.pressed = true
	ev_q.keycode = KEY_Q
	menu._settings_panel.tab_buttons[2].gui_input.emit(ev_q)
	check(menu.settings_tab_index() == 1, "Q key moves back from CONTROLS to AUDIO tab")
	var ev_left := InputEventKey.new()
	ev_left.pressed = true
	ev_left.keycode = KEY_UP
	menu._settings_panel.tab_buttons[1].gui_input.emit(ev_left)
	check(menu.settings_tab_index() == 0, "Up arrow moves back from AUDIO to VIDEO tab")
	menu.select_settings_tab(3)
	var gp_cb_nodes := gameplay_tab.find_children("*", "CheckButton", true, false)
	var gp_cbs := gp_cb_nodes.map(func(c: Node) -> String: return (c as CheckButton).text)
	check(gameplay_tab.visible and "ADJACENT HAND-OFF" in gp_cbs and "CHATTER" in gp_cbs and "SEASONS" in gp_cbs
		and "SHOW FPS (F3)" in gp_cbs and "ALWAYS SHOW NAMES" in gp_cbs and "FLOATING NUMBERS" in gp_cbs and "MACHINE LAMPS" in gp_cbs
		and "DRILL DEPOSIT NAME" in gp_cbs and "DRILL DEPOSIT ICON" in gp_cbs and "FOOTPRINTS" in gp_cbs and "MINING CAMERA NUDGE" in gp_cbs
		and "CONFIRM BEFORE REMOVING" in gp_cbs and "PLAY INTRO" in gp_cbs and gp_cbs.size() == 13 + Alerts.ALERTS.size(),
		"GAMEPLAY tab has ADJACENT HAND-OFF, CONFIRM BEFORE REMOVING, CHATTER, SEASONS, the 4 moved toggles, drill deposit toggles, FOOTPRINTS, MINING CAMERA NUDGE, PLAY INTRO, and alert filters")
	# Verify toggling each moved control in GAMEPLAY updates GameSettings directly (#569 AC1)
	var saved_moved := {
		"show_fps": GameSettings.show_fps, "always_names": GameSettings.always_names,
		"floating_numbers": GameSettings.floating_numbers, "machine_lamps": GameSettings.machine_lamps,
	}
	var moved_map := {
		"SHOW FPS (F3)": "show_fps", "ALWAYS SHOW NAMES": "always_names",
		"FLOATING NUMBERS": "floating_numbers", "MACHINE LAMPS": "machine_lamps",
	}
	var moved_ok := true
	for cb_node: Node in gp_cb_nodes:
		var cb := cb_node as CheckButton
		if moved_map.has(cb.text):
			var before_val := cb.button_pressed
			cb.button_pressed = not before_val
			var key: String = moved_map[cb.text]
			var actual_val := false
			match key:
				"show_fps": actual_val = GameSettings.show_fps
				"always_names": actual_val = GameSettings.always_names
				"floating_numbers": actual_val = GameSettings.floating_numbers
				"machine_lamps": actual_val = GameSettings.machine_lamps
			moved_ok = moved_ok and actual_val == (not before_val)
			cb.button_pressed = before_val
	GameSettings.show_fps = saved_moved.show_fps
	GameSettings.always_names = saved_moved.always_names
	GameSettings.floating_numbers = saved_moved.floating_numbers
	GameSettings.machine_lamps = saved_moved.machine_lamps
	GameSettings.save()
	check(moved_ok, "the 4 moved toggles in GAMEPLAY update GameSettings with unchanged behaviour")
	# #805: every Video row explains itself in place
	var shown := video_tab.find_children("*", "Label", true, false).map(func(c: Node) -> String: return (c as Label).text)
	check("Borderless fullscreen instead of a window." in shown and "Scales the HUD and menus." in shown,
		"VIDEO rows show their explanation under the name")
	# Snapshot & restore ALL GameSettings fields around reset_defaults so developer settings.cfg is untouched
	var snap := {
		"master": GameSettings.master_volume, "music": GameSettings.music_volume,
		"ambience": GameSettings.ambience_volume, "sfx": GameSettings.sfx_volume,
		"fullscreen": GameSettings.fullscreen, "vsync": GameSettings.vsync,
		"resolution": GameSettings.resolution,
		"always_names": GameSettings.always_names, "show_fps": GameSettings.show_fps,
		"floating_numbers": GameSettings.floating_numbers, "machine_lamps": GameSettings.machine_lamps,
		"hint_text_size": GameSettings.hint_text_size,
		"muted_alerts": GameSettings.muted_alerts.duplicate(), "alert_chime": GameSettings.alert_chime,
		"adjacent_handoff": GameSettings.adjacent_handoff, "seasons": GameSettings.seasons,
		"ui_scale": GameSettings.ui_scale,
		"pinned_recipes": GameSettings.pinned_recipes.duplicate(),
	}
	# #569 AC4: Existing saved settings (without display/resolution) load unchanged; resolution persists.
	var legacy_cfg := ConfigFile.new()
	legacy_cfg.set_value("audio", "master_volume", 0.45)
	legacy_cfg.set_value("display", "fullscreen", false)
	legacy_cfg.set_value("display", "vsync", false)
	legacy_cfg.set_value("ui", "show_fps", true)
	legacy_cfg.set_value("ui", "always_names", true)
	legacy_cfg.set_value("ui", "floating_numbers", false)
	legacy_cfg.set_value("ui", "machine_lamps", false)
	legacy_cfg.set_value("graphics", "preset", "Medium")
	legacy_cfg.set_value("graphics", "shadow_atlas_size", 2048)
	legacy_cfg.save(GameSettings.path)
	GameSettings.resolution = Vector2i(1280, 720)
	GameSettings.load_and_apply()
	var legacy_ok := (
		is_equal_approx(GameSettings.master_volume, 0.45)
		and not GameSettings.fullscreen
		and not GameSettings.vsync
		and GameSettings.show_fps
		and GameSettings.always_names
		and not GameSettings.floating_numbers
		and not GameSettings.machine_lamps
		and GameSettings.graphics_preset == "Medium"
		and GameSettings.shadow_atlas_size == 2048
		and GameSettings.resolution == Vector2i(1280, 720)
	)
	GameSettings.resolution = Vector2i(1920, 1080)
	GameSettings.save()
	GameSettings.resolution = Vector2i(1280, 720)
	GameSettings.load_and_apply()
	legacy_ok = legacy_ok and GameSettings.resolution == Vector2i(1920, 1080)
	check(legacy_ok, "existing saved settings load unchanged and resolution persists (#569)")
	GameSettings.master_volume = 0.25
	GameSettings.music_volume = 0.25
	GameSettings.ambience_volume = 0.25
	GameSettings.sfx_volume = 0.25
	GameSettings.fullscreen = false
	GameSettings.vsync = false
	GameSettings.resolution = Vector2i(1280, 720)
	GameSettings.always_names = true
	GameSettings.show_fps = true
	GameSettings.floating_numbers = false
	GameSettings.machine_lamps = false
	GameSettings.ui_scale = 1.4
	GameSettings.hint_text_size = GameSettings.HINT_TEXT_LARGE
	GameSettings.pinned_recipes = ["iron_ingot"]
	GameSettings.muted_alerts = ["low_power"]
	GameSettings.alert_chime = true
	GameSettings.adjacent_handoff = false
	GameSettings.reset_defaults()
	var reset_ok := (
		is_equal_approx(GameSettings.master_volume, 0.8)
		and is_equal_approx(GameSettings.music_volume, 0.7)
		and is_equal_approx(GameSettings.ambience_volume, 0.8)
		and is_equal_approx(GameSettings.sfx_volume, 0.8)
		and GameSettings.fullscreen
		and GameSettings.vsync
		and GameSettings.resolution == GameSettings.DEFAULT_RESOLUTION
		and not GameSettings.always_names
		and not GameSettings.show_fps
		and GameSettings.floating_numbers
		and GameSettings.machine_lamps
		and is_equal_approx(GameSettings.ui_scale, GameSettings.UI_SCALE_DEFAULT)
		and GameSettings.pinned_recipes.is_empty()
		and GameSettings.hint_text_size == GameSettings.HINT_TEXT_DEFAULT
		and GameSettings.muted_alerts.is_empty()
		and not GameSettings.alert_chime
		and GameSettings.adjacent_handoff
	)
	check(reset_ok, "reset_defaults restores all 17 player-facing settings")
	GameSettings.master_volume = snap.master
	GameSettings.music_volume = snap.music
	GameSettings.ambience_volume = snap.ambience
	GameSettings.sfx_volume = snap.sfx
	GameSettings.fullscreen = snap.fullscreen
	GameSettings.vsync = snap.vsync
	GameSettings.resolution = snap.resolution
	GameSettings.always_names = snap.always_names
	GameSettings.show_fps = snap.show_fps
	GameSettings.floating_numbers = snap.floating_numbers
	GameSettings.machine_lamps = snap.machine_lamps
	GameSettings.ui_scale = snap.ui_scale
	GameSettings.hint_text_size = snap.hint_text_size
	GameSettings.pinned_recipes = snap.pinned_recipes
	GameSettings.muted_alerts = snap.muted_alerts
	GameSettings.alert_chime = snap.alert_chime
	GameSettings.adjacent_handoff = snap.adjacent_handoff
	GameSettings.seasons = snap.seasons
	GameSettings.apply()
	GameSettings.save()
	# Verify PauseMenu opens the same shared SettingsPanel
	var pm := PauseMenu.new()
	add_child(pm)
	pm._show_settings(0)
	check(pm._settings_panel != null and pm._settings_panel.tab_pages.size() == 4,
		"PauseMenu opens the shared 4-tab SettingsPanel")
	# #805: only Settings is full screen; the pause page it goes back to stays a small pop-up.
	pm._begin_page("main", "PAUSED")  # the step every other page starts with; a bare menu has no run to show
	await get_tree().process_frame
	await get_tree().process_frame
	check(pm.panel.size.x < pm.get_viewport().get_visible_rect().size.x / 2.0,
		"the pause panel shrinks again after Settings (%.0f px)" % pm.panel.size.x)
	pm.queue_free()
	# #805: at the largest interface size every category still fits across the window.
	var saved_scale := GameSettings.ui_scale
	GameSettings.ui_scale = GameSettings.UI_SCALE_MAX
	GameSettings.apply()
	var too_wide: Array[String] = []
	for i in SettingsPanel.TAB_NAMES.size():
		menu.select_settings_tab(i)
		await get_tree().process_frame
		await get_tree().process_frame
		if menu._panel.size.x > menu.get_viewport_rect().size.x:
			too_wide.append("%s %.0f in %.0f" % [SettingsPanel.TAB_NAMES[i], menu._panel.size.x, menu.get_viewport_rect().size.x])
	check(too_wide.is_empty(), "settings fit across the window at the largest interface size (%s)" % [too_wide])
	GameSettings.ui_scale = saved_scale
	GameSettings.apply()
	menu.select_settings_tab(0)
	menu._close_panel()
	check(menu._panel == null and menu._menu.visible, "back closes the settings panel")
	menu.queue_free()
	await get_tree().process_frame
	SaveSystem.write(1, {"world": {}, "players": [], "summary": {}})
	var menu2: Control = load("res://scenes/menu/main_menu.tscn").instantiate()
	add_child(menu2)
	await get_tree().process_frame
	check(menu2.buttons.has("continue") and menu2.buttons.has("load") and menu2.buttons.keys()[0] == "continue", "with a save the main menu shows Continue first, and Load game")
	menu2._on_load()
	await get_tree().process_frame
	var load_list: SaveSlotList = menu2._panel.get_child(0).get_child(1)
	var ys := {}
	for card: NeonButton in load_list.buttons.values():
		ys[card.get_global_rect().position.y] = true
	check(load_list.buttons.size() == 4 and ys.size() == 1 and load_list.buttons[0] is SlotCard, "four save slots lay out as one row of cards")
	check(menu2._panel != null and not menu2._menu.visible, "Load game opens the slot panel")
	menu2.queue_free()
	SaveSystem.delete(1)

	check(GameSession.character_for(1).id == Characters.PRESETS[0].id, "default character is the first preset")
	var sel: Control = load("res://scenes/menu/character_select.tscn").instantiate()
	add_child(sel)
	await get_tree().process_frame
	check(sel.cards.size() == Characters.PRESETS.size(), "one card per preset character")
	sel._on_card_pressed(sel.cards[2])
	check(sel.selected == sel.cards[2] and sel.cards[2].selected, "clicking a card selects it")
	GameSession.set_character(1, sel.selected.character.id)
	check(GameSession.character_for(1).id == Characters.PRESETS[2].id, "chosen character is remembered for the game")
	sel.queue_free()
	var game: Node = load("res://scenes/main.tscn").instantiate()
	game.world_seed = 7
	add_child(game)
	await get_tree().process_frame
	var p: Player = game.get_node("Logic/Objects/Player1")
	check(p.suit_color == Characters.PRESETS[2].suit, "player spawns in the chosen suit color")
	game.queue_free()
	await get_tree().process_frame
	GameSession.character_ids.clear()

	# #379: Game options screen between character select and game
	print("Game options (#379)")
	var prev_rules: Dictionary = GameSession.rules.duplicate(true)
	var prev_seed: int = GameSession.world_seed
	var opts: Control = load("res://scenes/menu/game_options.tscn").instantiate()
	add_child(opts)
	await get_tree().process_frame
	var all_descs_ok := true
	for pid: String in GameRules.preset_ids():
		var desc_node: Label = opts.preset_descriptions.get(pid)
		var expected_desc: String = str(GameRules.preset(pid)["description"])
		if desc_node == null or not desc_node.visible or desc_node.text != expected_desc:
			all_descs_ok = false
	check(all_descs_ok and opts.seed_input is LineEdit and opts.seed_input.visible and opts.back_button is NeonButton and opts.CHARACTER_SELECT == "res://scenes/menu/character_select.tscn",
		"options screen shows a description per preset, the seed field, and Back targets character select (#379)")
	opts.select_preset("challenge")
	opts.seed_input.text = "42"
	opts.apply_to_session()
	check(GameSession.rules["id"] == "challenge" and GameSession.world_seed == 42,
		"options screen applies selected preset and world seed to GameSession (#379)")
	var radios: Array = opts.map_size_buttons.values()
	check(radios.map(func(r: CheckBox) -> String: return r.text) == ["Smallest", "Small", "Medium", "Large"],
		"map sizes are offered by name, smallest first")
	(opts.map_size_buttons[512] as CheckBox).button_pressed = true
	opts.apply_to_session()
	check(int(GameSession.rules["map_size"]) == 512 and radios.filter(func(r: CheckBox) -> bool: return r.button_pressed).size() == 1,
		"picking Large selects that radio button only and starts a 512 map")
	var mark := (opts.map_size_buttons[512] as CheckBox).get_theme_icon("radio_checked").get_image()
	var tip := mark.get_pixel(int(mark.get_width() * 0.4), int(mark.get_height() * 0.8))  # where the two strokes meet
	check(tip.g > tip.r and tip.g > tip.b and tip.a > 0.9 and mark.get_pixel(0, 0).a == 0.0,
		"the picked map size shows a green check mark")
	opts.wildlife_toggle.button_pressed = true
	opts._on_wildlife_toggled(true)
	check(opts.wildlife_toggle.disabled and not GameRules.WILDLIFE_SUPPORTED,
		"wildlife richness is a guarded no-op until #163 unblocks (#379)")
	opts.queue_free()
	await get_tree().process_frame
	GameSession.rules = prev_rules
	GameSession.world_seed = prev_seed


## #601 AC1: everything on the Multiplayer panel is offered and reached with a gamepad.
func _test_multiplayer_gamepad(menu: Control) -> void:
	var saved_address := GameSettings.last_address
	GameSettings.last_address = ""
	SaveSystem.write(1, {"world": {"seed": 42}, "players": [], "summary": {}})
	menu._on_multi()
	var panel: MultiplayerPanel = menu._multiplayer
	panel.host_new_requested.disconnect(menu._on_host_new)  # it would swap the test runner's scene away
	for c: Dictionary in panel.host_slot_chosen.get_connections():
		panel.host_slot_chosen.disconnect(c.callable)
	var hosted: Array = []
	panel.host_new_requested.connect(func() -> void: hosted.append("new"))
	panel.host_slot_chosen.connect(func(slot: int) -> void: hosted.append(slot))
	panel.beacon.port = 0
	panel.beacon.listen(LOOPBACK)
	var game := NetSession.of(get_tree()).local_info()
	game.merge({"name": "Ada", "players": 1, "limit": 2, "port": UNUSED_PORT})
	panel.beacon._receive(JSON.stringify(game).to_utf8_buffer(), LOOPBACK)
	panel.refresh_games()
	await _frames()
	var listed: NeonButton = panel.game_buttons.get("%s:%d" % [LOOPBACK, UNUSED_PORT])
	var reached := _reachable(panel.host_new_button)
	var back: Array = panel.find_children("*", "Button", true, false).filter(func(b: Button) -> bool: return b.text == "BACK")
	var main_ok: bool = listed != null and listed.text == "JOIN ADA" and panel.host_new_button.text == "HOST NEW" \
		and panel.host_saved_button.text == "HOST SAVED" and panel.address_button.text == "JOIN BY ADDRESS" \
		and [panel.host_new_button, panel.host_saved_button, panel.address_button, listed, back[0]].all(
			func(c: Control) -> bool: return c in reached)

	await _pad(JOY_BUTTON_A)  # focus starts on Host new
	await _pad(JOY_BUTTON_DPAD_DOWN)
	await _pad(JOY_BUTTON_A)  # Host saved opens the slots
	await _pad(JOY_BUTTON_A)
	await _pad(JOY_BUTTON_B)
	await _pad(JOY_BUTTON_DPAD_DOWN)
	await _pad(JOY_BUTTON_DPAD_DOWN)
	await _pad(JOY_BUTTON_A)  # Join by address
	var on_address := panel.page == MultiplayerPanel.PAGE_ADDRESS
	var keys := panel.find_children("*", "Button", true, false).filter(func(b: Button) -> bool: return not b is NeonButton)
	var from_keys := _reachable(keys[0])
	var keypad_ok := keys.size() == MultiplayerPanel.KEYS.size() + 2 and panel.join_button in from_keys \
		and keys.all(func(k: Button) -> bool: return k in from_keys)
	await _pad(JOY_BUTTON_A)  # "1"
	await _pad(JOY_BUTTON_DPAD_RIGHT)
	await _pad(JOY_BUTTON_A)  # "2"
	var typed: String = panel.address_input.text
	await _pad(JOY_BUTTON_B)
	var stepped_back: bool = panel.page == MultiplayerPanel.PAGE_MAIN and menu._multiplayer == panel
	await _pad(JOY_BUTTON_B)
	var closed: bool = menu._panel == null
	check(main_ok and hosted == ["new", 1] and on_address and keypad_ok and typed == "12" and stepped_back and closed,
		"Multiplayer offers Host new, Host saved, the network list and Join by address, all usable with a gamepad (%s)"
		% [[main_ok, hosted, on_address, keypad_ok, typed, stepped_back, closed]])
	GameSettings.last_address = saved_address
	SaveSystem.delete(1)


## #601 AC2: progress while joining, then the reason and the panel again.
func _test_multiplayer_join_failures(menu: Control) -> void:
	menu._on_multi()
	var panel: MultiplayerPanel = menu._multiplayer
	var session := NetSession.of(get_tree())
	var version: String = NetSession.CHECKS["version"] % ["v1.1.0", "v1.0.0"]
	var cases := {
		version: session.refuse.bind(version),
		NetSession.FULL: session.refuse.bind(NetSession.FULL),
		"No answer from %s:%d" % [LOOPBACK, UNUSED_PORT]: func() -> void: session.multiplayer.connection_failed.emit(),
	}
	var wrong: Array[String] = []
	for why: String in cases:
		panel.join(LOOPBACK, UNUSED_PORT)
		await _frames()
		var shows_progress := panel.page == MultiplayerPanel.PAGE_JOINING and panel.progress.text.begins_with("Connecting to %s:%d" % [LOOPBACK, UNUSED_PORT])
		(cases[why] as Callable).call()
		await _frames()
		if not (shows_progress and panel.page == MultiplayerPanel.PAGE_MAIN and menu._multiplayer == panel
				and panel.reason_label.visible and panel.reason_label.text == why):
			wrong.append(why)
	var reopens: Array[bool] = []  # after a session lost while loading, then after one lost once loaded
	for loaded: bool in [false, true]:
		panel.join(LOOPBACK, UNUSED_PORT)
		session.loading.emit()
		if loaded:
			_emit_joined_without_a_run(session)
			await _frames()
		session.closed.emit(NetSession.LOST)
		reopens.append(GameSession.reopen_multiplayer)
		GameSession.reopen_multiplayer = false
		session.close()
		await _frames()
		menu._close_panel()
		menu._on_multi()
		panel = menu._multiplayer
	check(wrong.is_empty() and reopens == ([true, false] as Array[bool]),
		"joining shows progress, and a refusal (version, full) or no answer says why on the panel (wrong: %s, reopens: %s)" % [wrong, reopens])
	menu._close_panel()
	await _frames()


## `joined` for the menu's listeners only: the session's own expect a real run behind it.
func _emit_joined_without_a_run(session: NetSession) -> void:
	var own := session.joined.get_connections().filter(func(c: Dictionary) -> bool:
		var listener: Object = (c.callable as Callable).get_object()
		return listener is Node and (listener == session or (listener as Node).get_parent() == session))
	for c: Dictionary in own:
		session.joined.disconnect(c.callable)
	session.joined.emit()
	for c: Dictionary in own:
		session.joined.connect(c.callable, c.flags)


## Multiplayer offers hosting and joining, and no old promise or second player on this screen.
func _test_multiplayer_texts(menu: Control) -> void:
	menu._on_multi()
	await _frames()
	var texts: Array = menu._panel.find_children("*", "Label", true, false).map(func(l: Label) -> String: return l.text)
	texts.append_array(menu._panel.find_children("*", "Button", true, false).map(func(b: Button) -> String: return b.text))
	texts.append(menu.buttons.multi.subtitle)
	var all := " ".join(texts)
	check(all.containsn("host") and all.containsn("join") and not all.containsn("screen") and not all.containsn("player 2")
		and not all.contains("bring a friend") and not all.contains("on the way") and menu.buttons.multi.tag == "",
		"the multiplayer menu offers hosting and joining only, with no button for two players on this computer (%s)" % all)
	menu._close_panel()
	await _frames()


## Every control the d-pad can walk to from `start`.
func _reachable(start: Control) -> Array[Control]:
	var seen: Array[Control] = [start]
	var i := 0
	while i < seen.size():
		for side: Side in [SIDE_LEFT, SIDE_TOP, SIDE_RIGHT, SIDE_BOTTOM]:
			var next := seen[i].find_valid_focus_neighbor(side)
			if next != null and not next in seen:
				seen.append(next)
		i += 1
	return seen


## A short press of a gamepad button.
func _pad(button: JoyButton) -> void:
	for down: bool in [true, false]:
		var event := InputEventJoypadButton.new()
		event.button_index = button
		event.pressed = down
		Input.parse_input_event(event)
		await _frames()


## Two frames: deferred focus and page changes are done.
func _frames() -> void:
	for i in 2:
		await get_tree().process_frame


## #1254: a cover left by a scene change does not outlive the test that made it.
func _test_left_cover() -> void:
	print("Left loading cover")
	var cover := Transition.cover(false)
	get_tree().root.add_child(cover)
	var run := Node.new()
	add_child(run)
	await _free_run(run)
	check(not is_instance_valid(cover), "ending a test's run frees the loading cover it left on the root")


## #725: behind a loading screen a run is built over several frames, and the planet turns and reacts.
func _test_loading_screen() -> void:
	print("Loading screen")
	var planet := LoadingPlanet.new()
	add_child(planet)
	Transition.loading = planet
	var covers := get_tree().root.get_child_count()
	Transition.go(self, Transition.GAME_SCENE)
	check(get_tree().root.get_child_count() == covers and Transition.loading == planet,
		"a second launch while a run loads is ignored")
	ResourceLoader.load_threaded_request(Transition.GAME_SCENE)  # as the first launch did
	var scene := await Transition.loaded_run(get_tree())
	check(scene != null and scene.resource_path == Transition.GAME_SCENE, "the game scene comes from the thread that loads it during the fade")
	var main: Node = scene.instantiate()
	main.world_seed = 42
	var done: Array[bool] = [false]
	var settled: Array[bool] = [false]
	planet.finished.connect(func() -> void:
		done[0] = true
		settled[0] = _settled_for_camera(main))
	add_child(main)
	var reading_ahead := PropView._ahead_task != PropView.NO_TASK and main.views == null
	var frames := 0
	var worst_ms := 0
	var last := Time.get_ticks_msec()
	var turned := 0.0
	while not done[0]:
		var from := planet.angle
		await get_tree().process_frame
		worst_ms = maxi(worst_ms, Time.get_ticks_msec() - last)
		last = Time.get_ticks_msec()
		turned += absf(angle_difference(from, planet.angle))
		frames += 1
	Transition.loading = null
	check(frames > 10 and turned > 0.0 and main.meadow.instance_count() > 1000 and main.process_mode == Node.PROCESS_MODE_INHERIT,
		"the planet keeps turning while the run is built (%d frames, longest %d ms)" % [frames, worst_ms])
	check(settled[0], "the models and the vein glimmer stand ready for the camera before the loading screen lifts")
	var let_go := PropView._ahead_task == PropView.NO_TASK and PropView._ahead_models.is_empty()
	check(reading_ahead and let_go and Array(PropView.model_paths()).all(_holds_mesh.bind(main.views.props)),
		"a worker thread reads the %d deposit models while the map is made, and they are let go once the props have their meshes"
		% PropView.model_paths().size())
	planet.boost = 0.0
	planet.progress = 0.0
	var slow := planet.spin()
	planet.progress = LoadingPlanet.FAST_FROM
	check(planet.spin() > slow * 3.0, "it turns faster near the end (%.1f, then %.1f rad/s)" % [slow, planet.spin()])
	var before := planet.spin()
	var click := InputEventMouseButton.new()
	click.button_index = MOUSE_BUTTON_LEFT
	click.pressed = true
	planet._gui_input(click)
	check(planet.spin() > before and not planet.dust.is_empty(), "a click spins it up and throws off dust")
	for i in 500:  # a second or so of dragging with a fast mouse
		planet.burst(LoadingPlanet.DRAG_DUST)
	check(planet.dust.size() == LoadingPlanet.MAX_DUST, "dragging never piles up more than %d motes (%d)" % [LoadingPlanet.MAX_DUST, planet.dust.size()])
	main.queue_free()
	planet.queue_free()
	await get_tree().process_frame


## True if `props` draws nothing with the model `path`, or has its mesh.
func _holds_mesh(path: String, props: PropView) -> bool:
	return not props._prop_meshes.has(path) or props._prop_meshes[path] != null


## True when the models of `main` have the detail tier its camera asks for and its rare veins glimmer: what the
## first frame in view of the player would otherwise have to do.
func _settled_for_camera(main: Node) -> bool:
	var veins: Array = main.world.gen.rare_veins.keys()
	var seen_px_per_m: float = main.views.get("_view_ppm")  # 0 until the views were told about a camera
	return is_equal_approx(seen_px_per_m, Space.px_per_metre(main.camera)) and veins.any(main.vein_sparkle.has_glint)


## #740: our own icon and boot splash, and the loading screen shows the same mark centred above the tip.
func _test_brand() -> void:
	print("Icon and logo")
	var icon: String = ProjectSettings.get_setting("application/config/icon")
	var native_icon: String = ProjectSettings.get_setting("application/config/windows_native_icon")
	var preset := ConfigFile.new()
	preset.load("res://export_presets.cfg")
	check(icon == GameLogo.MARK.resource_path and FileAccess.file_exists(native_icon)
		and preset.get_value("preset.0.options", "application/icon") == native_icon
		and preset.get_value("preset.0.options", "application/modify_resources") == true,
		"the window and the Windows .exe use the game's own icon")
	var project := ConfigFile.new()
	project.load("res://project.godot")
	check(project.get_section_keys("autoload")[0] == "WindowIcon", "the icon is set by the first autoload, before anything else loads")
	var splash: String = ProjectSettings.get_setting("application/boot_splash/image")
	var layer := Transition.cover(true)
	add_child(layer)
	await _frames()
	var logos := layer.find_children("*", "GameLogo", true, false)
	var centred := false
	if logos.size() == 1:
		var logo := logos[0] as GameLogo
		centred = absf(logo.get_global_rect().get_center().x - get_viewport().get_visible_rect().get_center().x) < 1.0
	check(FileAccess.file_exists(splash) and centred, "the boot splash is ours and the loading screen shows the logo, centred")
	check(ProjectSettings.get_setting("application/config/name") == "Mossfall Colony"
		and preset.get_value("preset.0.options", "application/product_name") == "Mossfall Colony",
		"the window and the Windows .exe are named Mossfall Colony")
	layer.queue_free()


## The tip on the loading screen stands in the middle like the logo above it, whether it fills one line or two.
func _test_loading_tip() -> void:
	print("Loading tip")
	var centre := CenterContainer.new()
	centre.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(centre)
	var tips := Tips.unlocked({})  # the tips a loading screen can show: no colony is loaded yet
	var short_off := INF
	var worst_off := 0.0
	var rewrapped := 0
	var wrapped := 0
	for tip in tips:
		var row := TipViews.row(tip, Tips.LOADING_PREFIX, true)
		var full_width := TipViews.row(tip, Tips.LOADING_PREFIX)
		centre.add_child(row)
		centre.add_child(full_width)
		await _frames()
		var lines := (row.get_child(1) as Label).get_line_count()
		wrapped += int(lines > 1)
		rewrapped += int(lines != (full_width.get_child(1) as Label).get_line_count())
		var off := absf(_tip_off_centre(row))
		worst_off = maxf(worst_off, off)
		if tip.id == Tips.SAVE_TIP:
			short_off = off
		row.free()
		full_width.free()
	check(short_off <= TIP_OFF_CENTRE_PX, "the short tip about quick saves stands in the middle of the loading screen (%.1f px off)" % short_off)
	check(worst_off <= TIP_OFF_CENTRE_PX and wrapped > 0 and rewrapped == 0,
		"so does every other loading tip, and the %d of %d that need two lines still wrap as before (at most %.1f px off, %d wrap differently)" % [
			wrapped, tips.size(), worst_off, rewrapped])
	centre.queue_free()
	var layer := Transition.cover(true)
	add_child(layer)
	await _frames()
	var shown := layer.find_children("*", "CenterContainer", true, false)[0].get_child(0) as HBoxContainer
	var logo := layer.find_children("*", "GameLogo", true, false)[0] as GameLogo
	var under_logo := absf(_tip_off_centre(shown) - _off_centre(logo.get_global_rect().get_center().x))
	check(under_logo <= TIP_OFF_CENTRE_PX, "the loading screen shows its tip that way, under the middle of the logo (%.1f px off)" % under_logo)
	layer.queue_free()


## Px the drawn part of a tip row, its picture and the ink of its text, stands right of the middle of the screen.
func _tip_off_centre(row: HBoxContainer) -> float:
	var label := row.get_child(1) as Label
	var ink_end := 0.0  # right edge of the longest line, in the label
	for i in label.text.length():
		ink_end = maxf(ink_end, label.get_character_bounds(i).end.x)
	var left := (row.get_child(0) as Control).get_global_rect().position.x
	return _off_centre((left + label.get_global_rect().position.x + ink_end) / 2.0)


func _off_centre(x: float) -> float:
	return x - get_viewport().get_visible_rect().get_center().x


## #729: off-screen machines get no status tag, and a big screen renders the 3D view smaller.
func _test_frame_rate_limits() -> void:
	print("Frame rate limits")
	var main: Node = load("res://scenes/main.tscn").instantiate()
	main.world_seed = 42
	add_child(main)
	await get_tree().process_frame
	var world: World = main.world
	var lamps := GameSettings.machine_lamps
	GameSettings.machine_lamps = false  # lamps stand in for tags near the player
	world.power.legacy_shared_grid = true
	var near: Building = world.place_building("smelter", world.gen.spawn_cell + Vector2i(3, 0))
	var far: Building = world.place_building("smelter", world.gen.spawn_cell + Vector2i(60, 0))
	await get_tree().process_frame
	var hud = main.get_node("HUD")
	var cam := get_viewport().get_camera_3d()
	hud._queued_tags.clear()
	hud._draw_status_tags(cam, world)
	check(near != null and far != null and hud._queued_tags.size() == 1, "only the machine on screen gets a status tag (%d)" % hud._queued_tags.size())
	var big := GameSettings.effective_render_scale(Vector2i(5120, 2160))
	var huge := GameSettings.effective_render_scale(Vector2i(7680, 4320))
	var small := GameSettings.effective_render_scale(Vector2i(2560, 1440))
	GameSettings.limit_resolution = false
	var unlimited := GameSettings.effective_render_scale(Vector2i(5120, 2160))
	GameSettings.limit_resolution = true
	check(absf(big - 0.577) < 0.01 and absf(huge - 0.333) < 0.01 and small == GameSettings.render_scale and unlimited == GameSettings.render_scale,
		"a 5120x2160 window renders the 3D view at %.2f, 7680x4320 at %.2f, 2560x1440 and the setting off keep %.2f" % [big, huge, unlimited])
	GameSettings.machine_lamps = lamps
	await _free_run(main)


## A toggled button under the mouse draws its "hover_pressed" box: with another inset its text jumps.
func _test_settings_hover_keeps_text_still() -> void:
	var host := VBoxContainer.new()
	host.theme = MenuTheme.make()
	add_child(host)
	var panel := SettingsPanel.build_into(host, func() -> void: pass, func(_tab: int) -> void: pass)
	var moved: Array[String] = []
	for tab in SettingsPanel.TAB_NAMES.size():
		panel.select_tab(tab)
		for button: Button in host.find_children("*", "Button", true, false):
			var resting := button.get_theme_stylebox("pressed" if button.button_pressed else "normal")
			var hovered := button.get_theme_stylebox("hover_pressed" if button.button_pressed else "hover")
			if hovered.get_margin(SIDE_LEFT) != resting.get_margin(SIDE_LEFT):
				moved.append("%s %s" % [button.name, button.text])
		for option: OptionButton in host.find_children("*", "OptionButton", true, false):
			# open, it is toggled on and can still be under the mouse
			if option.get_theme_stylebox("hover_pressed").get_margin(SIDE_LEFT) != option.get_theme_stylebox("normal").get_margin(SIDE_LEFT):
				moved.append("open %s" % option.name)
	check(moved.is_empty(), "hovering a settings button, selected or not, leaves its text in place (%s)" % [moved])
	host.queue_free()


## #802: every gap and padding in a menu, dialog or panel comes from UiSpace, so no screen drifts.
func _test_spacing_scale() -> void:
	var raw := RegEx.create_from_string(
		"(separation|margin_[a-z]+)\", [1-9]|content_margin_[a-z]+ = [1-9]|margin_all\\([1-9]|offset_(left|right|top|bottom) = -?[1-9]|\"gap\": [1-9]|custom_minimum_size\\.y = ([2-9]|[1-9][0-9])|WIDTH - [1-9]")
	# A gap or padding hidden in a constant; NAME_* spaces the world-anchored names.
	var raw_const := RegEx.create_from_string("(?m)^const (?!NAME_)[A-Z_]*(GAP|PAD|ROOM)[A-Z_]* :?= (Vector2\\()?[0-9]")
	var panels := ["build_menu.gd", "coop_overlay.gd", "creative_panel.gd", "pause_menu.gd", "multiplayer_panel.gd",
		"neon_button.gd", "settings_panel.gd", "slot_card.gd", "work_panel.gd", "colony_log.gd", "tip_views.gd"]
	var skipped := ["goal_overlay.gd", "settler_bubbles.gd"]  # world-anchored labels
	var found: Array[String] = []
	for dir: String in ["res://scripts/ui", "res://scripts/ui/menu", "res://scripts/ui/dev"]:
		for file: String in DirAccess.get_files_at(dir):
			if not file.ends_with(".gd") or file in skipped:
				continue
			var code := FileAccess.get_file_as_string(dir + "/" + file)
			if raw.search(code) or (file in panels and raw_const.search(code)):
				found.append(file)
	check(found.is_empty(), "menus, dialogs and panels take their spacing from UiSpace (raw numbers in %s)" % [found])


## #1043: every corner radius comes from UiSpace; a capsule keeps half its height.
func _test_radius_scale() -> void:
	var raw := RegEx.create_from_string(
		"set_corner_radius_all\\([0-9]|corner_radius_[a-z_]+ = [0-9]|_(glass|box)\\([0-9]|0\\.[0-9]+\\), [0-9]+, Ui|draw_(gradient|dashed)_box\\(\\w+, \\w+, [0-9]")
	var raw_const := RegEx.create_from_string(
		"(?m)^const ([A-Z_]*CORNER[A-Z_]*|([A-Z_]*(SLOT|PILL|CHIP|BUTTON|KEY|STATUS|HOVER)_)?RADIUS)(: float)? :?= ?[0-9]")
	var skipped := ["loading_planet.gd"]  # RADIUS is the size of the planet
	var found: Array[String] = []
	for dir: String in ["res://scripts/ui", "res://scripts/ui/menu", "res://scripts/ui/dev"]:
		for file: String in DirAccess.get_files_at(dir):
			if not file.ends_with(".gd") or file in skipped:
				continue
			var code := FileAccess.get_file_as_string(dir + "/" + file)
			if raw.search(code) or raw_const.search(code):
				found.append(file)
	check(found.is_empty(), "the UI takes its corner radius from UiSpace (raw numbers in %s)" % [found])

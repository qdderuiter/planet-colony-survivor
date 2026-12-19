extends CanvasLayer
## Shows each player's inventory along the bottom edge, plus short messages.

const GEAR_LABEL_FONT := 11
const GEAR_BADGE_FONT := 14
const GEAR_LABEL_Y := 0.4  # text baselines inside a gear slot, as a share of its height
const GEAR_BADGE_Y := 0.8
const GEAR_LABEL_ALPHA := 0.65  # the slot's name is quieter than its tier
const GEAR_EMPTY_ALPHA := 0.45  # tier badge of a slot with nothing upgraded
const TAG_PAD_X := 8.0  # px of pill on each side of a tag's text (see _tag_box)
const HEAD_M := 2.0  # height above the ground (m) where a settler's tag floats
const TAG_M := 1.5  # height (m) of a name tag above a deposit; trees get TREE_TAG_M
const TREE_TAG_M := 3.0
const TAG_FONT := 15
const BIG_FONT := 38  # the centred "Signal sent" message
const BIG_SECONDS := 9.0
const STATUS_TAG_M := 3.0  # height (m) of a machine status tag
const ZONE_TAG_MARGIN := 40.0  # zone tags stay this far inside the screen edge
const HEAD_CLEAR := Vector2(44.0, 78.0)  # px box over a player's head and shoulders that tags keep clear of
const NAMES_CAP := 24  # most always-on name tags at once
const NAMES_RADIUS := 14.0  # cells round the first player that always-on names reach
const NAMES_REFRESH := 0.25  # s between scans of what is near (tags are re-projected every frame)
const NAMES_MIN_SCALE := 0.75  # the farthest tags are drawn this much smaller...
const NAMES_MIN_ALPHA := 0.45  # ...and this much fainter
const NAMES_ITEM_M := 0.4  # height (m) of the tag over a dropped item
const NAMES_RANK := {"building": 0, "deposit": 1, "tree": 2, "item": 3}  # lower is more important
const CARD_MARGIN := 16.0  # settler card, from the left edge
const CARD_TOP := -150.0  # settler card, from the vertical centre
const PANEL_W := 460.0
const PANEL_ROW := 30.0
const PANEL_FONT := 17
const TOAST_SECONDS := 2.5  # status and message toasts near the bottom
const TOAST_FADE := 0.5
const TOAST_FONT := 16
const TOAST_LINE := 22.0
const TOAST_PAD := Vector2(14.0, 6.0)
const TOAST_GAP := 6.0  # px between stacked toasts
const TOAST_BOTTOM := 84.0  # a toast's bottom edge, px above the screen bottom (clear of the inventory bar)
const BADGE_FONT := 13
const BADGE_TEXT := "H help   L log"
const BADGE_H := 26.0
const BADGE_MARGIN := 16.0
const WEATHER_Y := 44.0
const HELP_HEAD := "WASD  move\nSpace / E  mine, collect, use\nB  build dock  (arrows or mouse choose, 1-9 pick the nth card, Space or click place, keep placing, Esc leaves)\nCtrl+1-5  place a recent building again\nHold Space or the mouse and move: place a row\nU or Ctrl+Z  undo the last build or removal\nZ  zones (veins, springs, fertile, sunny)\nL  colony log (goals and hints)\nClick gear in the inventory bar to wear it\nG  colony stats (production, power)\nN  always show names\nR  rotate     X  remove\nEsc  cancel, or the pause menu (save, load, quit)\nF5  quick save     F9  quick load\nThe menu does not pause the game\nMachines: use twice to pick a recipe\n"
const HELP_TAIL := "P  pause     [ ]  speed\nF11  fullscreen     H  close this help"

var players: Array[Player] = []
var _queued_tags: Array[Dictionary] = []  # {text, at, accent, scale, alpha}: world tags of this frame, laid out together
var _near_names: Array[Dictionary] = []  # {text, pos, h, rank, dist, accent, cell, building}: what is near, rescanned every NAMES_REFRESH
var _near_age := 1.0e9
var menus: Array[BuildMenu] = []
var icons := ModelIcons.new()
var _panel: Control
var _msg_text := ""
var _msg_time := 0.0
var _big_label: Label
var _big_time := 0.0
var _signal_shown := false
var top_bar: TopBar
var _info_target: Array[Building] = []  # per player: the building whose status toast is up
var _info_time: Array[float] = []
var _info_text: Array[String] = []
var _help: Label
var goal_overlay: GoalOverlay
var _weather_label: Label
var _forecast_chip: Button
var _forecast_days: Array[Dictionary] = []
var colony_log: ColonyLog
var settler_card: SettlerCard
var work_panel: WorkPanel
var deposit_list: DepositList
var alert_strip: AlertStrip
var stats_panel: StatsPanel
var hotbar: QuickHotbar
var bars: Array[InventoryBar] = []  # one per player, in player order
var juice: Juice


## The full help text; the smelter line is built from the building data so its cost never goes stale.
func help_text() -> String:
	return HELP_HEAD + _smelter_help_line() + "\n" + HELP_TAIL


## "Smelter: B, Make group  15 Regolith + 5 Iron ore", from the smelter definition.
func _smelter_help_line() -> String:
	var cat := Buildings.category_of("smelter")
	var parts: Array[String] = []
	var cost: Dictionary = Buildings.def("smelter").cost
	for item: String in cost:
		parts.append("%d %s" % [cost[item], Items.item_name(item)])
	return "Smelter: B, %s group  %s" % [Buildings.CATEGORY_NAMES[cat], " + ".join(parts)]


func _ready() -> void:
	icons.name = "ModelIcons"
	add_child(icons)
	icons.request_all()  # rendered a few per frame in the background, ready before the first B
	_panel = Control.new()
	_panel.set_anchors_preset(Control.PRESET_FULL_RECT)
	_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_panel.draw.connect(_draw_panel)
	add_child(_panel)
	hotbar = QuickHotbar.new()
	hotbar.icons = icons
	add_child(hotbar)
	top_bar = TopBar.new()
	top_bar.name = "TopBar"
	add_child(top_bar)
	_big_label = Label.new()
	_big_label.set_anchors_preset(Control.PRESET_CENTER)
	_big_label.position = Vector2(-500, -120)
	_big_label.size = Vector2(1000, 60)
	_big_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_big_label.add_theme_font_size_override("font_size", BIG_FONT)
	_big_label.add_theme_color_override("font_color", Color(1.0, 0.93, 0.7))
	_big_label.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.8))
	_big_label.add_theme_constant_override("outline_size", 8)
	_big_label.modulate.a = 0.0
	add_child(_big_label)
	# Instructions stay hidden; a small hint tells how to open them.
	_help = Label.new()
	_help.text = help_text()
	_help.position = Vector2(16, 52)
	_help.visible = false
	_help.add_theme_font_size_override("font_size", 15)
	_help.add_theme_color_override("font_color", Color(0.92, 0.97, 0.98, 0.9))
	_help.add_theme_stylebox_override("normal", _glass(8, 0.6))
	add_child(_help)
	_build_weather_label()
	alert_strip = AlertStrip.new()
	alert_strip.message.connect(show_message)
	add_child(alert_strip)
	settler_card = SettlerCard.new()
	settler_card.set_anchors_preset(Control.PRESET_CENTER_LEFT)
	settler_card.position = Vector2(CARD_MARGIN, CARD_TOP)
	settler_card.accepted.connect(_on_card_accepted)
	settler_card.waited.connect(_on_card_waited)
	add_child(settler_card)
	deposit_list = DepositList.new()
	add_child(deposit_list)
	work_panel = WorkPanel.new()
	add_child(work_panel)


## Opens the settler card for `s` (used or clicked); a waiting visitor's card has Accept and Ask to wait.
func show_settler(s: Settler) -> void:
	settler_card.open(s)


func _on_card_accepted() -> void:
	var world := players[0].world if not players.is_empty() else null
	if world != null and world.colony.accept_visitor():
		show_message(settler_card.settler.settler_name + " moves in")
		settler_card.open(settler_card.settler)
	else:
		show_message("No free bed. Build a habitat and stock its pantry")


func _on_card_waited() -> void:
	if not players.is_empty() and players[0].world != null:
		players[0].world.colony.wait_visitor()
	show_message(settler_card.settler.settler_name + " will wait in the yard")
	settler_card.close()


## Toasts for arrivals: "Mira arrives" and, after a day of waiting, "Mira is still waiting".
func _on_visitor_arrived(s: Settler) -> void:
	show_message("%s arrives. Use them to answer" % s.settler_name)


func _on_visitor_asked(s: Settler) -> void:
	show_message("%s is still waiting for a bed" % s.settler_name)


## The sky line under the help badge: a storm warning half a day ahead, or the event that is on.
func _build_weather_label() -> void:
	_weather_label = _outlined_label()
	_weather_label.set_anchors_preset(Control.PRESET_TOP_RIGHT)
	_weather_label.position = Vector2(-620, WEATHER_Y)
	_weather_label.size = Vector2(604, 30)
	_weather_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_weather_label.add_theme_color_override("font_color", Color(1.0, 0.82, 0.5))
	add_child(_weather_label)
	_forecast_chip = Button.new()
	_forecast_chip.name = "WeatherForecastChip"
	_forecast_chip.flat = false
	_forecast_chip.focus_mode = Control.FOCUS_NONE
	_forecast_chip.custom_minimum_size = Vector2(96, 36)
	_forecast_chip.size = Vector2(96, 36)
	_forecast_chip.add_theme_stylebox_override("normal", _glass(6, 0.65))
	_forecast_chip.add_theme_stylebox_override("hover", _glass(6, 0.82))
	_forecast_chip.add_theme_stylebox_override("pressed", _glass(6, 0.9))
	_forecast_chip.pressed.connect(func() -> void:
		if not players.is_empty():
			players[0].log_open = true
	)
	_forecast_chip.draw.connect(_draw_forecast_chip)
	add_child(_forecast_chip)


func _update_weather() -> void:
	var text := Weather.status_now()
	_weather_label.text = text
	_weather_label.visible = text != ""
	var day := GameClock.day_number() if GameClock != null else 1
	_forecast_days = Weather.forecast(day, 3)
	var tips: Array[String] = []
	for entry in _forecast_days:
		tips.append(Weather.forecast_tooltip(entry))
	_forecast_chip.tooltip_text = "\n".join(tips)
	var anchor_x := top_bar.position.x + top_bar.size.x + 12.0 if top_bar != null else 16.0
	_forecast_chip.position = Vector2(anchor_x, TopBar.TOP + 1.0)
	_forecast_chip.queue_redraw()


func _draw_forecast_chip() -> void:
	var slots: int = maxi(1, _forecast_days.size())
	for i in range(slots):
		var entry: Dictionary = _forecast_days[i] if i < _forecast_days.size() else {}
		var id := str(entry.get("primary_id", ""))
		var c := Vector2(20.0 + i * 28.0, 18.0)
		match id:
			"dust_storm":
				_forecast_chip.draw_circle(c, 8.0, Color(0.86, 0.52, 0.24))
				_forecast_chip.draw_line(c + Vector2(-9, 3), c + Vector2(9, 3), Color(0.98, 0.78, 0.52), 2.0)
			"rain":
				_forecast_chip.draw_circle(c + Vector2(0, -3), 7.0, Color(0.62, 0.74, 0.88))
				_forecast_chip.draw_line(c + Vector2(-4, 5), c + Vector2(-6, 9), Color(0.55, 0.82, 1.0), 2.0)
				_forecast_chip.draw_line(c + Vector2(2, 5), c + Vector2(0, 9), Color(0.55, 0.82, 1.0), 2.0)
			"aurora":
				_forecast_chip.draw_arc(c + Vector2(0, 4), 9.0, PI, TAU, 12, Color(0.42, 0.96, 0.76), 2.5)
			"meteor_shower":
				_forecast_chip.draw_line(c + Vector2(-7, -7), c + Vector2(6, 6), Color(1.0, 0.85, 0.55), 2.5)
				_forecast_chip.draw_circle(c + Vector2(6, 6), 3.0, Color(1.0, 0.96, 0.8))
			"jungle_bloom":
				_forecast_chip.draw_circle(c, 8.0, Color(0.48, 0.88, 0.45))
			"fog":
				_forecast_chip.draw_line(c + Vector2(-8, -3), c + Vector2(8, -3), Color(0.88, 0.92, 0.96), 2.0)
				_forecast_chip.draw_line(c + Vector2(-6, 2), c + Vector2(6, 2), Color(0.76, 0.82, 0.88), 2.0)
			_:
				# Sun icon for clear sky / no event within 3 days.
				_forecast_chip.draw_circle(c, 6.0, Color(1.0, 0.86, 0.36))
				for r in range(8):
					var ang := r * TAU / 8.0
					_forecast_chip.draw_line(c + Vector2.from_angle(ang) * 8.0, c + Vector2.from_angle(ang) * 11.0, Color(1.0, 0.9, 0.45), 1.5)


## Connects the colony log: the goal line, the toasts and the L panel (player 1 must exist).
func set_goals(tracker: GoalTracker) -> void:
	goal_overlay = GoalOverlay.new()
	goal_overlay.set_tracker(tracker)
	add_child(goal_overlay)
	colony_log = ColonyLog.new()
	colony_log.player = players[0]
	colony_log.set_tracker(tracker)
	add_child(colony_log)
	deposit_list.colony_log = colony_log
	tracker.goal_done.connect(_on_goal_done)


## Connects the statistics panel (the G panel).
func set_stats(stats: Stats) -> void:
	stats_panel = StatsPanel.new()
	stats_panel.set_stats(stats)
	add_child(stats_panel)


func _on_goal_done(g: Dictionary, _reward: Dictionary) -> void:
	if g.id == "send_signal":  # the last goal: the signal's big message
		show_big(SignalSpire.MESSAGE)


func _connect_colony(colony: Colony) -> void:
	colony.visitor_arrived.connect(_on_visitor_arrived)
	colony.visitor_asked.connect(_on_visitor_asked)
	colony.deposit_marked.connect(func(s: Settler, cell: Vector2i) -> void:
		show_message("%s marked %s" % [s.settler_name, DepositList.mark_text(colony.world, cell)]))


func _unhandled_input(event: InputEvent) -> void:
	if work_panel.visible and (event.is_action_pressed("cancel") or event.is_action_pressed("p1_cancel")):
		work_panel.close()
		get_viewport().set_input_as_handled()
		return
	if settler_card.visible and event.is_action_pressed("cancel"):
		settler_card.close()
		get_viewport().set_input_as_handled()
		return
	if event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT and not players.is_empty() and players[0].world != null:
		var cam := get_viewport().get_camera_3d()
		if cam != null:
			var world: World = players[0].world
			var s := world.colony.settler_at(CameraRig.mouse_cell(cam, world, event.position, players[0].global_position))
			if s != null:
				show_settler(s)
	if event.is_action_pressed("toggle_help"):
		_help.visible = not _help.visible
	if stats_panel != null and not GameSession.menu_open:
		if event.is_action_pressed("toggle_stats"):
			stats_panel.toggle()
			get_viewport().set_input_as_handled()
		elif stats_panel.is_open() and event.is_action_pressed("p1_cancel"):
			stats_panel.close()
			get_viewport().set_input_as_handled()
	if event.is_action_pressed("toggle_names"):
		GameSettings.always_names = not GameSettings.always_names
		GameSettings.save()
		_near_age = 1.0e9
		show_message("Names always shown" if GameSettings.always_names else "Names shown on hover")


func _outlined_label() -> Label:
	var label := Label.new()
	label.add_theme_font_size_override("font_size", 17)
	label.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.8))
	label.add_theme_constant_override("outline_size", 5)
	return label


func add_player(p: Player) -> void:
	players.append(p)
	p.inventory.changed.connect(_panel.queue_redraw)
	p.message.connect(show_message)
	var bar := InventoryBar.new()
	bar.player = p
	bar.gear_first = players.size() > 1
	bar.name = "InventoryBar%d" % p.player_index
	bars.append(bar)
	add_child(bar)
	p.settler_card_requested.connect(show_settler)
	if players.size() == 1 and p.world != null:
		_connect_colony(p.world.colony)
		deposit_list.world = p.world
	_info_target.append(null)
	_info_time.append(0.0)
	_info_text.append("")
	var menu := BuildMenu.new()
	menu.player = p
	menu.icons = icons
	menu.name = "BuildMenu%d" % p.player_index
	add_child(menu)
	p.menu = menu
	menus.append(menu)
	alert_strip.menus.append(menu)
	deposit_list.menus.append(menu)
	_panel.queue_redraw()


## A short toast near the bottom of the screen.
func show_message(text: String) -> void:
	_msg_text = text
	_msg_time = TOAST_SECONDS


## The message toast on screen ("" when none).
func message_toast() -> String:
	return _msg_text if _msg_time > 0.0 else ""


## The status toast of player `i` ("Burner: no fuel ..."), "" when none is showing.
func status_toast(i: int) -> String:
	return _info_text[i] if i < _info_time.size() and _info_time[i] > 0.0 else ""


## A big centred message that fades after BIG_SECONDS.
func show_big(text: String) -> void:
	_big_label.text = text
	_big_time = BIG_SECONDS


func _process(delta: float) -> void:
	_near_age += delta
	_big_time -= delta
	_big_label.modulate.a = clampf(_big_time, 0.0, 1.0)
	if not _signal_shown and not players.is_empty() and players[0].world and players[0].world.colony.signal_sent:
		_signal_shown = true
		show_big(SignalSpire.MESSAGE)
	_msg_time -= delta
	if not players.is_empty() and players[0].world:
		top_bar.grid = players[0].world.power
		top_bar.focus = players[0].world.building_at(players[0].target_cell)
	_update_weather()
	if alert_strip != null and alert_strip.world == null and not players.is_empty():  # a bare HUD in a test has no strip
		alert_strip.world = players[0].world
	_update_status_toasts(delta)
	_fit_bars(_panel.get_viewport_rect().size)
	_panel.queue_redraw()


## Sizes the inventory bars to a `view` of the screen and keeps the hotbar just right of player 1's. Later players
## are sized first: player 1 gets what they and the hotbar leave.
func _fit_bars(view: Vector2) -> void:
	if players.is_empty():  # nobody to fit; a test empties the list while the bars still exist
		return
	var share := view.x / bars.size() - InventoryBar.EDGE
	var hotbar_width := Player.HOTBAR_SIZE * (QuickHotbar.SLOT + QuickHotbar.GAP) + 2.0 * QuickHotbar.PAD
	for i in range(1, bars.size()):
		bars[i].fit(view, share)
	bars[0].fit(view, share if bars.size() > 1 else view.x - hotbar_width - 2.0 * InventoryBar.EDGE)
	hotbar.player = players[0]
	hotbar.left = bars[0].position.x + bars[0].size.x + InventoryBar.GAP


## A machine's status line (no fuel, output full...) shows for a moment when a player faces
## it, then fades; it is no longer a permanent line over the inventory bar.
func _update_status_toasts(delta: float) -> void:
	for i in players.size():
		var p := players[i]
		var b: Building = null
		if p.world != null and p.build_state == Player.BuildState.NONE:
			b = p.world.building_at(p.target_cell)
		if b == null:
			_info_target[i] = null
			_info_time[i] = 0.0
			continue
		if _info_target[i] != b:
			_info_target[i] = b
			_info_time[i] = TOAST_SECONDS
		_info_time[i] -= delta
		var text := b.info_text()
		_info_text[i] = "" if text == b.display_name() else text  # the name tag already says the name


## What a player sees while placing: the keys and the cost. Stays up while placing.
func _placing_text(p: Player) -> String:
	if p.world == null or p.build_state != Player.BuildState.PLACING:
		return ""
	return "Placing %s   R rotate   Space or click place   X remove   Esc cancel\nCost: %s" % [
		Buildings.def(p.placing_id).name, Buildings.cost_text(p.placing_id, p.inventory)]


## Dark frosted-glass box with rounded corners, used for every HUD panel.
func _glass(radius: int, alpha: float, border := Color(0.55, 0.85, 0.95, 0.25)) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.04, 0.07, 0.10, alpha)
	sb.set_corner_radius_all(radius)
	sb.border_color = border
	sb.set_border_width_all(1)
	sb.content_margin_left = 10
	sb.content_margin_right = 10
	sb.content_margin_top = 4
	sb.content_margin_bottom = 4
	sb.shadow_color = Color(0, 0, 0, 0.25)
	sb.shadow_size = 6
	sb.anti_aliasing = true
	return sb


## Icon for an item: the matching rendered deposit or tree, cropped from its sheet.
var _icons := {}
func _icon_for(id: String) -> Texture2D:
	if _icons.has(id):
		return _icons[id]
	var tex: Texture2D = null
	for t in Items.DEPOSITS:
		if Items.DEPOSITS[t].item != id:
			continue
		var at := AtlasTexture.new()
		if Items.is_tree(t):
			at.atlas = World.TREE_SHEET
			var col := Items.TREE_SHEET.find(t)
			at.region = Rect2(col * World.TREE_CELL.x + 64, 300, 320, 300)  # the trunk and lower crown
		else:
			at.atlas = World.DEPOSIT_SHEET
			var col := Items.DEPOSIT_SHEET.find(t)
			at.region = Rect2(col * World.DEPOSIT_CELL.x + 64, 192, 320, 280)
		tex = at
		break
	_icons[id] = tex
	return tex


func _draw_panel() -> void:
	var view := _panel.get_viewport_rect().size
	var font := ThemeDB.fallback_font
	var mouse := _panel.get_local_mouse_position()
	for bar in bars:
		_draw_inventory(bar, font, mouse)
	for pi in players.size():
		if players[pi].panel_machine != null:
			_draw_machine_panel(players[pi], pi, view)
	_draw_world_overlays(mouse)
	_draw_help_badge(view)
	_draw_toasts(view)


## One player's inventory slots and gear slots, where `bar` says they are.
func _draw_inventory(bar: InventoryBar, font: Font, mouse: Vector2) -> void:
	var p := bar.player
	var frame_style := _glass(12, 0.55, p.accent_color * Color(1, 1, 1, 0.35))
	_panel.draw_style_box(frame_style, _on_screen(bar, bar.inventory_frame()))
	_panel.draw_style_box(frame_style, _on_screen(bar, bar.gear_frame()))
	for i in p.inventory.slots.size():
		var r := _on_screen(bar, bar.slot_rect(i))
		var s = p.inventory.slots[i]
		_draw_slot(r, p.accent_color, s != null)
		if s == null:
			continue
		var icon := _icon_for(s.id)
		if icon:
			var isz := icon.get_size()
			var k: float = min((r.size.x - 10) / isz.x, (r.size.y - 12) / isz.y)
			var dsz: Vector2 = isz * k
			_panel.draw_texture_rect(icon, Rect2(r.get_center() - dsz / 2.0 + Vector2(0, -3), dsz), false)
		else:
			_draw_item_glyph(s.id, r.get_center() + Vector2(0, -4))
		_panel.draw_string_outline(font, r.position + Vector2(4, r.size.y - 5), str(s.count),
			HORIZONTAL_ALIGNMENT_RIGHT, r.size.x - 8, 14, 4, Color(0, 0, 0, 0.8))
		_panel.draw_string(font, r.position + Vector2(4, r.size.y - 5), str(s.count),
			HORIZONTAL_ALIGNMENT_RIGHT, r.size.x - 8, 14)
	var index := 0
	for slot: String in Gear.GEAR:
		var r := _on_screen(bar, bar.gear_rect(index))
		var tier: int = p.gear[slot]
		_draw_slot(r, p.accent_color, tier > 0)
		_panel.draw_string(font, r.position + Vector2(0, r.size.y * GEAR_LABEL_Y), Gear.GEAR[slot].label,
			HORIZONTAL_ALIGNMENT_CENTER, r.size.x, GEAR_LABEL_FONT, Color(MenuTheme.TEXT, GEAR_LABEL_ALPHA))
		_panel.draw_string(font, r.position + Vector2(0, r.size.y * GEAR_BADGE_Y), Gear.row(slot, tier).badge,
			HORIZONTAL_ALIGNMENT_CENTER, r.size.x, GEAR_BADGE_FONT, MenuTheme.TEXT if tier > 0 else Color(MenuTheme.TEXT, GEAR_EMPTY_ALPHA))
		index += 1
	var hover := bar.hover_text(mouse - bar.position)
	if hover != "":
		# kept on screen at the edges
		var half := ThemeDB.fallback_font.get_string_size(hover, HORIZONTAL_ALIGNMENT_LEFT, -1, TAG_FONT).x / 2.0 + TAG_PAD_X
		var x := clampf(mouse.x, half, _panel.get_viewport_rect().size.x - half)
		_draw_tag(hover, Vector2(x, bar.position.y - 4.0), p.accent_color)


## `rect` of `bar`, in screen coordinates.
func _on_screen(bar: InventoryBar, rect: Rect2) -> Rect2:
	return Rect2(rect.position + bar.position, rect.size)


## An inventory or gear slot; a filled one gets the player's accent border.
func _draw_slot(r: Rect2, accent: Color, filled: bool) -> void:
	var slot := StyleBoxFlat.new()
	slot.bg_color = Color(0.11, 0.15, 0.19, 0.92) if filled else Color(0.07, 0.10, 0.13, 0.85)
	slot.set_corner_radius_all(8)
	slot.border_color = accent * Color(1, 1, 1, 0.55) if filled else Color(1, 1, 1, 0.10)
	slot.set_border_width_all(1)
	slot.anti_aliasing = true
	_panel.draw_style_box(slot, r)
	# soft inner light at the top of each slot
	_panel.draw_rect(Rect2(r.position + Vector2(6, 2), Vector2(r.size.x - 12, 1)), Color(1, 1, 1, 0.08))


## The one small "H help  L log" badge in the top-right corner.
func _draw_help_badge(view: Vector2) -> void:
	var font := MenuTheme.font(1, 0.2)
	var w := font.get_string_size(BADGE_TEXT, HORIZONTAL_ALIGNMENT_LEFT, -1, BADGE_FONT).x + 24.0
	var r := Rect2(view.x - w - BADGE_MARGIN, TopBar.TOP + (TopBar.HEIGHT - BADGE_H) * 0.5, w, BADGE_H)
	MenuTheme.draw_gradient_box(_panel, r, BADGE_H * 0.5, Color(TopBar.COL_BG, 0.82), Color(MenuTheme.DEEP, 0.85))
	MenuTheme.draw_rounded_outline(_panel, r, BADGE_H * 0.5, Color(MenuTheme.SUN, 0.3), 1.0)
	_panel.draw_string(font, Vector2(r.position.x + 12.0, r.get_center().y + BADGE_FONT * 0.35), BADGE_TEXT,
		HORIZONTAL_ALIGNMENT_LEFT, -1, BADGE_FONT, MenuTheme.TEXT)


## Short toasts near the bottom: messages in the middle, each player's status or placing line on
## their own side. They sit above the build dock while it is open, so they never overlap it.
func _draw_toasts(view: Vector2) -> void:
	var base := view.y - TOAST_BOTTOM
	for m in menus:
		if m.visible:
			base = minf(base, view.y - BuildMenu.BOTTOM - BuildMenu.DOCK_H - TOAST_GAP)
	var row := 0.0  # px stacked so far
	for i in players.size():
		var text := _placing_text(players[i])
		var fade := 1.0
		if text == "":
			text = status_toast(i)
			fade = clampf(minf(_info_time[i], TOAST_SECONDS - _info_time[i]) / TOAST_FADE, 0.0, 1.0) if text != "" else 0.0
		if text == "":
			continue
		var h := _toast_height(text)
		var w := _toast_width(text)
		var x := BADGE_MARGIN if i == 0 else view.x - w - BADGE_MARGIN
		_paint_toast(text, Vector2(x, base - h), players[i].accent_color, fade)
		row = maxf(row, h + TOAST_GAP)
	if _msg_time > 0.0 and _msg_text != "":
		var fade := clampf(minf(_msg_time, TOAST_SECONDS - _msg_time) / TOAST_FADE, 0.0, 1.0)
		var h := _toast_height(_msg_text)
		_paint_toast(_msg_text, Vector2((view.x - _toast_width(_msg_text)) * 0.5, base - row - h), MenuTheme.SUN, fade)


func _toast_width(text: String) -> float:
	var font := MenuTheme.font(1, 0.2)
	var w := 0.0
	for line in text.split("\n"):
		w = maxf(w, font.get_string_size(line, HORIZONTAL_ALIGNMENT_LEFT, -1, TOAST_FONT).x)
	return w + TOAST_PAD.x * 2.0


func _toast_height(text: String) -> float:
	return text.count("\n") * TOAST_LINE + TOAST_LINE + TOAST_PAD.y * 2.0


## A rounded glass toast with its top-left corner at `at`, faded by `fade` (0..1).
func _paint_toast(text: String, at: Vector2, accent: Color, fade: float) -> void:
	var font := MenuTheme.font(1, 0.2)
	var r := Rect2(at, Vector2(_toast_width(text), _toast_height(text)))
	var radius := minf(TOAST_LINE, r.size.y * 0.5)
	MenuTheme.draw_gradient_box(_panel, r, radius, Color(TopBar.COL_BG, 0.9 * fade), Color(MenuTheme.DEEP, 0.92 * fade))
	MenuTheme.draw_rounded_outline(_panel, r, radius, Color(accent, 0.5 * fade), 1.0)
	var y := r.position.y + TOAST_PAD.y + TOAST_FONT
	for line in text.split("\n"):
		_panel.draw_string(font, Vector2(r.position.x + TOAST_PAD.x, y), line, HORIZONTAL_ALIGNMENT_LEFT, -1, TOAST_FONT, Color(MenuTheme.TEXT, fade))
		y += TOAST_LINE


## Items with no deposit art (water, crafted plates) get a small drawn glyph.
func _draw_item_glyph(id: String, c: Vector2) -> void:
	var col := Items.item_color(id)
	if id == "water":
		var pts := PackedVector2Array()
		for k in 20:
			var a := k * TAU / 20.0
			pts.append(c + Vector2(cos(a) * 10, sin(a) * 10 + 3))
		pts[15] = c + Vector2(0, -15)  # the drop's tip
		_panel.draw_colored_polygon(pts, col)
		_panel.draw_circle(c + Vector2(-3, 2), 3, Color(1, 1, 1, 0.5))
	else:
		var plate := StyleBoxFlat.new()
		plate.bg_color = col
		plate.set_corner_radius_all(3)
		plate.border_color = col.darkened(0.4)
		plate.set_border_width_all(1)
		plate.anti_aliasing = true
		_panel.draw_style_box(plate, Rect2(c - Vector2(14, 9), Vector2(28, 18)))
		_panel.draw_rect(Rect2(c - Vector2(11, 6), Vector2(22, 2)), Color(1, 1, 1, 0.45))


## Name tags over what the players target or the mouse points at.
func _draw_world_overlays(mouse: Vector2) -> void:
	var cam := get_viewport().get_camera_3d()
	if cam == null or players.is_empty() or players[0].world == null:
		return
	var world: World = players[0].world
	_queued_tags.clear()
	_draw_status_tags(cam, world)
	_draw_zone_tags(cam, world)
	_draw_ghost_tags(cam)
	var cells := {}
	for p in players:
		if p.build_state != Player.BuildState.PLACING:  # the ghost tag replaces the name tag
			cells[p.target_cell] = p.accent_color
	var hover := CameraRig.mouse_cell(cam, world, mouse, players[0].global_position)
	if hover != CameraRig.NO_CELL and not cells.has(hover):
		cells[hover] = Color(0.55, 0.85, 0.95)
	for c: Vector2i in cells:
		var info := _name_at(world, c)
		if info.is_empty():
			continue
		var h := world.terrain_view.height_at_px(world.center_of(c)) + (TREE_TAG_M if info.tree else TAG_M)
		var at := cam.unproject_position(Space.to_3d(world.center_of(c), h))
		_queue_tag(info.name + _use_hint_at(world, c), at, cells[c])
	for c: Vector2i in cells:  # a settler standing on a pointed-at cell shows its name and state
		var s := world.colony.settler_at(c)
		if s != null:
			var at := cam.unproject_position(Space.to_3d(s.global_position, world.terrain_view.height_at_px(s.global_position) + HEAD_M))
			_queue_tag(s.status_text(), at, cells[c])
	if GameSettings.always_names:
		_queue_near_names(cam, world, cells)
	_flush_tags(cam, world)
	if juice != null:
		juice.draw_floating(_panel, cam)


## Zone names floating at their centres while the overlay is on.
func _draw_zone_tags(cam: Camera3D, world: World) -> void:
	if world.terrain_view.zone_overlay_target < 0.5:
		return
	var view := get_viewport().get_visible_rect().grow(-ZONE_TAG_MARGIN)
	for z in world.gen.zones:
		var c: Vector2i = z.centre
		var h := world.terrain_view.height_at_px(world.center_of(c)) + TAG_M
		var pos := Space.to_3d(world.center_of(c), h)
		if cam.is_position_behind(pos):
			continue
		var at := cam.unproject_position(pos)
		if view.has_point(at):
			_queue_tag(z.name, at, WorldGen.ZONES[z.type].color)
## The tag over each placement ghost: the building's name when it fits, the reason when it doesn't.
func _draw_ghost_tags(cam: Camera3D) -> void:
	for g: BuildGhost in get_tree().get_nodes_in_group("build_ghosts"):
		if not g.visible or g.player == null:
			continue
		var err := g.player.ghost_error()
		var text: String = Buildings.def(g.player.placing_id).name if err == "" else err
		if err == "":
			var bonus := Buildings.zone_bonus_text(g.player.placing_id, g.player.world.gen,
				Buildings.footprint(g.player.placing_id, g.player.ghost_anchor(), g.player.placing_rot))
			text += "  " + bonus if bonus != "" else ""
			var link_hint: String = g.link_hint()
			text += "  " + link_hint if link_hint != "" else ""
		var col := BuildGhost.VALID if err == "" else BuildGhost.INVALID
		_queue_tag(text, cam.unproject_position(g.tag_position()), col)


## "  -  Space: take ..." for the building a player faces ("" for anything else or while a panel is open).
func _use_hint_at(world: World, c: Vector2i) -> String:
	var b := world.building_at(c)
	if b == null:
		return ""
	for p in players:
		if p.target_cell == c and p.build_state == Player.BuildState.NONE and p.panel_machine == null:
			var hint := b.use_hint(p)
			return "  -  " + hint if hint != "" else ""
	return ""


## What a cell holds, as a name: {name, tree}; empty when there is nothing to name.
func _name_at(world: World, c: Vector2i) -> Dictionary:
	var dep := world.deposit_at(c)
	if not dep.is_empty():
		var type: String = dep.type
		return {"name": Items.deposit_name(type), "tree": Items.is_tree(type)}
	var b := world.building_at(c)
	if b:
		return {"name": Buildings.def(b.id).name, "tree": false}
	if world.is_water(c):
		return {"name": "Water", "tree": false}
	return {}


## Remembers a world tag; `_flush_tags` draws them all so they can be kept apart.
## `optional` tags (always-on names) are dropped when no free spot is found, instead of overlapping.
func _queue_tag(text: String, at: Vector2, accent: Color, scale := 1.0, alpha := 1.0, optional := false) -> void:
	_queued_tags.append({"text": text, "at": at, "accent": accent, "scale": scale, "alpha": alpha, "optional": optional})


## Always-on names: the nearest NAMES_CAP things on screen (buildings first, then deposits, trees, items),
## smaller and fainter the farther they are. Queued after the hover tags, so those keep their place.
func _queue_near_names(cam: Camera3D, world: World, hovered: Dictionary) -> void:
	if _near_age >= NAMES_REFRESH:
		_near_age = 0.0
		_near_names = _scan_near_names(world)
	var view := get_viewport().get_visible_rect()
	var shown: Array[Dictionary] = []
	var hovered_buildings := {}
	for hc: Vector2i in hovered:
		var hb := world.building_at(hc)
		if hb != null:
			hovered_buildings[hb] = true
	for n in _near_names:
		if hovered.has(n.cell) or (n.building != null and (not is_instance_valid(n.building) or hovered_buildings.has(n.building))):
			continue
		var pos3 := Space.to_3d(n.pos, world.terrain_view.height_at_px(n.pos) + n.h)
		if cam.is_position_behind(pos3):
			continue
		var at := cam.unproject_position(pos3)
		if view.has_point(at):
			var c: Dictionary = n.duplicate()
			c.at = at
			shown.append(c)
	for c in TagLayout.pick(shown, NAMES_CAP):
		var t: float = clampf(c.dist / (NAMES_RADIUS * World.TILE), 0.0, 1.0)
		_queue_tag(c.text, c.at, c.accent, lerpf(1.0, NAMES_MIN_SCALE, t), lerpf(1.0, NAMES_MIN_ALPHA, t), true)


## Everything with a name within NAMES_RADIUS cells of the first player.
func _scan_near_names(world: World) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var from: Vector2 = players[0].global_position
	var reach := NAMES_RADIUS * World.TILE
	var centre := world.cell_of(from)
	var r := int(NAMES_RADIUS)
	for dy in range(-r, r + 1):
		for dx in range(-r, r + 1):
			var c := centre + Vector2i(dx, dy)
			var dep := world.deposit_at(c)
			if dep.is_empty() or world.building_at(c) != null:
				continue
			var pos := world.center_of(c)
			var d := pos.distance_to(from)
			if d > reach:
				continue
			var tree := Items.is_tree(dep.type)
			out.append({"text": Items.deposit_name(dep.type), "pos": pos, "h": TREE_TAG_M if tree else TAG_M, "dist": d,
				"rank": NAMES_RANK.tree if tree else NAMES_RANK.deposit, "accent": Color(0.55, 0.85, 0.95), "cell": c, "building": null})
	for b: Building in world.buildings.values():
		var d := b.global_position.distance_to(from)
		if d <= reach:
			out.append({"text": Buildings.def(b.id).name, "pos": b.global_position, "h": TAG_M, "dist": d,
				"rank": NAMES_RANK.building, "accent": Color(0.55, 0.85, 0.95), "cell": b.cell, "building": b})
	for pk in get_tree().get_nodes_in_group("pickups"):
		var d: float = pk.global_position.distance_to(from)
		if d <= reach:
			out.append({"text": Items.item_name(pk.item_id), "pos": pk.global_position, "h": NAMES_ITEM_M, "dist": d,
				"rank": NAMES_RANK.item, "accent": Color(0.55, 0.85, 0.95), "cell": Vector2i(-1000000, -1000000), "building": null})
	return out


## Lays the queued tags out (no overlaps, clear of the players' heads) and draws them.
func _flush_tags(cam: Camera3D, world: World) -> void:
	var font := ThemeDB.fallback_font
	var wanted: Array[Rect2] = []
	for t in _queued_tags:
		var size := font.get_string_size(t.text, HORIZONTAL_ALIGNMENT_LEFT, -1, roundi(TAG_FONT * t.scale))
		wanted.append(_tag_box(size, t.at))
	var heads: Array[Rect2] = []
	for p in players:
		var head := cam.unproject_position(Space.to_3d(p.global_position, world.terrain_view.height_at_px(p.global_position) + HEAD_M))
		heads.append(Rect2(head - Vector2(HEAD_CLEAR.x / 2.0, HEAD_CLEAR.y - 8.0), HEAD_CLEAR))
	var laid := TagLayout.resolve(wanted, heads, get_viewport().get_visible_rect())
	var drawn: Array[Rect2] = []
	for i in _queued_tags.size():
		var t: Dictionary = _queued_tags[i]
		if t.optional and TagLayout.blocked(laid[i], drawn, heads):
			continue
		drawn.append(laid[i])
		_paint_tag(t.text, laid[i], t.accent, t.scale, t.alpha)
	_queued_tags.clear()


## The pill rectangle for a text of `size` whose bottom middle is `at`.
func _tag_box(size: Vector2, at: Vector2) -> Rect2:
	return Rect2(at - Vector2(size.x / 2.0 + 8.0, size.y + 8.0), size + Vector2(16.0, 6.0))


## Small glass pill with centred text, its bottom middle at `at`.
func _draw_tag(text: String, at: Vector2, accent: Color) -> void:
	var font := ThemeDB.fallback_font
	var size := font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, TAG_FONT)
	_paint_tag(text, _tag_box(size, at), accent)


## Draws the pill into `box`.
func _paint_tag(text: String, box: Rect2, accent: Color, scale := 1.0, alpha := 1.0) -> void:
	var font := ThemeDB.fallback_font
	var sb := _glass(8, 0.7 * alpha, accent * Color(1, 1, 1, 0.5 * alpha))
	sb.shadow_size = 0
	_panel.draw_style_box(sb, box)
	_panel.draw_string(font, box.position + Vector2(8.0, box.size.y - 7.0), text, HORIZONTAL_ALIGNMENT_LEFT, -1, roundi(TAG_FONT * scale), Color(0.94, 0.98, 1.0, alpha))


## Recipe picker for the machine a player is using: pick with Q/R or up/down, Space to choose.
func _draw_machine_panel(p: Player, pi: int, view: Vector2) -> void:
	var m := p.panel_machine
	if not is_instance_valid(m):
		return
	var font := ThemeDB.fallback_font
	var list := m.available_recipes()
	var locked := Recipes.for_machine(m.machine_type()).size() - list.size()
	var rows := list.size() + (1 if locked > 0 else 0)
	var box := Rect2(Vector2(16.0 if pi == 0 else view.x - PANEL_W - 16.0, view.y * 0.5 - 140.0),
		Vector2(PANEL_W, 92.0 + rows * PANEL_ROW + 28.0))
	_panel.draw_style_box(_glass(12, 0.85, p.accent_color * Color(1, 1, 1, 0.5)), box)
	var x := box.position.x + 16.0
	var y := box.position.y + 28.0
	_panel.draw_string(font, Vector2(x, y), "%s  -  choose a recipe" % m.display_name(), HORIZONTAL_ALIGNMENT_LEFT, -1, 19, Color(0.94, 0.98, 1.0))
	y += 24.0
	_panel.draw_string(font, Vector2(x, y), "Q/E or up/down pick   Space choose   Esc or B closes", HORIZONTAL_ALIGNMENT_LEFT, -1, 13, Color(0.8, 0.9, 0.95, 0.6))
	y += 26.0
	for i in list.size():
		var r: String = list[i]
		var row := Rect2(box.position.x + 8.0, y - 20.0, PANEL_W - 16.0, PANEL_ROW - 2.0)
		if i == p.panel_index:
			_panel.draw_style_box(_glass(8, 0.9, p.accent_color), row)
		var col := Color(0.55, 0.95, 0.65) if r == m.recipe else Color(0.92, 0.97, 1.0)
		_panel.draw_string(font, Vector2(x, y), Recipes.describe(r), HORIZONTAL_ALIGNMENT_LEFT, PANEL_W - 32.0, PANEL_FONT, col)
		y += PANEL_ROW
	if locked > 0:
		_panel.draw_string(font, Vector2(x, y), "+%d more unlock as you find new resources" % locked, HORIZONTAL_ALIGNMENT_LEFT, -1, 14, Color(0.8, 0.9, 0.95, 0.5))
		y += PANEL_ROW
	_panel.draw_string(font, Vector2(x, box.end.y - 14.0), "Status: " + (m.status() if m.status() != "" else "running") + ("   " + m.tended_text() if m.tended_text() != "" else ""), HORIZONTAL_ALIGNMENT_LEFT, -1, 14, Color(1, 0.85, 0.5))


## "No input", "Output full" or "Low power" over each idle machine.
func _draw_status_tags(cam: Camera3D, world: World) -> void:
	for b: Building in world.buildings.values():
		var why := b.link_text()
		if why == "":
			why = b.status_text()
		if why == "":
			continue
		var h := world.terrain_view.height_at_px(b.global_position) + STATUS_TAG_M
		var at := cam.unproject_position(Space.to_3d(b.global_position, h))
		_queue_tag(why, at, Color(1.0, 0.75, 0.35))

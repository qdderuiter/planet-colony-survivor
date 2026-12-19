class_name BuildMenu
extends Control
## The build dock one player opens with B: a slim bar along the bottom edge with one row of compact
## cards (picture, name, one status mark) in four plain groups, each under a tiny label. An info
## strip above the row describes the focused card, with its full cost as have/need. It lists only
## what the colony can use now: affordable cards are bright, the others are dimmed with the first
## missing item in red. Choosing a card starts placement at once, and placing goes on until Esc.
## Keys 1-9 pick the nth card. A row wider than the screen scrolls sideways. Drawn in code like the
## rest of the HUD. It never pauses the game.

const CARD_W := 84.0
const CARD_H := 84.0
const ICON := 40.0
const MARGIN := 16.0  # distance from the screen edge
const BOTTOM := 84.0  # leaves the inventory bar free
const PAD := 8.0
const GAP := 6.0  # between cards
const GROUP_GAP := 14.0  # extra space between two groups
const LABEL_H := 14.0  # the tiny group label above each run of cards
const INFO_H := 38.0  # the info strip of the focused card
const MIN_W := 960.0  # the dock never gets narrower, so the info strip has room
const DOCK_H := PAD + INFO_H + LABEL_H + CARD_H + PAD
const SCROLL_STEP := 90.0  # pixels per mouse wheel notch
const MAX_HOTKEYS := 9  # keys 1-9 pick the nth card
const FONT_LABEL := 11
const FONT_NAME := 13
const FONT_INFO := 13
const FONT_TITLE := 15
const FONT_MIN := 9  # names shrink to this to fit a card, then get an ellipsis
const STATUS_DOT := 4.0  # radius of the "ready" dot
const ARROW_W := 14.0  # width of the "more cards this way" marks at the dock edges

const COL_TEXT := Color(0.94, 0.98, 1.0)
const COL_DIM := Color(0.94, 0.98, 1.0, 0.6)
const COL_OK := Color(0.55, 0.95, 0.60)
const COL_SHORT := Color(1.0, 0.50, 0.42)
const SHORT_ALPHA := 0.5  # opacity of a card the colony can't pay for yet
const HINT_TEXT := "Arrows choose   1-9 pick   Space place   R rotate   X remove   Esc leave"

## Keys that pick the nth card: the number row for player 1, the keypad for player 2.
const DIGIT_KEYS := {
	1: [KEY_1, KEY_2, KEY_3, KEY_4, KEY_5, KEY_6, KEY_7, KEY_8, KEY_9],
	2: [KEY_KP_1, KEY_KP_2, KEY_KP_3, KEY_KP_4, KEY_KP_5, KEY_KP_6, KEY_KP_7, KEY_KP_8, KEY_KP_9],
}

var player: Player
var icons: ModelIcons  # set by the HUD; swatches are drawn without it
var focus := 0  # index into card_ids()
var _scroll := 0.0  # pixels the cards are scrolled to the left
var _digit_down: Array[bool] = []  # last polled state of the number keys, for "just pressed"


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_STOP
	clip_contents = true
	visible = false
	set_process_input(true)


func _process(_delta: float) -> void:
	var is_open := player != null and player.build_state == Player.BuildState.MENU
	if is_open != visible:
		visible = is_open
		if is_open:
			_clamp_focus()
			_digit_down = _poll_digits()  # a key held while opening is not a pick
			Sfx.trigger("build_open")
		else:
			Sfx.trigger("build_close")
	if not visible:
		return
	_place_dock()
	_follow_focus()
	queue_redraw()


## Bottom centre above the inventory bar; player 2's dock sits at the right edge.
func _place_dock() -> void:
	var view := get_viewport_rect().size
	var width := dock_width()
	size = Vector2(minf(width, view.x - 2.0 * MARGIN), DOCK_H)
	var x := view.x - size.x - MARGIN if player.player_index == 2 else (view.x - size.x) / 2.0
	position = Vector2(x, view.y - BOTTOM - DOCK_H)


## As wide as the whole row of cards (at least MIN_W); the screen caps it in _place_dock.
func dock_width() -> float:
	return maxf(MIN_W, 2.0 * PAD + _layout().width)


# --- Model -----------------------------------------------------------------

## What the panel lists now, in group order: [{id, group, locked, affordable, missing}].
## Locked buildings and ones not revealed yet are left out; unaffordable ones stay, dimmed.
func entries() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if player == null or player.world == null:
		return out
	for group in Buildings.CATEGORIES:
		for id in Buildings.in_category(group):
			if not Buildings.is_listed(id, player.world.seen_items):
				continue
			var missing := Buildings.missing_text(id, player.inventory)
			out.append({"id": id, "group": group, "locked": false, "affordable": missing == "", "missing": missing})
	return out


func card_ids() -> Array[String]:
	var out: Array[String] = []
	for e in entries():
		out.append(e.id)
	return out


## Is this building still locked behind an item the colony has not seen yet?
func is_locked(id: String) -> bool:
	return player != null and player.world != null and not Buildings.is_unlocked(id, player.world.seen_items)


func focused_id() -> String:
	var ids := card_ids()
	return ids[focus] if focus >= 0 and focus < ids.size() else ""


## Index of the first card of group `g` (wrapping through the groups that have cards); focus is moved there.
func jump_group(step: int) -> void:
	var list := entries()
	if list.is_empty():
		return
	var groups: Array[String] = []
	for e in list:
		if not e.group in groups:
			groups.append(e.group)
	var cur := groups.find(list[clampi(focus, 0, list.size() - 1)].group)
	var target := groups[posmod(cur + step, groups.size())]
	for i in list.size():
		if list[i].group == target:
			if focus != i:
				focus = i
				Sfx.trigger("build_focus")
			break


## Left/right step along the row (wrapping); up/down jump to the previous/next group.
func move_focus(dx: int, dy: int) -> void:
	var n := card_ids().size()
	if n == 0:
		return
	if dy != 0:
		jump_group(dy)
		return
	var next_focus := posmod(focus + dx, n)
	if next_focus != focus:
		focus = next_focus
		Sfx.trigger("build_focus")


func _clamp_focus() -> void:
	focus = clampi(focus, 0, maxi(card_ids().size() - 1, 0))


## Scrolls sideways so the focused card is fully inside the visible row.
func _follow_focus() -> void:
	var lay := _layout()
	var view_w := size.x - 2.0 * PAD
	if focus >= 0 and focus < lay.rects.size():
		var r: Rect2 = lay.rects[focus]
		if r.position.x - PAD < _scroll:
			_scroll = r.position.x - PAD
		elif r.end.x - PAD > _scroll + view_w:
			_scroll = r.end.x - PAD - view_w
	_scroll = clampf(_scroll, 0.0, maxf(lay.width - view_w, 0.0))


## Polled by the player while the panel is open. Returns the chosen building id, or "".
func handle_input(prefix: String) -> String:
	var next := Input.is_action_just_pressed(prefix + "next")
	if next:
		jump_group(1)
	elif Input.is_action_just_pressed(prefix + "prev"):
		jump_group(-1)
	if Input.is_action_just_pressed(prefix + "left"):
		move_focus(-1, 0)
	if Input.is_action_just_pressed(prefix + "right"):
		move_focus(1, 0)
	if Input.is_action_just_pressed(prefix + "up"):
		move_focus(0, -1)
	if Input.is_action_just_pressed(prefix + "down"):
		move_focus(0, 1)
	# E is both "next group" and "use" for player 1: the jump wins that frame.
	if Input.is_action_just_pressed(prefix + "use") and not next:
		return _pick(focused_id())
	var nth := _digit_pressed()
	if nth >= 0:
		return pick_nth(nth)
	return ""


## Chooses the nth card (0-based, the 1-9 keys); "" when there is none or it is locked.
func pick_nth(n: int) -> String:
	var ids := card_ids()
	if n < 0 or n >= mini(ids.size(), MAX_HOTKEYS):
		return ""
	focus = n
	return _pick(ids[n])


func _poll_digits() -> Array[bool]:
	var out: Array[bool] = []
	for key: Key in DIGIT_KEYS[clampi(player.player_index, 1, 2)]:
		out.append(Input.is_physical_key_pressed(key))
	return out


## The index (0-8) of a number key that went down since the last poll, or -1.
func _digit_pressed() -> int:
	var now := _poll_digits()
	var hit := -1
	for i in now.size():
		var was: bool = i < _digit_down.size() and _digit_down[i]
		if now[i] and not was and hit < 0:
			hit = i
	_digit_down = now
	if player.player_index == 1 and Input.is_physical_key_pressed(KEY_CTRL):
		return -1  # Ctrl+digit belongs to the quick-build hotbar
	return hit


## The id if it can be chosen; a locked building says what unlocks it instead. A building the
## colony can't pay for yet can still be picked: the ghost then says what is missing.
func _pick(id: String) -> String:
	if id != "" and is_locked(id):
		Sfx.trigger("build_error")
		player.message.emit(Buildings.unlock_hint(id, player.world.seen_items))
		return ""
	if id != "":
		Sfx.trigger("build_pick")
	return id


func _gui_input(event: InputEvent) -> void:
	var motion := event as InputEventMouseMotion
	if motion != null:
		var hit := _card_at(motion.position)
		if hit >= 0 and hit != focus:
			focus = hit
			Sfx.trigger("ui_hover")
		return
	var click := event as InputEventMouseButton
	if click == null or not click.pressed:
		return
	if click.button_index == MOUSE_BUTTON_WHEEL_UP or click.button_index == MOUSE_BUTTON_WHEEL_LEFT:
		_scroll = maxf(_scroll - SCROLL_STEP, 0.0)
	elif click.button_index == MOUSE_BUTTON_WHEEL_DOWN or click.button_index == MOUSE_BUTTON_WHEEL_RIGHT:
		_scroll += SCROLL_STEP  # clamped in _follow_focus
	elif click.button_index == MOUSE_BUTTON_LEFT:
		var card_hit := _card_at(click.position)
		if card_hit >= 0:
			focus = card_hit
			var id := _pick(focused_id())
			if id != "":
				player.start_placing(id)


# --- Layout ----------------------------------------------------------------

## Card rectangles (dock coordinates, unscrolled, indexed like card_ids()), the group labels
## [{text, x}] and the width of the whole row. All cards share one row; groups are set apart by a gap.
func _layout() -> Dictionary:
	var rects: Array[Rect2] = []
	var headers: Array[Dictionary] = []
	var x := PAD
	var group := ""
	for e in entries():
		if e.group != group:
			if group != "":
				x += GROUP_GAP - GAP
			group = e.group
			headers.append({"text": Buildings.CATEGORY_NAMES[group], "x": x})
		rects.append(Rect2(Vector2(x, _cards_top()), Vector2(CARD_W, CARD_H)))
		x += CARD_W + GAP
	return {"rects": rects, "headers": headers, "width": maxf(x - GAP - PAD, 0.0)}


func _cards_top() -> float:
	return PAD + INFO_H + LABEL_H


## Rect of card `i` as drawn now (scrolled).
func _card_rect(i: int) -> Rect2:
	var r: Rect2 = _layout().rects[i]
	r.position.x -= _scroll
	return r


func _card_at(pos: Vector2) -> int:
	var rects: Array[Rect2] = _layout().rects
	for i in rects.size():
		var r := rects[i]
		r.position.x -= _scroll
		if r.has_point(pos):
			return i
	return -1


# --- Drawing ---------------------------------------------------------------

func _glass(radius: int, bg: Color, border: Color) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = bg
	sb.set_corner_radius_all(radius)
	sb.border_color = border
	sb.set_border_width_all(1)
	sb.anti_aliasing = true
	return sb


func _draw() -> void:
	if player == null:
		return
	var accent := player.accent_color
	var font := ThemeDB.fallback_font
	draw_style_box(_glass(12, Color(0.04, 0.07, 0.10, 0.88), accent * Color(1, 1, 1, 0.45)), Rect2(Vector2.ZERO, size))
	var list := entries()
	var lay := _layout()
	if list.is_empty():
		draw_string(font, Vector2(PAD, _cards_top() + 30.0), "Nothing to build yet", HORIZONTAL_ALIGNMENT_LEFT, -1, FONT_TITLE, COL_DIM)
	for h: Dictionary in lay.headers:
		var hx: float = h.x - _scroll
		if hx >= 0.0 and hx < size.x - PAD:
			draw_string(font, Vector2(hx + 2.0, _cards_top() - 3.0), String(h.text).to_upper(), HORIZONTAL_ALIGNMENT_LEFT, -1, FONT_LABEL, accent.lightened(0.3))
	for i in list.size():
		var r := _card_rect(i)
		if r.end.x > PAD and r.position.x < size.x - PAD:
			_draw_card(list[i], r, i == focus, accent, i)
	if _scroll > 0.5:
		_draw_edge_mark("<", 0.0)
	if _scroll < lay.width - (size.x - 2.0 * PAD) - 0.5:
		_draw_edge_mark(">", size.x - ARROW_W)
	_draw_info(focused_id(), accent)


## A small dimmed "more cards this way" mark on the dock's left or right edge.
func _draw_edge_mark(text: String, x: float) -> void:
	var y := _cards_top() + CARD_H / 2.0
	draw_rect(Rect2(x, _cards_top(), ARROW_W, CARD_H), Color(0.04, 0.07, 0.10, 0.85))
	draw_string(ThemeDB.fallback_font, Vector2(x, y + 5.0), text, HORIZONTAL_ALIGNMENT_CENTER, ARROW_W, FONT_TITLE, COL_TEXT)


## The info strip: name, size, power and the full cost (have/need) on the first line, the
## description on the second, the key hints at the right end of the first when there is room.
func _draw_info(id: String, accent: Color) -> void:
	var font := ThemeDB.fallback_font
	var inner := size.x - 2.0 * PAD
	var y1 := PAD + 14.0
	var y2 := y1 + 17.0
	var hint_w := font.get_string_size(HINT_TEXT, HORIZONTAL_ALIGNMENT_LEFT, -1, FONT_LABEL).x
	var x := PAD
	if id != "":
		var d := Buildings.def(id)
		var size_cells := Buildings.size_of(id, 0)
		var power := Buildings.power_of(id)
		var power_text := "" if power == 0.0 else ("   makes %d power" % roundi(power) if power > 0.0 else "   uses %d power" % roundi(-power))
		var head := "%s   %dx%d%s" % [d.name, size_cells.x, size_cells.y, power_text]
		draw_string(font, Vector2(x, y1), head, HORIZONTAL_ALIGNMENT_LEFT, inner, FONT_TITLE, COL_TEXT)
		x += font.get_string_size(head, HORIZONTAL_ALIGNMENT_LEFT, -1, FONT_TITLE).x + 16.0
		for line: Dictionary in Buildings.cost_lines(id, player.inventory):
			# "8 Regolith" when there is enough, "3/8 Regolith" in red when not.
			var text := "%d %s" % [line.need, line.name] if line.ok else "%d/%d %s" % [line.have, line.need, line.name]
			draw_string(font, Vector2(x, y1), text, HORIZONTAL_ALIGNMENT_LEFT, -1, FONT_INFO, COL_TEXT if line.ok else COL_SHORT)
			x += font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, FONT_INFO).x + 12.0
		var info := String(d.get("info", ""))
		draw_string(font, Vector2(PAD, y2), info, HORIZONTAL_ALIGNMENT_LEFT, inner, _fit_font(info, inner, FONT_INFO), COL_DIM)
	if x + hint_w < size.x - PAD:
		draw_string(font, Vector2(size.x - PAD - hint_w, y1), HINT_TEXT, HORIZONTAL_ALIGNMENT_RIGHT, hint_w, FONT_LABEL, COL_DIM)
	draw_line(Vector2(PAD, PAD + INFO_H - 2.0), Vector2(size.x - PAD, PAD + INFO_H - 2.0), accent * Color(1, 1, 1, 0.25), 1.0)


## The text cut with an ellipsis until it fits `width` at font size `fs`.
func _clip_text(text: String, width: float, fs: int) -> String:
	var font := ThemeDB.fallback_font
	if font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x <= width:
		return text
	var cut := text
	while cut.length() > 1:
		cut = cut.left(cut.length() - 1)
		if font.get_string_size(cut.strip_edges() + "...", HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x <= width:
			break
	return cut.strip_edges() + "..."


func _fit_font(text: String, width: float, start: int) -> int:
	var font := ThemeDB.fallback_font
	var fs := start
	while fs > FONT_MIN and font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, fs).x > width:
		fs -= 1
	return fs


func _draw_card(e: Dictionary, r: Rect2, focused: bool, accent: Color, index: int) -> void:
	var font := ThemeDB.fallback_font
	var id: String = e.id
	var ok: bool = e.affordable
	var fade := Color(1, 1, 1, 1.0 if ok else SHORT_ALPHA)  # cards the colony can't pay for are dimmed
	var border := accent if focused else (COL_OK * Color(1, 1, 1, 0.45) if ok else Color(1, 1, 1, 0.10))
	var sb := _glass(9, Color(0.13, 0.19, 0.24, 0.96) if focused else Color(0.08, 0.11, 0.15, 0.9), border)
	if focused:
		sb.set_border_width_all(2)
	draw_style_box(sb, r)
	_draw_icon(id, Rect2(r.position + Vector2((r.size.x - ICON) / 2.0, 4.0), Vector2.ONE * ICON), fade)
	if index < MAX_HOTKEYS:
		draw_string(font, r.position + Vector2(5.0, 13.0), str(index + 1), HORIZONTAL_ALIGNMENT_LEFT, -1, FONT_LABEL, COL_DIM)
	var name_text: String = Buildings.def(id).name
	var name_fs := _fit_font(name_text, r.size.x - 4.0, FONT_NAME)
	name_text = _clip_text(name_text, r.size.x - 4.0, name_fs)
	draw_string(font, r.position + Vector2(0.0, 4.0 + ICON + 13.0), name_text, HORIZONTAL_ALIGNMENT_CENTER, r.size.x, name_fs, COL_TEXT * fade)
	var status_y := r.position.y + r.size.y - 7.0
	if ok:
		draw_circle(Vector2(r.get_center().x, status_y - 3.0), STATUS_DOT, COL_OK)
		return
	for line: Dictionary in Buildings.cost_lines(id, player.inventory):
		if not line.ok:  # only the first missing item
			var text := "need %d %s" % [line.need - line.have, line.name]
			var fs := _fit_font(text, r.size.x - 4.0, FONT_LABEL)
			draw_string(font, Vector2(r.position.x + 2.0, status_y), _clip_text(text, r.size.x - 4.0, fs), HORIZONTAL_ALIGNMENT_CENTER, r.size.x - 4.0, fs, COL_SHORT)
			break


## The building's picture: its rendered model, or a colour swatch while that is not ready.
func _draw_icon(id: String, r: Rect2, fade: Color) -> void:
	if icons != null:
		draw_texture_rect(icons.icon_for(id), r, false, fade)
		return
	var sb := _glass(10, Buildings.def(id).color * fade, Buildings.def(id).color.lightened(0.3) * fade)
	draw_style_box(sb, r)

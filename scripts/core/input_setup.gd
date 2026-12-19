extends Node
## Registers input actions per player in code, so each player has its own
## prefix ("p1_", "p2_") and co-op can be added without touching player code.

const ACTIONS := ["up", "down", "left", "right", "use", "build", "next", "prev", "demolish", "rotate", "cancel", "undo"]

const KEYBOARD := {
	1: {"up": KEY_W, "down": KEY_S, "left": KEY_A, "right": KEY_D, "use": KEY_SPACE,
		"build": KEY_B, "next": KEY_E, "prev": KEY_Q, "demolish": KEY_X, "rotate": KEY_R, "cancel": KEY_ESCAPE, "undo": KEY_U},
	2: {"up": KEY_UP, "down": KEY_DOWN, "left": KEY_LEFT, "right": KEY_RIGHT, "use": KEY_ENTER,
		"build": KEY_KP_0, "next": KEY_PAGEDOWN, "prev": KEY_PAGEUP, "demolish": KEY_DELETE,
		"rotate": KEY_END, "cancel": KEY_BACKSPACE, "undo": KEY_HOME},
}

## Player N uses gamepad device N-1 when one is connected.
## TODO (controller pass): "rotate" on JOY_BUTTON_RIGHT_STICK, "cancel" on JOY_BUTTON_B; "next"/"prev" already switch menu tabs.
const PAD_BUTTONS := {
	"use": JOY_BUTTON_A, "build": JOY_BUTTON_Y, "next": JOY_BUTTON_RIGHT_SHOULDER,
	"prev": JOY_BUTTON_LEFT_SHOULDER, "demolish": JOY_BUTTON_X, "undo": JOY_BUTTON_LEFT_STICK,
}

const PAD_AXES := {
	"up": [JOY_AXIS_LEFT_Y, -1.0], "down": [JOY_AXIS_LEFT_Y, 1.0],
	"left": [JOY_AXIS_LEFT_X, -1.0], "right": [JOY_AXIS_LEFT_X, 1.0],
}


func _ready() -> void:
	for player in KEYBOARD.keys():
		_register_player(player)
	# Second key for using/mining for player 1.
	_add_key("p1_use", KEY_E)
	var ctrl_z := InputEventKey.new()  # Ctrl+Z undoes too
	ctrl_z.physical_keycode = KEY_Z
	ctrl_z.ctrl_pressed = true
	InputMap.action_add_event("p1_undo", ctrl_z)
	for slot in Player.HOTBAR_SIZE:  # Ctrl+1..5: player 1's quick-build hotbar
		var action := "hotbar_%d" % (slot + 1)
		InputMap.add_action(action)
		var ctrl_digit := InputEventKey.new()
		ctrl_digit.physical_keycode = (KEY_1 + slot) as Key
		ctrl_digit.ctrl_pressed = true
		InputMap.action_add_event(action, ctrl_digit)
	# Shared game speed keys.
	for a in ["game_pause", "game_faster", "game_slower", "toggle_help", "toggle_zones", "toggle_names", "toggle_log", "toggle_stats", "quick_save", "quick_load", "camera_rotate_left", "camera_rotate_right"]:
		if not InputMap.has_action(a):
			InputMap.add_action(a)
	_add_key("game_pause", KEY_P)
	_add_key("toggle_help", KEY_H)
	_add_key("toggle_zones", KEY_Z)
	_add_key("toggle_names", KEY_N)
	_add_key("toggle_log", KEY_L)
	_add_key("toggle_stats", KEY_G)
	_add_key("quick_save", KEY_F5)
	_add_key("quick_load", KEY_F9)
	_add_key("game_faster", KEY_BRACKETRIGHT)
	_add_key("game_faster", KEY_EQUAL)
	_add_key("game_slower", KEY_BRACKETLEFT)
	_add_key("game_slower", KEY_MINUS)
	_add_key("camera_rotate_left", KEY_Q)
	_add_key("camera_rotate_right", KEY_E)


func _unhandled_key_input(event: InputEvent) -> void:
	# F11 or Alt+Enter toggles fullscreen from any scene and saves the choice.
	var key := event as InputEventKey
	if key == null or not key.pressed or key.echo:
		return
	if key.keycode == KEY_F11 or (key.keycode == KEY_ENTER and key.alt_pressed):
		GameSettings.fullscreen = not GameSettings.fullscreen
		GameSettings.apply()
		GameSettings.save()
		get_viewport().set_input_as_handled()


func _register_player(player: int) -> void:
	var prefix := "p%d_" % player
	for action in ACTIONS:
		var name: String = prefix + action
		if not InputMap.has_action(name):
			InputMap.add_action(name, 0.25)
		_add_key(name, KEYBOARD[player][action])
		if action in PAD_AXES:
			var motion := InputEventJoypadMotion.new()
			motion.device = player - 1
			motion.axis = PAD_AXES[action][0]
			motion.axis_value = PAD_AXES[action][1]
			InputMap.action_add_event(name, motion)
		elif PAD_BUTTONS.has(action):
			var button := InputEventJoypadButton.new()
			button.device = player - 1
			button.button_index = PAD_BUTTONS[action]
			InputMap.action_add_event(name, button)


func _add_key(action: String, key: Key) -> void:
	var ev := InputEventKey.new()
	ev.physical_keycode = key
	InputMap.action_add_event(action, ev)

class_name BeaconFade
extends CanvasLayer
## The screen fade of a beacon trip. It sits under the HUD and the pause menu and lets the mouse through.

const FADE_LAYER := 0  # above the 3D world, below every HUD layer

var travel: BeaconTravel
var rect: ColorRect


func _ready() -> void:
	layer = FADE_LAYER
	rect = ColorRect.new()
	rect.color = Color(Color.BLACK, 0.0)
	rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	rect.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(rect)


func _process(_delta: float) -> void:
	rect.color.a = travel.fade_alpha()

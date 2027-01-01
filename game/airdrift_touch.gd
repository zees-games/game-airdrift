extends Node

## Touch controls on a phone or tablet: gs-mobile's stick, drag-look and buttons over the HUD, driving the client's
## own [GSFpsTouchSampler]. Nothing shows on a desktop; the server's `sv_mobile_*` cvars bound the rest.
## See docs/touch.md.

## Jump and crouch hold their command bits on the sampler, so a run sees a thumb exactly as it sees Space and Ctrl.
const RESTART := &"restart"
## Held while a finger is on it; the client reads it where it reads the mouse button (see GSSimAirdriftClientNode.fire_wanted).
const FIRE := &"fire"

var controls: GSMobileControls = null
var menu_button: Button = null

## Builds the overlay under [param host] (the client), above its HUD. [param on_restart] and [param on_menu] are what R
## and Escape do.
func build(host: Node, rules: GSMobileRules, on_restart: Callable, on_menu: Callable) -> void:
	controls = GSMobileControls.new()
	controls.name = "TouchControls"
	controls.rules = rules
	controls.mouse_filter = Control.MOUSE_FILTER_IGNORE
	controls.button_pressed.connect(func(id: StringName) -> void:
		if id == RESTART and on_restart.is_valid():
			on_restart.call())
	menu_button = Button.new()
	menu_button.name = "TouchMenu"
	menu_button.text = "MENU"
	menu_button.focus_mode = Control.FOCUS_NONE
	menu_button.set_anchors_and_offsets_preset(Control.PRESET_TOP_RIGHT)
	menu_button.position = Vector2(-96, 12)
	menu_button.custom_minimum_size = Vector2(84, 40)
	menu_button.pressed.connect(func() -> void:
		if on_menu.is_valid():
			on_menu.call())
	# The menu button is a plain Button; the overlay leaves its touches to the GUI.
	controls.ignore_fn = func(at: Vector2) -> bool:  # hot-script: hook callback for events, setup or a script override, not on a traced tick path. Per-tick work here: WRITE IT IN RUST.
		return menu_button.visible and menu_button.get_global_rect().has_point(at)
	host.add_child(controls)
	controls.add_child(menu_button)


## The buttons a runner needs, offsets from the bottom-right corner.
static func layout() -> Array[Dictionary]:
	return [
		{"id": &"jump", "label": "JUMP", "offset": Vector2(70, 60), "radius": 56.0, "hold": GSFpsCommand.BUTTON_JUMP},
		{"id": &"crouch", "label": "DUCK", "offset": Vector2(190, 40), "radius": 42.0, "hold": GSFpsCommand.BUTTON_CROUCH},
		{"id": FIRE, "label": "FIRE", "offset": Vector2(300, 80), "radius": 52.0},
		{"id": RESTART, "label": "R", "offset": Vector2(60, 200), "radius": 32.0},
	]


## Whether the overlay is up: a touch device and the server allows it.
func active() -> bool:
	return controls != null and controls.touch


func describe() -> Dictionary:
	return controls.describe() if controls != null else {"built": false}

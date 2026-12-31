extends GSSimAirdriftKeys

## The movement keys the simulation saw this tick, drawn as keyboard caps: W over A S D,
## then JUMP and DUCK. A held key sinks and fills with the theme's accent. Colours come
## from the menu's theme ([method apply_palette]); the draw only happens on a change.

const KEY := 30.0
const GAP := 4.0
## The cap's side, showing under an idle key and nearly gone under a held one.
const LIP := 3.0
const BLOCK_GAP := 14.0
const JUMP_WIDTH := 96.0
const DUCK_WIDTH := 58.0
const SIZE := Vector2(KEY * 3 + GAP * 2 + BLOCK_GAP + JUMP_WIDTH + GAP + DUCK_WIDTH, KEY * 2 + GAP + LIP)

const FORWARD := 1
const LEFT := 2
const BACK := 4
const RIGHT := 8
const JUMP := 16
const DUCK := 32

## The held keys, as the bits above.
var pressed: int = 0

var _cap := Color(0.11, 0.125, 0.16, 0.96)
var _cap_text := Color(0.93, 0.95, 0.98)
var _cap_edge := Color(0.36, 0.78, 1.0, 0.5)
var _active := Color(0.36, 0.78, 1.0)
var _active_text := Color(0.04, 0.04, 0.05)
var _box := StyleBoxFlat.new()
var _font: FontVariation = null


func _init() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE


func _notification(what: int) -> void:
	if what == NOTIFICATION_THEME_CHANGED:
		_font = null
		queue_redraw()


func _get_minimum_size() -> Vector2:
	return SIZE


func apply_palette(palette: GSMenuPalette) -> void:
	_cap = palette.hud_keycap
	_cap_text = palette.hud_keycap_text
	_cap_edge = palette.hud_keycap_edge
	_active = palette.accent
	_active_text = GSMenuPalette.ink_on(palette.accent)
	queue_redraw()


func show_input(move: Vector2, jump: bool, duck: bool) -> void:
	var now := 0
	if move.y > 0.1:
		now |= FORWARD
	if move.x < -0.1:
		now |= LEFT
	if move.y < -0.1:
		now |= BACK
	if move.x > 0.1:
		now |= RIGHT
	if jump:
		now |= JUMP
	if duck:
		now |= DUCK
	if now != pressed:
		pressed = now
		queue_redraw()

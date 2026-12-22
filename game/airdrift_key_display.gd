extends Control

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


func _draw() -> void:
	if _font == null:
		_font = FontVariation.new()
		_font.base_font = get_theme_default_font()
		_font.variation_embolden = 0.6
	var at := ((size - SIZE) * 0.5).floor()
	var step := KEY + GAP
	var wide := at.x + KEY * 3 + GAP * 2 + BLOCK_GAP
	_key(Rect2(at + Vector2(step, 0), Vector2(KEY, KEY)), "W", FORWARD, 14)
	_key(Rect2(at + Vector2(0, step), Vector2(KEY, KEY)), "A", LEFT, 14)
	_key(Rect2(at + Vector2(step, step), Vector2(KEY, KEY)), "S", BACK, 14)
	_key(Rect2(at + Vector2(step * 2, step), Vector2(KEY, KEY)), "D", RIGHT, 14)
	_key(Rect2(Vector2(wide, at.y + step), Vector2(JUMP_WIDTH, KEY)), "JUMP", JUMP, 12)
	_key(Rect2(Vector2(wide + JUMP_WIDTH + GAP, at.y + step), Vector2(DUCK_WIDTH, KEY)), "DUCK", DUCK, 12)


func _key(rect: Rect2, label: String, bit: int, font_size: int) -> void:
	var down := pressed & bit != 0
	var face := rect
	if down:
		face.position.y += LIP - 1.0
	# The side first, then the face over it: the side is what makes it a key and not a box.
	var side := (_active if down else _cap).darkened(0.45)
	_fill(Rect2(rect.position + Vector2(0, LIP), rect.size), side, side, 0)
	_fill(face, _active if down else _cap, _active if down else _cap_edge, 1)
	var width := _font.get_string_size(label, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x
	var baseline := (face.size.y + _font.get_ascent(font_size) - _font.get_descent(font_size)) * 0.5
	draw_string(_font, face.position + Vector2((face.size.x - width) * 0.5, baseline).round(), label,
		HORIZONTAL_ALIGNMENT_LEFT, -1, font_size, _active_text if down else _cap_text)


func _fill(rect: Rect2, colour: Color, edge: Color, width: int) -> void:
	_box.bg_color = colour
	_box.border_color = edge
	_box.set_border_width_all(width)
	_box.set_corner_radius_all(6)
	draw_style_box(_box, rect)

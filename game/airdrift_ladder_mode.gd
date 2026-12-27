extends GSFpsMoveMode

const AirdriftUnits := preload("airdrift_units.gd")
## Loaded by path, never named: see the class comment on what a pack may name.
const LIBRARY_LADDER := "res://addons/gs_player_controller/fp/motion/gs_fps_ladder_mode.gd"

## Climbing a ladder the way the competitive shooters do it, on the ladder volumes an
## imported map carries (world brushes with ladder contents; see `tools/bsp_mechanics.py`).
##
## [b]What a ladder is in those games:[/b] a thin invisible brush against a wall. A player
## whose hull touches it, and who is pushing into it or is off the ground, is ON it: no
## gravity, forward climbs toward where they are looking (look up and press forward to go
## up, look down to go down), strafe moves along the wall, jump lets go and pushes off it.
## Speed is the climb speed, 200 units a second, whatever the run speed is.
##
## Data, not an area, for [GSFpsSwimMode]'s reason: a box list gives a client replaying
## prediction the same answer the server had. [method update] is the game's once-a-tick
## call that puts a player on; [method _simulate] takes them off.
##
## Not in gs-player-controller, deliberately: this game is delivered as a pack, so it
## names no new class there, and a ladder the way this genre climbs one is this genre's.

## The ladder boxes, world space, metres.
var volumes: Array[AABB] = []

var climb_speed: float = AirdriftUnits.to_metres(200.0)

## Speed a jump pushes a climber off the ladder, away from it.
var jump_off_speed: float = AirdriftUnits.to_metres(270.0)

## How far past the hull a ladder still counts as touched.
var reach: float = AirdriftUnits.to_metres(2.0)

## Whether gs-sim's `GSSimHullVolumes` finds the ladder when it is loaded.
static var native_volumes := true
## [member volumes] in it, or null, and the boxes it was written from.
var _twin: Object = null
var _twin_of: Array[AABB] = []

## The tick a climber last jumped off, so the ladder they are still touching does not
## take them straight back. One per player: every player has their own mode.
var _jumped_off_tick: int = -1000


func _name() -> StringName:
	return &"ladder"


func _uses_crouch() -> bool:
	return false


## The ladder the hull at [param feet] touches, or AABB() for none.
func touching(feet: Vector3, radius: float, height: float) -> AABB:
	var hull := AABB(feet - Vector3(radius + reach, 0.0, radius + reach),
		Vector3((radius + reach) * 2.0, height, (radius + reach) * 2.0))
	if native_volumes and GSSim.has(&"hull_volumes"):
		if _twin == null or _twin_of != volumes:
			_write_twin()
		var on: int = _twin.first_on(0, hull, feet, 0.0)
		return volumes[on] if on >= 0 else AABB()
	for box in volumes:
		if box.intersects(hull):
			return box
	return AABB()


func _write_twin() -> void:
	_twin = ClassDB.instantiate(&"GSSimHullVolumes")
	_twin.begin(0.0)
	_twin_of = volumes.duplicate()  # perf-lint: allow alloc only when the map's ladders change
	for box in volumes:
		_twin.add_box(0, box, false)


## Once a tick, after the move: a player touching a ladder who is off the ground, or
## walking into it, is put on it. Read from the state rather than the command, so it
## needs nothing a replayed tick does not have. Noclip, and somebody already on, are left.
func update(motor: GSFpsMotor, state: GSFpsState) -> void:
	if mode_id < 0 or volumes.is_empty() or state.mode == mode_id or state.mode == GSFpsState.Mode.NOCLIP:
		return
	var t := motor.tunables
	var box := touching(state.position, t.radius, t.height_at(state.crouch_fraction))
	if box.size == Vector3.ZERO:
		return
	if state.time_since_jump < 0.15 or state.tick - _jumped_off_tick < 32:
		return    # a jump at the foot of a ladder, or off it, is a jump
	var flat := Vector3(state.velocity.x, 0.0, state.velocity.z)
	var into := -flat.dot(_away(box, state.position))
	if (not state.is_grounded() and state.velocity.y < 0.0) or into > AirdriftUnits.to_metres(10.0):
		motor.set_mode(state, mode_id)
		state.velocity = Vector3.ZERO


func _simulate(state: GSFpsState, command: GSFpsCommand, delta: float, motor: GSFpsMotor) -> void:
	var t := motor.tunables
	var box := touching(state.position, t.radius, t.height_at(state.crouch_fraction))
	if box.size == Vector3.ZERO:
		motor.set_mode(state, GSFpsState.Mode.AIR)
		motor.move_and_slide(state, delta)
		return

	var away := _away(box, state.position)
	if command.is_pressed(GSFpsCommand.BUTTON_JUMP):
		state.velocity = away * jump_off_speed
		_jumped_off_tick = state.tick
		motor.set_mode(state, GSFpsState.Mode.AIR)
		motor.move_and_slide(state, delta)
		return

	# The engine's own ladder move: the wish along the view, split into what goes INTO the
	# ladder's face and what does not; the part into the face is turned into motion UP it
	# (out of it, down), and the rest is kept. So forward while facing the ladder climbs,
	# looking up climbs faster, looking down far enough descends, and strafe slides across.
	var basis := GSFpsMotor._view_basis(state.yaw, state.pitch)
	var wish := (basis.forward * clampf(command.move.y, -1.0, 1.0)
		+ basis.right * clampf(command.move.x, -1.0, 1.0)) * climb_speed
	var into := wish.dot(away)
	var lateral := wish - away * into
	var perp := Vector3.UP.cross(away).normalized()
	var up_face := away.cross(perp)
	var v := lateral - up_face * into
	state.velocity = v.limit_length(climb_speed * 1.5)
	motor.move_and_slide(state, delta)

	# Down onto the floor at the foot: back to walking. Asked only while going down, and
	# the mode put back if there is no floor: the motor's ground check writes AIR for
	# anybody rising who was not on the ground, which is every climber, and dropped
	# them off the ladder on every tick of a climb (they bounced up it at a quarter of
	# the climb speed instead).
	if v.y <= 0.0:
		motor.categorise_ground(state)
		if not state.is_grounded():
			state.mode = mode_id


## gs-sim runs this mode's whole tick from the library ladder's tail: [method _simulate]
## is that tick with no dampening and no carry over the top. None for a subclass, whose
## tick may differ, or a shell whose controller has no tail writer. The jump-off tick is
## stamped here, as [method _simulate] would stamp it.
func _native_tail(
	state: GSFpsState, command: GSFpsCommand, motor: GSFpsMotor, out: PackedFloat64Array, at: int
) -> bool:
	if get_script().resource_path.get_file() != "airdrift_ladder_mode.gd" or not ResourceLoader.exists(LIBRARY_LADDER):
		return false
	var library: Object = load(LIBRARY_LADDER)
	if not library.has_method(&"write_native_tail"):
		return false
	var t := motor.tunables
	var height := t.height_at(state.crouch_fraction)
	if not library.call(&"write_native_tail", out, at, mode_id, climb_speed, jump_off_speed, reach, 0.0, false,
			t.radius, height, state.pitch, volumes):
		return false
	if command.is_pressed(GSFpsCommand.BUTTON_JUMP) and touching(state.position, t.radius, height).size != Vector3.ZERO:
		_jumped_off_tick = state.tick
	return true


## Horizontal unit vector from the ladder's face out toward the player.
static func _away(box: AABB, feet: Vector3) -> Vector3:
	var c := box.get_center()
	var d := Vector3(feet.x - c.x, 0.0, feet.z - c.z)
	# A ladder is thin: its normal is the short horizontal axis.
	if box.size.x < box.size.z:
		d = Vector3(signf(d.x) if d.x != 0.0 else 1.0, 0.0, 0.0)
	else:
		d = Vector3(0.0, 0.0, signf(d.z) if d.z != 0.0 else 1.0)
	return d


func describe() -> Dictionary:
	var out := super.describe()
	out["volumes"] = volumes.size()
	return out

extends RefCounted

## A bot that follows a route written down as data, and air-strafes to keep up with it (the driving is gs-sim's).
##
## [b]Why a route and not a heading (`g2g-maps-1`).[/b] `stage_ride` heading straight for
## the finish finished none of eight imported maps: a bhop corridor turns, and a bot
## aimed through a wall stops at the wall. The line a map is run along is not in the BSP
## anywhere -- it is in the mapper's head and in every player's -- so it is written here,
## per map, in `maps/routes/<id>.json`: a list of points in the manifest's units and axes
## (Godot axes in genre units: x, up, z -- what every tool here prints), which the bot
## passes in order before it heads for the finish.
##
## [b]It strafes.[/b] The hand-built routes' bots hold forward and never gain, because a
## route that asked for a gain could not be driven (docs/routes.md, "How the bots drive"). An imported
## bhop map asks for one on every section, so this one strafes: in the air it looks along
## its own velocity and holds strafe toward the side its next point is on. With this
## game's `sv_airaccelerate` the whole of `sv_maxairwishspeed` is added every tick, and
## at right angles to the velocity that is the most any wish direction adds -- so the
## same input both gains and turns, which is what a player's mouse-and-strafe-key does.
## Pointed straight at its target it alternates sides each tick and gains without turning.
##
## On a face too steep to stand on it surfs the way `stage_ride` does -- along the face,
## strafing into it -- choosing the direction along the face that its next point is in.
##
## A point is `[x, up, z]` or `{"at": [x, up, z], ...}` with any of:
##   `"radius"`  units within which (flat) the point counts as passed (default 96)
##   `"max"`     a speed (u/s) above which the bot stops strafing until under it
##   `"walk"`    true: no jumping toward this point (a narrow ledge, a drop to walk off)
##   `"hop"`     true: jump on every landing toward this point (keep speed) instead of
##               only at a lip or a step too tall to walk, which is the default
##   `"land"`    false: the point is passed in the air too. By default a point counts
##               only once the bot is on the ground near or past it -- landed on it --
##               because a block flown over is not a block reached. A surf route sets
##               it false for the whole route at the top level.
##   `"door"`    true: a door (a TELEPORT zone) to walk into; passed when it teleports
##   `"launch"`  true: a booster pad; once landed on it, the bot jumps while still on it
##   `"slide"`   true: a drop walked off or slid down a face too steep to stand on; no jump, and on the face the bot steers down it
##   `"note"`    why the point is there; ignored
## A point also counts as passed once the bot is beyond it along the leg it is on, so a
## point the bot flies past at speed is not chased back.

const AirdriftUnits := preload("airdrift_units.gd")

const DEFAULT_RADIUS := 96.0
## A route without its own `max`: fast enough for any jump on these maps, slow enough
## that the next point is still turnable-to. 0 for no cap.
const DEFAULT_MAX := 0.0
## Each `{"at": Vector3 metres, "radius": metres, "max": u/s, "walk": bool}`.
var points: Array[Dictionary] = []
## The finish's centre in metres, aimed at once every point is passed.
var finish := Vector3.INF
var index := 0
var surfed := 0
var _side := 1.0
var _leg_from := Vector3.INF
var unstuck := 0
var _anchor := Vector3.INF
var _held := 0.0
var _unstick_left := 0.0
var _unstick_turn := 0.0

## The state above is advanced by gs-sim's `GSSimRouteBots` (AirdriftBots.drive runs every route bot of a tick in one call)
## and is stale here until [method pull]. Without gs-sim's `route` module a route bot stands.
## Bot ticks driven natively, counted by AirdriftBots.
static var native_driven := 0
## The `GSSimRouteBots` this bot holds a slot in, or null.
var native: Object = null
var native_slot := -1


## Takes a slot on route [param route_id] of [param bots] (a `GSSimRouteBots`), from this bot's state.
func bind_native(bots: Object, route_id: int) -> void:
	native_slot = bots.add(route_id) if route_id >= 0 else -1
	native = bots if native_slot >= 0 else null
	if native != null:
		native.set_state(native_slot, state_vector())


func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE and native != null and native_slot >= 0:
		native.remove(native_slot)


## The fields as `GSSimRouteBots.get_state` lays them out.
func state_vector() -> PackedFloat64Array:
	return PackedFloat64Array([index, surfed, _side, _leg_from.x, _leg_from.y, _leg_from.z, unstuck,
		_anchor.x, _anchor.y, _anchor.z, _held, _unstick_left, _unstick_turn])


## The fields from the native twin (a no-op without one).
# hot-script: rules the route bots' status report. Per-tick work here: WRITE IT IN RUST.
func pull() -> void:
	if native == null:
		return
	var s: PackedFloat64Array = native.get_state(native_slot)
	if s.size() != 13:
		return
	index = int(s[0])
	surfed = int(s[1])
	_side = s[2]
	_leg_from = Vector3(s[3], s[4], s[5])
	unstuck = int(s[6])
	_anchor = Vector3(s[7], s[8], s[9])
	_held = s[10]
	_unstick_left = s[11]
	_unstick_turn = s[12]


func _push() -> void:
	if native != null:
		native.set_state(native_slot, state_vector())


## The route file for [param id], or an empty array (no file, or unreadable -- said why
## in [param why]).
static func load_points(id: StringName, why: Array = []) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var path := "res://maps/routes/%s.json" % id
	if not FileAccess.file_exists(path):
		why.append("no %s" % path)
		return out
	var parsed: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	if typeof(parsed) != TYPE_DICTIONARY or typeof(parsed.get("points")) != TYPE_ARRAY:
		why.append("%s has no \"points\" list" % path)
		return out
	for raw: Variant in parsed["points"]:
		var p: Dictionary = raw if typeof(raw) == TYPE_DICTIONARY else {"at": raw}
		var at: Array = p.get("at", [])
		if at.size() != 3:
			why.append("%s: a point without three coordinates" % path)
			return [] as Array[Dictionary]
		out.append({
			"at": AirdriftUnits.vector_to_metres(Vector3(float(at[0]), float(at[1]), float(at[2]))),
			"radius": AirdriftUnits.to_metres(float(p.get("radius", DEFAULT_RADIUS))),
			"max": float(p.get("max", parsed.get("max", DEFAULT_MAX))),
			"walk": bool(p.get("walk", false)),
			"hop": bool(p.get("hop", parsed.get("hop", false))),
			"land": bool(p.get("land", parsed.get("land", true))),
			"door": bool(p.get("door", false)),
			"launch": bool(p.get("launch", false)),
			"slide": bool(p.get("slide", false)),
		})
	return out


func _init(route: Array[Dictionary] = [], finish_centre: Vector3 = Vector3.INF) -> void:
	points = route
	finish = finish_centre


## Start over from the first point (after a pit put the player back at the start).
func restart() -> void:
	pull()
	index = 0
	_leg_from = Vector3.INF
	_anchor = Vector3.INF
	_unstick_left = 0.0
	_push()


## A door moved the player: the door point it was walking into is passed.
func teleported() -> void:
	pull()
	if index < points.size() and bool(points[index]["door"]):
		index += 1
	_leg_from = Vector3.INF
	_push()


## The point aimed at now, in metres.
func target() -> Vector3:
	pull()
	return _target()


func _target() -> Vector3:
	return points[index]["at"] if index < points.size() else finish


## This tick's command for one bot alone, for the tools that drive a single rider; a game's bots are driven together.
func on_command_asked(state: GSFpsState, space: PhysicsDirectSpaceState3D, tunables: GSFpsTunables, delta: float) -> GSFpsCommand:
	var c := GSFpsCommand.new()
	if native == null and GSSim.has(&"route"):
		var bots: Object = ClassDB.instantiate(&"GSSimRouteBots")
		bind_native(bots, register_route(bots, points, finish))
	if native == null:
		return c
	var out: PackedFloat64Array = native.drive(PackedInt32Array([native_slot]), PackedVector3Array([state.position]),
		PackedVector3Array([state.velocity]), PackedByteArray([1 if state.is_grounded() else 0]), space,
		PackedFloat64Array([tunables.max_slope_angle, tunables.gravity, tunables.max_speed, tunables.air_accelerate,
			tunables.max_air_wish_speed]), delta)
	if out.size() == 4:
		c.yaw = out[0]
		c.move = Vector2(out[1], out[2])
		c.buttons = int(out[3])
	pull()
	return c


## Writes [param route] into [param bots] (a `GSSimRouteBots`) and returns its route id.
static func register_route(bots: Object, route: Array[Dictionary], finish_centre: Vector3) -> int:
	var at := PackedVector3Array()
	var radius := PackedFloat64Array()
	var cap := PackedFloat64Array()
	var flags := PackedInt32Array()
	for p: Dictionary in route:
		at.append(p["at"])
		radius.append(float(p["radius"]))
		cap.append(float(p.get("max", DEFAULT_MAX)))
		flags.append((1 if bool(p.get("walk", false)) else 0) | (2 if bool(p.get("hop", false)) else 0)
			| (4 if bool(p["land"]) else 0) | (8 if bool(p["door"]) else 0)
			| (16 if bool(p.get("launch", false)) else 0) | (32 if bool(p.get("slide", false)) else 0))
	return bots.add_route(at, radius, cap, flags, finish_centre)

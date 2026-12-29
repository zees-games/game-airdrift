extends RefCounted

const AirdriftUnits := preload("airdrift_units.gd")

## What an imported map's brush entities DO to a player, run once a tick.
##
## `tools/bsp_mechanics.py` reads them out of the .bsp into the manifest's `mechanics`
## block; this is the other half. Every volume is an [AABB] in metres, and every
## question is a box test against the player's own hull, for the reason
## [GSFpsSwimMode] gives: an [Area3D] answers after the physics step on the main loop,
## and a client replaying ten ticks of prediction cannot ask one where it WAS. A box list
## gives the server and the client's replay the same answer for the same state.
##
## What it runs, and how faithfully:
##
## - [b]A push[/b] (`trigger_push`) is the engine's base velocity: while the hull is
##   inside, the player is displaced by the push on top of their own velocity, which
##   gravity and friction never touch; on leaving, the push is added to the velocity, so
##   a booster sends you on at its speed. A "once" push is added on entering, and a
##   "leave" one on leaving: the genre's jump pad, a thin trigger on a block's top whose
##   OnEndTouch sets the player's base velocity, so jumping off it launches and standing
##   on it does not. An upward push lifts a player off the ground. What the player was pushed by last tick is kept
##   per TICK rather than per call, so a client replaying a tick reads the same "last
##   tick" the server did.
## - [b]Gravity[/b] (`trigger_gravity`) scales the fall while airborne inside.
## - [b]A conveyor[/b] (`func_conveyor`) carries a player standing on its top.
## - [b]Water[/b] is [GSFpsSwimMode]'s; [member water] is what it is handed.
## - [b]A sinking block[/b] (a touch-opened `func_door` over a teleport) is timed PER
##   PLAYER: stand on it longer than its delay and [method simulate] says so, and the game
##   sends that player where the plate under it would have. The door never moves, so a
##   player landing on a block can never find it already sunk by somebody else.
## - [b]Hurt[/b] (`trigger_hurt`) of 100 or more is a death; less is ignored, because a
##   timer run has no health.

enum Event { NONE, BLOCK_SANK, HURT }

## Damage at or above this is a death in Source (every player has 100).
const LETHAL_DAMAGE := 100.0

## The lethal threshold in force; [member AirdriftConfig.lethal_damage] sets it.
var lethal_damage: float = LETHAL_DAMAGE

## How far a foot may be off a block's top and still be standing on it, metres.
const STAND_TOLERANCE := 3.0 * AirdriftUnits.METRES_PER_UNIT

## How far below the feet a volume still touches the player, metres.
const TOUCH_BELOW := 2.0 * AirdriftUnits.METRES_PER_UNIT

## How much of the player's half width has to be over a block to stand on it.
const BLOCK_REACH := 0.9

var water: Array[AABB] = []
var pushes: Array[Dictionary] = []      # {box: AABB, push: Vector3 m/s, once: bool, leave: bool}
var gravity: Array[Dictionary] = []     # {box, scale}
var hurt: Array[Dictionary] = []        # {box, damage}
var conveyors: Array[Dictionary] = []   # {box, push}
var blocks: Array[Dictionary] = []      # {box, delay, destination, yaw}
var ladders: Array[AABB] = []


## The lists as gs-sim's `GSSimHullVolumes` numbers them.
enum Kind { PUSH, GRAVITY, CONVEYOR, HURT, BLOCK }
## The number each [enum Kind] of volume acts by, by its key.
const AMOUNTS: PackedStringArray = ["", "scale", "", "damage", "delay"]
var _twin: Object = null
## The list sizes [member _twin] was written from.
var _twin_sizes := Vector4i(-1, -1, -1, -1)
var _twin_blocks := -1

## One player's memory of the volumes: which pushes held them on which tick, and which block they are standing on and
## since when, in gs-sim's `GSSimHullRider`.
class Rider:
	extends RefCounted
	## The block or hurt volume [method AirdriftMapMechanics.simulate] last reported.
	var last_index: int = -1
	## The `GSSimHullRider`, made by the first tick on a map with volumes.
	var native: Object = null

	func reset() -> void:
		native = null


## Reads the manifest's `mechanics` block. A manifest written before there was one reads
## as nothing, which is what such a map has always had.
func read(manifest: Dictionary) -> void:
	var block: Dictionary = manifest.get("mechanics", {})
	for v: Variant in block.get("water", []):
		water.append(_box(v))
	for v: Variant in block.get("ladders", []):
		ladders.append(_box(v))
	for v: Variant in block.get("push", []):
		var d: Dictionary = v
		pushes.append({"box": _box(d), "push": AirdriftUnits.vector_to_metres(_vec(d.get("push"))),
			"once": bool(d.get("once", false)), "leave": bool(d.get("leave", false))})
	for v: Variant in block.get("gravity", []):
		var d: Dictionary = v
		gravity.append({"box": _box(d), "scale": float(d.get("scale", 1.0))})
	for v: Variant in block.get("hurt", []):
		var d: Dictionary = v
		hurt.append({"box": _box(d), "damage": float(d.get("damage", 0.0))})
	for v: Variant in block.get("conveyors", []):
		var d: Dictionary = v
		conveyors.append({"box": _box(d), "push": AirdriftUnits.vector_to_metres(_vec(d.get("push")))})
	for v: Variant in block.get("blocks", []):
		var d: Dictionary = v
		blocks.append({"box": _box(d), "delay": float(d.get("delay", 0.1)), "touch": bool(d.get("touch", false)),
			"destination": AirdriftUnits.vector_to_metres(_vec(d.get("destination"))),
			"yaw": float(d.get("destination_yaw", 0.0))})


func is_empty() -> bool:
	return water.is_empty() and pushes.is_empty() and gravity.is_empty() and hurt.is_empty() \
		and conveyors.is_empty() and blocks.is_empty()


## One tick of the volumes on [param state], after the motor has moved it. Returns an
## [enum Event] the game acts on (a block that sank, a lethal hurt); the index of the
## block or hurt volume is in [member Rider.last_index].
## gs-sim's `GSSimCourseTick` runs it; the roster's pass calls this only for a class that redefines it.
func simulate(rider: Rider, motor: GSFpsMotor, state: GSFpsState, delta: float) -> Event:
	if _course == null:
		_course = make_course()
	return _course.call(&"ride", self, rider, motor, state, delta)  # perf-lint: allow dynamic_call a native class reached by name


## The course [method simulate] runs in, for every map: it keeps no player's state.
static var _course: Object = null


## A `GSSimCourseTick` holding this game's own numbers.
static func make_course() -> Object:
	var made: Object = ClassDB.instantiate(&"GSSimCourseTick")
	made.call(&"set_rules", PackedFloat64Array([TOUCH_BELOW, BLOCK_REACH, GSTimerZone.Kind.SPEED_LIMIT,
		GSTimerZone.Kind.START, AirdriftUnits.to_metres(1.0)]))
	return made


## The lists in a `GSSimHullVolumes`, or null when the map has none. Written again when a list changes length; after an edit
## in place, call [method reindex].
# hot-script: one read a tick
func ridden() -> Object:
	var sizes := Vector4i(pushes.size(), gravity.size(), conveyors.size(), hurt.size())
	if sizes != _twin_sizes or blocks.size() != _twin_blocks:
		_twin_sizes = sizes
		_twin_blocks = blocks.size()
		_twin = _make_twin()
	return _twin


## Reads the lists again on the next tick: for a script that changed a volume in place (its box, push, scale, damage or delay).
func reindex() -> void:
	_twin_blocks = -1


func _make_twin() -> Object:
	if _twin_sizes == Vector4i.ZERO and _twin_blocks == 0:
		return null
	var twin: Object = ClassDB.instantiate(&"GSSimHullVolumes")
	twin.begin(STAND_TOLERANCE)
	var lists: Array[Array] = [pushes, gravity, conveyors, hurt, blocks]
	for kind in lists.size():
		for row: Dictionary in lists[kind]:
			var stand: bool = kind == Kind.CONVEYOR or (kind == Kind.BLOCK and not row["touch"])
			var amount: float = row.get(AMOUNTS[kind], 0.0)
			twin.add_effect(kind, row["box"], stand, row.get("push", Vector3.ZERO), amount, row.get("once", false), row.get("leave", false))
	return twin


static func _box(v: Variant) -> AABB:
	var d: Dictionary = v
	var lo := AirdriftUnits.vector_to_metres(_vec(d.get("min")))
	var hi := AirdriftUnits.vector_to_metres(_vec(d.get("max")))
	return AABB(lo, hi - lo).abs()


static func _vec(a: Variant) -> Vector3:
	if a is Array and (a as Array).size() >= 3:
		return Vector3(float(a[0]), float(a[1]), float(a[2]))
	return Vector3.ZERO


func describe_lines() -> PackedStringArray:
	return PackedStringArray([
		"water %d, pushes %d, gravity %d, hurt %d, conveyors %d, blocks %d, ladders %d"
			% [water.size(), pushes.size(), gravity.size(), hurt.size(), conveyors.size(),
				blocks.size(), ladders.size()],
	])

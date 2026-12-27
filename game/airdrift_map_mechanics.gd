extends RefCounted

const AirdriftPaths := preload("airdrift_paths.gd")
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

## Ticks of push history a rider keeps. A client replays at most this many.
const HISTORY := 256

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
const EVERY_KIND := -1
const NO_IDS: PackedInt32Array = []

## Whether gs-sim's `GSSimHullVolumes` answers the box tests when it is loaded, and its `GSSimHullRider` what they do.
## The moves stay here: a push and a conveyor go through the motor's own sweep.
static var native_volumes := true
## Player ticks it answered for, printed by the bots' `describe_lines`.
static var native_asked := 0
## A script that redefines one of these keeps the whole test in script.
const NATIVE_HOOKS: PackedStringArray = ["_pushes", "_blocks", "_standing_on", "_block_under", "_conveyor_under", "_touched", "_first_touched"]
## A script that redefines one of these keeps what the volumes do in script; the box tests stay native.
const RIDER_HOOKS: PackedStringArray = ["_push_by", "_time_block"]
## What `GSSimHullRider` answers, in bits.
enum Did { SANK = 1, HURTS = 2, PUSHED = 4, CARRIED = 8, FALLS = 16 }
var _twin: Object = null
## Whether [member _twin] holds what the volumes do as well as where they are.
var _rides := false
## The list sizes [member _twin] was written from.
var _twin_sizes := Vector4i(-1, -1, -1, -1)
var _twin_blocks := -1
## [method _hooked]'s answer, or -1 before it is asked.
var _hooks_found := -1


## One player's memory of the volumes: which pushes held them on which tick, and which
## block they are standing on and since when.
class Rider:
	extends RefCounted
	## By tick: the base push it was given, and the ids of the once pushes it was in.
	var pushed: Dictionary[int, Vector3] = {}
	var pushed_once: Dictionary[int, PackedInt32Array] = {}
	var block: int = -1
	var block_time: float = 0.0
	## The block or hurt volume [method AirdriftMapMechanics.simulate] last reported.
	var last_index: int = -1
	## The same memory in gs-sim's `GSSimHullRider` while that runs the volumes, else null.
	var native: Object = null

	func reset() -> void:
		native = null
		pushed.clear()
		pushed_once.clear()
		block = -1
		block_time = 0.0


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
func simulate(rider: Rider, motor: GSFpsMotor, state: GSFpsState, delta: float) -> Event:
	if motor == null or state.mode == GSFpsState.Mode.NOCLIP:
		rider.reset()
		return Event.NONE

	var tunables := motor.tunables
	var height := tunables.height_at(state.crouch_fraction)
	var r := tunables.radius
	# Two units under the feet as well: a trigger lying ON the floor (surf_fruits' pushes
	# are 1-unit sheets) is touched by a player standing on it, and a box test of the hull
	# alone only grazes it. The same two units RNGFix gives a landing player, for the same
	# reason: a thin ground trigger must not be missable by standing exactly on its top.
	var reach := TOUCH_BELOW
	var hull := AABB(state.position - Vector3(r, reach, r), Vector3(r * 2.0, height + reach, r * 2.0))

	var volumes := _native_volumes()
	if volumes != null and _rides:
		return _ride_native(rider, volumes, motor, state, hull, delta)
	rider.native = null
	if volumes == null and _nothing_to_ride():
		rider.pushed.clear()
		rider.pushed_once.clear()
		rider.block = -1
		return Event.NONE
	var feet := state.position
	var seen := EVERY_KIND
	if volumes == null:
		_pushes(rider, motor, state, hull, delta)
	else:
		native_asked += 1
		seen = volumes.touches(hull, feet, r)
		if not pushes.is_empty():
			_push_by(rider, motor, state, volumes.hits(Kind.PUSH, hull) if seen & (1 << Kind.PUSH) else NO_IDS, delta)
		if state.position != feet:
			seen |= (1 << Kind.CONVEYOR) | (1 << Kind.BLOCK)  # a push moved the feet the answer was for

	if not state.is_grounded():
		if seen & (1 << Kind.GRAVITY):
			var g: int = _first_touched(gravity, hull) if volumes == null \
				else volumes.first_on(Kind.GRAVITY, hull, state.position, r)
			if g >= 0:
				state.velocity.y += (1.0 - float(gravity[g]["scale"])) * tunables.gravity * delta
	elif seen & (1 << Kind.CONVEYOR):
		var c: int = _conveyor_under(state, r) if volumes == null \
			else volumes.first_on(Kind.CONVEYOR, hull, state.position, r)
		if c >= 0:
			_displace(motor, state, conveyors[c]["push"], delta)
			seen |= 1 << Kind.BLOCK

	if seen & (1 << Kind.HURT):
		var ids: PackedInt32Array = _touched(hurt, hull) if volumes == null else volumes.hits(Kind.HURT, hull)
		for i in ids:
			if float(hurt[i]["damage"]) >= lethal_damage:
				rider.last_index = i
				rider.block = -1
				return Event.HURT

	if volumes == null:
		return _blocks(rider, state, r, hull, delta)
	var on := -1
	if seen & (1 << Kind.BLOCK) and state.is_grounded():
		on = volumes.first_on(Kind.BLOCK, hull, state.position, r * BLOCK_REACH)
	return _time_block(rider, on, delta)


## Whether every list [method simulate] walks is empty and the tests are the stock ones: most maps, for every player tick.
func _nothing_to_ride() -> bool:
	return pushes.is_empty() and gravity.is_empty() and conveyors.is_empty() and hurt.is_empty() and blocks.is_empty() \
		and not _hooked()


## Whether a game's own script redefines a test or a rule, which may answer for a map with no lists. Asked once.
func _hooked() -> bool:
	if _hooks_found < 0:
		var base := load(AirdriftPaths.rebase("res://game/airdrift_map_mechanics.gd")) as GDScript
		_hooks_found = int(GSNativeHooks.overridden(self, base, NATIVE_HOOKS, "airdrift map volumes") \
			or GSNativeHooks.overridden(self, base, RIDER_HOOKS, "airdrift volume rides"))
	return _hooks_found == 1


## [method simulate]'s tick in gs-sim, in up to three calls: after the pushes and after a conveyor the motor has to move the body.
func _ride_native(rider: Rider, volumes: Object, motor: GSFpsMotor, state: GSFpsState, hull: AABB, delta: float) -> Event:
	if rider.native == null:
		rider.reset()
		rider.native = ClassDB.instantiate(&"GSSimHullRider")
	native_asked += 1
	var native := rider.native
	var fall := motor.tunables.gravity
	var r := motor.tunables.radius
	var reach := r * BLOCK_REACH
	var did: int = native.step(volumes, hull, state.position, r, reach, state.is_grounded(), state.tick, lethal_damage, fall, delta)
	if did & Did.PUSHED:
		var added: PackedVector3Array = native.impulses()
		for push in added:
			_impulse(motor, state, push)
		var base: Vector3 = native.base()
		if base != Vector3.ZERO:
			if base.y > 0.0 and state.is_grounded():
				motor.set_mode(state, GSFpsState.Mode.AIR)
			_displace(motor, state, base, delta)
		else:
			# Out of it this tick: the base velocity becomes the player's own (see _push_by).
			var carry: Vector3 = native.carry()
			if carry != Vector3.ZERO:
				state.velocity += carry
		did = native.rest(volumes, hull, state.position, r, reach, state.is_grounded(), lethal_damage, fall, delta)

	if did & Did.FALLS:
		state.velocity.y += native.fall()
	if did & Did.CARRIED:
		_displace(motor, state, native.belt(), delta)
		if not did & Did.HURTS:
			did |= native.block(volumes, hull, state.position, reach, state.is_grounded(), delta)
	if did & (Did.HURTS | Did.SANK):
		rider.last_index = native.last()
		return Event.HURT if did & Did.HURTS else Event.BLOCK_SANK
	return Event.NONE


## Whether a whole tick of [method simulate] is gs-sim's, or there is nothing on the map to ride.
# hot-script: one read a tick
func rides_native() -> bool:
	return _rides if _native_volumes() != null else _nothing_to_ride()


## The `GSSimHullVolumes` a rider is stepped through, or null when nothing on the map is ridden.
# hot-script: one read a tick
func ridden() -> Object:
	return _native_volumes()


## The lists in a `GSSimHullVolumes`, or null: gs-sim is not loaded, there is nothing to ask, or a script of the game's own
## redefines a test. Written again when a list changes length; after an edit in place, call [method reindex].
func _native_volumes() -> Object:
	if not native_volumes:
		return null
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
	_rides = false
	if (_twin_sizes == Vector4i.ZERO and _twin_blocks == 0) or not GSSim.has(&"hull_volumes"):
		return null
	var base := load(AirdriftPaths.rebase("res://game/airdrift_map_mechanics.gd")) as GDScript
	if GSNativeHooks.overridden(self, base, NATIVE_HOOKS, "airdrift map volumes"):
		return null
	var twin: Object = ClassDB.instantiate(&"GSSimHullVolumes")
	twin.begin(STAND_TOLERANCE)
	_rides = GSSim.has(&"hull_rider") and twin.has_method(&"add_effect") \
		and not GSNativeHooks.overridden(self, base, RIDER_HOOKS, "airdrift map riders")
	var lists: Array[Array] = [pushes, gravity, conveyors, hurt, blocks]
	for kind in lists.size():
		for row: Dictionary in lists[kind]:
			var stand: bool = kind == Kind.CONVEYOR or (kind == Kind.BLOCK and not row["touch"])
			if _rides:
				var amount: float = row.get(AMOUNTS[kind], 0.0)
				twin.add_effect(kind, row["box"], stand, row.get("push", Vector3.ZERO), amount, row.get("once", false), row.get("leave", false))
			else:
				twin.add_box(kind, row["box"], stand)
	return twin


func _touched(rows: Array[Dictionary], hull: AABB) -> PackedInt32Array:
	var out := PackedInt32Array()
	for i in rows.size():
		if (rows[i]["box"] as AABB).intersects(hull):
			out.append(i)
	return out


func _first_touched(rows: Array[Dictionary], hull: AABB) -> int:
	for i in rows.size():
		if (rows[i]["box"] as AABB).intersects(hull):
			return i
	return -1


func _conveyor_under(state: GSFpsState, r: float) -> int:
	for i in conveyors.size():
		if _standing_on(conveyors[i]["box"], state.position, r):
			return i
	return -1


func _impulse(motor: GSFpsMotor, state: GSFpsState, push: Vector3) -> void:
	state.velocity += push
	if push.y > 0.0 and state.is_grounded():
		motor.set_mode(state, GSFpsState.Mode.AIR)


func _pushes(rider: Rider, motor: GSFpsMotor, state: GSFpsState, hull: AABB, delta: float) -> void:
	if pushes.is_empty():
		return
	_push_by(rider, motor, state, _touched(pushes, hull), delta)


## What the pushes numbered [param ids], those the hull is in, do this tick; and those it was in last tick.
func _push_by(rider: Rider, motor: GSFpsMotor, state: GSFpsState, ids: PackedInt32Array, delta: float) -> void:
	if ids.is_empty() and rider.pushed.is_empty():
		return
	var base := Vector3.ZERO
	var once := PackedInt32Array()
	for i in ids:
		if pushes[i]["once"]:
			once.append(i)
		else:
			base += pushes[i]["push"]

	var was: Vector3 = rider.pushed.get(state.tick - 1, Vector3.ZERO)
	var was_once: PackedInt32Array = rider.pushed_once.get(state.tick - 1, NO_IDS)

	for i in once:
		if not was_once.has(i) and not pushes[i]["leave"]:
			_impulse(motor, state, pushes[i]["push"])
	for i in was_once:
		# The ids are the last tick's; a map change in between can leave one past the end.
		if i < pushes.size() and not once.has(i) and pushes[i]["leave"]:
			_impulse(motor, state, pushes[i]["push"])

	if base != Vector3.ZERO:
		if base.y > 0.0 and state.is_grounded():
			motor.set_mode(state, GSFpsState.Mode.AIR)
		_displace(motor, state, base, delta)
	elif was != Vector3.ZERO:
		# Out of it this tick: the base velocity becomes the player's own, which is what
		# makes a booster a booster rather than a moving walkway.
		state.velocity += was

	if base != Vector3.ZERO or not once.is_empty():
		rider.pushed[state.tick] = base
		rider.pushed_once[state.tick] = once
	else:
		rider.pushed.erase(state.tick)
		rider.pushed_once.erase(state.tick)
	if rider.pushed.size() > HISTORY:
		for t: int in rider.pushed.keys():
			if t < state.tick - HISTORY:
				rider.pushed.erase(t)
				rider.pushed_once.erase(t)


## Moves [param state] by [param velocity] for one tick through the motor's own sweep,
## leaving the player's own velocity as it was: a base velocity is not the player's.
func _displace(motor: GSFpsMotor, state: GSFpsState, velocity: Vector3, delta: float) -> void:
	var own := state.velocity
	state.velocity = velocity
	motor.move_and_slide(state, delta)
	state.velocity = own


func _blocks(rider: Rider, state: GSFpsState, r: float, hull: AABB, delta: float) -> Event:
	return _time_block(rider, _block_under(state, r, hull) if state.is_grounded() else -1, delta)


## The first block under the feet of [param state], or -1.
func _block_under(state: GSFpsState, r: float, hull: AABB) -> int:
	for i in blocks.size():
		# A door block is stood ON (its top); a trap is the map's own teleport volume over
		# a block, so it is touched: the grounded hull in it, two units under the feet too.
		if blocks[i]["touch"]:
			if (blocks[i]["box"] as AABB).intersects(hull):
				return i
		elif _standing_on(blocks[i]["box"], state.position, r * BLOCK_REACH):
			return i
	return -1


## Counts the time on block [param on] (-1 for none): the event when it has sunk.
func _time_block(rider: Rider, on: int, delta: float) -> Event:
	if on < 0:
		rider.block = -1
		rider.block_time = 0.0
		return Event.NONE

	if on != rider.block:
		rider.block = on
		rider.block_time = 0.0
	rider.block_time += delta

	if rider.block_time >= float(blocks[on]["delay"]):
		rider.last_index = on
		rider.block = -1
		rider.block_time = 0.0
		return Event.BLOCK_SANK
	return Event.NONE


func _standing_on(box: AABB, feet: Vector3, reach: float) -> bool:
	var top := box.end.y
	if absf(feet.y - top) > STAND_TOLERANCE:
		return false
	return feet.x > box.position.x - reach and feet.x < box.end.x + reach \
		and feet.z > box.position.z - reach and feet.z < box.end.z + reach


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

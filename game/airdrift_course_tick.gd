extends RefCounted
## The loops a server runs over its players after their moves, as gs-sim's [code]GSSimCourseTick[/code] takes them whole: the
## map ([method AirdriftPlayer._on_simulated]), the figures ([code]airdrift_progress.gd[/code]) and the resting weapons. A script
## that redefines a step runs as written. The native side keeps no state of a player's own.

const AirdriftPlayer := preload("airdrift_player.gd")
const AirdriftMapMechanics := preload("airdrift_map_mechanics.gd")
const AirdriftPaths := preload("airdrift_paths.gd")
const LadderMode := preload("airdrift_ladder_mode.gd")

const NATIVE := &"GSSimCourseTick"
const PLAYER_HOOKS: PackedStringArray = ["_on_simulated", "_after_move", "_ask_modes", "finish_move", "_settle"]
const MECHANICS_HOOKS: PackedStringArray = ["simulate", "_ride_native", "_native_volumes"]

## Off: every loop here runs in its own script. For a parity check, and to rule the library out.
static var native_course := true

## The players moved since [method open], each handed over by its own [method AirdriftPlayer._on_simulated].
var movers: Array = []  # perf-lint: allow untyped_array handed to gs-sim as it is
## While true a moved player waits here for [method close].
var is_open := false
## How many players the last [method close] took, for the parity suite.
var passed := 0

var _native: Object = null
## Whether a player's script keeps the stock steps, by script.
var _stock: Dictionary[Script, bool] = {}
var _mechanics: AirdriftMapMechanics = null
var _volumes: Object = null
var _lethal := NAN
## How many water boxes and ladders were handed over: an edit that adds one hands them over again.
var _boxes := Vector2i.ZERO
var _handed := false
var _mechanics_stock := false


func _init() -> void:
	if GSSim.has(&"course_tick"):
		_native = ClassDB.instantiate(NATIVE)


## The native loops, or null while they are off.
func native() -> Object:  # hot-script: a getter for the library
	return _native if native_course else null


## Starts collecting the tick's moved players, unless the map's volumes have to be asked in script or [param hulls_live]:
## where bodies stop each other the next mover's sweep has to find this one where the map left it.
func open(mechanics: AirdriftMapMechanics, hulls_live: bool) -> void:  # hot-script: opens the native pass, once a tick
	is_open = native_course and _native != null and not hulls_live and _take_course(mechanics)


## What [param player] hands its move to: this pass, or null for one that keeps its own steps.
func pass_for(player: AirdriftPlayer) -> RefCounted:  # hot-script: runs once, when a player joins
	return self if _native != null and takes(player) else null


## Whether [param player] may wait for [method close]: its own script may redefine a step.
func takes(player: AirdriftPlayer) -> bool:  # hot-script: runs once, when a player joins
	var script: Script = player.get_script()
	if not _stock.has(script):
		var base := load(AirdriftPaths.rebase("res://game/airdrift_player.gd")) as GDScript
		_stock[script] = not GSNativeHooks.overridden(player, base, PLAYER_HOOKS, "airdrift after the move")
	return _stock[script]


## What the map does to every player collected, and what is left of it for the script. [param is_static] is the game's
## [code]world_is_static[/code].
func close(is_static: bool) -> void:  # hot-script: hands the tick to gs-sim, then only the few rows it left
	if not is_open:
		return
	is_open = false
	passed = movers.size()
	if movers.is_empty():
		return
	var left: PackedInt32Array = _native.call(&"after_moves", movers, true, is_static)  # perf-lint: allow dynamic_call a native class reached by name, once a tick
	for i in range(0, left.size(), 2):
		var mover: AirdriftPlayer = movers[left[i]]
		mover.finish_move(left[i + 1])
	movers.clear()


## Hands the map's volumes over when they changed; false when this map's are asked in script.
func _take_course(mechanics: AirdriftMapMechanics) -> bool:  # hot-script: compares the map's volumes, once a tick
	if mechanics != _mechanics or not _handed:
		_mechanics = mechanics
		_handed = false
		_mechanics_stock = mechanics == null or not GSNativeHooks.overridden(mechanics,
			load(AirdriftPaths.rebase("res://game/airdrift_map_mechanics.gd")) as GDScript, MECHANICS_HOOKS, "airdrift map tick")
	if not _mechanics_stock:
		return false
	var volumes: Object = null
	var lethal := 0.0
	var boxes := Vector2i.ZERO
	if mechanics != null:
		if not mechanics.rides_native():
			return false
		volumes = mechanics.ridden()
		lethal = mechanics.lethal_damage
		boxes = Vector2i(mechanics.water.size(), mechanics.ladders.size())
	if _handed and volumes == _volumes and lethal == _lethal and boxes == _boxes:
		return true
	_handed = true
	_volumes = volumes
	_lethal = lethal
	_boxes = boxes
	_hand_over(mechanics)
	return true


## Gives gs-sim the map's volumes, water and ladders.
func _hand_over(mechanics: AirdriftMapMechanics) -> void:  # hot-script: once a map, or when its volumes are edited
	var none: Array[AABB] = []  # perf-lint: allow alloc once a map
	_native.call(&"set_course", mechanics, _volumes,  # perf-lint: allow dynamic_call a native class reached by name, once a map
		mechanics.water if mechanics != null else none, mechanics.ladders if mechanics != null else none,
		PackedFloat64Array([_lethal, AirdriftMapMechanics.TOUCH_BELOW, AirdriftMapMechanics.BLOCK_REACH, GSTimerZone.Kind.SPEED_LIMIT]),  # perf-lint: allow alloc once a map
		[GSFpsSwimMode, LadderMode])  # perf-lint: allow alloc once a map

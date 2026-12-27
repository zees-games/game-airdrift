extends RefCounted
## The deathmatch's resting weapons as gs-sim's [code]GSSimCourseTick.hands[/code] and [code]GSSimWeaponIdleBatch[/code] tick
## them: every armed player's weapon in hand and eye, and the whole tick of each weapon nobody is using. The rest are answered
## to [code]airdrift_combat.gd[/code]'s [code]_tick_kit[/code].

const AirdriftCombat := preload("airdrift_combat_state.gd")
const AirdriftGame := preload("airdrift_game.gd")
const AirdriftPaths := preload("airdrift_paths.gd")
const AirdriftPlayer := preload("airdrift_player.gd")

const HOOKS: PackedStringArray = ["_tick_kit", "_note_held"]
const IDLE_BATCH := &"GSSimWeaponIdleBatch"
## Values of a posture row, the still flag last.
const POSTURE := 10

var _hooked := -1
var _batch: Object = null
## The players whose weapon rests this tick, and those ticked whole.
var _idle: Array[StringName] = []
var _handed: Array[StringName] = []
var _entries: Array = []  # perf-lint: allow untyped_array gs-weapon's flat batch entries for gs-sim
var _arsenals: Array[GSWeaponArsenal] = []


## Whether [method rest] may tick [param combat]'s kits: the library is there and on, and no step of theirs is redefined.
func takes(combat: AirdriftCombat) -> bool:  # hot-script: picks the native pass, once a tick
	if _hooked < 0:
		_hooked = int(not GSSim.has(&"weapon_idle") or GSNativeHooks.overridden(combat,
			load(AirdriftPaths.rebase("res://game/airdrift_combat.gd")) as GDScript, HOOKS, "airdrift armed players"))
	return _hooked == 0 and combat.game.course_tick.native() != null


## Sets [param arsenal] up, told how its owner holds it on a tick it rests through.
static func arm(game: AirdriftGame, arsenal: GSWeaponArsenal, player: AirdriftPlayer, entity: int) -> GSResult:  # hot-script: runs once, when a weapon is given
	arsenal.idle_posture = posture.bind(game, player, entity)  # perf-lint: allow dynamic_call bound once, when a weapon is given
	return arsenal.setup()


## Ticks the resting weapons of [param combat] and answers the players its script ticks whole.
# hot-script: gathers gs-weapon's batch entries for the resting weapons; the ticks are gs-sim's
func rest(combat: AirdriftCombat) -> Array[StringName]:
	var game := combat.game
	var postures: PackedFloat64Array = game.course_tick.native().call(&"hands", combat._kit, game.players,  # perf-lint: allow dynamic_call a native class reached by name, once a tick
		combat.manager._origins, game.current_tick(), _idle, _handed)
	if _idle.is_empty():
		return _handed
	_entries.clear()
	_arsenals.clear()
	for k in _idle.size():
		var arsenal: GSWeaponArsenal = combat._kit[_idle[k]]["arsenal"]
		if arsenal.idle_batch_add(_entries, k) == null:
			var _alone := arsenal.idle_tick()
		else:
			_arsenals.append(arsenal)
	if _arsenals.is_empty():
		return _handed
	if _batch == null:
		_batch = ClassDB.instantiate(IDLE_BATCH)
	var declined: PackedInt32Array = _batch.call(&"run", _entries, postures, POSTURE)  # perf-lint: allow dynamic_call a native class reached by name, once a tick
	for i in declined:
		var _idled := _arsenals[i].idle_tick()
	return _handed


## Brings the row the native pass reads up to date after a tick in script: a weapon changed since rests only once it is.
# hot-script: only for the few players ticked whole
func freshen(combat: AirdriftCombat, id: StringName) -> void:
	var arsenal: GSWeaponArsenal = combat._kit[id]["arsenal"]
	if arsenal.lane_row[GSWeaponArsenal.LANE_SLOT_REV] != arsenal.revision():
		arsenal.lane_refresh()


## How [param player] holds a resting weapon: what `_tick_kit` tells an armed one.
# hot-script: only for a weapon the native batch declines
static func posture(game: AirdriftGame, player: AirdriftPlayer, entity: int) -> GSWeaponContext:
	var state := player.controller.state
	var aim := GSWeaponCommand.new()
	aim.yaw = state.yaw
	aim.pitch = state.pitch
	var ctx := GSWeaponContext.make(entity, game.current_tick(), player.eye_position(), aim.aim_direction())
	ctx.speed = state.horizontal_speed()
	ctx.airborne = not state.is_grounded()
	ctx.crouched = state.is_crouched()
	ctx.authority = game.authoritative
	return ctx

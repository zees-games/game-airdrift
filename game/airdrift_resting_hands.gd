extends RefCounted
## The deathmatch's resting weapons as gs-sim's [code]GSSimCourseTick.rest_hands[/code] ticks them: every armed player's
## weapon in hand and eye, and the whole tick of each weapon nobody is using. The rest are answered to
## [code]airdrift_combat.gd[/code]'s [code]_tick_kit[/code].

const AirdriftCombat := preload("airdrift_combat_state.gd")
const AirdriftGame := preload("airdrift_game.gd")
const AirdriftPaths := preload("airdrift_paths.gd")
const AirdriftPlayer := preload("airdrift_player.gd")

const HOOKS: PackedStringArray = ["_tick_kit", "_note_held"]
const NATIVE := &"rest_hands"

var _hooked := -1
## The players the script ticks whole this tick.
var _handed: Array[StringName] = []
## How many resting weapons gs-sim ticked in the last [method rest], for the parity suite.
var rested := 0


## Whether [method rest] may tick [param combat]'s kits: the library is there and on, and no step of theirs is redefined.
func takes(combat: AirdriftCombat) -> bool:  # hot-script: picks the native pass, once a tick
	if _hooked < 0:
		_hooked = int(not ClassDB.class_has_method(&"GSSimCourseTick", NATIVE) or GSNativeHooks.overridden(combat,
			load(AirdriftPaths.rebase("res://game/airdrift_combat.gd")) as GDScript, HOOKS, "airdrift armed players"))
	return _hooked == 0 and combat.game.course_tick.native() != null


## Sets [param arsenal] up, told how its owner holds it on a tick it rests through.
static func arm(game: AirdriftGame, arsenal: GSWeaponArsenal, player: AirdriftPlayer, entity: int) -> GSResult:  # hot-script: runs once, when a weapon is given
	arsenal.idle_posture = posture.bind(game, player, entity)  # perf-lint: allow dynamic_call bound once, when a weapon is given
	return arsenal.setup()


## Ticks the resting weapons of [param combat] and answers the players its script ticks whole.
# hot-script: one native call, once a tick
func rest(combat: AirdriftCombat) -> Array[StringName]:
	var game := combat.game
	rested = game.course_tick.native().call(NATIVE, combat._kit, game.players, combat.manager._origins,  # perf-lint: allow dynamic_call a native class reached by name, once a tick
		game.current_tick(), _handed)
	return _handed


## Brings the row the native pass reads up to date after a tick in script: a weapon changed since rests only once it is.
# hot-script: only for the few players ticked whole
func freshen(combat: AirdriftCombat, id: StringName) -> void:
	var arsenal: GSWeaponArsenal = combat._kit[id]["arsenal"]
	if arsenal.lane_row[GSWeaponArsenal.LANE_SLOT_REV] != arsenal.revision():
		arsenal.lane_refresh()


## How [param player] holds a resting weapon: what `_tick_kit` tells an armed one.
# hot-script: only for a weapon gs-sim does not tick itself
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

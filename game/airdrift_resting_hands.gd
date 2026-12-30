extends RefCounted
## Every armed player's weapon tick, by gs-sim's GSSimAirdriftHands: the weapon in hand, the aim, the shots and the weapons
## nobody is using.

const AirdriftCombat := preload("airdrift_combat_state.gd")
const AirdriftGame := preload("airdrift_game.gd")
const AirdriftPlayer := preload("airdrift_player.gd")

var _native: RefCounted = GSNativeHooks.make(&"GSSimAirdriftHands", "nobody's weapon ticks")
var _shots: Array[GSShot] = []
## How many resting weapons gs-sim ticked in the last [method run], for the course tick suite.
var rested := 0


## Ticks every armed player of [param combat] and resolves what they fired.
# native-twin: GSSimAirdriftHands.run
func run(combat: AirdriftCombat, delta: float) -> void:
	if _native != null:
		_shots.clear()
		rested = _native.run(combat, GSWeaponContext, _shots, combat.game.current_tick(), delta)


## The stock tick of [param id] alone, for a class that overrides `_tick_kit` and asks for it.
# native-twin: GSSimAirdriftHands.one
func one(combat: AirdriftCombat, id: StringName, delta: float, shots: Array[GSShot]) -> void:
	if _native != null:
		_native.one(combat, GSWeaponContext, id, shots, combat.game.current_tick(), delta)


## The stock `_note_held`, for a class that overrides it and asks for it.
# native-twin: GSSimAirdriftHands.note_held
func note_held(combat: AirdriftCombat) -> void:
	if _native != null:
		_native.note_held(combat)


## Sets [param arsenal] up, told how its owner holds it on a tick it rests through.
static func arm(game: AirdriftGame, arsenal: GSWeaponArsenal, player: AirdriftPlayer, entity: int) -> GSResult:  # hot-script: runs once, when a weapon is given
	arsenal.idle_posture = posture.bind(game, player, entity)  # perf-lint: allow dynamic_call bound once, when a weapon is given
	return arsenal.setup()


## How [param player] holds a resting weapon: what gs-sim tells an armed one.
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

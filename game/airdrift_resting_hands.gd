extends RefCounted
## Every armed player's weapon tick, by gs-sim's GSSimAirdriftHands: the weapon in hand, the aim, the shots and the weapons
## nobody is using.

const AirdriftCombat := preload("airdrift_combat_state.gd")
const AirdriftGame := preload("airdrift_game.gd")
const AirdriftPlayer := preload("airdrift_player.gd")

const NATIVE := &"GSSimAirdriftHands"

static var _missing := false

var _native: RefCounted = null
## How many resting weapons gs-sim ticked in the last [method run], for the course tick suite.
var rested := 0


func _hands() -> RefCounted:  # hot-script: hands out the native object, once a tick
	if _native == null and not _missing:
		if ClassDB.class_exists(NATIVE):
			_native = ClassDB.instantiate(NATIVE)
		else:
			_missing = true
			push_error("Airdrift ticks its weapons in gs-sim, and this build has no %s." % NATIVE)
	return _native


## Ticks every armed player of [param combat] and resolves what they fired.
func run(combat: AirdriftCombat, delta: float) -> void:  # hot-script: one native call, once a tick
	var hands := _hands()
	if hands == null:
		return
	var shots: Array[GSShot] = []
	rested = hands.call(&"run", combat, GSWeaponContext, shots, combat.game.current_tick(), delta)  # perf-lint: allow dynamic_call one a tick, for every player


## The stock tick of [param id] alone, for a class that overrides `_tick_kit` and asks for it.
# hot-script: only from an override
func one(combat: AirdriftCombat, id: StringName, delta: float, shots: Array[GSShot]) -> void:
	var hands := _hands()
	if hands != null:
		hands.call(&"one", combat, GSWeaponContext, id, shots, combat.game.current_tick(), delta)  # perf-lint: allow dynamic_call only from an override


## The stock `_note_held`, for a class that overrides it and asks for it.
func note_held(combat: AirdriftCombat) -> void:  # hot-script: only from an override
	var hands := _hands()
	if hands != null:
		hands.call(&"note_held", combat)  # perf-lint: allow dynamic_call only from an override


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

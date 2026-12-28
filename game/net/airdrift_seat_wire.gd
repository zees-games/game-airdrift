extends RefCounted

const AirdriftArsenal := preload("../airdrift_arsenal.gd")
const AirdriftGame := preload("../airdrift_game.gd")
const AirdriftPlayerBodies := preload("../airdrift_player_bodies.gd")

## The replicated half of every seated player, through gs-sim's [code]GSSimSeatWire[/code]. Movement is its own; the
## tables here are this game's: `[target, op, source, a]`.

## [member AirdriftPlayerNet.net_weapon] to a weapon: nothing, then [constant AirdriftArsenal.WIRE_IDS].
const HELD: Array[StringName] = [&"", AirdriftArsenal.ITEM_KNIFE, AirdriftArsenal.ITEM_DEAGLE]

## What the world left a player as, onto the behaviour.
const PULLS: Array[Array] = [
	["net_blind", "copy", "blinded"],
	["net_beacon", "copy", "beacon"],
	["net_weapon", "index", "held_weapon", HELD],
]

## A snapshot onto a mirrored player: what the server decided about it.
const ADOPTS: Array[Array] = [
	["blinded", "copy", "net_blind"],
	["beacon", "copy", "net_beacon"],
	["held_weapon", "entry", "net_weapon", HELD],
]

static var _wire: RefCounted = null
static var _feet: RefCounted = null


## The one wire every behaviour shares, or null without the library.
static func wire() -> RefCounted:
	if _wire == null:
		_wire = GSNativeHooks.make(&"GSSimSeatWire", "players do not reach the wire")

		if _wire != null:
			_wire.setup(PULLS, [], ADOPTS, [], false)

	return _wire


## Every peer's last command onto its controller. A bot has no peer and is driven by something else (a replay, a test,
## an AI): an empty command applied over the top of that would stand it still.
static func commands(behaviours: Dictionary) -> void:
	var native := wire()

	if native != null:
		native.commands(behaviours)


## The server's per-tick ring of feet, for the hull rewind: what every player's position said at the end of [param tick],
## on the wire's grid. Kept while players are solid, so turning `mp_solidplayers_unlag` on finds history already there.
static func record_feet(game: AirdriftGame, config: GSNetConfig, tick: int) -> void:
	if _feet == null:
		_feet = GSNativeHooks.make(&"GSSimAirdriftFeet", "solid players are not rewound")

	if _feet != null:
		_feet.record(game, config, AirdriftPlayerBodies.GHOST_ID, tick)


## One player, on registration or after a tick.
static func pull(behaviour: GSNetBehaviour) -> void:
	var native := wire()

	if native != null:
		native.pull(behaviour, GSFpsNetSync.timer_scale)


## A snapshot, onto the player it is about. A predicted player's node is not moved.
static func applied(behaviour: GSNetBehaviour, tick: int) -> void:
	var native := wire()

	if native != null:
		native.applied(behaviour, tick, GSFpsNetSync.timer_scale, false)


## A frame between snapshots, onto a remote player.
static func interpolated(behaviour: GSNetBehaviour) -> void:
	var native := wire()

	if native != null:
		native.interpolated(behaviour, GSFpsNetSync.timer_scale)

extends RefCounted

const AirdriftArsenal := preload("../airdrift_arsenal.gd")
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

## The one wire every behaviour shares, or null without the library.
static var seat: RefCounted = _make_wire()

## The server's per-tick ring of feet, for the hull rewind.
static var feet: RefCounted = GSNativeHooks.make(&"GSSimAirdriftFeet", "solid players are not rewound")


static func _make_wire() -> RefCounted:
	var made: RefCounted = GSNativeHooks.make(&"GSSimSeatWire", "players do not reach the wire")

	if made != null:
		made.setup(PULLS, [], ADOPTS, [], false)

	return made


## Every peer's last command onto its controller. A bot has no peer and is driven by something else (a replay, a test,
## an AI): an empty command applied over the top of that would stand it still.
# native-twin: GSSimSeatWire.commands
static func commands(behaviours: Dictionary[Variant, Variant]) -> void:
	if seat != null:
		seat.commands(behaviours)


## What every player's position said at the end of [param tick], on the wire's grid. Kept while players are solid, so
## turning `mp_solidplayers_unlag` on finds history already there.
# native-twin: GSSimAirdriftFeet.record
static func record_feet(game: Node, config: GSNetConfig, tick: int) -> void:
	if feet != null:
		feet.record(game, config, AirdriftPlayerBodies.GHOST_ID, tick)


## One player, on registration or after a tick.
# native-twin: GSSimSeatWire.pull
static func pull(behaviour: GSNetBehaviour) -> void:
	if seat != null:
		seat.pull(behaviour, GSFpsNetSync.timer_scale)


## A snapshot, onto the player it is about. A predicted player's node is not moved.
# native-twin: GSSimSeatWire.applied
static func applied(behaviour: GSNetBehaviour, tick: int) -> void:
	if seat != null:
		seat.applied(behaviour, tick, GSFpsNetSync.timer_scale, false)


## A frame between snapshots, onto a remote player.
# native-twin: GSSimSeatWire.interpolated
static func interpolated(behaviour: GSNetBehaviour) -> void:
	if seat != null:
		seat.interpolated(behaviour, GSFpsNetSync.timer_scale)

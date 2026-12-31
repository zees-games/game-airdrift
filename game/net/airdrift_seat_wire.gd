extends RefCounted

const AirdriftArsenal := preload("../airdrift_arsenal.gd")

## The replicated half of every seated player, through gs-sim's [code]GSSimSeatWire[/code]. Movement is its own; the
## tables here are this game's: `[target, op, source, a]`.

## [member AirdriftPlayerNet.net_weapon] to a weapon, 0 being empty hands. [b]Appended only[/b]: the number is what travels,
## so reordering it names the knife "Deagle" on every client one release behind the server.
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

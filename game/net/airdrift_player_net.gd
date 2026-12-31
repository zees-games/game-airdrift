extends GSNetBehaviour

const AirdriftNetBridge := preload("airdrift_net_bridge.gd")
const AirdriftPlayer := preload("../airdrift_player.gd")
const SeatWire := preload("airdrift_seat_wire.gd")

## What a networked Airdrift player replicates: the movement state, and an
## administrator's two marks on the player — `blind` and `beacon`.
##
## The timer is not replicated per tick. A client runs its own [GSTimer] over its own
## copy of the zones and reaches the same answer a tick earlier than any packet could,
## which is the whole reason the timer is deterministic; the server sends run
## identities and finishes as reliable events instead. See [GSTimerNet].

var player: AirdriftPlayer = null
var bridge: AirdriftNetBridge = null

var net_position: Vector3 = Vector3.ZERO
var net_velocity: Vector3 = Vector3.ZERO
var net_yaw: float = 0.0
var net_pitch: float = 0.0
var net_crouch: float = 0.0
var net_flags: int = 0
var net_modifiers: int = 0

## The jump timers (coyote, jump buffer, cooldown), owner only, for the owner's rewind. Opt-in on gs-player-controller API 10; see its docs/networking.md.
var net_timers: int = 0

# --- An administrator's marks, from AirdriftModTools ---

## `AirdriftPlayer.blinded`. Owner only: see [method _register_net_vars].
var net_blind: bool = false

## `AirdriftPlayer.beacon`. Everybody's.
var net_beacon: bool = false

## `AirdriftPlayer.held_weapon` as `airdrift_seat_wire.gd` HELD numbers it; 0 is empty hands. Owner only.
var net_weapon: int = 0

## Retained, not cleared: a player whose packet was lost keeps moving in a straight
## line rather than stopping dead. The controller says the same of its own command.
var last_move: GSFpsCommand = GSFpsCommand.new()

## Whether the trigger was down on the last input applied.
##
## [b]NOT retained across a lost packet, unlike the movement.[/b] A player whose input
## went missing should keep running in the direction they were going — stopping dead is
## worse than overshooting — but should not keep firing: a held trigger that survives a
## dropped packet is a weapon that empties itself during a hiccup, and on a server with
## lag compensation it is a shot fired at a moment nobody chose.
var last_attack: bool = false

## The view the last command named ([AirdriftNetCommand.view_lag_q], `view_back`, `view_span`) and the tick it was for: what the hull rewind moves the other players' hulls by. Retained across a lost packet like the movement; -1 is no view.
var last_view_q: int = -1
var last_view_back: int = -1
var last_view_span: int = 0
var last_view_tick: int = -1
var last_state_tick: int = -1


## A command onto the behaviour, for gs-sim's [code]GSSimNetPlayerWork[/code]: `[target, op, source, bits]`.
const INPUTS: Array[Array] = [
	["last_move", "copy", "move"],
	["last_attack", "copy", "attack"],
	["last_view_q", "copy", "view_lag_q"],
	["last_view_back", "copy", "view_back"],
	["last_view_span", "copy", "view_span"],
	["last_view_tick", "copy", "tick"],
]

## One object for every behaviour, or null without the library.
static var _shared_work: RefCounted = _make_player_work()

## Both halves of a tick, a peer's command and the step, in gs-sim. The server and the predictor call it directly; the two
## methods below are for a script that calls or extends them.
var _work: RefCounted = _shared_work
var _seat_native: RefCounted = SeatWire.seat
var _seat_scale: Script = GSFpsNetSync


static func _make_player_work() -> RefCounted:
	var native: RefCounted = GSNativeHooks.make(&"GSSimAirdriftPlayerWork", "players do not tick")
	var work: RefCounted = GSNativeHooks.make(&"GSSimNetPlayerWork", "players take no input and do not tick")

	if native == null or work == null or SeatWire.seat == null:
		return null

	work.setup(INPUTS, [], &"simulate_tick", false, false, false)
	native.seats(SeatWire.seat, GSWeaponCommand)
	work.input_by(native, &"after_input", false)
	work.step_by(native, &"simulate", GSFpsNetSync)

	return work

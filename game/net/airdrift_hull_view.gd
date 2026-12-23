extends GSPlayerHullView

const AirdriftNetCommand := preload("airdrift_net_command.gd")

## Where every other player stood on a mover's screen, as GameSpice Player Controller's hull view answers it, for this game's
## bridge: a command names how far behind its tick the sender drew the others (`view_lag_q`) and the snapshot pair (`view_back`,
## `view_span`); the server answers from its ring of wire-snapped feet, the client from the interpolator's samples of the same ticks.

## A jump over this many metres between two samples is a teleport (a pit, a respawn), not movement: the hull stays where it is rather than sliding across the map.
const TELEPORT_CUT := 10.0

var _game: Object = null
var _bridge: Object = null
var _wire_var: Object = null
var _grid_named := false


func _init(game: Object, bridge: Object, server: bool) -> void:
	super()
	_game = game
	_bridge = bridge
	is_server = server
	teleport_cut = TELEPORT_CUT
	snap_fn = _to_wire
	view_fn = _view_of
	client_fn = _drawn_feet


static func session_of(id: Variant) -> int:
	return String(id).trim_prefix("u").to_int()


## `[lag_q, command_tick, back, span]` from [param mover]'s last command, or null for a player with no netcode.
func _view_of(mover: Variant) -> Variant:
	var behaviour: Object = _bridge.call(&"behaviour_for", session_of(mover))  # perf-lint: allow dynamic_call the bridge and its behaviours preload this script
	if behaviour == null:
		return null
	return [int(behaviour.last_view_q), int(behaviour.last_view_tick), int(behaviour.last_view_back), int(behaviour.last_view_span)]  # perf-lint: allow alloc the answer view_fn gives


## Client: [param other]'s feet as the interpolator draws them at [param render], between the pair named or the two samples around it.
func _drawn_feet(other: Variant, older: int, span: int, render: float) -> Variant:
	var theirs: Object = _bridge.call(&"behaviour_for", session_of(other))  # perf-lint: allow dynamic_call the bridge and its behaviours preload this script
	var net: Object = _bridge.net
	if theirs == null or theirs.identity == null or net == null or net.interpolator == null:
		return null
	var id: int = theirs.identity.net_id
	if older >= 0:
		return net.interpolator.value_between(id, &"net_position", older, older + span, render, TELEPORT_CUT)
	return net.interpolator.value_at(id, &"net_position", render, TELEPORT_CUT)


## Sets the lag and bracket on [param command] for [param tick] as this client draws the others now. Leaves none when the interpolator is not running yet.
func fill(command: AirdriftNetCommand, tick: int) -> void:
	command.view_lag_q = -1
	command.view_back = -1
	command.view_span = 0
	var net: Object = _bridge.net
	if net == null or net.interpolator == null or not net.clock.is_synced():
		return
	var drawn: float = float(net.clock.received_tick()) + clampf(net.clock.render_alpha(), -1.0, 2.0) + net.clock.receive_slip() - net.interpolator.delay_ticks()
	var q := clampi(roundi((float(tick) - drawn) * 4.0), 0, AirdriftNetCommand.MAX_VIEW_LAG_Q)
	command.view_lag_q = q
	var pair: Vector2i = net.interpolator.bracket_at(float(tick) - float(q) * 0.25)
	if pair.x >= 0 and tick - pair.x < (1 << AirdriftNetCommand.VIEW_BACK_BITS) and pair.y - pair.x < (1 << AirdriftNetCommand.VIEW_SPAN_BITS):
		command.view_back = tick - pair.x
		command.view_span = pair.y - pair.x


## Tells gs-sim the wire's grid once a player is replicated, so its ring and hulls are snapped without a call per hull. Call before
## [method record]; another kind of position keeps [method _to_wire].
func name_grid() -> void:
	if _grid_named:
		return
	_to_wire(Vector3.ZERO)
	if _wire_var == null:
		return
	_grid_named = true
	var config: GSNetConfig = _bridge.net.config
	if int(_wire_var.type) == GSNetVar.Type.VECTOR3_POSITION and config != null:
		set_wire_grid(-config.world_extent, config.world_extent, config.position_bits())


## [param feet] as the wire carries them; as given until a player is replicated.
func _to_wire(feet: Vector3) -> Vector3:
	if _wire_var == null and _game != null and _bridge != null:
		for id: Variant in _game.players:
			var behaviour: Object = _bridge.call(&"behaviour_for", session_of(id))  # perf-lint: allow dynamic_call the bridge and its behaviours preload this script
			if behaviour != null:
				_wire_var = behaviour.call(&"find_var", &"net_position")  # perf-lint: allow dynamic_call the bridge and its behaviours preload this script
				if _wire_var != null:
					break
	return _wire_var.wire_value(feet) if _wire_var != null else feet

extends GSPlayerHullView

const AirdriftNetCommand := preload("airdrift_net_command.gd")

## Where every other player stood on a mover's screen, as GameSpice Player Controller's hull view answers it, for this game's
## bridge: a command names how far behind its tick the sender drew the others (`view_lag_q`) and the snapshot pair (`view_back`,
## `view_span`); the server answers from its ring of wire-snapped feet, the client from the interpolator's samples of the same ticks.
## Both reads are gs-sim's (`airdrift_port/hulls.rs`), off the bridge's behaviours, so `view_fn` and `client_fn` stay unset.

## A jump over this many metres between two samples is a teleport (a pit, a respawn), not movement: the hull stays where it is rather than sliding across the map.
const TELEPORT_CUT := 10.0

var _game: Object = null
var _bridge: Object = null
var _wire_var: Object = null
var _grid_named := false


func _init(game: Object, bridge: Object, server: bool) -> void:
	_game = game
	_bridge = bridge
	is_server = server
	teleport_cut = TELEPORT_CUT
	snap_fn = _to_wire


## Sets the lag and bracket on [param command] for [param tick] as this client draws the others now. Leaves none when the interpolator is not running yet.
func fill(command: AirdriftNetCommand, tick: int) -> void:
	_bridge.fill_view(command, tick)


## Tells gs-sim the wire's grid once a player is replicated, so its ring and hulls are snapped without a call per hull. Call before
## [method record]; another kind of position keeps [method _to_wire].
func name_grid() -> void:
	if _grid_named:
		return
	_find_wire()
	if _wire_var == null:
		return
	_grid_named = true
	var config: GSNetConfig = _bridge.net.config
	if int(_wire_var.type) == GSNetVar.Type.VECTOR3_POSITION and config != null:
		set_wire_grid(-config.world_extent, config.world_extent, config.position_bits())


## [param feet] as the wire carries them; as given until a player is replicated.
# hot-script: rules only until the first player is replicated: gs-sim snaps on the grid [method name_grid] names.
func _to_wire(feet: Vector3) -> Vector3:
	return _wire_var.wire_value(feet) if _wire_var != null else feet


## The replicated position of any player here, whose grid every other shares.
# hot-script: rules asked by name_grid until a player is replicated, then never. Per-tick work here: WRITE IT IN RUST.
func _find_wire() -> void:
	if _wire_var == null and _game != null and _bridge != null:
		for id: Variant in _game.players:
			var behaviour: Object = _bridge.call(&"behaviour_for", String(id).trim_prefix("u").to_int())  # perf-lint: allow dynamic_call the bridge and its behaviours preload this script
			if behaviour != null:
				_wire_var = behaviour.call(&"find_var", &"net_position")  # perf-lint: allow dynamic_call the bridge and its behaviours preload this script
				if _wire_var != null:
					break

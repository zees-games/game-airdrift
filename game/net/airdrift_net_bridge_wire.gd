extends "airdrift_net_bridge_state.gd"

# --- Membership (server) ---------------------------------------------------

static func _player_key(session_id: int) -> StringName:
	return StringName("u%d" % session_id)


static func session_of(id: StringName) -> int:
	return String(id).trim_prefix("u").to_int()


# --- The authoritative tick ------------------------------------------------

## One server tick, replacing the game's own loop.
## Hunters this server replicates: instance id -> their [AirdriftNpcNet]. Server side.
var _hunter_nets: Dictionary = {}

## Hunters this client draws: net id -> their [AirdriftNpcNet]. Client side.
var _hunter_mirrors: Dictionary = {}

## The spawner whose signals this is connected to. `sv_hunters` builds and a map change
## rebuilds the hunters, so it is checked every tick rather than connected once.
var _watched_spawner: GSNpcSpawner = null

var _hunter_world: Node3D = null


# --- The client tick -------------------------------------------------------

## Whether the local player is holding the trigger this tick.
##
## Set by the client each frame and read once, when the input packet is built: `client_tick`
## may run two or three times for one frame, so the trigger is not a parameter.
var attack_wanted: bool = false


## Client: what the loading cover says, or empty when there is nothing to cover.
func transit_text() -> String:
	if not in_transit():
		return ""

	var id := _server_map

	if id == &"" and map_client != null and map_client.announced != null:
		id = map_client.announced.id

	if id == &"":
		return "Joining…"

	var name := String(id)
	var def := game.maps.catalogue.get_map(id) if game.maps.catalogue != null else null
	if def == null and map_client != null and map_client.announced != null \
			and map_client.announced.id == id:
		def = map_client.announced
	if def != null:
		name = def.label()

	if map_fetch_fraction > 0.0 and map_fetch_fraction < 1.0:
		return "Loading %s… %d%%" % [name, int(map_fetch_fraction * 100.0)]

	return "Loading %s…" % name


# --- Server: what a joining peer is told ------------------------------------

var _watched_spectate: GSSpectatorManager = null

## What each player was last told about who is watching them: target key -> names.
var _sent_spectators: Dictionary = {}


## How many hunters this end replicates or draws.
func hunter_count() -> int:
	return _hunter_nets.size() if net != null and net.is_server else _hunter_mirrors.size()



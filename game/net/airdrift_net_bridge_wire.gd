extends "airdrift_net_bridge_state.gd"

# --- Membership (server) ---------------------------------------------------

## A player the game made itself — its ghost — becomes a bot: an entity with no
## peer, replicated to everybody, as a bot on any server is.
func _on_player_added(player: AirdriftPlayer) -> void:
	if _adding or player == null or net == null or not net.is_server:
		return
	var session_id := session_of(player.player_id)
	if _behaviours.has(session_id):
		return
	var identity := _build_entity(player, 0)
	var registered := net.registry.register(identity, 0, net.clock.tick, net.config)
	if not registered.ok:
		GSLog.warn(CHANNEL, "could not replicate a game-made player", {"error": str(registered.error)})
		return
	_broadcast(AirdriftEvents.Kind.JOIN, _join_body(session_id))
	roster_changed.emit(session_id)


func _on_player_removed(id: StringName) -> void:
	if killview != null:
		killview.forget(id)
	var session_id := session_of(id)
	if _behaviours.has(session_id):
		# The game removed it itself; the entity and the LEAVE are still ours.
		_release_entity(session_id)
		_broadcast(AirdriftEvents.Kind.LEAVE, AirdriftEvents.write_player(session_id))
		roster_changed.emit(session_id)


static func _player_key(session_id: int) -> StringName:
	return StringName("u%d" % session_id)


static func session_of(id: StringName) -> int:
	return String(id).trim_prefix("u").to_int()


## Redresses a player from the server side — gs-platform's wardrobe change — and
## tells everybody. The same path a client's own AVATAR request takes.
func dress(session_id: int, avatar: GSAvatar) -> bool:
	var player: AirdriftPlayer = game.players.get(_player_key(session_id)) if game != null else null
	if player == null or avatar == null:
		return false
	if not player.rig.dress(avatar, game.avatar_schema, game.avatar_catalogue).ok:
		return false
	_broadcast(AirdriftEvents.Kind.JOIN, _join_body(session_id))
	return true


func behaviour_for(session_id: int) -> AirdriftPlayerNet:
	return _behaviours.get(session_id)


func peer_for_player(session_id: int) -> int:
	return int(_peer_of_player.get(session_id, 0))


func player_for_peer(peer_id: int) -> int:
	return int(_player_of_peer.get(peer_id, 0))


func local_player() -> AirdriftPlayer:
	return game.players.get(_player_key(local_player_id)) if game != null else null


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


## A client's copy of a hunter: its scene, no brain, moved by its net behaviour.
func _mirror_hunter(info: Dictionary) -> void:
	var net_id := int(info["net_id"])

	if _hunter_mirrors.has(net_id) or net == null:
		return

	var def := AirdriftHunters.catalogue().get_npc(info["kind_id"])

	if def == null:
		GSLog.debug(CHANNEL, "a hunter this build does not have", {"id": str(info["kind_id"])})
		return

	var scene: Variant = load(def.scene_path) if ResourceLoader.exists(def.scene_path) else null

	if not (scene is PackedScene):
		GSLog.warn(CHANNEL, "a hunter's scene would not load", {"path": def.scene_path})
		return

	var body := (scene as PackedScene).instantiate() as Node3D

	if body == null:
		return

	# A mirror must not simulate: a CharacterBody3D left alone sits still, a RigidBody3D
	# would fall under the client's own physics between snapshots.
	if body is RigidBody3D:
		(body as RigidBody3D).freeze = true

	if _hunter_world == null or not is_instance_valid(_hunter_world):
		_hunter_world = Node3D.new()
		_hunter_world.name = "HunterMirrors"
		game.add_child(_hunter_world)

	_hunter_world.add_child(body)
	body.global_position = info["position"]

	var behaviour := AirdriftNpcNet.new()
	behaviour.name = "Net"
	behaviour.body = body
	body.add_child(behaviour)

	var identity := GSNetIdentity.new()
	identity.name = "Identity"
	identity.owner_peer_id = 0
	identity.authority = GSNetIdentity.Authority.SERVER
	body.add_child(identity)

	var registered := net.registry.register(identity, net_id, net.clock.tick, net.config)

	if not registered.ok:
		GSLog.warn(CHANNEL, "could not mirror a hunter", {"error": str(registered.error)})
		body.queue_free()
		return

	_hunter_mirrors[net_id] = behaviour


func _drop_hunter_mirror(net_id: int) -> void:
	var behaviour: AirdriftNpcNet = _hunter_mirrors.get(net_id)
	_hunter_mirrors.erase(net_id)

	if behaviour == null:
		return

	if net != null:
		net.registry.unregister(net_id)

	if behaviour.body != null and is_instance_valid(behaviour.body):
		behaviour.body.queue_free()


## How many hunters this end replicates or draws.
func hunter_count() -> int:
	return _hunter_nets.size() if net != null and net.is_server else _hunter_mirrors.size()



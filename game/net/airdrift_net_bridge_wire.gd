extends "airdrift_net_bridge_state.gd"

# --- Wiring ----------------------------------------------------------------

## To the one who fired: their marker and number are drawn from this, never predicted.
func _on_hit_landed(by: StringName, victim: int, amount: float, point: Vector3, killed: bool, headshot: bool) -> void:
	var peer_id := peer_for_player(session_of(by))
	if peer_id > 0:
		_tell(peer_id, AirdriftEvents.Kind.HIT, AirdriftEvents.write_hit(victim, amount, point, killed, headshot))


## To everybody: [param id] died, and how the body falls ([member AirdriftPlayer.death], the
## server's pick). Server side; from [signal AirdriftCombat.player_killed].
func broadcast_death(id: StringName) -> void:
	var victim: AirdriftPlayer = game.players.get(id)
	if victim != null:
		_broadcast(AirdriftEvents.Kind.DEATH, AirdriftEvents.write_death(session_of(id), victim.death))


## To everybody: [param id]'s weapon went off at [param at]. Server side.
func broadcast_shot(id: StringName, weapon: StringName, at: Vector3) -> void:
	_broadcast(AirdriftEvents.Kind.SHOT, AirdriftEvents.write_shot(session_of(id), String(weapon), at))


## To everybody: a kill, for the final killcam. Server side.
func broadcast_kill(entry: GSKillFeed.Entry) -> void:
	var killer := game.combat.player_id_for(entry.killer_key.to_int()) if entry.killer_key != "" else &""
	_broadcast(AirdriftEvents.Kind.KILL, AirdriftEvents.write_kill(
		session_of(killer) if killer != &"" else 0,
		session_of(game.combat.player_id_for(entry.victim_key.to_int())),
		String(entry.cause), entry.headshot))


## To everybody: the deathmatch is over. Server side; from [signal GSMatch.match_ended].
func broadcast_match_end() -> void:
	_broadcast(AirdriftEvents.Kind.MATCH_END, AirdriftEvents.write_match_end(
		game.config.killcam_seconds, game.combat.podium_rows()))


## To everybody: [param id] is alive again. Server side; from [signal AirdriftCombat.player_respawned].
func broadcast_alive(id: StringName) -> void:
	_broadcast(AirdriftEvents.Kind.ALIVE, AirdriftEvents.write_player(session_of(id)))


func _style_index(id: StringName) -> int:
	return maxi(_style_ids.find(id), 0)


func _style_id(index: int) -> StringName:
	return _style_ids[index] if index >= 0 and index < _style_ids.size() else &"normal"


# --- Transport -------------------------------------------------------------

## The map vote's cue or countdown second, to every ready peer. Server side.
func broadcast_vote(cue: StringName, seconds_left: int, runoff: bool) -> void:
	_broadcast(AirdriftEvents.Kind.VOTE, AirdriftEvents.write_vote(String(cue), seconds_left, runoff))


## The vote's clock, to every ready peer. Server side.
func broadcast_clock(state: Dictionary) -> void:
	_broadcast(AirdriftEvents.Kind.CLOCK, AirdriftEvents.write_clock(state))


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


func _build_entity(player: AirdriftPlayer, peer_id: int) -> GSNetIdentity:
	# The behaviour is added BEFORE the identity: GSNetIdentity collects behaviours
	# in _ready by walking the subtree, and one added afterwards would never be found.
	var behaviour := AirdriftPlayerNet.new()
	behaviour.name = "Net"
	behaviour.player = player
	behaviour.bridge = self
	player.add_child(behaviour)

	var identity := GSNetIdentity.new()
	identity.name = "Identity"
	identity.owner_peer_id = peer_id
	# SHARED: the server corrects, the owner predicts. SERVER would put a player's
	# own movement a round trip behind their keys.
	identity.authority = GSNetIdentity.Authority.SHARED
	identity.always_relevant = true
	player.add_child(identity)

	_behaviours[session_of(player.player_id)] = behaviour
	return identity


func _release_entity(session_id: int) -> void:
	# Untyped first: assigning a freed node to a typed variable is a script error, and the
	# behaviour is freed with the world when a game change gets here before the module unloads.
	var held: Variant = _behaviours.get(session_id)
	_behaviours.erase(session_id)
	if held == null or not is_instance_valid(held):
		return
	var behaviour := held as AirdriftPlayerNet
	if behaviour != null and behaviour.identity != null and is_instance_valid(behaviour.identity) and net != null:
		net.registry.unregister(behaviour.identity.net_id)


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


## Follows the game's spectator manager. Server side, every tick, for the hunters' reason:
## the game builds it, and may build it again.
func _watch_spectate() -> void:
	if net == null or not net.is_server or game == null:
		return
	var manager: GSSpectatorManager = game.spectate.manager if game.spectate != null else null
	if manager == _watched_spectate:
		return
	if _watched_spectate != null and is_instance_valid(_watched_spectate):
		if _watched_spectate.view_changed.is_connected(_on_view_changed):
			_watched_spectate.view_changed.disconnect(_on_view_changed)
		if _watched_spectate.retargeted.is_connected(_on_retargeted):
			_watched_spectate.retargeted.disconnect(_on_retargeted)
	_watched_spectate = manager
	_sent_spectators.clear()
	if manager != null:
		manager.view_changed.connect(_on_view_changed)
		manager.retargeted.connect(_on_retargeted)


func _on_view_changed(key: String, mode: int, target: String) -> void:
	# Nobody left to watch is not a camera worth keeping: a spectator parked on an empty
	# fixed view has a frozen screen and no idea why. They are put back in their own view.
	# A free camera has no target by design, so it is the one exception.
	if target == "" and mode != GSSpectatorView.Mode.NONE \
			and mode != GSSpectatorView.Mode.ROAMING and _watched_spectate != null:
		_watched_spectate.stop(key)
		return
	var peer := peer_for_player(session_of(StringName(key)))
	if peer > 0 and _ready_peers.has(peer):
		_tell(peer, AirdriftEvents.Kind.SPECTATE, AirdriftEvents.write_spectate(target, mode, _name_of(target)))
	_send_spectator_lists()


func _on_retargeted(key: String, _from: String, to: String, _reason: StringName) -> void:
	var v := _watched_spectate.view(key) if _watched_spectate != null else null
	_on_view_changed(key, int(v.mode) if v != null else GSSpectatorView.Mode.NONE, to)


func _name_of(key: String) -> String:
	if key == "" or game == null:
		return ""
	var player: AirdriftPlayer = game.players.get(StringName(key))
	return player.display_name if player != null else key


## The names of everybody watching [param target], sorted, so two calls compare equal.
func spectators_of(target: String) -> PackedStringArray:
	var out := PackedStringArray()
	if _watched_spectate == null or target == "":
		return out
	for viewer in _watched_spectate.viewers():
		if _watched_spectate.view(viewer).target == target:
			out.append(_name_of(viewer))
	out.sort()
	return out


## Tells every player whose list of spectators changed, and everybody watching them. With
## [param force], tells everybody listed whatever it was — `sv_spec_list` changing.
##
## [b]Gated on the server, not only hidden on the client.[/b] `sv_spec_list 0` is an
## operator saying spectating is anonymous here, and a list the client merely chose not to
## draw would still be on the wire for anybody who wanted to read it.
func _send_spectator_lists(force: bool = false) -> void:
	if net == null or not net.is_server or game == null or _watched_spectate == null:
		return
	var now := {}
	if game.config.spectator_list:
		for viewer in _watched_spectate.viewers():
			var target := _watched_spectate.view(viewer).target
			if target != "" and not now.has(target):
				now[target] = spectators_of(target)

	var targets := {}
	for t: Variant in now:
		targets[t] = true
	for t: Variant in _sent_spectators:
		targets[t] = true

	for t: Variant in targets:
		var names: PackedStringArray = now.get(t, PackedStringArray())
		if not force and _sent_spectators.has(t) and _sent_spectators[t] == names:
			continue
		var body := AirdriftEvents.write_spectators(str(t), names)
		var told := {}
		var own := peer_for_player(session_of(StringName(str(t))))
		if own > 0 and _ready_peers.has(own):
			_tell(own, AirdriftEvents.Kind.SPECTATORS, body)
			told[own] = true
		for viewer in _watched_spectate.viewers():
			if _watched_spectate.view(viewer).target != str(t):
				continue
			var peer := peer_for_player(session_of(StringName(viewer)))
			if peer > 0 and _ready_peers.has(peer) and not told.has(peer):
				_tell(peer, AirdriftEvents.Kind.SPECTATORS, body)
				told[peer] = true

	_sent_spectators = now


## `sv_spec_list` changed: everybody's list again, empty if it went off.
func broadcast_spectators() -> void:
	_send_spectator_lists(true)


# --- Hunters -------------------------------------------------------------------

## Follows whichever hunters the game has. Server side. Every tick, because `sv_hunters`
## and a map change both build or drop them.
func _watch_hunters() -> void:
	if net == null or not net.is_server or game == null:
		return

	var spawner: GSNpcSpawner = game.hunters.spawner if game.hunters != null else null

	if spawner == _watched_spawner:
		return

	if _watched_spawner != null and is_instance_valid(_watched_spawner):
		if _watched_spawner.spawned.is_connected(_on_hunter_spawned):
			_watched_spawner.spawned.disconnect(_on_hunter_spawned)
		if _watched_spawner.removed.is_connected(_on_hunter_removed):
			_watched_spawner.removed.disconnect(_on_hunter_removed)

	for instance_id in _hunter_nets.keys():
		_forget_hunter(int(instance_id))

	_watched_spawner = spawner

	if spawner == null:
		return

	spawner.spawned.connect(_on_hunter_spawned)
	spawner.removed.connect(_on_hunter_removed)

	for npc in spawner.all_npcs():
		_on_hunter_spawned(npc)


func _on_hunter_spawned(npc: GSNpcInstance) -> void:
	var body := npc.node as Node3D

	if body == null or net == null or _hunter_nets.has(npc.instance_id):
		return

	var behaviour := AirdriftNpcNet.new()
	behaviour.name = "Net"
	behaviour.npc = npc
	behaviour.body = body
	body.add_child(behaviour)

	var identity := GSNetIdentity.new()
	identity.name = "Identity"
	identity.owner_peer_id = 0
	identity.authority = GSNetIdentity.Authority.SERVER
	# Relevant to everybody: a hunter is a threat a runner must see coming, and an interest
	# radius would announce one and then never move it — FC's first version did exactly
	# that, a monster drawn frozen where it spawned.
	identity.always_relevant = true
	body.add_child(identity)

	var registered := net.registry.register(identity, 0, net.clock.tick, net.config)

	if not registered.ok:
		GSLog.warn(CHANNEL, "could not replicate a hunter", {"error": str(registered.error)})
		return

	_hunter_nets[npc.instance_id] = behaviour
	behaviour.pull()
	_broadcast(AirdriftEvents.Kind.NPC, AirdriftEvents.write_npc(identity.net_id, npc.def.id, body.global_position))


func _on_hunter_removed(npc: GSNpcInstance, _reason: StringName) -> void:
	_forget_hunter(npc.instance_id)


func _forget_hunter(instance_id: int) -> void:
	var behaviour: AirdriftNpcNet = _hunter_nets.get(instance_id)
	_hunter_nets.erase(instance_id)

	if behaviour == null or behaviour.identity == null or net == null:
		return

	var net_id: int = behaviour.identity.net_id
	net.registry.unregister(net_id)
	_broadcast(AirdriftEvents.Kind.NPC_GONE, AirdriftEvents.write_npc_gone(net_id))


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


func _join_body(session_id: int) -> PackedByteArray:
	var behaviour: AirdriftPlayerNet = _behaviours.get(session_id)
	if behaviour == null or behaviour.identity == null or behaviour.player == null:
		return PackedByteArray()

	var player := behaviour.player
	return AirdriftEvents.write_join(
		session_id, peer_for_player(session_id), behaviour.identity.net_id,
		player.display_name, player.rig.avatar,
		_style_index(player.timer_style.id if player.timer_style != null else &"normal"),
		player.timer.track if player.timer != null else 0
	)

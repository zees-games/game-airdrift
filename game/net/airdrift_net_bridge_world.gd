extends "airdrift_net_bridge_wire.gd"

func _connect_server() -> void:
	game.player_added.connect(_on_player_added)
	game.player_removed.connect(_on_player_removed)
	game.timers.player_started.connect(_on_run_started)
	game.timers.player_stopped.connect(_on_run_stopped)
	game.timers.player_staged.connect(_on_staged)
	game.run_filed.connect(_on_run_filed)
	game.standing_changed.connect(_on_standing_changed)
	game.stage_reference_changed.connect(_on_stage_reference_changed)
	game.announced.connect(_on_announced)
	game.movement_changed.connect(_on_movement_changed)
	game.map_ready.connect(_on_map_ready)
	killview = AirdriftKillView.new(game)
	# Built in the game's `_ready`, before any bridge, or never (no deathmatch and no
	# hunters), so connecting once here sees every combat layer this game will have.
	if game.combat != null:
		game.combat.hit_landed.connect(_on_hit_landed)
		game.combat.weapon_used.connect(broadcast_shot)
		# Every death, a hunter's included, and every return: before this nothing
		# connected player_killed, and a dead runner stood upright on every screen.
		game.combat.player_killed.connect(func(entry: GSKillFeed.Entry) -> void:
			broadcast_death(game.combat.player_id_for(entry.victim_key.to_int()))
			killview.note_kill(entry)
			broadcast_kill(entry))
		if game.combat.match_node != null:
			# Deferred: the last kill ends the match from inside its own report, before the
			# kill is broadcast, and the killcam needs the kill first.
			game.combat.match_node.match_ended.connect(
				func(_winner: int, _outcome: int) -> void: broadcast_match_end.call_deferred())
		game.combat.player_respawned.connect(broadcast_alive)


## What every client is told about its own screen. Server side.
##
## [b]The flashlight is the server's to allow and the client's to draw.[/b] It is a
## light on one machine's camera that nobody else sees, so nothing about it is simulated
## or replicated — but an operator running a dark map as a challenge, or a competition
## that wants everybody seeing the same thing, has to be able to say no, and a client
## cannot be trusted to have read the cvar from anywhere else.
func rules_body() -> Dictionary:
	return {
		"flashlight": game.config.flashlight if game != null else true,
		"thirdperson": game.config.allow_thirdperson if game != null else true,
		"commands": commands_fn.call() if commands_fn.is_valid() else [],
	}


## Tells every ready peer the rules again, after a cvar changed them.
## The new map is live on the server. Every player's style and track again, because a
## map change resets both on the server.
##
## [b]The map itself is NOT announced here any more[/b], and that line was the ad-hoc
## protocol: a map id broadcast from `map_ready`, which fires AFTER the server has already
## swapped, to clients that were never asked whether they had it. The change is now
## announced before it happens and loaded after everybody is ready; see "Map changes".
# --- Map changes -------------------------------------------------------------
#
# gs-map's protocol, carried over gs-net: announce -> (fetch) -> ready -> load, with
# the straggler timeout and the trust refusals as gs-map wrote them. The host sends a
# MAP event per peer; a peer answers with an Ask.MAP request. gs-map is transport-
# agnostic on purpose and names no gs-net class, so this is where the two meet.
#
# [b]What it replaced[/b] was a map id broadcast from `map_ready`: sent AFTER the server
# had already swapped, to clients that had never been asked whether they had the map,
# which resolved it against their own build and fetched nothing. A client that could not
# load it stayed on the old world while the server simulated it on the new one, and
# nothing on either end knew.
#
# [b]Nothing here works around gs-map any more.[/b] Running this for the first time
# found five things wrong in the addon, and this section carried a workaround for four of
# them: it answered a joiner's ready with a `load` itself, held a joiner mid-change back
# until the change settled, thinned progress to four a second, and fetched a delivered
# map by its own convention before gs-map saw the announce — then queued every map
# message behind that fetch, because a straggler's `load` overtook it. All of that is
# gs-map's now (see its docs/history.md, "What the first transport found"), and what is left
# is the one decision that IS this game's:
#
# - [b]The imported-map scene is a trusted template.[/b] Every imported map is ONE scene
#   in the build pointed at a manifest (see AirdriftMapCatalogue) — the mount constraint
#   forbids putting it in the pack — so the client lists that scene in
#   `trusted_template_scenes`, and gs-map then requires the manifest, not the scene, to
#   be inside `res://gs_cloud/<content>/<version>/`. A server marks a map it fetched
#   into a mount as that content (`AirdriftGame._mark_delivered`); the client fetches it from
#   ITS OWN content client and origin, verified against ITS keys. The host still says
#   only WHICH map; this client decides what it is made of.

## The game outlives this bridge — a module unloads and the game it drove stays in the
## scene — so the host half is taken back from it here, and the next `change_map` is this
## process's own again. A FREED host already reads as null on 4.7.2 (`dedicated`'s unload
## section was armed against this and did not fire); this is for a bridge removed from the
## tree without being freed, whose host would otherwise still be announcing changes to
## peers it can no longer hear.
func _exit_tree() -> void:
	if game != null and is_instance_valid(game) and game.hull_view != null:
		game.hull_view = null
	if game != null and is_instance_valid(game) and game.map_sync == map_host:
		game.map_sync = null


## Server and client: the half of the protocol this end needs.
func _build_map_sync() -> void:
	if net.is_server:
		map_host = GSMapSyncHost.new()
		map_host.name = "MapSync"
		map_host.session = game.maps
		map_host.sync_timeout_sec = game.config.map_sync_seconds
		map_host.send_fn = _send_map
		map_host.on_timeout_fn = _on_map_straggler
		add_child(map_host)
		game.map_sync = map_host
	else:
		map_client = GSMapSyncClient.new()
		map_client.name = "MapSync"
		map_client.session = game.maps
		map_client.send_fn = _send_map_reply
		# The one scene an imported map is. Its manifest is what has to be delivered.
		map_client.trusted_template_scenes = PackedStringArray([AirdriftMapCatalogue.IMPORTED_SCENE])
		map_client.template_path_keys = PackedStringArray(["manifest"])
		map_client.fetch_failed.connect(_on_map_fetch_failed)
		map_client.fetching.connect(func(_map: GSMapDef) -> void: map_fetch_fraction = 0.0)
		map_client.fetch_progress.connect(func(fraction: float) -> void:
			map_fetch_fraction = fraction
		)
		map_client.changed.connect(func(map: GSMapDef) -> void: map_loaded.emit(map))
		add_child(map_client)


## Server: a peer did not have the map in time, and the change went ahead without it.
##
## [b]Told, and not dropped.[/b] gs-map deliberately leaves this to the game, and this
## game's answer is that the server is authoritative: a straggler's inputs are simulated
## on the new map whatever its screen shows, so nothing it does there can reach a board.
## A straggler still downloading follows on its own — gs-map holds the `load` it was
## sent until the fetch lands. A client that REFUSED the map is the one that cannot follow,
## and it is the one that knows it, so it leaves (see [signal map_refused]); the server
## cannot tell the two apart, because a refusal is silent by gs-map's design.
func _on_map_straggler(peer_id: int) -> void:
	var session_id := player_for_peer(peer_id)
	var pending := String(map_host.describe().get("pending", "-")) if map_host != null else "-"
	GSLog.info(CHANNEL, "a client did not have the map in time; changing without it", {
		"peer": peer_id, "session": session_id, "map": pending,
	})
	_tell(peer_id, AirdriftEvents.Kind.NOTICE, AirdriftEvents.write_text(
		session_id, "The map changed before your client had it. You will follow when it arrives."
	))


## Client: gs-map refused the announce, could not fetch it, or could not load it.
##
## [b]WARN, not ERROR.[/b] A refusal is gs-map's trust rule doing its job, and the client
## leaving over it is the designed outcome rather than a failure of this code; an ERROR
## here would staple a backtrace to every refusal and read like a crash in the one log
## where somebody is looking for why a player left.
func _on_map_fetch_failed(map: GSMapDef, error: GSError) -> void:
	var id := map.id if map != null else _map_handling
	var why := error.message if error != null else "unknown"
	if error != null and error.detail != "":
		why = "%s (%s)" % [why, error.detail]
	# gs-map only knows the announce is unusable; the server's version says why, and what to do about it.
	if _map_unpublished:
		why = ("the server plays its own copy of %s, which is not published, so it cannot be downloaded. "
			+ "Ask its owner to publish the map, or for the same files") % id
	GSLog.warn(CHANNEL, "cannot follow the server to its map", {"map": String(id), "why": why})
	map_refused.emit(id, why)


# --- Client: asking ----------------------------------------------------------

func publish_avatar(avatar: GSAvatar) -> void:
	_ask(AirdriftEvents.Ask.AVATAR, AirdriftEvents.write_avatar(avatar))


## Takes [param host] as the server's zone editor and sends what it says to the peers it names.
func serve_zones(host: GSTimerZoneHost) -> void:
	zone_host = host
	host.send_fn = func(peer_id: int, bytes: PackedByteArray) -> void:  # hot-script: hook callback for events, setup or a script override, not on a traced tick path. Per-tick work here: WRITE IT IN RUST.
		_tell(peer_id, AirdriftEvents.Kind.ZONES, bytes)
	host.replied.connect(func(peer_id: int, text: String, _ok: bool) -> void:
		_tell(peer_id, AirdriftEvents.Kind.NOTICE, AirdriftEvents.write_text(player_for_peer(peer_id), text)))


# --- Server: answering ------------------------------------------------------

## A click while spectating, or the first one. The answer is a SPECTATE event (from the
## manager's own signal, so a chat `!spec` and a click are told the same way), or a
## NOTICE saying why not.
## The M screen's two questions. Refused unless the session may change the map, checked
## here and not on the client, because a client can send anything.
func _on_maps_asked(peer_id: int, session_id: int, id: String) -> void:
	if not (may_change_map_fn.is_valid() and bool(may_change_map_fn.call(session_id))):
		_tell(peer_id, AirdriftEvents.Kind.NOTICE, AirdriftEvents.write_text(session_id,
			"Changing the map needs the changemap flag. !rtv asks for a vote."))
		return
	if id.is_empty():
		_tell(peer_id, AirdriftEvents.Kind.MAPS, AirdriftEvents.write_maps(game.map_rows()))
		return
	if game.maps.catalogue == null or not game.maps.catalogue.has(StringName(id)):
		_tell(peer_id, AirdriftEvents.Kind.NOTICE, AirdriftEvents.write_text(session_id, "No map called %s." % id))
		return
	GSLog.info(CHANNEL, "a map change from the map list", {"by": session_id, "map": id})
	var changed: GSResult = await game.change_map(StringName(id))
	if not changed.ok:
		_tell(peer_id, AirdriftEvents.Kind.NOTICE, AirdriftEvents.write_text(session_id, changed.error.message))



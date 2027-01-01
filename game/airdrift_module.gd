extends "airdrift_module_cvars.gd"

## Every console name the game registers starts with [constant NAME_PREFIX]; [constant OLD_NAME_PREFIX] is
## the old Airdrift name of each, still answered ([method _add_old_names]) so a server cfg, an admin's
## habit, a bind and a client older than the rename keep working. Listings and help show the new names.
const NAME_PREFIX := "airdrift_"
const OLD_NAME_PREFIX := "g2g_"
const AirdriftMapEdit := preload("airdrift_map_edit.gd")
const _Points := preload("airdrift_points.gd")

var points: _Points = null

## The cvar aliases [method _add_old_names] set; the console is not the module's, so unload takes them back.
var _old_cvar_names: PackedStringArray = PackedStringArray()

func _module_load() -> GSResult:
	game = GSRegistry.get_node_service(AirdriftGame.SERVICE) as AirdriftGame
	if game == null:
		return GSResult.fail(GSError.CODE_STATE, "No AirdriftGame is registered.")

	if _module_clock.get_parent() == null:
		add_child(_module_clock)
	var wb_made := _make_workbench()
	if not wb_made.ok:
		return wb_made
	var netted := _build_netcode()
	if not netted.ok:
		return netted

	_bind_movement_cvars()
	_bind_rule_cvars()
	# GameSpice Game's switches for the addons' native fast paths (motor_native*, ragdoll_native, net_pack_native).
	var _native := GSGameNativeCvars.register(add_cvar)
	_add_course_commands()
	_bind_map_cvars()
	_add_chat_commands()
	_bind_mode_cvars()
	var configured := _bind_config()
	if not configured.ok:
		return configured

	server.client_disconnected.connect(_on_client_disconnected)

	# The Tab board: gs-server sends every client holding it the names, pings and time
	# connected; these are this game's columns for each, the style, the best time on this
	# map and its rank, from what the game already worked out for the HUD. Asked rather
	# than assumed: a pack runs on whatever gs-server the host has, and one from before
	# the roster has neither property.
	if "scoreboard_fields" in server:
		if game.tab_board != null:
			server.set(&"scoreboard_fields", Callable(game.tab_board, &"row").bind(game))
		server.set(&"scoreboard_extra", func() -> Dictionary:
			if game == null or not is_instance_valid(game) or game.maps == null or game.maps.current == null:
				return {}
			return {"header": {"": "Time left %s" % game.time_left_text()}})
	hook_post("client_spawn", _on_client_spawn)
	hook_post("player_avatar_changed", _on_avatar_changed)
	add_command("airdrift_net", func(ctx: GSCmdContext) -> void: ctx.reply_lines(net.describe_lines()), "Netcode state", "")
	_register_games()

	# What a server browser sees. Registered through the module so it goes away with
	# it; a provider left behind is called with `self` pointing at a freed object.
	var query := AirdriftQuery.new()
	query.game = game
	query.bridge = bridge
	var provided := add_query_provider(query)
	if not provided.ok:
		GSLog.info(CHANNEL, "no query provider", {"why": provided.error.message})

	game.maps.changed.connect(_report_map)
	_report_map(game.maps.current)

	# Everything below runs the server rather than the game; each logs and continues rather than refusing to load, because
	# a module that would not load over an unreadable punishment file takes the game down over a permissions mistake.
	var identified: GSResult = await _build_identity()
	GSLog.result(CHANNEL, "the identity layer", identified)

	var serviced: GSResult = await _build_services()
	GSLog.result(CHANNEL, "chat, voice and moderation", serviced)

	# Again, now that the identity and services layers have had the chance to register a backbone client.
	_bind_stats_report()
	game._bind_board_reporter()
	points = _Points.new()
	points.attach(self)

	var voted := _build_vote()
	GSLog.result(CHANNEL, "the vote", voted)

	# A headless server restarts itself for a new version of a delivered pack; GSGameModule's games get this from their base.
	var _updater := GSGameModule.start_auto_update(server)
	_add_server_commands()
	_add_old_names()
	log_info("Airdrift loaded", {"autobhop": game.config.auto_bhop, "tick_rate": game.tick_rate})
	return GSResult.success(null)


func _module_unload() -> void:
	_remove_old_names()
	if points != null:
		points.release()
		points = null
	if game != null and game.progress != null and GSRegistry.get_service(GSGameStatsFeed.SERVICE) == game.progress.stats:
		GSRegistry.unregister_instance(GSGameStatsFeed.SERVICE, game.progress.stats)
	# The link and the runtime hold each other through broadcast.
	if profile_link != null:
		profile_link.release()
		profile_link = null
	if map_config != null:
		map_config.restore()
	if server != null and server.client_disconnected.is_connected(_on_client_disconnected):
		server.client_disconnected.disconnect(_on_client_disconnected)
	# The server outlives this game; a column hook left behind would be called on the next.
	if server != null and "scoreboard_fields" in server:
		server.set(&"scoreboard_fields", Callable())
		server.set(&"scoreboard_extra", Callable())
	if bridge != null and is_instance_valid(bridge):
		for userid in _joined.keys():
			bridge.remove_peer(bridge.peer_for_player(int(userid)))
	if game != null and is_instance_valid(game):
		if game.bots != null:
			for id: StringName in (game.bots.get("ids") as Array).duplicate():
				game.bots.call("remove_bot", id)
		for id in game.players.keys():
			game.remove_player(id)
		game.external_tick = false
		if game.maps.changed.is_connected(_report_map):
			game.maps.changed.disconnect(_report_map)
	if net != null and is_instance_valid(net):
		net.stop()
	# [b]The platform module goes with the identity that loaded it[/b], as gs-game's does: it holds the hub AirdriftIdentity
	# registered, which a game change frees. Left loaded, the next game found "platform" already there and kept asking
	# Airdrift's freed hub (signal 11 on the next spawn).
	if _loaded_platform and server != null and server.modules != null \
			and server.modules.has_module("platform"):
		server.modules.unload_module("platform")
	_loaded_platform = false
	_painters.clear()
	_joined.clear()


## The old name of each `airdrift_*` command becomes a hidden copy of it (the same handler, permission,
## chat and RCON gates, usage and completer, so quoted arguments survive and `cmdlist` stays clean), removed
## with the module like the command. The old name of each `airdrift_*` cvar becomes a console alias, so
## `<old>_respawn_delay 3` sets the new cvar; an alias joins its arguments with spaces, so a value with a
## space in it needs the new name. A name something else already holds is left alone.
func _add_old_names() -> void:
	if console == null:
		return
	for command_name: String in _registered_commands.duplicate():
		if not command_name.begins_with(NAME_PREFIX):
			continue
		var old_name := OLD_NAME_PREFIX + command_name.substr(NAME_PREFIX.length())
		var current: GSConCommand = console.find_command(command_name)
		if current == null or console.has_name(old_name):
			continue
		var copy := add_command(old_name, current.handler, "Old name of %s." % command_name, current.permission)
		if copy == null:
			continue
		copy.usage = current.usage
		copy.min_args = current.min_args
		copy.max_args = current.max_args
		copy.rcon_allowed = current.rcon_allowed
		copy.chat_policy = current.chat_policy
		copy.completer = current.completer
		copy.hidden = true
	for cvar_name: String in _registered_cvars:
		if not cvar_name.begins_with(NAME_PREFIX):
			continue
		var old_name := OLD_NAME_PREFIX + cvar_name.substr(NAME_PREFIX.length())
		if console.has_name(old_name):
			continue
		console.set_alias(old_name, cvar_name)
		_old_cvar_names.append(old_name)


func _remove_old_names() -> void:
	if console != null:
		for old_name: String in _old_cvar_names:
			console.remove_alias(old_name)
	_old_cvar_names.clear()


## The manager and the bridge. The module drives the tick, because the game's tick
## has to happen INSIDE gs-net's — between applying inputs and building the snapshot.
func _build_netcode() -> GSResult:
	net = GSNetManager.new()
	net.name = "Net"
	net.is_server = true
	net.local_peer_id = 1
	net.auto_tick = false
	net.config_file = ""

	var config := GSNetConfig.new()
	config.tick_rate = game.tick_rate
	config.snapshot_rate = AirdriftGame.snapshot_rate_for(game.tick_rate)
	config.enable_prediction = true
	config.enable_lag_compensation = false
	config.max_entities_per_snapshot = 0
	config.stagger_snapshots = game.config.stagger_snapshots
	# A surf map is kilometres long in metres. The extent bounds position quantisation.
	config.world_extent = 512.0
	net.config = config
	add_child(net)

	var ready_result := net.setup()
	if not ready_result.ok:
		return ready_result.wrap("The netcode could not start")
	# net_skip_idle and net_visibility, the switches gs-game's own games get from GSGameNetcode (gs-game 52; by name, so an older host still parses this).
	if GSAddonApi.build_level("gs_game") >= 52:
		load("res://addons/gs_game/net/gs_game_relevance.gd").call(&"bind_toggles", console, net)

	bridge = AirdriftNetBridge.new()
	bridge.name = "Bridge"
	add_child(bridge)

	var attached := bridge.attach(game, net, server)
	if not attached.ok:
		return attached

	bridge.commands_fn = chat_commands
	# The older client's map list (its own wire, before gs-menu's map menu) asks the map
	# menu's own question, so the two can never disagree: staff by the owner's
	# `sv_map_menu_flag`, the host's own player, or the only human here under
	# `sv_map_menu_alone`. Fails closed: with no map menu (a gs-vote older than it) only
	# `changemap` changes the map. Until 2026-10-14 this read an empty flag as "anybody".
	bridge.may_change_map_fn = func(session_id: int) -> bool:
		var session := server.session_by_userid(session_id)
		if session == null:
			return false
		# Level 7 is the map menu that fails closed and counts humans; an older one read an
		# empty flag as "anybody", so on a host still on it this answers `changemap` alone.
		var menu_half: Variant = vote.commands.get(&"map_menu") if vote != null and vote.commands != null else null
		if menu_half is Object and GSAddonApi.build_level("gs_vote") >= 7:
			var ctx: GSCmdContext = session.make_context("mapmenu", PackedStringArray(), GSCmdContext.Source.CHAT)
			return bool((menu_half as Object).call(&"may_change", ctx))
		return GSAdminFlags.granted(session.permissions, GSAdminFlags.CHANGEMAP)

	_serve_zones()

	# Avatar actions: the relay, and the loadouts the join/leave handlers below tell.
	var avatar := GSGameAvatarActionRelay.serve(net, self, server)
	if not avatar.ok:
		log_warn("avatar actions not served", {"why": avatar.error.message})

	# The remote workbench's frame, inert until sv_workbench_remote is 1; and the profile rows, so an admin's edit reaches every client.
	var bench := GSGameWorkbenchRemote.serve(net)
	if not bench.ok:
		log_warn("remote workbench not served", {"why": bench.error.message})
	if _wb_runtime != null:
		profile_link = GSNetProfileLink.attach(net, _wb_runtime)
		if bench.ok and workbench.serve_remote(net) == null:
			log_warn("remote workbench not bound", {})
		bridge.peer_ready_fn = func(peer: int) -> void:  # hot-script: hook callback for events, setup or a script override, not on a traced tick path. Per-tick work here: WRITE IT IN RUST.
			if profile_link != null:
				profile_link.peer_joined(peer)

	net.messages.seal()
## Re-files the points board for everybody whose total moved, not only the finisher: a new record re-scores every row on its
## board, and a removal or wipe moves the totals of people who did nothing. Replaced, not "kept if better" (see `running_total`).
	net.peer_schema_refused.connect(_refuse_peer)
	return net.start()


## The zone editor's server half: it saves where this server reads a map's own zones, for admins who may change maps.
func _serve_zones() -> void:
	var zones := GSTimerZoneHost.new(game.timers)
	zones.session.save_path_fn = func(id: StringName) -> String: return AirdriftGame.user_zones_path(id)
	zones.session.map_id_fn = func() -> StringName:
		return game.maps.current.id if game.maps != null and game.maps.current != null else &"map"
	zones.may_edit_fn = func(peer_id: int) -> bool:
		var session := server.session_by_userid(bridge.player_for_peer(peer_id))
		return session != null and GSAdminFlags.granted(session.permissions, GSAdminFlags.CHANGEMAP)
	bridge.serve_zones(zones)


## The event carries `userid`, not `peer_id` — gs-2d-hungry's note on this, in full:
## looking a session up by a peer id that is not in the payload returns null every
## time, and nobody is ever added, with no error.
func _on_client_spawn(event: GSEvent) -> void:
	var session := server.session_by_userid(event.get_int("userid"))
	if session == null or _joined.has(session.userid):
		return

	# gs-moderation's records, which are not gs-server's ban list.
	#
	# [b]gs-server's mute is two booleans on a session object and a session dies with
	# its connection[/b], so a muted player reconnects and talks. A punishment is a
	# durable record with an expiry and a scope, and this is the second gate — the
	# first is gs-server's own admission, which has already run.
	if services != null:
		var admitted := services.check_admission(session)

		if not admitted.ok:
			server.kick(session, admitted.error.message)
			return

	_bind_store(session)
	var added := bridge.add_player(
		session.peer_id, session.userid, session.display_name, _avatar_for(session),
		_record_key_for(session)
	)
	if not added.ok:
		log_warn("could not add a player", {"userid": session.userid, "error": str(added.error)})
		return

	_joined[session.userid] = true

	var loadouts := GSGameAvatarActionRelay.loadouts_of(net)
	if loadouts != null:
		loadouts.add_peer(session.peer_id)

	if services != null:
		services.add_peer(session.peer_id)


## Names [param session] to the site store by the key the backbone issued, so what they bought unlocks here. Saved loadouts keep their own keys.
## Called by name: GameSpice Game takes the resolver from API 98, and an older one goes on as before.
func _bind_store(session: GSClientSession) -> void:
	var manager: GSLoadoutManager = game.combat.loadouts if game.combat != null else null
	if manager == null or GSAddonApi.build_level("gs_game") < 98:
		return
	var store: Script = GSGameStoreEntitlements
	store.call("attach", manager, _site_key_of)
	store.call("read_ahead", manager, store.call("issued_key", session))


## The site's key for the seated player behind a loadout key; "" for a guest, a bot and nobody.
func _site_key_of(storage_key: String) -> String:
	var session: GSClientSession = server.session_by_userid(storage_key.right(8).to_int()) if server != null else null
	var store: Script = GSGameStoreEntitlements
	return str(store.call("issued_key", session)) if session != null else ""  # perf-lint: allow all once a loadout read (a join, a spawn, the menu), never per tick


## The avatar gs-platform resolved for this session, if there is a gs-platform.
##
## Duck-typed: a module that answers `player_for` is enough, and naming
## GSPlatformModule would make a LAN server impossible without the identity stack.
## Without one, the game gives the player a stock character.
func _avatar_for(session: GSClientSession) -> GSAvatar:
	var platform: Object = server.modules.get_module("platform")
	if platform == null or not platform.has_method("player_for"):
		return _identity_avatar(session)
	var player: Variant = platform.call("player_for", session)
	if player == null or not (player is Object):
		return _identity_avatar(session)
	var avatar: Variant = (player as Object).get("avatar")
	if avatar is GSAvatar:
		return avatar as GSAvatar
	return _identity_avatar(session)


## The hub's own answer, when the module has not resolved one yet.
##
## [b]Admission usually finishes before the spawn now; this covers when it does not.[/b]
## gs-server's signon has a PROFILE stage between authentication and content, and
## gs-platform's module holds every authenticated player there while the hub admits
## them, so a player is normally seated already resolved and `player_for` answers. It
## still lets an optional player in after `admission_timeout_sec` with admission
## finishing behind them, and a session it first hears of past the stage (an older
## gs-server, an adopted session, a guest who signed in after spawning) is admitted
## after the spawn as before. For those, asking the hub directly closes the gap: it
## answers with what it has, and `AirdriftIdentity.avatar_for` falls back to the stock
## document, which is a real avatar over the same schema. gs-platform docs/design.md.
func _identity_avatar(session: GSClientSession) -> GSAvatar:
	if identity == null or session == null:
		return null

	return identity.avatar_for("u%d" % session.userid)


## gs-platform's broadcast_avatar_changes, received: the player is redressed and
## everybody is told, through the same JOIN a style change sends.
func _on_avatar_changed(event: GSEvent) -> void:
	var session := server.session_by_userid(event.get_int("userid"))
	if session == null or bridge == null:
		return
	var avatar := _avatar_for(session)
	if avatar != null:
		bridge.dress(session.userid, avatar)


## Disconnects a peer whose message schema this server cannot play with, with gs-net's
## sentence as the reason. See `peer_schema_refused` above.
func _refuse_peer(peer_id: int, error: GSError) -> void:
	var session: GSClientSession = server.session_of(peer_id) if server != null else null
	if session != null:
		server.kick(session, error.message, error)


## The workbench node and its runtime, before the netcode: the remote frame and the profile link register before the seal.
func _make_workbench() -> GSResult:
	_noblock_made = GSGameNoblock.create(AirdriftGame.CONFIG_GAME_ID, Callable(game, "block_side"))
	if not _noblock_made.ok and _noblock_made.error.code != GSError.CODE_UNSUPPORTED:
		return _noblock_made.wrap("noblock")
	workbench = GSGameWorkbench.new()
	workbench.name = "Workbench"
	workbench.dedicated = DisplayServer.get_name() == "headless"
	workbench.restart_round_fn = func(_args: Variant) -> GSResult: return game.reset_all_stages()
	for set: GSProfileSet in game.config_binder.profile_sets():
		workbench.add_set(set, "Game settings: %s" % set.rel_path.trim_prefix("config_"))
	if _noblock_made.ok:
		workbench.add_set((_noblock_made.value as GSGameNoblock).binder.profile_set(), "Block rules")
	game.map_zone_profiles = GSZoneOverrides.make_set(AirdriftGame.CONFIG_GAME_ID)
	workbench.add_set(game.map_zone_profiles, "Map zones")
	if game.player_stack != null and game.player_stack.spawn_overrides != null:
		workbench.add_set(game.player_stack.spawn_overrides, "Spawn points (per map)")
	add_child(workbench)
	var started := workbench.start()
	_wb_runtime = workbench.api.runtime if started.ok and workbench.api != null else null
	if _wb_runtime != null:
		_wb_runtime.profile_changed.connect(func(kind: String, id: String, _rev: int) -> void: AirdriftMapEdit.apply_live(game, kind, id))
	return GSResult.success(null)


## The config as cvars (`airdrift_<field>`), commands, the workbench and the block rules.
func _bind_config() -> GSResult:
	var binder := game.config_binder
	var made := _noblock_made
	var wanted := made.ok
	if not wanted:
		GSLog.warn(CHANNEL, "noblock unavailable: gs-team is not in this build")
	var runtime := _wb_runtime

	var covered := PackedStringArray()
	for field: String in HAND_CVARS:
		covered.append("airdrift_%s" % field)
	binder.bind_cvars(add_cvar, GSConVar.FLAG_ARCHIVE,
		func(name: String) -> bool: return covered.has(name) or console.has_name(name))
	binder.bind_commands(add_command)
	binder.field_changed.connect(_on_config_field)
	if runtime != null:
		binder.attach(runtime)

	if wanted:
		noblock = made.value
		# The genre: runners pass through each other. gs-team's own default blocks enemies, and
		# everyone is one: so unless a cfg layer says otherwise, nobody stops until `mp_enemyblock 1`
		# or a pair of `!block` requests. (A client follows the server's value.)
		var cfg: Object = noblock.rules.get(&"config")
		if noblock.binder.source_of("enemy_block") == "default" and cfg != null:
			cfg.set(&"enemy_block", false)
		var bound := noblock.bind(add_cvar, self, runtime)
		if not bound.ok:
			return bound.wrap("noblock")
		noblock.feed(game.body_rules)
		game.block_rules = noblock.rules
	return GSResult.success(null)


## A workbench or file edit of a field: pushed through its cvar, or applied directly.
func _on_config_field(key: String, _value: Variant, source: String) -> void:
	if source == "cvar":
		return
	if HAND_CVARS.has(key):
		var text: Variant = game.config.get(key)
		if text is bool:
			text = "1" if text else "0"
		elif text is PackedStringArray:
			text = " ".join(text)
		console.set_cvar(HAND_CVARS[key], str(text))
	elif key == "lethal_damage" and game.mechanics != null:
		game.mechanics.lethal_damage = game.config.lethal_damage
	elif key == "score_limit" and game.combat != null:
		game.combat.score_limit = game.config.score_limit

extends "airdrift_module_commands.gd"

var _shared_names: GSFpsCvars = null


func _module_name() -> String:
	return "airdrift"  # legacy id: the module name published packs and saved state use

func _module_version() -> String:
	return "0.1.0"

func _module_description() -> String:
	return "Bunny-hop and surf timer in the competitive-shooter shape."

func _module_author() -> String:
	return "dot"


## gs-platform's own module, loaded beside this one.
##
## A PATH, because `GSModuleHost.load_module` takes one and constructs the module
## itself — so a pre-built instance with its hub assigned would be thrown away and a
## fresh one made with a null. gs-platform's module falls back to
## `GSRegistry.get_service(GSPlatformHub.SERVICE)` for exactly this, which is why
## [AirdriftIdentity] registers the hub.
const PLATFORM_MODULE_PATH := "res://addons/gs_platform/gs_platform_module.gd"

## Whether this module loaded the platform module, and so must unload it. See [method _module_unload].
var _loaded_platform := false


func _build_identity() -> GSResult:
	identity = AirdriftIdentity.new()
	identity.name = "Identity"
	add_child(identity)

	var ready: GSResult = await identity.setup()

	if not ready.ok:
		remove_child(identity)
		identity.queue_free()
		identity = null
		return ready

	if server.modules != null and not server.modules.has_module("platform"):
		# Awaited: see the same call in FC. A module load is a coroutine.
		var loaded: GSResult = await server.modules.load_module(
			PLATFORM_MODULE_PATH
		)

		_loaded_platform = loaded.ok

		if not loaded.ok:
			return loaded.wrap("The platform module would not load")

	return GSResult.success(identity)


func _build_services() -> GSResult:
	services = AirdriftServices.new()
	services.name = "Services"
	services.punishments_file = punishments_file
	add_child(services)

	var ready: GSResult = await services.setup(server, game, bridge.link)

	if not ready.ok:
		remove_child(services)
		services.queue_free()
		services = null
		return ready

	if services.voice != null and bridge != null:
		bridge.voice_relay_fn = services.relay_voice

	# sv_voice_enable and sv_voice_mode: enforced on the router, replicated so a client hides
	# its key. On this module, so they go when it unloads.
	if services.voice != null:
		var _voice_cvars := services.voice.bind_cvars(add_cvar, GSConVar.FLAG_NOTIFY | GSConVar.FLAG_REPLICATED)

	services.command_entered.connect(_on_chat_command)

	# noclip, slay, bring and the rest. On this module, so they go when it unloads.
	if services.mod_tools != null:
		mod_commands = GSModToolCommands.install(self, services.mod_tools, server)
		mod_commands.items_fn = func() -> PackedStringArray:
			var out := PackedStringArray()
			if game.combat != null:
				for id in game.combat.catalogue().ids():
					out.append(String(id))
			return out

	return GSResult.success(services)


func _build_vote() -> GSResult:
	vote = AirdriftVote.new()
	vote.commands_spec_fn = func() -> Dictionary:
		return game.rotation_file.commands() if game.rotation_file != null else {}
	vote.name = "Vote"
	vote.game = game
	vote.authoritative = true
	add_child(vote)

	vote.announce_fn = func(line: String) -> void:
		if services != null:
			services.announce(line)
		else:
			server.broadcast_message(line)

	vote.is_admin_fn = func(voter: StringName) -> bool:  # hot-script: hook callback for events, setup or a script override, not on a traced tick path. Per-tick work here: WRITE IT IN RUST.
		var session := server.session_by_userid(AirdriftCombat.userid_of(voter))
		return session != null and session.permissions.has(GSAdminFlags.CHANGEMAP)

	# The drawn ballot, to each playing session with its own voter id (`u<userid>`, what
	# gs-vote's commands key a voter by), so the client shell marks the player's own
	# choice. Topic `map_ballot`, beside a server's `game_ballot` when both are open.
	vote.ballot_fn = func(state: Dictionary) -> void:
		for session in server.playing_sessions():
			var data := state.duplicate()
			data["you"] = "u%d" % session.userid
			server.send_notice(session, GSNotice.make(
				&"", "", float(state.get("seconds", -1.0)), MAP_BALLOT_TOPIC, data
			))

	vote.people_fn = func(voter: StringName) -> Dictionary:  # hot-script: hook callback for events, setup or a script override, not on a traced tick path. Per-tick work here: WRITE IT IN RUST.
		var session := server.session_by_userid(AirdriftCombat.userid_of(voter))

		if session == null:
			return {}

		var avatar: Variant = session.identity.get("avatar_url") if session.identity != null else ""
		return {"name": session.display_name, "avatar": avatar if avatar is String else ""}

	var ready := vote.setup()

	if not ready.ok:
		remove_child(vote)
		vote.queue_free()
		vote = null
		return ready

	# An empty server hibernates (gs-server, 2026-10-07): the map clock waits instead of
	# running out with nobody on, and restarts from the top on the first join.
	_follow_hibernation()

	# The cues and the countdown, to every ready client. Chat carries what the ballot
	# says; a sound and a number a HUD counts are what it cannot carry.
	vote.cue_due.connect(
		func(cue: StringName, seconds_left: int, runoff: bool) -> void:
			if bridge != null:
				bridge.broadcast_vote(cue, seconds_left, runoff)
	)

	# The time left, from the clock that ends the map. The HUD drew the map session's,
	# which on a client is a clock nobody extends; see `GSVoteClockView`.
	vote.clock_due.connect(
		func(state: Dictionary) -> void:
			if bridge != null:
				bridge.broadcast_clock(state)
	)

	# A client's RTV request is this vote's rock-the-vote, not the map session's. See
	# `AirdriftNetBridge.rtv_fn`.
	if bridge != null:
		bridge.clock_fn = vote.clock_state
		bridge.rtv_fn = func(id: StringName) -> void:  # hot-script: hook callback for events, setup or a script override, not on a traced tick path. Per-tick work here: WRITE IT IN RUST.
			var res := vote.rock_the_vote(id)
			if not res.ok and services != null:
				var peer := bridge.peer_for_player(AirdriftCombat.userid_of(id))
				if peer > 0:
					services.notice(peer, res.error.message)

	# [b]One clock that ends a map, and it is the vote's.[/b] The map session's own time
	# limit ran beside it at the same length and, on expiry, changed to the rotation's
	# next map — so a map the players voted to EXTEND was ended on the old clock anyway,
	# by a rotation nobody asked. The session's clock still counts for the HUD; with a
	# vote it no longer decides anything.
	game.rotation_ends_maps = false

	# And the clock `airdrift_status` reports, for the same reason: the session's is no longer
	# the one that ends the map.
	game.clock_fn = vote.clock_state

	return GSResult.success(vote)


## The commands that only exist once the optional halves loaded.
## The map clock and the timer's tick-rate guard both wait out hibernation's 5 Hz.
func _follow_hibernation() -> void:
	vote.director.follow_hibernation(server)
	if game.timers != null:
		game.timers.rate_guard.follow_hibernation(server, game.timers)


func _add_server_commands() -> void:
	if vote != null:
		# gs-vote's own: `rtv`, `nominate`, `vote`, `nextmap`, `timeleft` and the
		# operator's four, on the one director. See `AirdriftVote.install_commands`.
		var commanded := vote.install_commands(self)
		GSLog.result(CHANNEL, "the vote's commands", commanded)
		# The map menu (M), gs-vote's: every map this server has, as the solo list shows them,
		# changed now through the game's own change (which fetches delivered content first) for
		# a player holding the owner's `sv_map_menu_flag`, or the only human here while
		# `sv_map_menu_alone` is on; anybody else nominates, and rocks the vote once
		# `sv_map_menu_vote_min` humans are playing. Humans are the server's sessions, so the
		# bots never count. Read by name, because a server on a gs-vote older than the menu
		# has no `map_menu`.
		var menu_half: Variant = vote.commands.get(&"map_menu") if vote.commands != null else null
		if menu_half is Object:
			(menu_half as Object).set(&"change_fn", game.change_map)
			(menu_half as Object).set(&"rows_fn", func(_rows: Array) -> Array: return AirdriftGame.menu_rows(game.map_rows()))
		add_command("airdrift_vote", _cmd_open_vote, "Open a vote now", GSAdminFlags.VOTE)
	else:
		# No ballot, so `rtv` is the map session's own tally — the one rock-the-vote this
		# server has, under the name players type.
		add_command("rtv", _cmd_rtv, "Rock the vote (alias)", "").with_chat()

	if services != null:
		add_command("airdrift_services", _cmd_services,
			"Chat, voice and moderation", GSAdminFlags.GENERIC)

	if identity != null:
		add_command("airdrift_identity", _cmd_identity,
			"The platform layer", GSAdminFlags.GENERIC)

	if game.progress != null:
		add_command("stats", _cmd_stats, "Your numbers on this server", "").with_chat()

	if game.hunters != null:
		add_command("airdrift_hunt", _cmd_hunt,
			"Show, clear, or place one: airdrift_hunt [clear|spawn <id>]",
			GSAdminFlags.GENERIC)

	if game.props != null:
		add_command("airdrift_place", _cmd_place,
			"Place a block where you are looking", GSAdminFlags.CHANGEMAP)
		add_command("airdrift_place_undo", _cmd_place_undo,
			"Take the last block back", GSAdminFlags.CHANGEMAP)
		add_command("airdrift_place_clear", _cmd_place_clear,
			"Clear every placed block", GSAdminFlags.CHANGEMAP)
		add_command("airdrift_nudge", _cmd_nudge,
			"Grab the block you are looking at, or drop the one you hold",
			GSAdminFlags.CHANGEMAP)


func _cmd_open_vote(ctx: GSCmdContext) -> void:
	var opened := vote.director.open_vote(GSVoteClock.REASON_MANUAL)
	ctx.reply("Vote opened." if opened.ok else opened.error.message)


func _cmd_services(ctx: GSCmdContext) -> void:
	ctx.reply_lines(services.describe_lines())


func _cmd_identity(ctx: GSCmdContext) -> void:
	ctx.reply_lines(identity.describe_lines())


func _cmd_stats(ctx: GSCmdContext) -> void:
	var id := _caller_id(ctx)

	if id == &"":
		ctx.reply("Only a player has numbers.")
		return

	var values := game.progress.session_values(id)

	ctx.reply("Runs: %d started, %d finished" % [
		int(values.get_value(AirdriftStats.RUNS_STARTED, 0.0)),
		int(values.get_value(AirdriftStats.RUNS_FINISHED, 0.0)),
	])
	ctx.reply("Jumps: %d, %.0f%% perfect" % [
		int(values.get_value(AirdriftStats.JUMPS, 0.0)),
		AirdriftStats.perfect_ratio_of(values) * 100.0,
	])
	# Both derived, never stored: a stored quotient is a third number that can
	# disagree with the two it came from.
	ctx.reply("Finish rate: %.0f%%" % [AirdriftStats.finish_rate_of(values) * 100.0])
	ctx.reply("Top speed: %.0f u/s over %.0f m" % [
		values.get_value(AirdriftStats.TOP_SPEED, 0.0),
		values.get_value(AirdriftStats.DISTANCE, 0.0),
	])
	ctx.reply("Achievement points: %d" % game.progress.points_of(id))


func _cmd_hunt(ctx: GSCmdContext) -> void:
	if not ctx.args.is_empty() and ctx.args[0] == "clear":
		ctx.reply("Removed %d hunter(s)." % game.hunters.clear())
		return

	if not ctx.args.is_empty() and ctx.args[0] == "spawn":
		var caller := _caller(ctx)

		if caller == null:
			ctx.reply("Stand somewhere first.")
			return

		var which: StringName = (
			StringName(ctx.args[1]) if ctx.args.size() > 1 else AirdriftHunters.STALKER
		)

		# In front of the admin rather than at their feet, so the thing they just
		# placed is not immediately inside them.
		var at := caller.eye_position() + caller.aim_direction() * 4.0
		var made := game.hunters.spawn_one(which, at)

		ctx.reply(
			"Placed a %s." % String(which) if made != null
			else "That hunter could not be placed."
		)
		return

	ctx.reply_lines(game.hunters.describe_lines())


func _cmd_place(ctx: GSCmdContext) -> void:
	var player := _caller(ctx)

	if player == null:
		ctx.reply("Stand somewhere first.")
		return

	var which: StringName = (
		StringName(ctx.args[0]) if not ctx.args.is_empty() else AirdriftProps.BLOCK
	)

	# Where they are looking, four metres out. The same "mark where you stand" idea
	# `airdrift_zone_mark` uses, one step in front so the block is not inside the admin.
	var at := player.eye_position() + player.aim_direction() * 4.0
	var made := game.props.place(_caller_id(ctx), which, at, true)

	ctx.reply(
		"Placed %s." % String(which) if made != null
		else "That block could not be placed."
	)


func _cmd_place_undo(ctx: GSCmdContext) -> void:
	ctx.reply("Removed." if game.props.undo(_caller_id(ctx)) else "Nothing to remove.")


func _cmd_place_clear(ctx: GSCmdContext) -> void:
	ctx.reply("Cleared %d block(s)." % game.props.clear())


## Grabs, or drops. One command for both, because an admin who has to remember which
## of two they typed last is an admin holding a block they cannot put down.
func _cmd_nudge(ctx: GSCmdContext) -> void:
	var caller := _caller(ctx)

	if caller == null:
		ctx.reply("Stand somewhere first.")
		return

	var id := _caller_id(ctx)

	if game.props.drop(id):
		ctx.reply("Dropped it, frozen where it is.")
		return

	var took := game.props.nudge(
		id, caller.eye_position(), caller.aim_direction(),
		1.0 / float(maxi(game.tick_rate, 1))
	)

	ctx.reply("Grabbed it — it follows you now." if took else "Nothing there.")


## A player typed `!something` that gs-server's own commands did not answer.
##
## [b]Claimed, or it is broadcast as chat.[/b] gs-chat holds a command until somebody
## says they handled it; an unclaimed one with `broadcast_unknown_commands` off is
## dropped, so a player typing `!rtv` on a server whose vote failed to load would get
## silence rather than "there is no vote here".
func _on_chat_command(peer: int, command: String, args: PackedStringArray) -> void:
	var session := server.session_of(peer)

	if session == null:
		return

	var voter := _player_id(session)

	# [b]`!rtv` and `!vote` are not answered here.[/b] They are gs-vote's console
	# commands, registered `.with_chat()`, and an unclaimed `!` line carries on to the
	# console — one path. This handler answered both itself once, beside a console `rtv`
	# that went to the map session's time limit instead: two votes under one name.
	match command:
		"spec", "spectate":
			if game.spectate == null:
				services.notice(peer, "Spectating is not available here.")
			elif args.is_empty():
				var best := game.spectate.watch_best(voter)
				services.notice(
					peer,
					("Watching %s. Click to switch; R or !spec off to stop."
						% _shown_name(game.spectate.target_of(voter))) if best.ok
					else best.error.message
				)
			elif args[0] == "free" or args[0] == "roam":
				var roamed: GSResult = game.spectate.call(&"toggle_roam", voter)
				services.notice(
					peer,
					"Flying free. !spec free again goes back to the players."
						if roamed.ok and game.spectate.is_roaming(voter)
					else ("Back to watching a player." if roamed.ok else roamed.error.message)
				)
			elif args[0] == "off" or args[0] == "stop":
				game.spectate.call(&"stop", voter)
				services.notice(peer, "Back to your own view.")
			else:
				# By name, and then by id. A player types what is on the scoreboard and
				# an id is what the game keys by; asking for the id alone is asking a
				# player to know something they cannot see.
				var wanted := _player_named(args[0])
				var res: GSResult = game.spectate.call(&"watch",
					voter, wanted if wanted != &"" else StringName(args[0])
				)
				services.notice(
					peer,
					("Watching %s." % _shown_name(game.spectate.target_of(voter))) if res.ok
					else res.error.message
				)

			services.claim_command()
		"specnext", "next":
			if game.spectate == null:
				services.notice(peer, "Spectating is not available here.")
			else:
				var res: GSResult = game.spectate.next_target(voter)
				services.notice(
					peer,
					("Watching %s." % _shown_name(game.spectate.target_of(voter))) if res.ok
					else res.error.message
				)

			services.claim_command()
		"vote":
			# Only without a vote, so a player gets "no vote" rather than silence.
			if vote == null:
				services.notice(peer, "There is no vote on this server.")
				services.claim_command()
		_:
			# Left for gs-server's own chat commands, which this game registers with
			# `.with_chat()` — `!r`, `!wr`, `!top`, `!style`, `!track`.
			pass


## A player's name for a reply, from their id. A reply that says "Watching u12." is
## a reply in the game's own bookkeeping.
func _shown_name(id: StringName) -> String:
	var player = game.players.get(id) if game != null else null
	return str(player.display_name) if player != null else String(id)


## A player id by display name, or "".
##
## Case-insensitive, and the best kind of match wins: the whole name, then the start of
## one, then anywhere in one — `!spec ad` finds Ada, and `!spec kitsune` finds
## "xX_kitsune_Xx", whose name nobody can type from the front. Within a kind the first in
## the roster wins, which is stable; the alternative is refusing an ambiguous match, and a
## player who typed two letters and got "be more specific" types three letters and gives up.
func _player_named(text: String) -> StringName:
	var wanted := text.strip_edges().to_lower()

	if wanted == "":
		return &""

	var prefix := &""
	var inside := &""

	for session in server.sessions():
		var name: String = session.display_name.to_lower()
		if name == wanted:
			return _player_id(session)
		if prefix == &"" and name.begins_with(wanted):
			prefix = _player_id(session)
		elif inside == &"" and name.contains(wanted):
			inside = _player_id(session)

	return prefix if prefix != &"" else inside


## Tells gs-server which map is running, so A2S and DQP print it in their map field (and
## the backbone report does too) rather than this game's content id. On every change
## through the session's own signal, which every route to a new map ends at.
func _report_map(map: GSMapDef, _world: Node = null) -> void:
	if map != null:
		if map_config == null:
			map_config = AirdriftMapConfig.build(console)
		map_config.apply(String(map.id))
	# The map's edit layer (gs-game's map-layer.md), by name so an older gs-game still loads this.
	if net != null and net.has_meta(&"gs_map_layers"):
		var _opened: Variant = net.get_meta(&"gs_map_layers").call(&"open", String(map.id) if map != null else "")
	if server != null and server.games != null:
		server.games.set_current_map(String(map.id) if map != null else "")
	_attach_visibility(map)


## The converted world's PVS (res://worlds/<id>) as the snapshot visibility, cvar net_visibility; none clears it.
func _attach_visibility(map: GSMapDef) -> void:
	if net == null or GSAddonApi.build_level("gs_game") < 52:
		return
	var mesh: Object = null
	var prefix := AirdriftPaths.rebase("res://worlds").path_join(String(map.id)) if map != null else ""
	if not prefix.is_empty() and FileAccess.file_exists(prefix + ".json") and FileAccess.file_exists(prefix + ".bin"):
		var got: GSResult = GSMapBspMesh.load_prefix(prefix)
		mesh = got.value if got.ok else null
	var on: bool = (GSGameNetcode as GDScript).call(&"attach_visibility", net, mesh)
	GSLog.info(CHANNEL, "snapshot visibility", {"map": String(map.id) if map != null else "", "in_force": on})


var _module_clock := GSSimAirdriftModuleNode.new()


## Reused by [method _keep_bots] so a bot being added allocates no list.
var _bot_names_taken: Array = []


## Adds or removes bots until there are as many as [GSBotQuota] wants for the people
## playing. gs-sim asks only when the count is off. Newest first out, so the bot that has been riding longest keeps riding.
func _keep_bots() -> void:
	if game == null or game.bots == null or _quota == null:
		return
	var humans := 0
	for id: StringName in game.players:
		var player: AirdriftPlayer = game.players[id]
		if not player.is_bot and id != AirdriftGame.GHOST_ID:
			humans += 1
	var slots: int = server.config.max_players if server != null and server.config != null else -1
	var wanted := _quota.wanted(humans, slots)
	var ids: Array = game.bots.get("ids")
	while ids.size() < wanted:
		_bot_names_taken.clear()
		for id: StringName in game.players:
			_bot_names_taken.append((game.players[id] as AirdriftPlayer).display_name)
		if game.bots.call("add_bot", GSBotNames.pick(_bot_names_taken, game.players.size())) == null:
			break
	while ids.size() > wanted:
		game.bots.call("remove_bot", ids[ids.size() - 1])


## Every command a player can type in chat here with no admin flag: what the client's
## help screen (H) lists, as [code][name, help][/code], sorted by name.
##
## [b]Read off the console, never written down a second time.[/b] The help screen is on
## the client and these are on the server, and a list kept in the client would be one
## that drifts the first time somebody adds a `!` command — which on this server is most
## weeks. Commands that need a flag are left out: a player who is not an admin should not
## be shown a menu of things that will answer "no".
func chat_commands() -> Array:
	var out: Array = []

	if console == null:
		return out

	# Already sorted by the console.
	for command_name in console.command_names():
		var cmd := console.find_command(str(command_name))

		if cmd == null or cmd.permission != "":
			continue

		var by_chat := cmd.chat_policy == GSConCommand.ChatPolicy.ALLOWED or (
			cmd.chat_policy == GSConCommand.ChatPolicy.DEFAULT and console.chat_commands_are_open()
		)

		if by_chat:
			out.append([str(command_name), cmd.description])

	return out


## So `changegame` and a vote have something to change to. Ships in the build, so the
## client owns its own scene and the signon takes the no-scene path.
func _register_games() -> void:
	if server.games == null:
		return
	if server.games.find_game("airdrift") != null:  # legacy id
		return
	var descriptor := GSGameDescriptor.new()
	descriptor.game_id = "airdrift"  # legacy id: saved-data/wire name kept so existing data and published packs keep working
	descriptor.display_name = "Zee's Airdrift"
	descriptor.scene = AirdriftPaths.rebase("res://game/airdrift.tscn")
	descriptor.client_scene = ""
	server.games.add_game(descriptor)


## A cvar mirrored onto a AirdriftConfig field. Writing it rebuilds every player's movement.
##
## Movement cvars are NOT startup-only: a surf server switches airaccelerate per map
## and that has to work live. What it costs is every run in progress, which
## `apply_movement` says loudly.
##
## [b]Validated BEFORE the config is written, through the console's own validator,
## and not after.[/b] The first version wrote the field, ran `validate()`, and on
## failure logged and returned — leaving the config invalid. `sv_maxvelocity 100`
## then blocked every later cvar: each one wrote its field, found the config still
## invalid because of the first, and quietly did nothing. The console reported all
## of them as set. Refusing at the console is what makes the operator see the
## refusal, and trying the value on a copy is what keeps the live config clean.
## Split `sv_content_maps` into ids. Commas or spaces, because an operator pasting a
## map list has one or the other and being refused over a separator is a waste of their
## afternoon.
func _split_map_ids(value: String) -> PackedStringArray:
	var out := PackedStringArray()
	for part in value.replace(",", " ").split(" ", false):
		var id := part.strip_edges()
		if id != "":
			out.append(id)
	return out


func _movement_cvar(cvar_name: String, field: String, description: String) -> void:
	var current: Variant = game.config.get(field)
	var text := ("1" if current else "0") if current is bool else str(current)

	var cvar := add_cvar(
		cvar_name, text, description, GSConVar.FLAG_ARCHIVE | GSConVar.FLAG_NOTIFY
	)

	cvar.with_validator(func(proposed: String) -> GSResult:
		var trial := game.config.clone() as AirdriftConfig
		trial.set(field, _coerce(trial.get(field), proposed))
		return trial.validate()
	)

	cvar.changed.connect(func(_old: String, new_value: String) -> void:
		var wanted: Variant = _coerce(game.config.get(field), new_value)
		if game.config.get(field) != wanted:
			game.config.set(field, wanted)
			game.apply_movement()
		_mirror_to_shared_cvar(field)
	)


## Registers the shared movement names that differ from Airdrift's (`sv_runspeed`, `sv_airwishspeed`, `sv_autohop`) over AirdriftConfig, through the same binder gs-game's `bind_movement_cvars` uses (this module is a GSModule, not a GSGameModule). The names spelled alike are Airdrift's own cvars already.
func _bind_shared_movement_names() -> void:
	var adapter := AirdriftMovementNames.new(game)
	adapter.changed_fn = _mirror_to_game_cvar
	_shared_names = GSFpsCvars.new().add_target(adapter)
	var _made := _shared_names.bind_cvars(Callable(self, "add_cvar"), GSConVar.FLAG_ARCHIVE | GSConVar.FLAG_NOTIFY)


## The family `stats_report` cvar (on by default; bound again once the services are up, for a backbone client they registered); the tracker is registered when first needed, since the progress node may not exist at load.
func _bind_stats_report() -> void:
	var _cv := GSGameStatsReport.bind(self,
		func(on: bool) -> GSResult:
			# The boards name players too, so 0 keeps them here as well; `report_to_backbone: false` keeps only the boards.
			if game.boards != null:
				game.boards.report_to_backbone = on and game.config.report_to_backbone
			if game.progress == null or game.progress.stats == null:
				return GSResult.fail(GSError.CODE_STATE, "No progress yet.")
			if GSRegistry.get_service(GSGameStatsFeed.SERVICE) != game.progress.stats:
				GSRegistry.register(GSGameStatsFeed.SERVICE, game.progress.stats)
			return GSGameStatsReport.apply_default(self, on))


## The config field changed (or a shared-name write was refused): both spellings show what AirdriftConfig holds.
func _mirror_to_game_cvar(field: String) -> void:
	for shared: String in AirdriftMovementNames.RENAMES:
		if AirdriftMovementNames.RENAMES[shared]["field"] == field:
			_set_cvar_text(AirdriftMovementNames.RENAMES[shared]["airdrift"], field)
			_set_cvar_text(shared, field)


## The shared-name cvar of [param field] follows a change made through the Airdrift name.
func _mirror_to_shared_cvar(field: String) -> void:
	_set_cvar_text(AirdriftMovementNames.shared_name_for(field), field)


func _set_cvar_text(cvar_name: String, field: String) -> void:
	var cv: GSConVar = console.find_cvar(cvar_name) if console != null and cvar_name != "" else null
	if cv == null:
		return
	var current: Variant = game.config.get(field)
	var text := ("1" if current else "0") if current is bool else str(current)
	if cv.get_string() != text and not _is_same_number(cv.get_string(), text):
		var _res := cv.set_value(text)


static func _is_same_number(a: String, b: String) -> bool:
	return a.is_valid_float() and b.is_valid_float() and is_equal_approx(a.to_float(), b.to_float())


## A cvar's string in the type the config field already has.
static func _coerce(current: Variant, text: String) -> Variant:
	if current is bool:
		return text != "0" and text.to_lower() != "false" and text.to_lower() != "off"
	if current is int:
		return text.to_int()
	return text.to_float()


# --- Sessions --------------------------------------------------------------

@warning_ignore("native_method_override")
func _on_client_disconnected(session_object: Object, _reason: String = "") -> void:
	var session := session_object as GSClientSession
	_painters.erase(_player_id(session))
	if noblock != null:
		noblock.rules.call(&"forget", session.userid)

	if services != null:
		services.remove_peer(session.peer_id)

		# Their noclip, and who gave it them. The next player with this userid starts clean.
		if services.mod_tools != null:
			services.mod_tools.forget(StringName(str(session.userid)))

	if vote != null:
		# Their rock-the-vote and their nominations. `rtv_forgets_leavers` decides
		# whether the tally shrinks with them, and it cannot do its job if nothing
		# tells it they went.
		vote.forget_voter(_player_id(session))

	if game != null and game.props != null:
		game.props.release_player(_player_id(session))

	if _joined.has(session.userid):
		bridge.remove_peer(session.peer_id)
		_joined.erase(session.userid)

		var loadouts := GSGameAvatarActionRelay.loadouts_of(net)
		if loadouts != null:
			loadouts.remove_peer(session.peer_id)


## The NPC level of detail and sense workers follow the `npc_lod*` cvars (gs-game's GSGameNpcLod; all off by default). This module is a GSModule, so it holds the attachment itself.
var _npc_lod: GSGameNpcLod = null


# hot-script: rules runs once per player or piece. Per-tick work here: WRITE IT IN RUST.
func _attach_npc_lod(spawner: Object) -> void:
	if spawner == null or console == null:
		return
	if _npc_lod == null or _npc_lod.spawner != spawner:
		if _npc_lod != null:
			_npc_lod.release()
		_npc_lod = GSGameNpcLod.attach(self, console, spawner, server.config if server != null else null)

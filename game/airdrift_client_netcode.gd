extends "airdrift_client_boot.gd"

func _build_netcode() -> GSResult:
	net = GSNetManager.new()
	net.name = "Net"
	net.is_server = false
	net.local_peer_id = multiplayer.get_unique_id() if multiplayer != null else 2
	net.auto_tick = false
	net.config_file = ""

	var config := GSNetConfig.new()
	config.tick_rate = game.tick_rate
	config.snapshot_rate = AirdriftGame.snapshot_rate_for(game.tick_rate)
	config.enable_prediction = true
	config.enable_lag_compensation = false
	config.max_entities_per_snapshot = 0
	config.world_extent = 512.0
	net.config = config
	add_child(net)

	var ready_result := net.setup()
	if not ready_result.ok:
		return ready_result

	bridge = AirdriftNetBridge.new()
	bridge.name = "Bridge"
	add_child(bridge)

	var attached := bridge.attach(game, net, link)
	if not attached.ok:
		return attached

	# Before the seal and in the server's order (after the bridge), or the actions stay local.
	GSLog.result("g2g.client", "avatar action message", GSGameAvatarActionMessage.register(net))
	# The server's order again: the remote workbench's frame and the profile rows.
	_workbench_remote = GSGameWorkbenchRemoteClient.attach(net)
	_profile_runtime = GSProfileRuntime.new()
	_profile_link = GSNetProfileLink.attach(net, _profile_runtime)
	net.messages.seal()

	# The client halves. Built here rather than in `_ready` because both need the
	# bridge, and there is no bridge offline.
	extras = AirdriftClientExtras.new()
	extras.name = "Extras"
	add_child(extras)

	var extra := extras.attach(bridge, game)
	GSLog.result("g2g.client", "the client's chat and voice", extra)
	platform.look_voice = extras.voice
	platform.look_chat = extras.chat
	platform.look_position_fn = _look_position
	platform.build_look_mute()

	extras.said.connect(_on_said)

	# What the server says is carrying chat. It decides whether the box is drawn at all
	# when the player's setting is `auto`.
	extras.chat_relay_changed.connect(func(relayed: bool) -> void:
		if presentation != null:
			presentation.set_chat_relayed(relayed)
	)

	# [b]Where chat actually arrives.[/b] `AirdriftServices` routes a line through gs-chat
	# and then hands it to gs-server's manager to put on the wire, so on this end it
	# lands on `GSClientLink.chat_received` — not on anything gs-chat owns. Without
	# this connection the client's `GSChatClient` is a history nothing feeds.
	if link != null and link.has_signal("chat_received"):
		link.connect("chat_received", extras.receive_wire)

	_wire_bridge_feedback()
	_wire_bridge_world()

	# A touch sampler on a phone or tablet: the same keys, plus the stick and drag-look AirdriftTouch forwards.
	_sampler = GSFpsTouchSampler.new(game.tunables) if GSPlatform.has_touch() else GSFpsSampler.new(game.tunables)
	GSFpsSampler.register_default_actions(_sampler)

	if link.has_method("is_playing") and bool(link.call("is_playing")):
		_say_ready()
	elif link.has_signal("spawned"):
		link.connect("spawned", _say_ready, CONNECT_ONE_SHOT)

	# ENet's own round trip on UDP and the early heartbeats' on WebSocket (gs-server's
	# `rtt_ms`); the plain heartbeat on a link older than that. Duck-typed, because a pack
	# runs on whatever gs-server the shell carries.
	if link.has_method("rtt_ms"):
		bridge.rtt_source = func() -> float:
			return float(link.call("rtt_ms"))
	elif link.has_method("ping_ms"):
		bridge.rtt_source = func() -> float:
			return float(maxi(0, int(link.call("ping_ms"))))

	return net.start()

## The bridge's signals that reach the HUD, the rules and the spectator lists.
func _wire_bridge_feedback() -> void:
	bridge.hello_received.connect(_on_hello)
	bridge.zones_chunk_received.connect(func(bytes: PackedByteArray) -> void:
		if zone_editor != null:
			zone_editor.receive_chunk(bytes))
	bridge.hello_received.connect(func(_player_id: int) -> void:
		if zone_editor != null:
			zone_editor.request_sync())
	bridge.rules_received.connect(_on_rules)
	bridge.spectate_received.connect(_on_spectate)
	bridge.spectators_received.connect(func(target: StringName, names: PackedStringArray) -> void:
		spectator_lists[target] = names
		_show_spectator_list()
	)
	bridge.map_refused.connect(_on_map_refused)
	bridge.finish_received.connect(func(pid: int, time: float, rank: int) -> void:
		if hud != null and pid == bridge.local_player_id:
			hud.notice("%s%s" % [GSTimerRun.format_time(time), " — rank %d" % rank if rank > 0 else ""])
	)
	bridge.notice_received.connect(func(_pid: int, text: String) -> void:
		if hud != null:
			hud.notice(text)
	)
	bridge.standing_received.connect(func(pid: int, standing: Dictionary) -> void:
		if pid != bridge.local_player_id:
			return
		_standing = standing
		if hud != null:
			hud.apply_standing(standing)
	)
	bridge.stage_reference_received.connect(func(pid: int, reference: Dictionary) -> void:
		if pid != bridge.local_player_id:
			return
		_stage_reference = reference
		if hud != null:
			hud.apply_stage_reference(reference)
	)
	# A hit of ours the server applied: the marker and the number on the body. Only sent to
	# the one who fired, so there is no player to check.
	bridge.hit_received.connect(func(victim: int, amount: float, point: Vector3, killed: bool, headshot: bool) -> void:
		if hud != null:
			hud.confirm_hit(victim, amount, point, killed, headshot)
	)


var _use_was_down: bool = false


## Whether the trigger is down: the left button while the pointer is the view's (the click that captures it
## is not a shot, and a menu or the console has released it), or a finger on the touch FIRE button.
## [member AirdriftNetBridgeWire.attack_wanted] is set from this every frame.
func fire_wanted() -> bool:
	if touch != null and touch.fire_held():
		return true
	if map_edit != null and map_edit.is_active():
		return false
	return mouse_drives_view() and Input.is_mouse_button_pressed(MOUSE_BUTTON_LEFT)


## Actions rather than keycodes, so each is the player's own key (a mouse button too).
func _press_action(event: InputEvent) -> void:
	if event.is_action_pressed(&"airdrift_servers"):
		show_servers()
	elif event.is_action_pressed(&"airdrift_roam"):
		toggle_roam()
	elif event.is_action_pressed(&"airdrift_third_person"):
		if player.camera != null and not player.camera.toggle():
			hud.notice(game.view_rules.refusal() if game.view_rules.refusal() != "" else "Third person is not allowed on this server.")
	elif event.is_action_pressed(&"airdrift_flashlight") and click_may_capture():
		# A modal that holds the player (the flying map editor) keeps the light too.
		toggle_flashlight()
	elif event.is_action_pressed(&"airdrift_hide_others"):
		toggle_hide_others()
	elif event.is_action_pressed(&"airdrift_style_next"):
		var styles := game.timers.styles_in_order()
		_style_index = (_style_index + 1) % styles.size()
		menu_choose_style(styles[_style_index].id)
	elif event.is_action_pressed(&"airdrift_restart"):
		_restart_key()
	elif event.is_action_pressed(&"airdrift_zones"):
		# The map editor shows the timer zones; without it the zone editor's own menu does.
		if zone_editor != null:
			zone_editor.toggle()
	elif event.is_action_pressed(&"airdrift_checkpoint_save"):
		if not _offline:
			bridge.ask_checkpoint(0)
		else:
			var s := player.controller.state
			var saved := game.timers.checkpoints_for(&"local").save(
				s.position, s.velocity, s.yaw, s.pitch, s.is_grounded(), s.is_crouched())
			hud.notice("Checkpoint saved" if saved.ok else saved.error.message)
	elif event.is_action_pressed(&"airdrift_checkpoint_load"):
		if not _offline:
			bridge.ask_checkpoint(1)
		else:
			var cp := game.timers.checkpoints_for(&"local").load_current()
			if cp == null:
				hud.notice("No checkpoints. %s saves one." % presentation.bindings.key_for(&"airdrift_checkpoint_save"))
			else:
				player.teleport(cp.position, cp.yaw)
				player.controller.state.velocity = cp.velocity
				player.controller.state.pitch = cp.pitch


func apply_theme(palette: GSMenuPalette) -> void:
	if hud != null:
		hud.apply_theme(palette)


## The layout editor, from the menu's "Move HUD elements".
func open_hud_editor() -> void:
	if menu == null or hud == null:
		return
	# Here rather than when the menu is built: offline the HUD is made a few lines later,
	# and online it is a JOIN away.
	menu.open_layout_editor(hud, HUD_PIECES)


## The HUD's layout settings as one dictionary, the shape [method AirdriftHud.apply_layout]
## takes.
func _hud_layout(st: GSSettingsManager) -> Dictionary:
	return {
		"show_time": st.get_bool(&"timer_show_time", true),
		"show_track": st.get_bool(&"timer_show_track", true),
		"show_stage": st.get_bool(&"timer_show_stage", true),
		"show_stats": st.get_bool(&"timer_show_stats", true),
		"show_standing": st.get_bool(&"timer_show_standing", true),
		"comparison": st.get_string(&"timer_comparison", "pb"),
		"show_stage_splits": st.get_bool(&"show_stage_splits", true),
		"compact": st.get_bool(&"timer_compact", true),
		"size": st.get_int(&"timer_size", 30),
		"position": st.get_string(&"timer_position", "bottom_centre"),
		"show_status": st.get_bool(&"show_status", true),
		"show_spectators": st.get_bool(&"show_spectators", true),
		"positions": AirdriftHud.positions_from_text(st.get_string(&"hud_positions", "")),
	}


## Layouts a player can start from, as setting values. A preset writes settings and is
## not one itself, so a player who picks one and then moves one thing has their own.
const LAYOUT_PRESETS := {
	&"classic": {
		"timer_show_time": true, "timer_show_track": true, "timer_show_stage": true,
		"timer_show_stats": true, "timer_show_standing": true, "timer_compact": true,
		"timer_size": 30, "timer_position": &"bottom_centre", "show_speed": true,
		"show_splits": true, "show_keys": true, "show_status": true, "hud_positions": "",
	},
	&"minimal": {
		"timer_show_time": true, "timer_show_track": false, "timer_show_stage": false,
		"timer_show_stats": false, "timer_show_standing": false, "timer_compact": true,
		"timer_size": 34, "timer_position": &"bottom_centre", "show_speed": true,
		"show_splits": false, "show_keys": false, "show_status": false, "hud_positions": "",
	},
	&"everything": {
		"timer_show_time": true, "timer_show_track": true, "timer_show_stage": true,
		"timer_show_stats": true, "timer_show_standing": true, "timer_compact": false,
		"timer_size": 28, "timer_position": &"bottom_centre", "show_speed": true,
		"show_splits": true, "show_keys": true, "show_status": true, "hud_positions": "",
	},
	&"corner": {
		"timer_show_time": true, "timer_show_track": true, "timer_show_stage": true,
		"timer_show_stats": false, "timer_show_standing": true, "timer_compact": true,
		"timer_size": 26, "timer_position": &"top_left", "show_speed": true,
		"show_splits": true, "show_keys": true, "show_status": true, "hud_positions": "",
	},
}


func menu_layout_presets() -> Array:
	return [[&"classic", "Classic"], [&"minimal", "Minimal"], [&"everything", "Everything"], [&"corner", "Top-left corner"]]


func menu_apply_layout_preset(id: StringName) -> void:
	if presentation == null or presentation.settings == null or not LAYOUT_PRESETS.has(id):
		return
	var preset: Dictionary = LAYOUT_PRESETS[id]
	for key: Variant in preset:
		var _set := presentation.settings.set_value(StringName(str(key)), preset[key])


func menu_edit_layout() -> void:
	open_hud_editor()


func menu_open_zone_editor() -> void:
	if zone_editor == null:
		return
	menu.close()
	zone_editor.show_zones()


# Menus

## The pieces of the HUD a player can move, and what the editor calls them.
const HUD_PIECES := {
	&"timer": "Timer",
	&"keys": "Keys",
	&"status": "Status line",
	&"spectators": "Spectators",
}


## The menus: gs-menu's, with this game's pages, keys and scoreboard. See [AirdriftMenuPages].
func _build_overlays() -> void:
	menu = GSMenu.new()
	menu.name = "Menu"
	menu.settings = presentation.settings if presentation != null else null
	menu.bindings = presentation.bindings if presentation != null else AirdriftBindings.make()
	var config := GSMenuConfig.new()
	config.brand_mark = "air"
	config.brand_name = "drift"
	config.leave_text = "Quit game"
	var _layered := config.load_layered()
	menu.config = config
	menu.help_action = &"airdrift_help"
	menu.theme_action = &"airdrift_theme_next"
	menu.scoreboard_action = &"airdrift_scoreboard"
	# The console has the keyboard while it is open, and so does the zone editor's Escape.
	menu.busy = func() -> bool:
		return (presentation != null and presentation.swallows_input()) \
			or (zone_editor != null and zone_editor.is_open)
	add_child(menu)
	var _set := menu.setup()
	AirdriftMenuPages.install(menu, self)
	if map_import != null:
		var _row := GSMapImport.add_menu_row(menu, map_import)
	_follow_hud()
	# The console after the menu, so GSConsoleKit registers it as one of the menu's
	# overlays: opening it then stops the runner through `overlays_changed` below.
	if presentation != null:
		presentation.build_console(menu)

	menu.overlays_changed.connect(func(_open: bool) -> void: _refresh_suspended())
	menu.click_to_play.connect(func() -> void:
		_awaiting_click = true
		_say_click_to_play())
	menu.action_requested.connect(func(id: StringName) -> void:
		if id == &"leave":
			_leave())
	# M: the map list (gs-menu's map menu). Solo a choice changes the map here; connected the
	# server decides, by the owner's `sv_map_menu_flag`, and anybody without it gets a vote
	# (gs-vote's map menu, wired in [AirdriftModule]). By name, so a client shell older than the
	# map menu still runs the game without it.
	if menu.has_method(&"use_maps"):
		var maps: Variant = menu.call(&"use_maps", func() -> Array: return AirdriftGame.menu_rows(game.map_rows(), GSMapSuggested.shown(presentation.settings if presentation != null else null)) if game != null else [],
			change_from_menu)
		if maps is Object:
			(maps as Object).set(&"title", "Change map")
	menu.layout_editor.saved.connect(func(text: String) -> void:
		if presentation != null and presentation.settings != null:
			var _saved := presentation.settings.set_value(&"hud_positions", text)
	)
	menu.theme_changed.connect(func(palette: GSMenuPalette) -> void:
		apply_theme(palette)
		if hud != null:
			hud.notice("Theme: %s" % palette.display_name)
	)
	_setup_store_page()
	_wire_scoreboard()
	_refresh_menu_words()

	flashlight = AirdriftFlashlight.new()
	flashlight.name = "Flashlight"
	flashlight.toggled.connect(func(on: bool) -> void:
		if presentation != null:
			presentation.on_flashlight(on)
	)
	add_child(flashlight)

	if presentation != null and presentation.settings != null:
		presentation.settings.changed.connect(
			func(_key: StringName, _value: Variant, _why: StringName) -> void: apply_client_settings()
		)


## The app's Store page, which GameSpice Game only adds by itself to a menu it built. By name, so an older shell goes without.
func _setup_store_page() -> void:
	if platform == null or not platform.has_method(&"add_store_panel"):
		return
	var _page: Variant = platform.call(&"add_store_panel", menu, func() -> String:
		var auth: Object = GSRegistry.get_node_service(&"gs_auth_client")
		return str(auth.call(&"account_key")) if auth != null and auth.has_method(&"account_key") else "")


## The Tab board. A timer server's board is not kills and deaths: it is each runner's style,
## their best time here and where it places them, beside how long they have been on and their
## ping. Online those come from the server (gs-server's roster, with this game's columns
## added by [AirdriftModule]); offline, from the local game, which works them out the same way.
##
## [b]A server from before the roster sends nothing[/b], and a board waiting on a feed that
## never comes is an empty box; with a link that has no roster the board draws what this
## client knows instead, which is every player and none of their pings.
func _wire_scoreboard() -> void:
	var board := menu.scoreboard
	board.title_text = "Zee's Airdrift"
	board.columns = [
		{"key": &"name", "title": "Runner", "width": 3.0},
		{"key": &"style", "title": "Style", "width": 1.4},
		{"key": &"best", "title": "Best", "width": 1.3, "align": HORIZONTAL_ALIGNMENT_RIGHT,
			"format": func(v: Variant, _row: Dictionary) -> String:
				return GSTimerRun.format_time(float(v)) if v != null and float(v) > 0.0 else "—"},
		{"key": &"rank", "title": "Rank", "align": HORIZONTAL_ALIGNMENT_RIGHT,
			"format": func(v: Variant, row: Dictionary) -> String:
				if v == null or int(v) <= 0:
					return "—"
				return "%d / %d" % [int(v), int(row.get("of", 0))] if int(row.get("of", 0)) > 0 else str(int(v))},
		# Seconds connected, not a run: titled "Time" next to Best and Rank it read as the run timer.
		{"key": &"seconds", "title": "Played", "kind": GSMenuScoreboard.KIND_DURATION},
		{"key": &"ping", "title": "Ping", "kind": GSMenuScoreboard.KIND_PING},
	]
	# Fastest first; nobody with a time after everybody with one.
	board.sort_with = func(a: Dictionary, b: Dictionary) -> bool:
		var ta := float(a.get("best", -1.0))
		var tb := float(b.get("best", -1.0))
		if (ta > 0.0) != (tb > 0.0):
			return ta > 0.0
		if ta > 0.0 and not is_equal_approx(ta, tb):
			return ta < tb
		return str(a.get("name", "")).naturalnocasecmp_to(str(b.get("name", ""))) < 0
	board.decorate = func(row: Dictionary) -> void:
		if bool(row.get("ghost", false)):
			row["name"] = "%s  (the record)" % str(row.get("name", ""))
	if not _offline and link != null and link.has_signal(&"scoreboard_received"):
		board.feed_from(link)
	else:
		board.source = board_snapshot


## The board from this client's own world: offline, and against a server with no roster.
## Public so a suite can read it.
func board_snapshot() -> Dictionary:
	var rows: Array = []
	var here := int((Time.get_ticks_msec() - _started_msec) / 1000)
	if game != null:
		for id: StringName in game.players:
			var who: AirdriftPlayer = game.players[id]
			var row := game.board_fields(id) if game.authoritative else {}
			row.merge({"id": String(id), "name": who.display_name, "seconds": here if who == player else -1,
				"ping": -1, "you": who == player, "bot": who.replay != null}, true)
			rows.append(row)
	var map_name := game.maps.current.label() if game != null and game.maps != null and game.maps.current != null else ""
	return {"server": {"name": "Airdrift", "game": "offline" if _offline else "", "map": map_name}, "players": rows}


func overlay_open() -> bool:
	return menu != null and menu.any_open()


## M, as the key does: gs-menu's map menu. Solo it is this game's catalogue (every map, not
## the rotation); connected the server's list, which a player without the owner's flag sees as
## a vote. For the menu screenshots.
func open_map_list() -> void:
	if menu != null and menu.has_method(&"open_maps"):
		menu.call(&"open_maps")


## Solo: [param id] now, fetched first when it is delivered content. Connected a client never
## changes its own world (the server would correct it back every tick); the server's map menu
## decides there.
func change_from_menu(id: StringName) -> GSResult:
	if not _offline:
		return GSResult.fail(GSError.CODE_STATE, "The server changes the map.")
	return await game.change_map(id)


## Opens help, over the menu if the menu is open — closing it goes back there.
func open_help() -> void:
	if menu == null:
		return
	menu.open_help(rules.get("commands", []), not _offline)


## Where the player is, and what Leave says, for the menu's sidebar.
func _refresh_menu_words() -> void:
	if menu == null or menu.screen == null:
		return
	menu.screen.subtitle = menu_where()
	menu.screen.set_action_text(&"leave", menu_leave_label())

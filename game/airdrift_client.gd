extends "airdrift_client_netcode.gd"

func _ready() -> void:
	# First, before anything can be drawn: the map arrives after this node is in the tree.
	_build_gate()

	link = platform.link as Node
	_offline = platform.offline

	game = AirdriftGame.new()
	game.name = "Game"
	var config := AirdriftConfig.new()
	# The family's layered configuration: exported defaults < JSON < environment < argv.
	# It was missing here, so a client was the one thing in this repository that could
	# not be configured at all -- `--airdrift-initial-map surf_kitsune` reached the server
	# and the suites and went nowhere on the client, which always played whatever the
	# export happened to default to. The layers are read BEFORE the two lines below,
	# because those two are not preferences: a client is not the authority whatever a
	# config file says.
	var layered := config.load_layered()
	if not layered.ok:
		GSLog.warn("g2g.client", "the configuration did not load cleanly",
			{"why": layered.error.message})

	# Alone, nobody is waiting for the next map: no clock, unless one was configured.
	if _offline:
		config.map_seconds = config.offline_map_seconds

	# A client is never the authority. Its timer is a display; its records go nowhere.
	config.authoritative = _offline
	config.initial_map = config.initial_map if _offline else &""
	game.config = config
	# Maps copied in by hand are the player's own: offered alone, never named to a server.
	AirdriftMapCatalogue.list_local = _offline
	if _offline:
		_offer_solo_maps()
	game.covered = _covered
	AirdriftMapErrorCover.wire(game, self, _on_first_map_failed)
	add_child(game)
	if _offline:
		_offer_collection()
		# Solo: a converted map dragged onto the window joins M as "(local)".
		_watch_map_drops()
	_wire_gate_to_maps()

	# Connected before anything can create a player. `JOIN` is what creates the local
	# one and it arrives after `HELLO` has already said who we are — see [method _watch].
	game.player_added.connect(_on_player_added)

	presentation = AirdriftPresentation.new()
	presentation.name = "Presentation"
	presentation.client = self
	add_child(presentation)
	GSLog.result("g2g.client", "the presentation layer", presentation.setup())
	_wire_chat_window()
	_build_overlays()
	if _offline:
		_build_workbench()

	# Every effect drawn is somewhere on the map that just went away, and the landing
	# watcher would otherwise read the first frame on the new one as a fall.
	game.map_ready.connect(func(map: GSMapDef) -> void: presentation.on_map_changed(map.id if map != null else &""))
	AirdriftMapConfig.wire_client(platform, game)
	game.map_ready.connect(func(map: GSMapDef) -> void:
		if map != null:
			platform.map_changed(String(map.id)))

	_build_ragdolls()
	_build_killcam()
	_build_zone_tools()

	if _offline:
		for _i in range(60):
			await get_tree().process_frame
			if game.maps != null and game.maps.current != null:
				break
		player = game.add_player(&"local", "Player", true)
		_watch(&"local")
	else:
		var netted := _build_netcode()
		GSLog.result("g2g.client", "netcode", netted)
		if netted.ok and link != null:
			_start_remote_workbench()

	# The server browser. Built on every client, connected or not: looking for a
	# server is what you do when you are not on one, and a browser that only existed
	# while you were already playing would be a browser nobody could reach.
	servers = AirdriftBrowser.new()
	servers.name = "Servers"
	add_child(servers)

	var listed := servers.setup()
	GSLog.result("g2g.client", "the server browser", listed)

	# The player's own equipped actions once signed in, the starter set until then.
	GSLog.result("g2g.client", "avatar actions", platform.add_avatar_actions(net, _avatar_figure))

	_grab_mouse()
	set_process(true)


## Z: GameSpice Timer's zone editor, which also draws the zones a player is shown. Solo it edits this game's own
## zones and saves beside them; connected it shows the server's set and sends each edit for an admin check.
func _build_zone_tools() -> void:
	zone_editor = GSTimerZoneEditor.new()
	zone_editor.name = "ZoneEditor"
	zone_editor.world_parent = self
	zone_editor.show_when_closed = true
	var tool := zone_editor.tool
	tool.unit_metres = AirdriftUnits.to_metres(1.0)
	tool.max_height_units = game.config.zone_editor_max_height
	tool.max_number = game.config.zone_editor_max_number
	if _offline:
		zone_editor.manager = game.timers
		tool.session = GSTimerZoneEditSession.new(game.timers)
		tool.session.save_path_fn = func(id: StringName) -> String: return AirdriftGame.user_zones_path(id)
		tool.session.map_id_fn = func() -> StringName:
			return game.maps.current.id if game.maps != null and game.maps.current != null else &"map"
		tool.session.saved.connect(func(_path: String) -> void: GSWeb.sync_filesystem())
	else:
		# Not before the server has said hello: it takes nothing from a peer it has not seated.
		zone_editor.send_fn = func(bytes: PackedByteArray) -> void:  # hot-script: hook callback for events, setup or a script override, not on a traced tick path. Per-tick work here: WRITE IT IN RUST.
			if bridge != null and bridge.local_player_id > 0:
				bridge.ask_zones(bytes)
	zone_editor.message.connect(func(text: String, _ok: bool) -> void:
		if hud != null:
			hud.notice(text))
	zone_editor.zones_changed.connect(func(zones: GSTimerZoneSet) -> void:
		if zones != null and zones != game.timers.zones:
			game.timers.set_zones(zones))
	add_child(zone_editor)
	game.map_ready.connect(func(_map: GSMapDef) -> void: _adopt_map_zones())
	# The first map may already be up: an offline game loads it inside its own _ready.
	if game.maps != null and game.maps.current != null:
		_adopt_map_zones()


## This map's own zones until the server's arrive (a server without the editor never sends any).
func _adopt_map_zones() -> void:
	zone_editor.adopt(game.timers.zones)
	zone_editor.request_sync()
	# Also reached for a first map that was up before anything connected to map_ready.
	_refresh_menu_words()


func open_menu(page: StringName = &"") -> void:
	if menu == null:
		return
	_refresh_menu_words()
	menu.open(page)

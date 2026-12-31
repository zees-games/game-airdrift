extends "airdrift_net_bridge_world.gd"

func attach(p_game: AirdriftGame, p_net: GSNetManager, link_parent: Node) -> GSResult:
	if p_game == null or p_net == null or link_parent == null:
		return GSResult.fail(GSError.CODE_INVALID, "A bridge needs all three.")

	if p_game.authoritative != p_net.is_server:
		return GSResult.fail(
			GSError.CODE_STATE,
			"The game and the manager disagree about who is authoritative.",
			"game=%s net.is_server=%s" % [p_game.authoritative, p_net.is_server]
		)

	game = p_game
	net = p_net

	_entities = Node.new()
	_entities.name = "Entities"
	add_child(_entities)

	for style in game.timers.styles_in_order():
		_style_ids.append(style.id)

	net.send_fn = _send

	var registered := _register_messages()
	if not registered.ok:
		return registered

	link = AirdriftNetLink.attached_to(link_parent, self, net.is_server)
	# Not a bare add_child: the link must sit under the server node (RPCs route by path) yet die
	# with this bridge, or a module reload leaves a second link and every RPC is lost silently.
	GSGameLink.attach(link, link_parent, self, AirdriftNetLink.NODE_NAME)

	_build_map_sync()

	# Both ends tick through server_tick / client_tick; a client game running its own loop
	# would simulate the local player twice a tick.
	game.external_tick = true

	# Lag-compensated hulls (mp_solidplayers_unlag), one rule on both ends: see AirdriftHullView.
	game.hull_view = AirdriftHullView.new(game, self, net.is_server)

	if net.is_server:
		_connect_server()

	return GSResult.success(self)


func _register_messages() -> GSResult:
	var event := net.messages.register(
		AirdriftEvent.NAME, AirdriftEvent, GSNetMessage.Delivery.RELIABLE, GSNetMessage.Direction.TO_CLIENT
	)
	if not event.ok:
		return event
	var request := net.messages.register(
		AirdriftRequest.NAME, AirdriftRequest, GSNetMessage.Delivery.RELIABLE, GSNetMessage.Direction.TO_SERVER
	)
	if not request.ok:
		return request

	net.messages.on(AirdriftEvent.NAME, _on_event)
	net.messages.on(AirdriftRequest.NAME, _on_request)

	return GSResult.success(null)


func describe() -> Dictionary:
	return {
		"server": net.is_server if net != null else false,
		"players": _behaviours.size(),
		"ready_peers": _ready_peers.size(),
		"local": local_player_id,
		"tick": _tick,
		"link": link.describe() if link != null else {},
		"map_sync": (
			map_host.describe() if map_host != null
			else map_client.describe() if map_client != null else {}
		),
	}

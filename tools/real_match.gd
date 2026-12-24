extends GSGameRealMatch

const AirdriftBots := preload("../game/airdrift_bots.gd")
const AirdriftPlayer := preload("../game/airdrift_player.gd")
const AirdriftRouteBot := preload("../game/airdrift_route_bot.gd")
const AirdriftSurfCourse := preload("../game/airdrift_surf_course.gd")

## Airdrift's real-match capture on gs-game's shared GSGameRealMatch (docs/real-match.md there): the shipped client offline with bots, one stretch of play.
## The game has no map picker, so it plays the map it boots into.

## Airdrift's player has no is_alive() and the game has no match node: it is playing once the client holds its player.
func _is_live() -> bool:
	var p: Variant = client.get("player")
	return p != null and is_instance_valid(p)

func _armed(me: Node, _clip: String) -> bool:
	return me != null and is_instance_valid(me) and me == client.get("player")

## The shipped surf_mesa is a delivered pack the GPU boxes cannot fetch, so the capture boots into a map the game ships (AIRDRIFT_INITIAL_MAP, the client's own layered setting).
func _configure_client(c: Node) -> void:
	super._configure_client(c)
	OS.set_environment("AIRDRIFT_INITIAL_MAP", "surf_g2g_intro")

## Surfers are plain Node3Ds, not physics characters: the menu background still frames the player and the bots.
func _background_actors() -> Array:
	return root.find_children("*", "Node3D", true, false).filter(
		func(n: Node) -> bool: return n is AirdriftPlayer and (n as Node3D).is_visible_in_tree())


## The client has no map picker (change_from_menu takes another signature): the capture plays the map it boots into.
func _default_maps() -> PackedStringArray:
	return PackedStringArray(["boot"])


func _change_map(_map_id: String, _mode: String) -> GSResult:
	return GSResult.success(null)


## The player's sampler, replaced by the bots' own surf driver: sample() is asked once per tick, so the pilot sees the same ticks it would on a bot, and the view follows the command's yaw. A walk-forward driver runs the player into the first wall; surfing needs the ramps.
class SurfSampler extends GSFpsSampler:
	var me: AirdriftPlayer = null
	var bots: AirdriftBots = null
	var pilot: GSBotSurfPilot = null
	var route: AirdriftRouteBot = null

	func sample(delta: float = 0.0) -> GSFpsCommand:
		var state := me.controller.state
		var command: GSFpsCommand = null
		if pilot != null:
			command = pilot.command(state)
		elif route != null:
			route.pull()
			command = route.command(state, me.get_world_3d().direct_space_state, me.controller.tunables, delta)
			route._push()
		else:
			command = GSFpsCommand.new()
		yaw = command.yaw
		pitch = command.pitch
		return command


## Bots on the course (the client's offline_bots export does not exist in this game) and the player on the bots' surf driver, so the run timer starts and the clip shows surfing.
func _arm(clip: String) -> Node:
	var me: Node = await super._arm(clip)
	if me == null:
		return null
	var game: Object = client.get("game")
	var layer: AirdriftBots = game.bots
	for i in bots:
		layer.add_bot("Bot%d" % (i + 1))
	var player := me as AirdriftPlayer
	var driver := SurfSampler.new(player.controller.tunables)
	driver.me = player
	driver.bots = layer
	if layer.mode == &"pilot" and layer._cache != null:
		var pilot := GSBotSurfPilot.new().share_cache(layer._cache)
		pilot.sim = (layer.course as AirdriftSurfCourse).simulator_for(player.controller, game.mechanics)
		pilot.score = layer.course.score
		pilot.horizon = layer.veto_horizon
		pilot.reset()
		driver.pilot = pilot
	elif layer.mode == &"route" and not layer._route_points.is_empty():
		driver.route = AirdriftRouteBot.new(layer._route_points, layer.course.goal_centre)
	if layer.course != null:
		player.teleport(layer.course.start, layer.course.start_yaw)
	player.sampler = driver
	return me


func _drive(_me: Node, _i: int) -> void:
	pass

extends GSGameRealMatch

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

## The client has no map picker (change_from_menu takes another signature): the capture plays the map it boots into.
func _default_maps() -> PackedStringArray:
	return PackedStringArray(["boot"])


func _change_map(_map_id: String, _mode: String) -> GSResult:
	return GSResult.success(null)


## A surf run is driven by the player: hold forward so the clip shows the run (the timer starting, speed climbing), not a player idling in the start zone.
func _arm(clip: String) -> Node:
	var me: Node = await super._arm(clip)
	if me != null:
		for action in [&"gs_fps_forward"]:
			Input.action_press(action)
	return me

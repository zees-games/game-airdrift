extends GSGameRealMatch

## Airdrift's real-match capture on gs-game's shared GSGameRealMatch (docs/real-match.md there): the shipped client offline with bots, one stretch of play.
## The game has no map picker, so it plays the map it boots into.

## Airdrift's player has no is_alive() and the game has no match node: it is playing once the client holds its player.
func _is_live() -> bool:
	var p: Variant = client.get("player")
	return p != null and is_instance_valid(p)

func _armed(me: Node, _clip: String) -> bool:
	return me != null and is_instance_valid(me) and me == client.get("player")

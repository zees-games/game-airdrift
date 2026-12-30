extends RefCounted
## Every player drawn for a frame, by gs-sim's GSSimAirdriftPresent: rig, cameras, beacon, then the pose and the hat on it.

static var _native: RefCounted = GSNativeHooks.make(&"GSSimAirdriftPresent", "Airdrift draws no player")


## Presents [param players] (id to AirdriftPlayer). A player whose class overrides `present` is presented by it, unless
## [param stock]: the stock method itself is asking.
# native-twin: GSSimAirdriftPresent.present
static func present(players: Dictionary[Variant, Variant], delta: float, stock := false) -> void:
	if _native == null:
		return
	var posed: Array[Variant] = _native.present(players, delta, stock)
	GSHumanoidFigureBatch.animate_all(posed[0], posed[1], posed[2])
	_native.hats(players)

extends RefCounted
## Every player drawn for a frame, by gs-sim's GSSimAirdriftPresent: rig, cameras, beacon, then the pose and the hat on it.

const NATIVE := &"GSSimAirdriftPresent"

static var _native: RefCounted = null
static var _missing := false


## Presents [param players] (id to AirdriftPlayer). A player whose class overrides `present` is presented by it, unless
## [param stock]: the stock method itself is asking.
static func frame(players: Dictionary, delta: float, stock := false) -> void:  # perf-lint: allow untyped_array the game's own table, one a frame
	if _native == null:
		if _missing:
			return
		if not ClassDB.class_exists(NATIVE):
			_missing = true
			push_error("Airdrift draws its players in gs-sim, and this build has no %s." % NATIVE)
			return
		_native = ClassDB.instantiate(NATIVE)
	var posed: Array = _native.call(&"present", players, delta, stock)  # perf-lint: allow dynamic_call one a frame, for every player
	GSHumanoidFigureBatch.animate_all(posed[0], posed[1], posed[2])
	_native.call(&"hats", players)  # perf-lint: allow dynamic_call one a frame, for every player

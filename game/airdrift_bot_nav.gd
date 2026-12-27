extends RefCounted

## A route for the rule-based bots across a map nobody wrote a route for, from gs-npc-ai's
## navigation annotations (`GSNpcAiNavAnnotator`): the links it finds (a drop off a ledge, a jump
## up onto one, a jump across a gap) joined to the walkable mesh into one graph, and the way
## through it from the spawn to the goal as the points [code]airdrift_route_bot.gd[/code] drives.
##
## [b]Why the bots had none.[/b] Only bhop_grove has a route file, so every other map's bot aimed
## straight at the finish and stopped at the first wall. The mesh alone does not help on a bhop
## map: every block is an island, so a walked path ends at the edge of the first one. The links
## are what join the islands, and a link is also what tells the bot WHERE to jump.
##
## [b]Never in a tick.[/b] A map's colliders are parsed in one engine call (milliseconds); the
## bake runs on a worker thread where there are threads; the annotator is a [GSJob] stepped a
## few items at a time; the avoid rule is asked polygon by polygon over a cursor. Every
## [method step] takes a budget in microseconds and returns when it is spent, so a server calls
## it once a tick with a millisecond and carries on. The graph, the search and the thinning are
## gs-sim's ([code]GSSimAirdriftNav[/code]); without it there is no plan and bots go straight. The annotations are cached by their own key
## ([method GSNpcAiNavAnnotator.cache_key]), and the baked mesh by the map id and a digest of its
## geometry (gs-bot's [GSBotNav] cache), so a round change on a map the server has seen skips both.
##
## [b]A walk through polygons, a link through a node of its own.[/b] Each polygon of the mesh is
## a node of an [AStar3D] at its centre, joined to its neighbours. A link is a node midway
## between its two ends with a weight over 1, so the search prefers a walk to a jump and a drop to
## a gap; a jump the bot can miss is a worse bargain than a longer walk. Weights are by kind
## ([constant WEIGHTS]); change them there.
##
## [b]When the goal cannot be reached[/b] (a staged map's finish is behind doors this graph does
## not know, a surf map is ramps the mesh left out) the route ends at the reachable polygon
## nearest the goal, and the bot aims at the goal from there as it always did.

const CHANNEL := "g2g.bots.nav"

enum State { IDLE, BAKING, ANNOTATING, GRAPH, PLAN, READY, FAILED }

const NATIVE := &"GSSimAirdriftNav"

## Cost of crossing a link, as a multiple of walking the same distance. Its keys are the link kinds
## a bot follows: a ladder, a teleport and a ride are declared by a game, and this one declares none.
## A drop is the cheapest
## (nothing to miss), a jump up is a jump the bot must time, and a gap is the one that kills a run.
const WEIGHTS := {
	GSNpcAiNavAnnotations.LINK_DROP: 1.5,
	GSNpcAiNavAnnotations.LINK_JUMP_UP: 3.0,
	GSNpcAiNavAnnotations.LINK_JUMP_GAP: 4.0,
}
## A gap is judged at this multiple of the running speed: the route bot chains hops and strafes
## in the air, and a bhop map's gaps are laid out for a player who has gained speed, so the
## walking reach (about 3 m) is shorter than every block's gap on them.
const GAP_SPEED := 2.5

const CELL := 0.175
const CELL_HEIGHT := 0.1
## Items of the annotator a step (its `slice`). A slice of 24 cost 45 ms at its worst on a large
## map (the outline, a dozen rays an item); 4 keeps a step well inside a tick's share.
const SLICE := 1
## How far apart polygon lookups search, and the grid they search, metres.
const GRID := 2.0
## How far a link's end may be from the polygon it is snapped to, metres.
const SNAP := 1.5
## Thinning: a walked point stays when the walk would otherwise cut it by more than this.
const TOLERANCE := 0.5
## Metres within which a walked point is passed, a link's ledge, and its landing.
const WALK_RADIUS := 1.5
const LEDGE_RADIUS := 0.6
const LANDING_RADIUS := 0.9

var state: State = State.IDLE
## The route-bot points, once [constant State.READY]; empty when there is no way.
var points: Array[Dictionary] = []
var annotations: GSNpcAiNavAnnotations = null
## Where the work is and what it cost, for [method describe]: milliseconds per phase, the
## slowest single step, and whether the annotations came from the cache.
var phase_ms: Dictionary = {}
var worst_step_ms := 0.0
var worst_by_phase: Dictionary = {}
var from_cache := false
## Whether the walkable mesh came from the bake cache.
var mesh_from_cache := false
var reached_goal := false
## Polygons the spawn can walk or jump to, for [method describe].
var reachable_count := 0
var link_edges := 0
var failure := ""

var _mesh: NavigationMesh = null
var _baker: GSBotNav = null
var _world: World3D = null
var _body: GSFpsTunables = null
var _start := Vector3.ZERO
var _goal := Vector3.ZERO
var _seeds := PackedVector3Array()
var _cache_dir := ""
## Whether a point is somewhere the course puts a bot back from (a pit, below the floor): a
## floor there is on the mesh and a drop onto it is a link, and both are a death, not a route.
var _avoid: Callable = Callable()
var _generation := 0
var _baked := false
var _job: GSNpcAiNavAnnotator = null
var _started_us := 0
var _phase_started_us := 0

var _native: RefCounted = null
var _centres := PackedVector3Array()
## One byte a polygon and one a link: where [member _avoid] says no bot goes.
var _blocked := PackedByteArray()
var _link_blocked := PackedByteArray()
var _blocked_count := 0
var _cursor := 0
var _step_no := 0


## Starts the work for the map under [param root], whose physics are in [param world]: a body as [param body]
## moves, from [param start] to [param goal] (metres). Spawns are the seeds that decide which floors count.
## [param cache_dir] keeps annotations by key and the baked mesh under [param map_id] (empty is no mesh cache).
func begin(root: Node3D, world: World3D, body: GSFpsTunables, start: Vector3, goal: Vector3,
		seeds: PackedVector3Array, cache_dir: String, avoid: Callable = Callable(), map_id: String = "") -> void:
	cancel()
	_generation += 1
	_world = world
	_body = body
	_start = start
	_goal = goal
	_seeds = seeds
	_cache_dir = cache_dir
	_avoid = avoid
	_started_us = Time.get_ticks_usec()
	_phase_started_us = _started_us

	# GSBotNav parses, bakes and keeps the mesh by map id and geometry digest; its cells are CELL and CELL_HEIGHT.
	_baker = GSBotNav.new()
	_baker.cache_dir = cache_dir.path_join("mesh")
	_baker.cache_id = map_id
	var agent := {"radius": body.radius, "height": body.stand_height, "climb": body.step_height, "slope": body.max_slope_angle}
	# Set first: a cache hit calls _on_baked before bake_in_background returns.
	state = State.BAKING
	var started := _baker.bake_in_background(root, agent, 0, [], _on_baked.bind(_generation))
	phase_ms["parse"] = _lap()
	if not started.ok and state != State.FAILED:
		_fail("bake: %s" % started.error.message)


## Abandons the work (a map change). A bake still on its thread lands on nothing.
func cancel() -> void:
	_generation += 1
	state = State.IDLE
	points = []
	annotations = null
	_job = null
	_mesh = null
	_baker = null
	_baked = false
	mesh_from_cache = false
	_native = null
	_centres = PackedVector3Array()
	_blocked = PackedByteArray()
	_link_blocked = PackedByteArray()
	_blocked_count = 0
	link_edges = 0
	reachable_count = 0
	phase_ms = {}
	worst_step_ms = 0.0
	worst_by_phase = {}
	from_cache = false
	reached_goal = false
	failure = ""


func is_working() -> bool:
	return state != State.IDLE and state != State.READY and state != State.FAILED


func _on_baked(res: GSResult, generation: int) -> void:
	if generation != _generation:
		return
	if not res.ok:
		_fail("bake: %s" % res.error.message)
		return
	_mesh = _baker.mesh
	mesh_from_cache = _baker.last_bake_cached
	_baked = true


## Works until [param budget_usec] is spent or there is nothing left. True while there is more.
func step(budget_usec: int) -> bool:
	var deadline := Time.get_ticks_usec() + budget_usec
	while is_working():
		var began := Time.get_ticks_usec()
		match state:
			State.BAKING:
				if not _baked:
					return true
				_finish_bake()
			State.ANNOTATING:
				_step_annotating()
			State.GRAPH:
				_step_graph(deadline)
			State.PLAN:
				_plan()
		var took := (Time.get_ticks_usec() - began) / 1000.0
		worst_step_ms = maxf(worst_step_ms, took)
		var phase: String = State.keys()[state].to_lower()
		worst_by_phase[phase] = maxf(float(worst_by_phase.get(phase, 0.0)), took)
		if Time.get_ticks_usec() >= deadline:
			break
	return is_working()


func _lap() -> float:
	var now := Time.get_ticks_usec()
	var ms := snappedf((now - _phase_started_us) / 1000.0, 0.1)
	_phase_started_us = now
	return ms


func _fail(why: String) -> void:
	failure = why
	state = State.FAILED
	points = []
	GSLog.warn(CHANNEL, "bots cannot plan through this map", {"why": why})


# --- Bake and annotate ---------------------------------------------------------

func _finish_bake() -> void:
	phase_ms["bake"] = _lap()
	if _mesh.get_polygon_count() == 0:
		_fail("the bake found nowhere to walk")
		return
	if not ClassDB.class_exists(NATIVE):
		_fail("this build's gs-sim has no %s" % NATIVE)
		return
	_job = GSNpcAiNavAnnotator.new(_mesh, _world)
	_job.agent_radius = _body.radius
	_job.stand_height = _body.stand_height
	_job.climb = _body.step_height
	# What a jump is asked to make: the same limits AirdriftReach holds the courses to, with a tenth
	# off so a link is one the bot clears with room, not one it clears by luck.
	_job.jump_up = _body.climb_limit()
	_job.gap_max = _body.jump_reach(0.0, _body.max_speed * GAP_SPEED) * 0.9
	_job.slice = SLICE
	_job.seeds = _seeds
	# Links only. A bot hides nowhere and holds nothing, so what the annotator spends most of its
	# time on (watchers, spots, the routes that find chokepoints) is turned down to the least it
	# will take, and the key says so (the settings are in it).
	_job.watchers = 4
	_job.routes = 0
	_job.max_candidates = 16
	_job.max_hiding = 4
	var key := _job.cache_key()
	var path := "%s/%s.json" % [_cache_dir, key]
	var cached := GSNpcAiNavAnnotations.load_file(path, key)
	if cached.ok:
		annotations = cached.value
		from_cache = true
		phase_ms["annotate"] = _lap()
		state = State.GRAPH
		_cursor = 0
		_step_no = 0
		return
	state = State.ANNOTATING


func _step_annotating() -> void:
	if _job.step():
		return
	phase_ms["annotate"] = _lap()
	if not _job.result.ok:
		_fail("annotation failed: %s" % _job.result.error.message)
		return
	annotations = _job.result.value
	var saved := annotations.save("%s/%s.json" % [_cache_dir, _job.cache_key()])
	if not saved.ok:
		GSLog.debug(CHANNEL, "annotations not cached", {"error": saved.error.message})
	state = State.GRAPH
	_cursor = 0
	_step_no = 0


# --- The graph and the way -------------------------------------------------------
#
# Step 0 hands gs-sim the mesh, 1 asks the avoid rule about each polygon, 2 about each link's
# ends (both cursors), 3 builds the graph.

func _step_graph(deadline: int) -> void:
	match _step_no:
		0:
			_native = ClassDB.instantiate(NATIVE)
			_centres = _native.load(_mesh)
			_blocked = PackedByteArray()
			_blocked.resize(_centres.size())
			_blocked_count = 0
			_link_blocked = PackedByteArray()
			_link_blocked.resize(annotations.links.size())
			_step_no = 1
			_cursor = 0
		1:
			var count := _centres.size() if _avoid.is_valid() else 0
			while _cursor < count and Time.get_ticks_usec() < deadline:
				if bool(_avoid.call(_centres[_cursor])):
					_blocked[_cursor] = 1
					_blocked_count += 1
				_cursor += 1
			if _cursor >= count:
				_step_no = 2
				_cursor = 0
		2:
			var count := annotations.links.size() if _avoid.is_valid() else 0
			while _cursor < count and Time.get_ticks_usec() < deadline:
				var link: Dictionary = annotations.links[_cursor]
				if WEIGHTS.has(int(link["kind"])) and (bool(_avoid.call(link["from"])) or bool(_avoid.call(link["to"]))):
					_link_blocked[_cursor] = 1
				_cursor += 1
			if _cursor >= count:
				_step_no = 3
		3:
			link_edges = _native.build(_blocked, annotations.links, _link_blocked, WEIGHTS, {"grid": GRID, "snap": SNAP})
			phase_ms["graph"] = _lap()
			state = State.PLAN


func _plan() -> void:
	var planned: Dictionary = _native.plan(_start, _goal, {
		"drop": GSNpcAiNavAnnotations.LINK_DROP, "gap": GSNpcAiNavAnnotations.LINK_JUMP_GAP,
		"tolerance": TOLERANCE, "walk": WALK_RADIUS, "ledge": LEDGE_RADIUS, "landing": LANDING_RADIUS})
	reachable_count = int(planned["reachable"])
	reached_goal = bool(planned["reached_goal"])
	if String(planned["failure"]) != "":
		_fail(String(planned["failure"]))
		return
	points.assign(planned["points"])
	phase_ms["plan"] = _lap()
	state = State.READY
	GSLog.info(CHANNEL, "bots have a route", {
		"points": points.size(), "reached_goal": reached_goal, "from_cache": from_cache,
		"links": annotations.link_counts(), "phases_ms": phase_ms, "worst_step_ms": snappedf(worst_step_ms, 0.1)})


func describe() -> Dictionary:
	return {
		"state": State.keys()[state].to_lower(), "points": points.size(), "reached_goal": reached_goal,
		"from_cache": from_cache, "reachable": reachable_count, "blocked": _blocked_count, "link_edges": link_edges, "polygons": _centres.size(), "phases_ms": phase_ms, "worst_step_ms": snappedf(worst_step_ms, 0.1), "worst_by_phase": worst_by_phase,
		"links": annotations.link_counts() if annotations != null else {}, "failure": failure,
	}

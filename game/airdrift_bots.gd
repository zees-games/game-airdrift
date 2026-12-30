extends Node

const AirdriftGame := preload("airdrift_game.gd")
const AirdriftPaths := preload("airdrift_paths.gd")
const AirdriftPlayer := preload("airdrift_player.gd")
const AirdriftRouteBot := preload("airdrift_route_bot.gd")
const AirdriftSurfCourse := preload("airdrift_surf_course.gd")
const AirdriftUnits := preload("airdrift_units.gd")

## The server's bots: players with no peer who ride one stage of the map, over and over, so a
## server somebody opens in a browser has somebody on the course and a newcomer has a line to
## watch.
##
## [b]What a bot rides.[/b] On a map with a surf cache (`maps/routes/<id>.surf.json`, written
## by `tools/surf_plan.tscn`) it rides the cache's first stage with gs-bot's [GSBotSurfPilot],
## planned and vetoed on a copy of its own motor ([method AirdriftSurfCourse.simulator_for]). On any
## other map it is the rule-based route bot ([code]airdrift_route_bot.gd[/code]) on the whole run,
## spawn to finish, along the map's route file when there is one: on a surf ramp that bot looks
## along the face and strafes into it, which is all this game had before the pilot, and on an
## A-frame it wedges on the ridge. Either way the stage is [AirdriftSurfCourse], read from the
## timer's zones, and it decides when the ride is over.
##
## [b]Put back, never filed.[/b] A bot has no timer ([method AirdriftGame.add_player] with
## [code]bot[/code]): a records board with a bot on it is a board nobody trusts, and its
## statistics and achievements are nobody's. So the timer's zones never move it either; the
## course does instead. Arriving in the next stage (or the finish, or a door into either), a
## pit, falling under the course, or [constant RIDE_SECONDS] without arriving all put it back at
## the stage's start, facing the way `!s<n>` faces a player, and the pilot starts a new ride.
##
## [b]Before the moves[/b] ([method drive] from `AirdriftGame._simulate_tick`): a command applied
## after them would be one tick late on every tick, which on a ramp the pilot planned to the
## tick is a different ride.
##
## How many there are is gs-server's [GSBotQuota] (`bot_quota`, default 0 here, so a timer
## server has no bots until its operator asks), kept in step by `AirdriftModule`.

const CHANNEL := "g2g.bots"

## Session ids from here up, clear of a person's and of the ghost's (u900000001).
const FIRST_SESSION := 900000101

## How far ahead a bot's pilot checks its own ride ([member GSBotSurfPilot.horizon]), in ticks;
## 0 rides the cache alone.
##
## [b]0 on a live server, deliberately.[/b] A bot is always put back at the stage's exact start,
## standing, so its ride is the same deterministic ride every time and the forecast never vetoes
## anything on it (surf_beginner stage 1: 0 vetoes in every measured run). What the forecast
## costs is real all the same, and it comes in lumps a server feels: a fresh 192-tick forecast at
## every ride start measured 36 ms in one tick, and a veto tries every action that far ahead
## (twelve times that), where a 128 Hz tick has 7.8 ms for everybody. Without it the pilot is a
## lookup a tick. What is lost is the recovery after somebody knocks a bot off its line (88 to 90
## against 94 to 95 of a hundred perturbed starts arriving, docs/routes.md): it falls, and is put
## back. A test or a tool can set 192 to put the veto back.
var veto_horizon: int = 0

## A ride that has not arrived after this long is stuck (wedged on a ridge, walking into a
## wall) and starts over.
const RIDE_SECONDS := 30.0

## A ride whose bot has gone this far (metres) from where it was SETTLE_SECONDS ago has not moved;
## it is wedged where the route bot's own unsticking failed, and starts over. Kept under the soak's
## ten-second stuck limit so a bot in a pocket is put back, not left there.
const SETTLE_SECONDS := 6.0
const SETTLE_RADIUS := 1.5

## What the route planner may spend of one tick, microseconds. Until it is done the bots go
## straight at the finish as they always did, so planning is never a wait; a tick is 7.8 ms at
## 128 Hz and one step of the annotator can overrun this (docs/routes.md).
const NAV_BUDGET_USEC := 2000

## Whether a map with no route file is planned through gs-npc-ai's navigation annotations
## (`airdrift_bot_nav.gd`) instead of aimed straight at the finish. The `bot_nav` cvar. Off by itself
## when gs-npc-ai is not in the project (a delivered shell may not carry it).
var use_nav: bool = true
## Where annotations (by their own key) and the baked meshes (by map id, in `mesh/`) are cached.
var nav_cache_dir := "user://g2g_nav"

var game: AirdriftGame = null

## Bot player ids, oldest first.
var ids: Array[StringName] = []

## Each bot's [Rider], by player id.
var _riders: Dictionary[StringName, Rider] = {}

## The stage every bot rides on this map, or null when the map has none a course can be read
## from (it then stands at the spawn).
var course: GSBotSurfCourse = null
## Which kind of ride the map gives: `&"pilot"` (a surf cache), `&"route"` (the rule-based
## route bot), or `&""` before a map or with no course.
var mode: StringName = &""
var stage := 0
var _course_map: StringName = &""
## The cache's lookup, loaded once a map and shared by every bot's pilot.
var _cache: GSBotSurfPilot = null
var _route_points: Array[Dictionary] = []
## gs-sim's `GSSimRouteBots` for this map (every route bot of a tick in one native call), or null.
var _native_routes: Object = null
## The route points [member _native_route_id] was written from.
var _native_points: Array[Dictionary] = []
var _native_route_id := -1
## Every bot's ride (`GSSimRideBook`): when it is over, and what it counted; a [Rider]'s own counts are as [method _pull]
## last read them.
var _book: RefCounted = GSNativeHooks.make(&"GSSimRideBook", "bots do not ride")
## Judges and drives every bot of a tick in one call, asking [method _wedged] and [method _finish] when a script overrides them.
var _rides: RefCounted = GSNativeHooks.make(&"GSSimAirdriftRides", "bots do not ride")
## The planner for this map, or null (off, no gs-npc-ai, or the map has a route file).
var nav: RefCounted = null
## Whether the route is still being planned; the bots stand until it is.
var _planning := false
var _next_session := FIRST_SESSION


## One bot's ride and its counts on this map.
class Rider:
	extends RefCounted
	var pilot: GSBotSurfPilot = null
	var route: AirdriftRouteBot = null
	## The map [member pilot] was made for.
	var map: StringName = &""
	## Written afresh every tick the bot is driven natively.
	var command := GSFpsCommand.new()
	var ticks := 0
	var rides := 0
	var arrived := 0
	var fell := 0
	var stuck := 0
	var usec := 0
	var worst_usec := 0
	var driven := 0
	var best := 0.0
	var far := 0.0
	var far_ride := 0.0
	var anchor := Vector3.INF
	var anchor_tick := 0
	## Its ride in the bots' `GSSimRideBook`, or -1.
	var slot := -1


## A bot, named [param display_name], at the stage's start. Null when the game refused it.
func add_bot(display_name: String) -> AirdriftPlayer:
	var id := StringName("u%d" % _next_session)
	_next_session += 1
	var player := game.add_player(id, display_name, false, null, true)
	if player == null:
		return null
	_ensure_course()
	ids.append(id)
	var rider := Rider.new()
	_riders[id] = rider
	_put_back(player, rider)
	return player


func remove_bot(id: StringName) -> void:
	ids.erase(id)
	var rider: Rider = _riders.get(id)
	if rider != null and rider.slot >= 0:
		_book.remove(rider.slot)
		rider.slot = -1
	_riders.erase(id)
	if game.players.has(id):
		game.remove_player(id)


## Whether [param id] is one of this layer's bots.
func is_bot(id: StringName) -> bool:
	return _riders.has(id)


## This tick's command for every bot, before the game moves anybody.
# native-twin: GSSimAirdriftRides.drive
func drive(step: float) -> void:
	if ids.is_empty() or _rides == null:
		return
	_ensure_course()
	_step_nav()
	AirdriftRouteBot.native_driven += _rides.drive(self, step, RIDE_SECONDS, SETTLE_SECONDS, SETTLE_RADIUS)


## A ride that ended, asked by [member _rides]: its bot back at the start, on a new one.
func _on_ride_over(player: AirdriftPlayer, rider: Rider) -> void:
	_pull(rider)
	_put_back(player, rider)
	_push(rider)


## Reads [param rider]'s counts out of the book, when that is where they are.
func _pull(rider: Rider) -> void:
	if rider.slot < 0:
		return
	var row: PackedFloat64Array = _book.row(rider.slot)
	rider.ticks = int(row[0])
	rider.rides = int(row[1])
	rider.arrived = int(row[2])
	rider.fell = int(row[3])
	rider.stuck = int(row[4])
	rider.usec = int(row[5])
	rider.worst_usec = int(row[6])
	rider.driven = int(row[7])
	rider.best = row[8]
	rider.far = row[9]
	rider.far_ride = row[10]
	rider.anchor = Vector3(row[11], row[12], row[13])
	rider.anchor_tick = int(row[14])


## Writes them back after the script changed them.
func _push(rider: Rider) -> void:
	if rider.slot < 0:
		return
	var spot := rider.anchor
	_book.set_row(rider.slot, PackedFloat64Array([rider.ticks, rider.rides, rider.arrived, rider.fell, rider.stuck, rider.usec,  # perf-lint: allow alloc only when a script takes over or reads the rider
		rider.worst_usec, rider.driven, rider.best, rider.far, rider.far_ride, spot.x, spot.y, spot.z, rider.anchor_tick]))


## A bot's command applied, and its cost and distance booked. An override sees [param rider]'s counts as they stand now.
# native-twin: GSSimRideBook.drove_one
func _finish(player: AirdriftPlayer, rider: Rider, command: GSFpsCommand, spent: int) -> void:
	player.controller.apply_command(command)
	_book.drove_one(rider.slot, player.controller.state.position, spent)


## Whether the bot has stayed within SETTLE_RADIUS of one spot for SETTLE_SECONDS.
# native-twin: GSSimRideBook.wedged
func _wedged(at: Vector3, rider: Rider) -> bool:
	return _book.wedged(rider.slot, at)


## Builds the course for the map that is loaded, once per map. Every bot is put back on it,
## because a bot riding last map's stage is a bot in mid-air over this one.
func _ensure_course() -> void:
	if game.maps == null or game.maps.current == null:
		course = null
		mode = &""
		return
	var id: StringName = game.maps.current.id
	if id == _course_map:
		return
	_course_map = id
	course = null
	mode = &""
	_cache = null
	_route_points = []
	_native_routes = null
	_native_points = []
	_native_route_id = -1
	_end_nav()

	var data := _stage_data(id)
	var why: Array = []
	if not data.is_empty():
		course = AirdriftSurfCourse.for_stage(game, stage, why)
		if course != null:
			_cache = GSBotSurfPilot.new()
			_cache.load_stage(data, AirdriftUnits.METRES_PER_UNIT)
			mode = &"pilot"
	if course == null:
		stage = 0
		course = AirdriftSurfCourse.for_stage(game, 0, why)
		if course != null:
			_route_points = AirdriftRouteBot.load_points(id, [])
			mode = &"route"
			if _route_points.is_empty():
				_begin_nav()
	if course == null:
		GSLog.info(CHANNEL, "no stage for the bots on this map; they stand at the spawn", {
			"map": String(id), "why": "; ".join(PackedStringArray(why.map(func(w: Variant) -> String: return str(w))))
		})
	else:
		GSLog.debug(CHANNEL, "bots ride", {"map": String(id), "mode": String(mode), "stage": stage})

	for bot_id: StringName in ids:
		var player: AirdriftPlayer = game.players.get(bot_id)
		var rider: Rider = _riders[bot_id]
		_pull(rider)
		_count_from_zero(rider)
		if player != null:
			_put_back(player, rider)
		_push(rider)


## Starts planning a route for this map, when the planner can run here.
func _begin_nav() -> void:
	if use_nav:
		_planning = true


func _start_nav() -> void:
	var path := AirdriftPaths.rebase("res://game/airdrift_bot_nav.gd")
	var have := false
	for entry: Dictionary in ProjectSettings.get_global_class_list():
		if entry["class"] == &"GSNpcAiNavAnnotator":
			have = true
			break
	if not have:
		GSLog.info(CHANNEL, "gs-npc-ai is not in this project; bots go straight at the finish")
		_planning = false
		return
	var script := load(path) as GDScript
	var player: AirdriftPlayer = game.players.get(ids[0])
	var map := game.current_map_node()
	if script == null or player == null or map == null:
		_planning = false
		return
	nav = script.new()
	nav.begin(map, map.get_world_3d(), player.controller.tunables, course.start, course.goal_centre,
		PackedVector3Array([course.start]), nav_cache_dir, _build_pit_mask, String(game.maps.current.id))


## A byte a point: whether a bot there would be put back by the course, in a pit or under the floor. One
## native call, or the course's own [code]event_at[/code] a point when it has to be asked in script.
func _build_pit_mask(at: PackedVector3Array) -> PackedByteArray:
	var events := PackedByteArray()
	var zones := course as AirdriftSurfCourse
	if zones != null:
		var still := PackedVector3Array()
		still.resize(at.size())
		events = zones.events_native(at, still)
	var probe := GSFpsState.new()
	var out := PackedByteArray()
	out.resize(at.size())
	for i in at.size():
		var event := 0
		if events.is_empty():
			probe.position = at[i]
			event = course.event_at(probe)
		else:
			event = events[i]
		out[i] = 1 if event == GSBotSurfCourse.EVENT_PIT or event == GSBotSurfCourse.EVENT_BELOW else 0
	return out


## Steps the planner inside its share of the tick, and adopts the route when it has one.
func _step_nav() -> void:
	if not _planning:
		return
	if nav == null:
		_start_nav()
		return
	if nav.step(NAV_BUDGET_USEC):
		return
	_planning = false
	_route_points = nav.points
	# Counted afresh: what a bot rode on the straight line while the plan was made is not what
	# the plan gets it.
	for bot_id: StringName in ids:
		var rider: Rider = _riders.get(bot_id)
		var player: AirdriftPlayer = game.players.get(bot_id)
		if player != null and rider != null:
			_pull(rider)
			_count_from_zero(rider)
			_put_back(player, rider)
			_push(rider)


func _end_nav() -> void:
	if nav != null:
		nav.cancel()
	nav = null
	_planning = false


## The counts describe() reports are this map's: a cost averaged over two maps' rides (one a
## route bot's raycasts, one a pilot's forecast) is nobody's cost.
static func _count_from_zero(rider: Rider) -> void:
	rider.rides = 0
	rider.arrived = 0
	rider.fell = 0
	rider.stuck = 0
	rider.usec = 0
	rider.worst_usec = 0
	rider.driven = 0
	rider.best = 0.0
	rider.far = 0.0
	rider.far_ride = 0.0


## The cache's first stage for map [param id], setting [member stage]; empty with no cache.
func _stage_data(id: StringName) -> Dictionary:
	var stages: Dictionary = AirdriftSurfCourse.read_cache(id).get("stages", {})
	var numbers: Array = stages.keys().map(func(k: Variant) -> int: return int(str(k)))
	numbers.sort()
	if numbers.is_empty():
		return {}
	stage = numbers[0]
	return stages[str(stage)]


## Back to the stage's start, standing, facing the way the stage faces, on a new ride.
func _put_back(player: AirdriftPlayer, rider: Rider) -> void:
	rider.ticks = 0
	rider.anchor = Vector3.INF
	rider.far_ride = 0.0
	rider.rides += 1
	if course == null:
		rider.pilot = null
		rider.route = null
		return
	player.teleport(course.start, course.start_yaw)
	player.controller.apply_command(GSFpsCommand.new())
	if mode == &"pilot":
		var pilot: GSBotSurfPilot = rider.pilot
		# A pilot of its own per bot (the forecast is one ride's), over the one shared lookup;
		# its simulator is a copy of THIS bot's motor, rebuilt after a map change.
		if pilot == null or pilot.sim == null or rider.map != _course_map:
			pilot = GSBotSurfPilot.new().share_cache(_cache)
			pilot.sim = (course as AirdriftSurfCourse).simulator_for(player.controller, game.mechanics)
			pilot.score = course.score
			pilot.horizon = veto_horizon
			rider.pilot = pilot
			rider.map = _course_map
		pilot.reset()
		rider.route = null
	else:
		rider.pilot = null
		var route := AirdriftRouteBot.new(_route_points, course.goal_centre)
		rider.route = route
		_bind_native(route)


## Gives [param route] a slot in this map's native route bots, writing the route there first when
## it is new (gs-sim's `route` module; without it route bots stand).
func _bind_native(route: AirdriftRouteBot) -> void:
	if not GSSim.has(&"route"):
		return
	if _native_routes == null:
		_native_routes = ClassDB.instantiate(&"GSSimRouteBots")
		_native_route_id = -1
	if _native_route_id < 0 or not is_same(_native_points, _route_points):
		_native_route_id = AirdriftRouteBot.register_route(_native_routes, _route_points, course.goal_centre)
		_native_points = _route_points
	route.bind_native(_native_routes, _native_route_id)


## Per bot, what it rode and what it cost: the pilot's (or route bot's) own time per driven
## tick, in microseconds. The bot's own move is not in it: a person's costs the same.
func describe() -> Dictionary:
	var bots: Array = []
	for id: StringName in ids:
		var r: Rider = _riders[id]
		_pull(r)
		var pilot := r.pilot
		var entry := {
			"id": String(id),
			"rides": r.rides, "arrived": r.arrived, "fell": r.fell,
			"stuck": r.stuck, "best_sec": r.best, "far_m": r.far,
			"usec_per_tick": float(r.usec) / float(maxi(r.driven, 1)),
			"worst_usec": r.worst_usec,
			"ticks_driven": r.driven,
		}
		if pilot != null:
			entry["pilot"] = pilot.describe()
		var route := r.route
		if route != null:
			route.pull()
			entry["route"] = {"index": route.index, "points": route.points.size(), "target": route.target()}
			var player: AirdriftPlayer = game.players.get(id)
			if player != null:
				entry["route"]["at"] = player.controller.state.position
		bots.append(entry)
	return {"map": String(_course_map), "mode": String(mode), "stage": stage,
		"cache_entries": _cache.size() if _cache != null else 0, "nav": nav.describe() if nav != null else {}, "bots": bots}


func describe_lines() -> PackedStringArray:
	var d := describe()
	var out := PackedStringArray(["bots         %d on %s, %s stage %d" % [
		ids.size(), d["map"] if d["map"] != "" else "-", d["mode"] if d["mode"] != "" else "standing", d["stage"]],
		"  native: %d bot ticks, %d zone answers" % [
			AirdriftRouteBot.native_driven, AirdriftSurfCourse.native_asked]])
	for b: Dictionary in d["bots"]:
		out.append("  %s  %d rides, %d arrived (best %.2f s), %d fell, %d stuck, farthest %.0f m; %.0f us a tick, worst %d" % [
			b["id"], b["rides"], b["arrived"], b["best_sec"], b["fell"], b["stuck"], b["far_m"], b["usec_per_tick"], b["worst_usec"]])
	return out

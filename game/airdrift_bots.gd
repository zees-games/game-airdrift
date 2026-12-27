extends Node

const AirdriftGame := preload("airdrift_game.gd")
const AirdriftMapMechanics := preload("airdrift_map_mechanics.gd")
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
## Route bots waiting for this tick's one native call, a row each: who, and what the call is given.
var _batch: Array[Rider] = []
var _batch_players: Array[AirdriftPlayer] = []
var _batch_slots := PackedInt32Array()
var _batch_at := PackedVector3Array()
var _batch_velocity := PackedVector3Array()
var _batch_grounded := PackedByteArray()
var _batch_space: PhysicsDirectSpaceState3D = null
var _batch_tunables: GSFpsTunables = null
## Whether gs-sim's `GSSimRideBook` keeps every bot's ride when it is loaded: when one is over, and what it counted.
static var native_book := true
## A script that redefines one of these keeps the rides in script.
const BOOK_HOOKS: PackedStringArray = ["_wedged", "_finish"]
## The rides while gs-sim keeps them, or null; a [Rider]'s own counts are then as [method _pull] last read them.
var _book: Object = null
## Every bot of this tick by its place in [member ids], from [method _gather].
var _at := PackedVector3Array()
var _velocity := PackedVector3Array()
var _book_slots := PackedInt32Array()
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
func drive(step: float) -> void:
	if ids.is_empty():
		return
	_ensure_course()
	_step_nav()
	var book := _ride_book()
	_gather(book)
	var events := _events_native()
	var over := _judge(book, events)
	var limit := int(RIDE_SECONDS * float(game.tick_rate))
	for i in ids.size():
		var player: AirdriftPlayer = game.players.get(ids[i])
		var rider: Rider = _riders.get(ids[i])
		if player == null or rider == null:
			continue
		if course == null:
			player.controller.apply_command(GSFpsCommand.new())
			continue
		var state := player.controller.state
		var ended := false
		if book != null:
			ended = over[i] != 0
		else:
			ended = _ride_over(rider, state.position, events[i] if not events.is_empty() else course.event_at(state), limit)
		if ended:
			_flush_routes(step)  # the rays queued so far see the world before this teleport, as the script's did
			_pull(rider)
			_put_back(player, rider)
			_push(rider)
			state = player.controller.state

		var pilot := rider.pilot
		var route := rider.route
		if pilot == null and route != null and route.native != null and route.native == _native_routes \
				and AirdriftRouteBot.native_route:
			var space := player.get_world_3d().direct_space_state
			var tunables: GSFpsTunables = player.controller.tunables
			if space != _batch_space or tunables != _batch_tunables:
				_flush_routes(step)
				_batch_space = space
				_batch_tunables = tunables
			_batch.append(rider)
			_batch_players.append(player)
			_batch_slots.append(route.native_slot)
			_batch_at.append(state.position)
			_batch_velocity.append(state.velocity)
			_batch_grounded.append(1 if state.is_grounded() else 0)
			continue
		var began := Time.get_ticks_usec()
		var command: GSFpsCommand = null
		if pilot != null:
			command = pilot.command(state)
		elif route != null:
			route.pull()
			command = route.command(state, player.get_world_3d().direct_space_state, player.controller.tunables, step)
		else:
			command = GSFpsCommand.new()
		var spent := Time.get_ticks_usec() - began
		if route != null and pilot == null:
			route._push()  # the script drove it (native_route off): its twin follows
		if book != null:
			player.controller.apply_command(command)
			book.drove_one(rider.slot, state.position, spent)
		else:
			_finish(player, rider, command, spent)
	_flush_routes(step)


## Whether [param rider]'s ride ends here, counted by how: arrived, fell or stuck.
func _ride_over(rider: Rider, at: Vector3, event: int, limit: int) -> bool:
	var wedged := _wedged(at, rider)
	if event == GSBotSurfCourse.EVENT_NONE and rider.ticks < limit and not wedged:
		return false
	if event == GSBotSurfCourse.EVENT_GOAL:
		rider.arrived += 1
		var took := float(rider.ticks) / float(maxi(game.tick_rate, 1))
		rider.best = took if rider.best <= 0.0 else minf(rider.best, took)
	elif event == GSBotSurfCourse.EVENT_NONE:
		rider.stuck += 1
	else:
		rider.fell += 1
	return true


## Where every bot is, for the calls that answer for all of them; one with no player has no slot in [param book].
# native-twin: GSSimCourseTick.standing
func _gather(book: Object) -> void:
	var n := ids.size()
	_at.resize(n)
	_velocity.resize(n)
	_book_slots.resize(n)
	var native: Object = game.course_tick.native()
	var stands := PackedVector3Array()
	if native != null:
		stands = native.call(&"standing", ids, game.players)  # perf-lint: allow dynamic_call a native class reached by name, once a tick
	for i in n:
		var player: AirdriftPlayer = game.players.get(ids[i])
		var rider: Rider = _riders.get(ids[i])
		_book_slots[i] = -1
		if player == null:
			_at[i] = Vector3.ZERO
			_velocity[i] = Vector3.ZERO
			continue
		if native != null:
			_at[i] = stands[i * 2]
			_velocity[i] = stands[i * 2 + 1]
		else:
			var state := player.controller.state
			_at[i] = state.position
			_velocity[i] = state.velocity
		if book == null or rider == null:
			continue
		if rider.slot < 0:
			rider.slot = book.add()
			_push(rider)
		_book_slots[i] = rider.slot


## A byte per bot from [param book], 1 when its ride is over, with [param events] asked in script when the course has none for it.
## Every bot is judged before any is driven: only [method _put_back] moves one here, and that one was already judged.
func _judge(book: Object, events: PackedByteArray) -> PackedByteArray:
	if book == null:
		return PackedByteArray()
	var each := events
	if each.is_empty():
		each.resize(ids.size())
		for i in ids.size():
			if _book_slots[i] >= 0:
				var player: AirdriftPlayer = game.players.get(ids[i])
				each[i] = course.event_at(player.controller.state)
	return book.judge(_book_slots, _at, each)


## gs-sim's ride book under this tick's rules, or null when the rides are kept in script.
func _ride_book() -> Object:
	if not native_book or course == null or not GSSim.has(&"ride_book") or _books_in_script():
		if _book != null:
			for id: StringName in _riders:
				_pull(_riders[id])
				_riders[id].slot = -1
			_book = null
		return null
	if _book == null:
		_book = ClassDB.instantiate(&"GSSimRideBook")
	var rate := float(game.tick_rate)
	_book.begin(course.start, int(RIDE_SECONDS * rate), int(SETTLE_SECONDS * rate), SETTLE_RADIUS, game.tick_rate)
	return _book


## [method _books_in_script]'s answer, or -1 before it is asked: a script's methods do not change while it runs.
var _book_hooked := -1


func _books_in_script() -> bool:
	if _book_hooked < 0:
		var base := load(AirdriftPaths.rebase("res://game/airdrift_bots.gd")) as GDScript
		_book_hooked = int(GSNativeHooks.overridden(self, base, BOOK_HOOKS, "airdrift bot rides"))
	return _book_hooked == 1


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


## What the course says of every bot, by its place in [member ids], from one native call; empty when it is asked in script.
## A bot moves only after [method drive], so an answer for the whole list holds until that bot's own turn.
func _events_native() -> PackedByteArray:
	var zones := course as AirdriftSurfCourse
	if zones == null or not AirdriftSurfCourse.native_zones:
		return PackedByteArray()
	return zones.events_native(_at, _velocity)


## The bookkeeping after a bot's command, and the command applied.
func _finish(player: AirdriftPlayer, rider: Rider, command: GSFpsCommand, spent: int) -> void:
	rider.usec += spent
	rider.worst_usec = maxi(rider.worst_usec, spent)
	rider.driven += 1
	rider.ticks += 1
	player.controller.apply_command(command)
	# The farthest from the start a ride got, as the crow flies, in metres: what a map nobody
	# can finish is measured by, and what `bot_nav` is judged on.
	var away := player.controller.state.position.distance_to(course.start)
	if away > rider.far_ride:
		rider.far_ride = away
		rider.far = maxf(rider.far, away)


## Drives the queued route bots in one native call, in queue order (the script's, so rays are cast in the same order), then
## applies their commands. With [member AirdriftRouteBot.route_verify] each is re-run in script and compared; the script wins.
func _flush_routes(step: float) -> void:
	var n := _batch.size()
	if n == 0:
		return
	var verify := AirdriftRouteBot.route_verify
	if verify:
		for rider: Rider in _batch:
			rider.route.pull()  # the script's fields as the twin starts this tick
	var t := _batch_tunables
	var began := Time.get_ticks_usec()
	var out: PackedFloat64Array = _native_routes.drive(_batch_slots, _batch_at, _batch_velocity, _batch_grounded, _batch_space,
		PackedFloat64Array([t.max_slope_angle, t.gravity, t.max_speed, t.air_accelerate, t.max_air_wish_speed]), step)
	var each := (Time.get_ticks_usec() - began) / n
	var ok := out.size() == n * 4
	if ok:
		AirdriftRouteBot.native_driven += n
	var slots := PackedInt32Array()
	var cost := PackedInt64Array()
	for i in n:
		var player := _batch_players[i]
		var rider := _batch[i]
		var spent := each
		var command := rider.command
		if ok:
			command.yaw = out[i * 4]
			command.pitch = 0.0
			command.move = Vector2(out[i * 4 + 1], out[i * 4 + 2])
			command.buttons = int(out[i * 4 + 3])
		if verify or not ok:
			var from := Time.get_ticks_usec()
			command = _drive_in_script(player, rider.route, command if ok else null, step)
			spent += Time.get_ticks_usec() - from
		if _book == null:
			_finish(player, rider, command, spent)
			continue
		player.controller.apply_command(command)
		slots.append(rider.slot)
		cost.append(spent)
	if _book != null:
		_book.drove(slots, _batch_at, cost)
	_batch.clear()
	_batch_players.clear()
	_batch_slots.clear()
	_batch_at.clear()
	_batch_velocity.clear()
	_batch_grounded.clear()


## The script's command for a queued bot: the check of [param native] under `route_verify`, or the drive itself when the
## native call failed (null; the twin is then as the tick found it).
func _drive_in_script(player: AirdriftPlayer, route: AirdriftRouteBot, native: GSFpsCommand, step: float) -> GSFpsCommand:
	if native == null:
		route.pull()
	var script := route.command(player.controller.state, _batch_space, _batch_tunables, step)
	var mine := route.state_vector()
	if native != null:
		var theirs: PackedFloat64Array = _native_routes.get_state(route.native_slot)
		AirdriftRouteBot.verify_checked += 1
		if script.yaw != native.yaw or script.move != native.move or script.buttons != native.buttons or mine != theirs:
			AirdriftRouteBot.verify_mismatches += 1
			_report_mismatch(player.name, script, mine, native, theirs)
	_native_routes.set_state(route.native_slot, mine)
	return script


func _report_mismatch(who: String, script: GSFpsCommand, mine: PackedFloat64Array, native: GSFpsCommand, theirs: PackedFloat64Array) -> void:
	push_error("route_verify: %s: script %s %s %d %s, native %s %s %d %s" % [who,
		script.yaw, script.move, script.buttons, mine, native.yaw, native.move, native.buttons, theirs])


## Whether the bot has stayed within SETTLE_RADIUS of one spot for SETTLE_SECONDS.
func _wedged(at: Vector3, rider: Rider) -> bool:
	if rider.anchor == Vector3.INF or at.distance_to(rider.anchor) > SETTLE_RADIUS:
		rider.anchor = at
		rider.anchor_tick = rider.ticks
		return false
	return rider.ticks - rider.anchor_tick >= int(SETTLE_SECONDS * float(game.tick_rate))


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
		PackedVector3Array([course.start]), nav_cache_dir, _in_a_pit, String(game.maps.current.id))


## Whether a bot at [param at] would be put back by the course: in a pit, or under the floor.
func _in_a_pit(at: Vector3) -> bool:
	var probe := GSFpsState.new()
	probe.position = at
	var event := course.event_at(probe)
	return event == GSBotSurfCourse.EVENT_PIT or event == GSBotSurfCourse.EVENT_BELOW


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
## it is new (gs-sim's `route` module; without it, or with `native_route` off, the script drives).
func _bind_native(route: AirdriftRouteBot) -> void:
	if not AirdriftRouteBot.native_route or not GSSim.has(&"route"):
		return
	if _native_routes == null:
		_native_routes = ClassDB.instantiate(&"GSSimRouteBots")
		_native_route_id = -1
	if _native_route_id < 0 or not is_same(_native_points, _route_points):
		var at := PackedVector3Array()
		var radius := PackedFloat64Array()
		var cap := PackedFloat64Array()
		var flags := PackedInt32Array()
		for p: Dictionary in _route_points:
			at.append(p["at"])
			radius.append(float(p["radius"]))
			cap.append(float(p.get("max", AirdriftRouteBot.DEFAULT_MAX)))
			flags.append((1 if bool(p.get("walk", false)) else 0) | (2 if bool(p.get("hop", false)) else 0)
				| (4 if bool(p["land"]) else 0) | (8 if bool(p["door"]) else 0)
				| (16 if bool(p.get("launch", false)) else 0) | (32 if bool(p.get("slide", false)) else 0))
		_native_route_id = _native_routes.add_route(at, radius, cap, flags, course.goal_centre)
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
		"  native: %d bot ticks, %d zone answers, %d volume answers" % [
			AirdriftRouteBot.native_driven, AirdriftSurfCourse.native_asked, AirdriftMapMechanics.native_asked]])
	for b: Dictionary in d["bots"]:
		out.append("  %s  %d rides, %d arrived (best %.2f s), %d fell, %d stuck, farthest %.0f m; %.0f us a tick, worst %d" % [
			b["id"], b["rides"], b["arrived"], b["best_sec"], b["fell"], b["stuck"], b["far_m"], b["usec_per_tick"], b["worst_usec"]])
	return out

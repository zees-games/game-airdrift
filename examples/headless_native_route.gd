extends GSGameCheckSuite

const AirdriftConfig := preload("../game/airdrift_config.gd")
const AirdriftGame := preload("../game/airdrift_game.gd")
const RouteBot := preload("../game/airdrift_route_bot.gd")
const SurfCourse := preload("../game/airdrift_surf_course.gd")

## gs-sim's route bots (`GSSimRouteBots`) ride, and the course zones answer the same in script and in gs-sim:
## per map, one seeded lobby is ridden twice. No gs-sim `route`: skipped and passes; `GS_SIM_REQUIRE_NATIVE=1` fails instead.

const MAPS: Array[StringName] = [&"bhop_g2g_intro", &"surf_g2g_intro"]
## An imported map with pushes and blocks on its bots' route; left out where the imported maps are not linked.
const VOLUME_MAP := &"bhop_ocean"
const BOTS := 12
const TICKS := 1600
const SEED := 4711

var _entered := 0
var _completed := 0
var _routed := 0


func _ready() -> void:
	GSLog.set_level(GSLog.Level.ERROR)
	_run.call_deferred()


func _run() -> void:
	print("Airdrift — native route bots parity")
	if not GSSim.has(&"route"):
		print("SKIP: gs-sim's route module is not loaded: the native half is skipped")
		if OS.get_environment("GS_SIM_REQUIRE_NATIVE") == "1":
			_check(false, "the library is loaded (GS_SIM_REQUIRE_NATIVE=1)")
		_report_sections(0, 0, 0)
		return
	var maps := MAPS.duplicate()
	if FileAccess.file_exists("res://maps/imported/%s/%s.json" % [VOLUME_MAP, VOLUME_MAP]):
		maps.append(VOLUME_MAP)
	else:
		print("SKIP: %s is not here: no ride through map volumes" % VOLUME_MAP)
	for id in maps:
		await _map_runs(id)
	SurfCourse.native_zones = true
	_check(_routed > 0, "at least one map rode on a route (%d)" % _routed)
	_report_sections(_entered, _completed, maps.size())


func _map_runs(id: StringName) -> void:
	_entered += 1
	print("")
	print("== %s" % id)
	await _ride(id, false)
	var a := await _ride(id, false)
	if a.is_empty():
		_check(false, "%s: the game booted on the map" % id)
		return
	if a["mode"] != &"route":
		print("  rides in %s mode, not route: nothing native to compare" % a["mode"])
		_completed += 1
		return
	_routed += 1
	_check(a["zones"] == 0, "%s script: the zones were asked in script" % id)
	_check(a["moved"] > 1.0, "%s script: the bots rode (farthest %.1f m)" % [id, a["moved"]])
	var b := await _ride(id, true)
	_check(b["native"] >= BOTS * (TICKS / 2), "%s native: the bots were driven in the library (%d bot ticks)" % [id, b["native"]])
	if GSSim.has(&"course_zones"):
		_check(b["zones"] >= BOTS * (TICKS / 2), "%s native: gs-sim answered for the course zones (%d bodies)" % [id, b["zones"]])
	var first := -1
	var ticks: Array = a["ticks"]
	for i in range(ticks.size()):
		if i >= b["ticks"].size() or ticks[i] != b["ticks"][i]:
			first = i
			break
	_check(first < 0, "%s native: every bot's position and velocity matched the script zones' on all %d ticks" % [id, ticks.size()],
		"first difference on tick %d" % first)
	_completed += 1


## One ride from a fresh game: per tick, every bot's position and velocity packed into one array.
func _ride(id: StringName, native: bool) -> Dictionary:
	RouteBot.native_driven = 0
	SurfCourse.native_zones = native
	SurfCourse.native_asked = 0
	seed(SEED)
	var cfg := AirdriftConfig.new()
	cfg.records_directory = ""
	cfg.map_seconds = 0.0
	cfg.initial_map = id
	var game := AirdriftGame.new()
	game.config = cfg
	game.external_tick = true
	add_child(game)
	for _i in range(120):
		await get_tree().process_frame
		if game.maps != null and game.maps.current != null:
			break
	if game.maps == null or game.maps.current == null:
		game.queue_free()
		return {}
	if game.maps.current.id != id:
		var changed: GSResult = await game.change_map(id)
		if not changed.ok:
			game.queue_free()
			return {}
	for i in range(BOTS):
		game.bots.call("add_bot", "bot%d" % (i + 1))
	for _i in range(40):
		await get_tree().process_frame
	# Only the planner is stepped, never the game: it works to a wall-clock budget, so ticking until it is done
	# gave every ride another number of ticks first, and what the bodies kept from them (grounded, held jump) differed.
	for i in range(1, 60000):
		if not game.bots.get("_planning"):
			break
		game.bots.call("_step_nav")
		if i % 32 == 0:
			await get_tree().physics_frame
	_check(not game.bots.get("_planning"), "%s: the route is planned" % id)
	var tick := 0
	var out := {"mode": game.bots.get("mode"), "ticks": [], "moved": 0.0}
	var ids: Array = game.bots.get("ids")
	var start := Vector3.INF
	for t in range(TICKS):
		tick += 1
		game.tick_once(tick)
		var row := PackedVector3Array()
		for bot_id: StringName in ids:
			var player: Node = game.players.get(bot_id)
			if player == null:
				continue
			var state: GSFpsState = player.get("controller").state
			var at := state.position
			row.append(at)
			row.append(state.velocity)
			if start == Vector3.INF:
				start = at
			out["moved"] = maxf(out["moved"], at.distance_to(start))
		out["ticks"].append(row)
		if t % 32 == 0:
			await get_tree().physics_frame
	out["native"] = RouteBot.native_driven
	out["zones"] = SurfCourse.native_asked
	print("  %-8s %s: %d ticks, farthest %.1f m, %d native bot ticks, %d zone answers" % [
		("native" if native else "script"), id, TICKS, out["moved"], out["native"], out["zones"]])
	remove_child(game)
	game.free()
	for _i in range(4):
		await get_tree().process_frame
	return out

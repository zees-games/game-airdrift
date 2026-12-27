extends GSGameCheckSuite

const AirdriftConfig := preload("../game/airdrift_config.gd")
const AirdriftGame := preload("../game/airdrift_game.gd")
const CourseTick := preload("../game/airdrift_course_tick.gd")
const MapMechanics := preload("../game/airdrift_map_mechanics.gd")
const RouteBot := preload("../game/airdrift_route_bot.gd")
const SurfCourse := preload("../game/airdrift_surf_course.gd")

## gs-sim's route bots (`GSSimRouteBots`) held to `AirdriftRouteBot.command` in script, to the bit: per map, one seeded lobby
## is ridden all script, native, and native under `route_verify` (docs/comment-notes.md), with the course zones and map volumes.
## No gs-sim `route`: skipped and passes; `GS_SIM_REQUIRE_NATIVE=1` fails instead.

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
	var was := RouteBot.native_route
	var was_verify := RouteBot.route_verify
	if not GSSim.has(&"route"):
		print("SKIP: gs-sim's route module is not loaded: the native half is skipped")
		if OS.get_environment("GS_SIM_REQUIRE_NATIVE") == "1":
			_check(false, "the library is loaded (GS_SIM_REQUIRE_NATIVE=1)")
		_report_sections(0, 0, 0)
		return
	CourseTick.native_course = false  # its rides would answer for the volumes: `headless_course_tick` holds it
	_volumes_agree()
	var maps := MAPS.duplicate()
	if FileAccess.file_exists("res://maps/imported/%s/%s.json" % [VOLUME_MAP, VOLUME_MAP]):
		maps.append(VOLUME_MAP)
	else:
		print("SKIP: %s is not here: no ride through map volumes" % VOLUME_MAP)
	for id in maps:
		await _map_runs(id)
	CourseTick.native_course = true
	RouteBot.native_route = was
	SurfCourse.native_zones = true
	MapMechanics.native_volumes = true
	RouteBot.route_verify = was_verify
	_check(_routed > 0, "at least one map rode on a route (%d)" % _routed)
	_report_sections(_entered, _completed, maps.size())


func _map_runs(id: StringName) -> void:
	_entered += 1
	print("")
	print("== %s" % id)
	await _ride(id, false, false)
	var a := await _ride(id, false, false)
	if a.is_empty():
		_check(false, "%s: the game booted on the map" % id)
		return
	if a["mode"] != &"route":
		print("  rides in %s mode, not route: nothing native to compare" % a["mode"])
		_completed += 1
		return
	_routed += 1
	_check(a["native"] == 0, "%s script: stayed out of the library" % id)
	_check(a["zones"] == 0 and a["volumes"] == 0, "%s script: the zones and volumes were asked in script" % id)
	_check(a["moved"] > 1.0, "%s script: the bots rode (farthest %.1f m)" % [id, a["moved"]])
	var b := await _ride(id, true, false)
	_check(b["native"] >= BOTS * (TICKS / 2), "%s native: the bots were driven in the library (%d bot ticks)" % [id, b["native"]])
	if GSSim.has(&"course_zones"):
		_check(b["zones"] >= BOTS * (TICKS / 2), "%s native: gs-sim answered for the course zones (%d bodies)" % [id, b["zones"]])
	if id == VOLUME_MAP and GSSim.has(&"hull_volumes"):
		_check(b["volumes"] >= BOTS * (TICKS / 2), "%s native: gs-sim answered for the map volumes (%d player ticks)" % [id, b["volumes"]])
	var first := -1
	var ticks: Array = a["ticks"]
	for i in range(ticks.size()):
		if i >= b["ticks"].size() or ticks[i] != b["ticks"][i]:
			first = i
			break
	_check(first < 0, "%s native: every bot's position and velocity matched the script's on all %d ticks" % [id, ticks.size()],
		"first difference on tick %d" % first)
	var c := await _ride(id, true, true)
	_check(c["checked"] >= BOTS * (TICKS / 2) and c["mismatches"] == 0,
		"%s verify: %d native bot ticks re-run in script, %d differed" % [id, c["checked"], c["mismatches"]])
	_completed += 1


## Every box question of the map volumes, asked of seeded boxes in script and in gs-sim.
func _volumes_agree() -> void:
	if not GSSim.has(&"hull_volumes"):
		print("SKIP: gs-sim's hull_volumes module is not loaded")
		if OS.get_environment("GS_SIM_REQUIRE_NATIVE") == "1":
			_check(false, "gs-sim has hull_volumes (GS_SIM_REQUIRE_NATIVE=1)")
		return
	var rng := RandomNumberGenerator.new()
	rng.seed = SEED
	var m := MapMechanics.new()
	for i in range(40):
		var box := AABB(_somewhere(rng), Vector3(rng.randf_range(0.5, 4.0), rng.randf_range(0.2, 2.0), rng.randf_range(0.5, 4.0)))
		match i % 5:
			0: m.pushes.append({"box": box})
			1: m.gravity.append({"box": box})
			2: m.conveyors.append({"box": box})
			3: m.hurt.append({"box": box})
			4: m.blocks.append({"box": box, "touch": i % 2 == 0})
	MapMechanics.native_volumes = true
	var volumes: Object = m._native_volumes()
	_check(volumes != null, "the map volumes are in gs-sim")
	if volumes == null:
		return
	var state := GSFpsState.new()
	var r := 0.4
	var found := 0
	var differed := 0
	for i in range(4000):
		var at := _somewhere(rng)
		if i % 2 == 0:  # on a box's top, where standing is decided
			var rows: Array[Dictionary] = m.conveyors if i % 4 == 0 else m.blocks
			var top: AABB = rows[i % rows.size()]["box"]
			at = top.position + Vector3(rng.randf_range(-0.6, top.size.x + 0.6), top.size.y + rng.randf_range(-0.2, 0.2), rng.randf_range(-0.6, top.size.z + 0.6))
		state.position = at
		var hull := AABB(at - Vector3(r, 0.05, r), Vector3(r * 2.0, 1.85, r * 2.0))
		var script := [m._touched(m.pushes, hull), m._touched(m.hurt, hull), m._first_touched(m.gravity, hull),
			m._conveyor_under(state, r), m._block_under(state, r, hull)]
		var native := [volumes.hits(MapMechanics.Kind.PUSH, hull), volumes.hits(MapMechanics.Kind.HURT, hull),
			volumes.first_on(MapMechanics.Kind.GRAVITY, hull, at, r), volumes.first_on(MapMechanics.Kind.CONVEYOR, hull, at, r),
			volumes.first_on(MapMechanics.Kind.BLOCK, hull, at, r * MapMechanics.BLOCK_REACH)]
		var seen: int = volumes.touches(hull, at, r)
		var said := [not script[0].is_empty(), script[2] >= 0, script[3] >= 0, not script[1].is_empty()]
		for kind in range(4):
			if said[kind] != (seen & (1 << kind) != 0):
				differed += 1
		if script[4] >= 0 and seen & (1 << MapMechanics.Kind.BLOCK) == 0:
			differed += 1
		if script != native:
			differed += 1
		if script[3] >= 0 or script[4] >= 0:
			found += 1
	_check(found > 100 and differed == 0, "map volumes: 4000 hulls, %d on a volume, %d answers differed" % [found, differed])


func _somewhere(rng: RandomNumberGenerator) -> Vector3:
	return Vector3(rng.randf_range(-8.0, 8.0), rng.randf_range(-2.0, 2.0), rng.randf_range(-8.0, 8.0))


## One ride from a fresh game: per tick, every bot's position and velocity packed into one array.
func _ride(id: StringName, native: bool, verify: bool) -> Dictionary:
	RouteBot.native_route = native
	RouteBot.route_verify = verify
	RouteBot.native_driven = 0
	SurfCourse.native_zones = native
	SurfCourse.native_asked = 0
	MapMechanics.native_volumes = native
	MapMechanics.native_asked = 0
	RouteBot.verify_checked = 0
	RouteBot.verify_mismatches = 0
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
	out["volumes"] = MapMechanics.native_asked
	out["checked"] = RouteBot.verify_checked
	out["mismatches"] = RouteBot.verify_mismatches
	print("  %-8s %s: %d ticks, farthest %.1f m, %d native bot ticks, %d zone and %d volume answers, %d verified, %d differed" % [
		("verify" if verify else ("native" if native else "script")), id, TICKS, out["moved"], out["native"],
		out["zones"], out["volumes"], out["checked"], out["mismatches"]])
	remove_child(game)
	game.free()
	for _i in range(4):
		await get_tree().process_frame
	return out

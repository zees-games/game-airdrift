extends GSGameCheckSuite

const AirdriftConfig := preload("../game/airdrift_config.gd")
const AirdriftGame := preload("../game/airdrift_game.gd")
const AirdriftPlayer := preload("../game/airdrift_player.gd")
const CourseTick := preload("../game/airdrift_course_tick.gd")
const RestingHands := preload("../game/airdrift_resting_hands.gd")

## gs-sim's course tick (`GSSimCourseTick`) held to the scripts it stands in for, to the bit: one seeded deathmatch lobby is
## ridden with it off and on, through water, a ladder, pushes and a sinking block, and every player's figures must match.
## No gs-sim `course_tick`: skipped and passes; `GS_SIM_REQUIRE_NATIVE=1` fails instead.

const MAPS: Array[StringName] = [&"bhop_g2g_intro", &"surf_g2g_intro"]
const BOTS := 12
const TICKS := 1200
const SEED := 4711
## Ticks of the first ride whose places the volumes are laid at.
const MARKS: Array[int] = [120, 260, 420, 600, 800]

var _completed := 0


func _ready() -> void:
	GSLog.set_level(GSLog.Level.ERROR)
	_run.call_deferred()


func _run() -> void:
	print("Airdrift — native course tick parity")
	if not GSSim.has(&"course_tick"):
		print("SKIP: gs-sim's course_tick module is not loaded")
		if OS.get_environment("GS_SIM_REQUIRE_NATIVE") == "1":
			_check(false, "the library is loaded (GS_SIM_REQUIRE_NATIVE=1)")
		_report_sections(0, 0, 0)
		return
	for id in MAPS:
		await _map_runs(id)
	CourseTick.native_course = true
	_report_sections(MAPS.size(), _completed, MAPS.size())


func _map_runs(id: StringName) -> void:
	print("")
	print("== %s" % id)
	var marks := PackedVector3Array()
	var first := await _ride(id, false, marks)
	if first.is_empty():
		_check(false, "%s: the game booted on the map" % id)
		return
	for t in MARKS:
		marks.append((first["bodies"][t] as PackedVector3Array)[0])
	var script := await _ride(id, false, marks)
	var native := await _ride(id, true, marks)
	_check(script["passes"] == 0, "%s script: stayed out of the library" % id)
	_check(native["rested"] > TICKS and script["rested"] > TICKS,
		"%s: resting weapons ticked in gs-sim itself (%d)" % [id, native["rested"]])
	_check(native["passes"] == TICKS, "%s native: every tick's moves went to it (%d)" % [id, native["passes"]])
	_check(script["wet"] > 0, "%s: the ride swam or climbed (%d)" % [id, script["wet"]])
	_check(script["shots"] > 0, "%s: weapons were fired (%d)" % [id, script["shots"]])
	_check(script["bodies"] != first["bodies"], "%s: the volumes changed the ride" % id)
	for what: String in ["bodies", "kits", "figures"]:
		_check(_first_apart(script[what], native[what]) < 0, "%s: %s match on every tick (first apart: %d)" % [
			id, what, _first_apart(script[what], native[what])])
	_completed += 1


func _first_apart(a: Array, b: Array) -> int:
	for t in a.size():
		if var_to_bytes(a[t]) != var_to_bytes(b[t]):
			return t
	return -1


## Water, a ladder, a push of each kind and a sinking block, at the places bot 1 passes on its own.
func _lay(game: AirdriftGame, marks: PackedVector3Array) -> void:
	var m := game.mechanics
	var boxes: Array[AABB] = []
	for at in marks:
		boxes.append(AABB(at - Vector3(2.0, 1.0, 2.0), Vector3(4.0, 3.0, 4.0)))
	m.pushes.append({"box": boxes[0], "push": Vector3(0.0, 1.5, 0.5), "once": false, "leave": false})
	m.water.append(boxes[1])
	m.pushes.append({"box": boxes[2], "push": Vector3(1.0, 4.0, 0.0), "once": true, "leave": false})
	m.ladders.append(boxes[3])
	m.gravity.append({"box": boxes[2], "scale": 0.5})
	m.blocks.append({"box": boxes[4], "delay": 0.1, "touch": true, "destination": marks[0], "yaw": 90.0})


## One ride from a fresh game: per tick, what every bot's body, weapon and figures came to.
func _ride(id: StringName, native: bool, marks: PackedVector3Array) -> Dictionary:
	CourseTick.native_course = native
	seed(SEED)
	var cfg := AirdriftConfig.new()
	cfg.records_directory = ""
	cfg.map_seconds = 0.0
	cfg.initial_map = id
	cfg.deathmatch = true
	var game := AirdriftGame.new()
	game.config = cfg
	game.external_tick = true
	add_child(game)
	for _i in range(120):
		await get_tree().process_frame
		if game.maps != null and game.maps.current != null:
			break
	if game.maps == null or game.maps.current == null or game.maps.current.id != id:
		game.queue_free()
		return {}
	for i in range(BOTS):
		game.bots.call("add_bot", "bot%d" % (i + 1))
	for _i in range(40):
		await get_tree().process_frame
	for i in range(1, 60000):
		if not game.bots.get("_planning"):
			break
		game.bots.call("_step_nav")
		if i % 32 == 0:
			await get_tree().physics_frame
	if not marks.is_empty():
		_lay(game, marks)
	var ids: Array = game.bots.get("ids")
	var out := {"bodies": [], "kits": [], "figures": [], "passes": 0, "wet": 0, "shots": 0, "rested": 0}
	var _connected := game.combat.weapon_used.connect(func(_who: StringName, _what: StringName, _at: Vector3) -> void:
		out["shots"] += 1)
	# Three are filed as people are, so the figures are sampled.
	for k in range(3):
		(game.players[ids[k]] as AirdriftPlayer).is_bot = false
	for t in range(TICKS):
		_trigger(game, ids, t)
		game.course_tick.passed = 0
		game.tick_once(t + 1)
		out["rested"] += (game.combat._resting as RestingHands).rested
		out["passes"] += int(game.course_tick.passed == ids.size())
		_note(game, ids, out)
		if t % 32 == 0:
			await get_tree().physics_frame
	print("  %-6s %s: %d ticks, %d native, %d wet player ticks, %d weapon uses" % [
		"native" if native else "script", id, TICKS, out["passes"], out["wet"], out["shots"]])
	remove_child(game)
	game.free()
	for _i in range(4):
		await get_tree().process_frame
	return out


## Every bot sends a command a tick, as people do, and every fourth holds its trigger for a while: weapons go in and out
## of the native pass.
func _trigger(game: AirdriftGame, ids: Array, t: int) -> void:
	for k in range(ids.size()):
		var command := GSWeaponCommand.new()
		command.set_button(GSWeaponCommand.BUTTON_ATTACK, k % 4 == 0 and (t + k * 7) % 160 < 24)
		(game.players[ids[k]] as AirdriftPlayer).set_meta("airdrift_fire", command)


func _note(game: AirdriftGame, ids: Array, out: Dictionary) -> void:
	var bodies := PackedVector3Array()
	var kits: Array = []
	for bot_id: StringName in ids:
		var player: AirdriftPlayer = game.players[bot_id]
		var state: GSFpsState = player.controller.state
		bodies.append(state.position)
		bodies.append(state.velocity)
		out["wet"] += int(state.mode != GSFpsState.Mode.GROUND and state.mode != GSFpsState.Mode.AIR)
		kits.append([state.mode, game.combat.health_of(bot_id).health, game.combat.arsenal_of(bot_id).snapshot(),
			player.held_weapon])
	out["bodies"].append(bodies)
	out["kits"].append(kits)
	out["figures"].append([game.progress._movement_baseline.duplicate(true), game.progress._last_position.duplicate(),
		game.progress._distance_owed.duplicate(), game.progress._playtime.duplicate()])

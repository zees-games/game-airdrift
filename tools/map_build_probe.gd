extends Node3D

## Times an imported map's manifest build with `airdrift_map_textures_threaded` off and on, and the worst frame after it.
## Run: hv <worktree> scene res://tools/map_build_probe.tscn

const AirdriftBspMap := preload("../game/airdrift_bsp_map.gd")
const AirdriftMapCatalogue := preload("../game/airdrift_map_catalogue.gd")

const MAP := &"surf_mesa"
const ROUNDS := 3
const SETTLE_FRAMES := 30


func _ready() -> void:
	GSLog.set_level(GSLog.Level.ERROR)
	_run.call_deferred()


func _run() -> void:
	await get_tree().process_frame
	print("map_build_probe: boot to first frame %d ms" % Time.get_ticks_msec())
	var def := AirdriftMapCatalogue.discover().get_map(MAP)
	if def == null:
		print("SKIP: %s is not in the catalogue" % MAP)
		get_tree().quit(0)
		return
	var results: Dictionary[bool, Array] = {false: [], true: []}
	for round in ROUNDS:
		for threaded: bool in [false, true]:
			results[threaded].append(await _measure(def, threaded))
	for threaded: bool in [false, true]:
		var builds: Array[float] = []
		var worst := 0.0
		for r: Vector2 in results[threaded]:
			builds.append(r.x)
			worst = maxf(worst, r.y)
		builds.sort()
		print("map_build_probe: %s threaded=%s build median %.1f ms min %.1f, worst frame after %.1f ms"
			% [MAP, threaded, builds[builds.size() / 2], builds[0], worst])
	get_tree().quit(0)


## Build ms in x, the worst of the next frames in y; the map is freed so the next build reads the textures again.
func _measure(def: GSMapDef, threaded: bool) -> Vector2:
	var map := (load(def.scene_path) as PackedScene).instantiate() as AirdriftBspMap
	map.textures_threaded = threaded
	var t0 := Time.get_ticks_usec()
	map.build_from_path(str(def.meta.get("manifest", "")))
	add_child(map)
	var build_ms := (Time.get_ticks_usec() - t0) / 1000.0
	var worst := 0.0
	var last := Time.get_ticks_usec()
	for i in SETTLE_FRAMES:
		await get_tree().process_frame
		var now := Time.get_ticks_usec()
		worst = maxf(worst, (now - last) / 1000.0)
		last = now
	map.queue_free()
	for i in 3:
		await get_tree().process_frame
	return Vector2(build_ms, worst)

extends GSGamePerfBench

## The windowed solo-client benchmark (gs-game's GSGamePerfBench; see that class and `tools/perf_bench.sh` for the flags). The real offline client on `--map` (default `surf_mesa`, the offline default) with `--bots` route bots added through the
## game's own bot layer.
## The bots ride and fire nothing, so the inert check needs `PERF_BENCH_INERT_PER_TICK=0`.


func _configure() -> void:
	client_scene = "res://game/airdrift.tscn"
	map = "surf_mesa"
	bots = 15


func _setup_client(c: Node) -> void:
	c.set("force_offline", true)
	# The client's own layered configuration reads AIRDRIFT_* before it starts the offline map.
	OS.set_environment("AIRDRIFT_INITIAL_MAP", map)


func _select(game: Object) -> void:
	# No loading gate on this client: wait for the offline map itself (it loads inside the game's _ready).
	var limit := Time.get_ticks_msec() + 120000
	while Time.get_ticks_msec() < limit:
		var maps: Variant = game.get("maps")
		if maps != null and (maps as Object).get("current") != null:
			break
		await get_tree().process_frame
	var layer: Node = game.get("bots")
	if layer == null:
		say("perf_bench: the game has no bot layer")
		return
	var added := 0
	for i in range(bots):
		if layer.call("add_bot", "Bench %d" % (i + 1)) != null:
			added += 1
	say("perf_bench: %d of %d bots on %s" % [added, bots, map])

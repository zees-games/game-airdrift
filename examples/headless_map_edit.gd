extends GSGameCheckSuite

## The in-game map editor's Airdrift side: the F9 row, the zones the map shows, and a saved `map_zone` profile reaching the running timers.
## Run: godot --headless --path . res://examples/headless_map_edit.tscn

const AirdriftMapEdit := preload("../game/airdrift_map_edit.gd")
const AirdriftGame := preload("../game/airdrift_game.gd")
const AirdriftConfig := preload("../game/airdrift_config.gd")
const CHECKS := 10
const ROOT := "user://zz_map_edit_suite"


func _ready() -> void:
	GSLog.set_level(GSLog.Level.FATAL)
	_run.call_deferred()


func _run() -> void:
	print("Airdrift: map editor")
	_check(AirdriftMapEdit.attach(self, null, null, Callable()) == null, "no workbench, no editor")
	var config := AirdriftConfig.new()
	config.records_directory = ""
	config.map_seconds = 0.0
	config.initial_map = &"bhop_g2g_intro"  # in this repository; the default imported map comes from a map pack CI does not check out
	var game := AirdriftGame.new()
	game.config = config
	add_child(game)
	for _i in range(480):
		await get_tree().process_frame
		if game.maps != null and game.maps.current != null:
			break
	if not _check(game.maps != null and game.maps.current != null, "a solo game is up on a map"):
		_report(CHECKS)
		return
	var map_id := String(game.maps.current.id)
	game.map_zone_profiles = GSZoneOverrides.make_set(AirdriftGame.CONFIG_GAME_ID, PackedStringArray([ProjectSettings.globalize_path(ROOT)]))
	game.map_zone_profiles.add_id(map_id)
	var placed := GSZoneOverrides.entry(Vector3(0, 2, 0), "STOP", Vector3(8, 4, 8))
	game.map_zone_profiles.set_runtime(map_id, {"points.zz1": placed})
	var shown := AirdriftMapEdit.shown_zones(game)
	_check(shown.size() == 1 and String(shown[0]["zone"]) == "STOP", "the placed zone is shown to the editor", str(shown))
	var before := game.timers.zones.zones.size() if game.timers.zones != null else 0
	AirdriftMapEdit.apply_live(game, GSZoneOverrides.KIND, map_id)
	var after := game.timers.zones.zones.size() if game.timers.zones != null else 0
	_check(after == before + 1, "a saved zone reaches the running timers", "%d -> %d" % [before, after])
	AirdriftMapEdit.apply_live(game, GSZoneOverrides.KIND, "another_map")
	_check((game.timers.zones.zones.size() if game.timers.zones != null else 0) == after, "another map's profile changes nothing")
	_check(AirdriftMapEdit._ray(null, Vector3.ZERO, Vector3.FORWARD).is_empty(), "no player, no aim ray")
	_check(game.map_zone_profiles != null, "the game keeps its profile set")
	_timer_zones(game)
	_report(CHECKS)


## Timer zones are a tab of the same editor, through the zone editor's own session.
func _timer_zones(game: AirdriftGame) -> void:
	var editor := GSTimerZoneEditor.new()
	editor.manager = game.timers
	editor.tool.session = GSTimerZoneEditSession.new(game.timers)
	add_child(editor)
	var mode := GSGameMapEditMode.new()
	add_child(mode)
	var before := mode.providers.size()
	AirdriftMapEdit.offer_timer_zones(mode, editor, true)
	AirdriftMapEdit.offer_timer_zones(mode, editor, true)
	var tab := mode.find_provider(GSTimerZoneCatalog.ID) as AirdriftMapEdit.AirdriftTimerZones
	if not _check(mode.providers.size() == before + 1 and tab != null and tab.refuse_reason().is_empty(), "the editor takes the timer zones once"):
		return
	tab.attach({})
	var count := tab.rows().size()
	var made := tab.create(str(GSTimerZone.Kind.STOP), Vector3.ZERO, Vector3.FORWARD)
	_check(tab.rows().size() == count + 1 and game.timers.zones.get_zone(int(made)) != null, "a zone made there is live in the timers")
	_check(tab.undo() and tab.rows().size() == count, "and undone there")
	tab.detach()

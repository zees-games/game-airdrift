extends GSGameCheckSuite

## FC's config through the workbench: GSGameWorkbench over the binder's set, an edit, and the "Export changes as defaults" diff.
## Run: godot --headless --path . res://examples/headless_workbench.tscn

const AirdriftConfig := preload("../game/airdrift_config.gd")
const CHECKS := 12
const SECTIONS := 2

var _entered := 0
var _completed := 0



func _ready() -> void:
	GSLog.set_level(GSLog.Level.FATAL)
	_run.call_deferred()


func _run() -> void:
	print("Airdrift: workbench")
	_section("the workbench over the binder's set")
	var config := AirdriftConfig.new()
	var binder := AirdriftConfig.make_binder(config)
	_check(binder.load_layers().ok, "defaults load")
	var wb := GSGameWorkbench.new()
	wb.panel_mode = 2
	wb.config = {"enabled": false}
	for set: GSProfileSet in binder.profile_sets():
		wb.add_set(set, set.rel_path)
	add_child(wb)
	var started := wb.start()
	_check(started.ok and started.value == true, "the workbench starts with a panel")
	binder.attach(wb.api.runtime)
	_check(wb.overlay != null and not wb.is_open(), "the window is built and closed")
	wb.open()
	_check(wb.is_open(), "F9 or the command opens it")
	_check(wb.console_command(PackedStringArray(["close"])) == "workbench closed", "the console command closes it")
	var kind := "config_modes"
	var res: GSResult = wb.api.handle(GSGameWorkbench.LOCAL_ACTOR, {"op": "set", "kind": kind, "id": binder.profile_id, "key": "score_limit", "value": 25})
	_check(res.ok and config.score_limit == 25, "an edit in the window reaches the live config")
	var files: Dictionary = wb.exporter.call("collect")
	var text: String = files.get("cfg/game/game-airdrift/config_modes/game.yml", "")
	_check(text == "score_limit: 25\n", "the export holds just the changed field in the cfg layout")
	var other: Variant = wb.api.handle("somebody", {"op": "set", "kind": kind, "id": binder.profile_id, "key": "score_limit", "value": 26})
	_check(not other.ok, "another actor is refused without a permit")
	wb.permit_fn = func(actor: Variant, _flag: String) -> bool: return actor == "mod"
	_check(wb.api.handle("mod", {"op": "set", "kind": kind, "id": binder.profile_id, "key": "score_limit", "value": 27}).ok, "a permitted actor edits")
	_done()
	_section("the pause menu Server page")
	_section_server_page(wb)
	wb.free()
	_done()
	_report_sections(_entered, _completed, SECTIONS, CHECKS)


func _section(title: String) -> void:
	_entered += 1
	print("== %s" % title)


func _done() -> void:
	_completed += 1

extends RefCounted
## App points for the runs on this server. Off (one object, nothing sent) until the operator configures them (user://app_points.json, GS_POINTS_*). No amounts here: the app's points rules decide what each event is worth.

## The keys are the contract with the app's points rules (`eventKey`): append, never rename.
const EVENT_FINISH := "map_finished"
const EVENT_PERSONAL_BEST := "personal_best"
const EVENT_SERVER_RECORD := "server_record"

const AirdriftGame := preload("airdrift_game.gd")

## By path: an older host has no points helper.
const HELPER_PATH := "res://addons/gs_game/runtime/gs_game_points.gd"

## GameSpice Achievements' GSPointsReporter, or null while events are off.
var reporter: Node = null

var _module: GSModule = null
var _game: AirdriftGame = null


func attach(module: GSModule) -> void:
	_module = module
	_game = module.get("game") as AirdriftGame
	if _game == null or not ResourceLoader.exists(HELPER_PATH):
		return
	reporter = (load(HELPER_PATH) as GDScript).call(&"attach", module)
	_game.timers.player_finished.connect(_on_finished)
	_game.timers.record_accepted.connect(_on_record)


## The game outlives the module; the reporter is the module's child and goes with it.
func release() -> void:
	if _game != null and is_instance_valid(_game) and _game.timers.player_finished.is_connected(_on_finished):
		_game.timers.player_finished.disconnect(_on_finished)
		_game.timers.record_accepted.disconnect(_on_record)
	_module = null
	_game = null
	reporter = null


func _on_finished(timer_key: StringName, _run: GSTimerRun) -> void:
	_report(_game.match_id(timer_key), EVENT_FINISH)


func _on_record(row: GSTimerRecord, _previous: GSTimerRecord, place: int) -> void:
	_report(_game.match_id(row.player_id), EVENT_SERVER_RECORD if place == 1 else EVENT_PERSONAL_BEST)


## A bot has no session, and a guest no platform key: both earn nothing.
func _report(player_id: StringName, event_key: String) -> void:
	var text := String(player_id)
	if reporter == null or not text.begins_with("u") or not text.substr(1).is_valid_int():
		return
	var session: GSClientSession = _module.server.session_by_userid(text.substr(1).to_int())
	if session == null:
		return
	# The site's event schema takes only `humans` and `vsBot` in meta and refuses the batch on any other key.
	var _filed: GSResult = (load(HELPER_PATH) as GDScript).call(&"report", reporter, session, event_key, 1, {})

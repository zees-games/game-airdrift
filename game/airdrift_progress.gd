extends Node

const AirdriftAwards := preload("airdrift_awards.gd")
const AirdriftGame := preload("airdrift_game.gd")
const AirdriftPaths := preload("airdrift_paths.gd")
const AirdriftPlayer := preload("airdrift_player.gd")
const AirdriftStats := preload("airdrift_stats.gd")
const AirdriftUnits := preload("airdrift_units.gd")

## What a player keeps: statistics and achievements, over the runs they actually made.
##
## [b]gs-leaderboard is already here and this does not replace it.[/b] `AirdriftGame` has
## kept `fastest` and `points` boards since it was written, and a board is one number
## per player ordered. A stat is many numbers per player accumulated, and an achievement
## is a rule over those. The three answer different questions and this node is the two
## that were missing.
##
## [b]Nothing here counts anything twice.[/b] `GSFpsStats` has counted jumps, perfect
## jumps, strafes and top speed on every controller since gs-player-controller was
## written, and gs-timer counts runs and records. This node reads those out and files
## the difference — which is the only way two counters of one thing cannot disagree.
## The one figure it measures itself is distance, because nothing else does.
##
## [codeblock]
## var progress := AirdriftProgress.new()
## add_child(progress)
## progress.attach(game)
## progress.begin(&"u12", "Someone")
## [/codeblock]

const CHANNEL := "g2g.progress"

signal award_unlocked(player_id: StringName, achievement: GSAchievement)

@export_group("Reporting")

@export var report_to_backbone: bool = false

@export_range(0.0, 600.0, 5.0) var report_interval: float = 30.0

@export_group("Storage")

## Where lifetime achievement progress is kept. Empty keeps it in memory.
@export_dir var progress_dir: String = ""

var stats: GSStatsTracker = null
var achievements: GSAchievementTracker = null
var link: GSAchievementStatsLink = null

## The skill rank (gs-stats' GSStatsRank): weighted lifetime figures, filed as rank_score.
var rank: GSStatsRank = null

var _game: AirdriftGame = null

## player id -> the movement counters as they were at the last sample.
##
## [b]Held so a DELTA can be filed.[/b] `GSFpsStats` is a running total that is reset
## when a run finishes and is not reset when a player leaves a start zone; filing the
## total on every sample would add the whole history on every sample. Same shape as
## `GSAchievementStatsLink`'s baselines, one layer down, and for the same reason.
var _movement_baseline: Dictionary = {}

## player id -> where they were at the last sample, for the distance counter.
var _last_position: Dictionary = {}

## player id -> metres travelled and not yet filed. See [method sample].
var _distance_owed: Dictionary = {}

## player id -> seconds of playtime not yet filed as a whole second.
var _playtime: Dictionary = {}

## Only the stats report is filed under gs-game's stable key; records, timers and awards keep the record key.
var stats_feed := GSGameStatsFeed.new()

## player id -> [stats key, userid], noted at join by [method note_session].
var _stats_keys: Dictionary = {}

## Kills and hits by body zone, through gs-stats' event feed; ids are combat entity ids.
var feed: GSStatsEventFeed = null

var _attached: bool = false


func attach(game: AirdriftGame) -> GSResult:
	if _attached:
		return GSResult.fail(GSError.CODE_STATE, "Already attached.")

	if game == null or game.timers == null:
		return GSResult.fail(
			GSError.CODE_STATE, "Progress needs a game with a timer manager."
		)

	_game = game

	var built := _build()

	if not built.ok:
		return built

	game.timers.player_started.connect(_on_started)
	game.timers.player_finished.connect(_on_finished)
	game.timers.record_accepted.connect(_on_record)
	game.map_ready.connect(_on_map_ready)
	game.player_removed.connect(_on_player_removed)

	_attached = true
	return GSResult.success(self)


func _build() -> GSResult:
	stats = GSStatsTracker.new()
	stats.name = "Stats"
	stats.schema = AirdriftStats.schema()
	stats.report_to_backbone = report_to_backbone
	stats.report_interval = report_interval
	stats.define_on_start = report_to_backbone
	add_child(stats)

	feed = GSStatsEventFeed.new(stats)
	feed.key_of = func(id: Variant) -> StringName:
		return _stats_key(_game.combat.player_id_for(int(id))) if _game.combat != null else StringName(str(id))

	rank = GSStatsRank.new()
	rank.stat_id = AirdriftStats.RANK_SCORE
	rank.terms = [
		{"stat": String(AirdriftStats.RUNS_FINISHED), "weight": 1.0},
		{"stat": String(AirdriftStats.RECORDS_SET), "weight": 3.0},
		{"stat": String(AirdriftStats.WORLD_RECORDS), "weight": 10.0},
		{"stat": String(AirdriftStats.KILLS), "weight": 0.5},
		{"stat": String(AirdriftStats.HUNTERS_KILLED), "weight": 0.5},
		{"stat": String(AirdriftStats.DEATHS), "weight": -0.25},
	]
	rank.record_fn = func(who: Variant, stat: StringName, value: float) -> void: record(StringName(str(who)), stat, value)
	rank.key_fn = func(who: Variant) -> StringName: return _stats_key(StringName(str(who)))

	var stats_started := stats.start()

	if not stats_started.ok:
		return stats_started.wrap("The Airdrift stats tracker could not start")

	achievements = GSAchievementTracker.new()
	achievements.name = "Achievements"
	achievements.catalogue = AirdriftAwards.catalogue()
	achievements.report_to_backbone = report_to_backbone
	achievements.autosave_interval = report_interval
	achievements.register_as = GSAchievementTracker.SERVICE

	if progress_dir != "":
		var file_store := GSAchievementStoreFile.new()
		file_store.directory = progress_dir
		achievements.store = file_store
	else:
		achievements.store = GSAchievementStoreMemory.new()

	add_child(achievements)

	var awards_started := achievements.start()

	if not awards_started.ok:
		return awards_started.wrap("The Airdrift achievement tracker could not start")

	achievements.unlocked.connect(
		func(player: String, achievement: GSAchievement) -> void:
			award_unlocked.emit(_game.match_id(StringName(player)), achievement)
	)

	# The differencer between a session total and a lifetime total. See
	# `GSAchievementStatsLink` — wiring `recorded` straight into `record` adds the
	# running total to the lifetime total on every reading.
	link = GSAchievementStatsLink.new()
	link.name = "StatsLink"
	link.tracker = achievements
	link.stats = stats
	add_child(link)

	var linked := link.start()

	if not linked.ok:
		return linked.wrap("The stats-to-achievements link could not start")

	return GSResult.success(null)


# --- Players ---------------------------------------------------------------

## The key statistics and achievements are filed under: the game's record key (the
## account), where the match id would be a different player at every connection.
func _key(player_id: StringName) -> StringName:
	return _game.record_key(player_id) if _game != null else player_id


## Notes the stable stats key of a seat before [method begin] runs; a seat never noted files under the record key.
func note_session(session: GSClientSession) -> void:
	stats_feed.open_sessions = false
	_stats_keys[StringName("u%d" % session.userid)] = [stats_feed.key_for(session), session.userid]


func _stats_key(player_id: StringName) -> StringName:
	return _stats_keys[player_id][0] if _stats_keys.has(player_id) else _key(player_id)


## Starts counting for a player.
##
## A coroutine, because an achievement store may be remote. Dropping the await is
## safe — readings that arrive during the load are still counted, because the link
## holds its baseline until the tracker has the player — but the await on the
## tracker's own call must not be dropped.
func begin(player_id: StringName, display_name: String = "") -> void:
	if not _attached:
		return

	_load_baseline(player_id)
	stats.begin(_stats_key(player_id), display_name)
	link.key_map[_stats_key(player_id)] = _key(player_id)

	_movement_baseline[player_id] = {}
	_playtime[player_id] = 0.0
	_last_position.erase(player_id)

	var began: GSResult = await achievements.begin(String(_key(player_id)))

	if not began.ok:
		GSLog.warn(CHANNEL, "achievement progress could not be loaded", {
			"player": String(player_id), "why": began.error.message
		})


## Stops counting and forgets the baselines.
func leave(player_id: StringName) -> void:
	if not _attached:
		return

	_flush_movement(player_id)
	_flush_playtime(player_id, true)

	var owed := float(_distance_owed.get(player_id, 0.0))
	if owed > 0.0:
		record(player_id, AirdriftStats.DISTANCE, owed)
	_distance_owed.erase(player_id)

	stats.end(_stats_key(player_id))
	link.key_map.erase(_stats_key(player_id))
	rank.forget(player_id)
	if _stats_keys.has(player_id):
		stats_feed.forget(int(_stats_keys[player_id][1]))
		_stats_keys.erase(player_id)
	link.forget(String(_key(player_id)))

	_movement_baseline.erase(player_id)
	_last_position.erase(player_id)
	_playtime.erase(player_id)

	var ended: GSResult = await achievements.end(String(_key(player_id)))

	if not ended.ok:
		GSLog.debug(CHANNEL, "achievement progress could not be saved", {
			"player": String(player_id), "why": ended.error.message
		})


func record(player_id: StringName, stat_id: StringName, value: float = 1.0) -> void:
	if _attached:
		stats.record(_stats_key(player_id), stat_id, value)
		if stat_id != AirdriftStats.RANK_SCORE and rank != null and _rank_stats().has(String(stat_id)):
			_publish_rank(player_id)


## Reads the player's stored lifetime totals before this session's figures are flushed into the store (reading later would count them twice).
func _load_baseline(player_id: StringName) -> void:
	if rank != null and stats.store != null:
		rank.load_baseline(stats.store, player_id)


func _rank_stats() -> Array:
	return rank.terms.map(func(t: Dictionary) -> String: return str(t["stat"]))


## Republishes the player's rank score from the stored baseline plus this session.
func _publish_rank(player_id: StringName) -> void:
	var _s := rank.publish_lifetime(player_id, session_values(player_id), stats.schema)


## A landed hit, filed by body zone (and wall or body crossed) through the gs-stats hook.
func report_damage(damage: GSDamage) -> void:
	if feed != null:
		var _filed := GSStatsDamage.report(feed, damage)


## Every wall a resolved shot crossed, for the site's Penetration cost panel, and the shot itself for Accuracy (the shapes are gs-stats').
func report_shot(shot: GSShot) -> void:
	if feed != null and stats != null:
		var _walls := GSStatsDamage.report_shot(feed, shot)
		var _outcome := GSStatsDamage.report_shot_outcome(feed, shot)


## A player kill for the head-to-head table; world deaths and suicides are refused by the feed.
func report_kill(killer: int, victim: int, weapon: String) -> void:
	if feed != null and killer != 0:
		var _ok := feed.report_kill(killer, victim, weapon)


func session_values(player_id: StringName) -> GSStatsValues:
	return stats.session_values(_stats_key(player_id)) if _attached else GSStatsValues.new()


func points_of(player_id: StringName) -> int:
	return achievements.points_of(String(_key(player_id))) if _attached else 0


# --- Sampling --------------------------------------------------------------

## Reads the movement counters and the distance off every player. Once per tick.
##
## [b]Called from the game's tick, not from a frame.[/b] Every counter here is a
## per-tick measurement — the whole reason a run's time is a tick count — and a
## sampler on the frame clock would count a different number of samples on a client
## rendering at 60 than on a server ticking at 128.
##
## Bots are not counted. The jumps, strafes and perfect jumps filed are the difference in the controller's own counters since
## the last sample, and a total that went DOWN is a reset (`AirdriftGame._on_player_finished` resets them on every finish),
## so the whole new value is filed. The top speed is filed only when it beats the last one filed. The distance is
## horizontal, or a surf descent would credit a player for falling; half a metre or more in one tick is a respawn, a warp or
## a `!r` and not travel; and it is owed, and filed a metre at a time.
func sample(delta: float) -> void:
	if not _attached or _game == null:
		return
	_file_sampled(_game.course_tick.native.call(&"sample", _game.players, _movement_baseline, _last_position,  # perf-lint: allow dynamic_call a native class reached by name, once a tick
		_distance_owed, _playtime, delta))


## What each number `GSSimCourseTick.sample` answers is filed as; 5 is a whole second of play.
const SAMPLED: Array[StringName] = [
	AirdriftStats.JUMPS, AirdriftStats.PERFECT_JUMPS, AirdriftStats.STRAFES, AirdriftStats.TOP_SPEED, AirdriftStats.DISTANCE]

## Files the figures the native sample found: a player, a figure and its value in turn.
# hot-script: files only what the native sample found
func _file_sampled(found: Array) -> void:  # perf-lint: allow untyped_array gs-sim's mixed answer rows
	for i in range(0, found.size(), 3):
		var what: int = found[i + 1]
		if what >= SAMPLED.size():
			_flush_playtime(found[i], false)
			continue
		var value: float = found[i + 2]
		record(found[i], SAMPLED[what], AirdriftUnits.to_units(value) if what == 3 else value)


func _flush_movement(player_id: StringName) -> void:
	if not _movement_baseline.has(player_id) or _game == null:
		return

	var player: AirdriftPlayer = _game.players.get(player_id)

	if player != null and player.controller != null:
		var one: Dictionary = {player_id: player}
		_file_sampled(_game.course_tick.native.call(&"sample", one, _movement_baseline, {}, {}, {}, 0.0))  # perf-lint: allow dynamic_call a native class reached by name, when a player leaves


func _flush_playtime(player_id: StringName, all_of_it: bool) -> void:
	var held := float(_playtime.get(player_id, 0.0))

	if held <= 0.0:
		return

	var whole := roundf(held) if all_of_it else floorf(held)

	if whole <= 0.0:
		return

	record(player_id, AirdriftStats.PLAYTIME_SEC, whole)
	_playtime[player_id] = held - whole


# --- Events ----------------------------------------------------------------

func _on_started(player_id: StringName, _run: GSTimerRun) -> void:
	record(_game.match_id(player_id), AirdriftStats.RUNS_STARTED)


func _on_finished(timer_key: StringName, run: GSTimerRun) -> void:
	var player_id := _game.match_id(timer_key)
	record(player_id, AirdriftStats.RUNS_FINISHED)
	record(player_id, AirdriftStats.RUN_SECONDS, run.time())

	# LOWEST. `merge` takes the incoming value whole when there is nothing held, which
	# is the distinction between "held zero" and "never seen" — without it every
	# player's best time would be zero the moment the feature shipped.
	record(player_id, AirdriftStats.BEST_TIME, run.time())


## A record was accepted. Rank 1 is the server record.
func _on_record(
	record_row: GSTimerRecord, _previous: GSTimerRecord, place: int
) -> void:
	var who := _game.match_id(record_row.player_id)
	record(who, AirdriftStats.RECORDS_SET)

	if place == 1:
		record(who, AirdriftStats.WORLD_RECORDS)


## The map changed. Everybody present played it.
##
## Counted here rather than on join, because "maps played" is about maps rather than
## about visits: a player who connects during one map and stays for six has played
## six, and one who joins and leaves on the same map has played one.
func _on_map_ready(_map: GSMapDef) -> void:
	for id in _playtime.keys():
		record(id, AirdriftStats.MAPS_PLAYED)


func _on_player_removed(player_id: StringName) -> void:
	if _playtime.has(player_id):
		leave(player_id)


func describe() -> Dictionary:
	return {
		"attached": _attached,
		"tracking": _playtime.size(),
		"stats": stats.describe() if stats != null else {},
		"achievements": achievements.describe() if achievements != null else {},
	}


func describe_lines() -> PackedStringArray:
	var out := PackedStringArray()
	out.append("progress     %d tracked" % _playtime.size())

	if stats != null:
		out.append_array(stats.describe_lines())

	if achievements != null:
		out.append_array(achievements.describe_lines())

	return out

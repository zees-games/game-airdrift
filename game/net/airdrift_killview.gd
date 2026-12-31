extends GSSimAirdriftKillView

const Clip := GSKillViewClip

## The kill view's server half over this game: every living eye, respawns held in gs-match's queue.

const CHANNEL := "g2g.killview"
const KillPov := preload("../airdrift_kill_pov.gd")

## Most bytes a KILLVIEW body may take: the event body's cap, less its framing.
const BYTES := 15000

var server: GSKillViewServer = null
var _game: Node = null


func _init(game: Node) -> void:
	_game = game
	server = GSKillViewServer.new(game.killview_rules)
	server.tick_rate = game.tick_rate
	server.eyes_fn = _eyes
	server.use_respawn_queue(
		func() -> Variant: return game.combat.match_node.respawns if game.combat != null and game.combat.match_node != null else null,
		func(entity: Variant) -> GSResult: return game.combat.respawn_now(int(entity)))


func note_kill(entry: GSKillFeed.Entry) -> void:
	if not entry.killer_key.is_valid_int() or not entry.victim_key.is_valid_int():
		return
	var killer_id: StringName = _game.combat.player_id_for(int(entry.killer_key))
	var killer: Variant = _game.players.get(killer_id)
	var res := server.note_kill(int(entry.killer_key), int(entry.victim_key), float(_game.current_tick()) / float(_game.tick_rate), {
		"killer": String(killer.display_name) if killer != null else "", "weapon": String(entry.cause),
		# A client numbers no entity: it finds the bodies by this key, not by the clip's server id.
		"killer_key": String(killer_id)})
	if not res.ok:
		GSLog.trace(CHANNEL, "no kill view", {"why": res.error.message})


func skip(player_id: StringName) -> void:
	if _game.combat == null:
		return
	server.skip(_game.combat.entity_for(player_id), _game.current_tick())


func forget(player_id: StringName) -> void:
	if _game.combat == null:
		return
	server.forget(_game.combat.entity_for(player_id))

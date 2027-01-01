extends GSSimAirdriftKillViewNode

const AirdriftArsenal := preload("airdrift_arsenal.gd")
const AirdriftRig := preload("airdrift_rig.gd")
const AirdriftKillView := preload("net/airdrift_killview.gd")
const KillPovView := preload("airdrift_kill_pov_view.gd")

## The client half of the shared kill view (gs-replay): the killer's view replayed to the victim.
## Kept out of AirdriftClient, which is at its size baseline.

var view: GSKillViewClient = null
var _client: Node = null
var _game: Node = null
var _solo: AirdriftKillView = null


## A solo game's kill view, under [param client].
static func solo(client: Node, game: Node) -> void:
	var node := new()
	node.name = "SoloKillView"
	client.add_child(node)
	node.attach(client, null, game)


## [param client] is the AirdriftClient; the view hides its HUD, and yields to its final killcam.
## A null [param bridge] is a solo game: this process records and replays its own kills.
func attach(client: Node, bridge: Node, game: Node) -> void:
	_client = client
	_game = game
	view = GSKillViewClient.new()
	view.name = "KillView"
	add_child(view)
	view.setup(game.killview_rules)
	view.hide_fn = func() -> Array: return [client.hud]  # hot-script: hook callback for events, setup or a script override, not on a traced tick path. Per-tick work here: WRITE IT IN RUST.
	view.stage = client.get("killcam")
	var _mounted := KillPovView.mount(self, view)
	if bridge == null:
		_attach_solo()
		return
	view.respawn_requested.connect(func() -> void: bridge.ask_respawn())
	bridge.killview_received.connect(_on_clip)
	var link: Object = GSRegistry.get_service(&"gs_client_link")
	if link != null:
		var _following: bool = game.killview_rules.follow_cvars(link)


func _attach_solo() -> void:
	if _game.combat == null:
		return
	_solo = AirdriftKillView.new(_game)
	_game.combat.player_killed.connect(_solo.note_kill)
	view.respawn_requested.connect(func() -> void:
		if _client.player != null:
			_solo.skip(_client.player.player_id))


func _on_clip(clip: Dictionary, info: Dictionary) -> void:
	var killcam: Variant = _client.killcam
	if killcam != null and killcam.is_playing():
		return
	var player: Variant = _client.player
	var shown := info.merged({})
	var bodies: Variant = _client.killcam_bodies
	shown["victim_id"] = bodies.id_for(_game, player.player_id) if player != null else 0
	# The clip names the killer by the server's entity id; the stage records local ids.
	var key := StringName(String(info.get("killer_key", "")))
	var staged := clip
	if key != &"":
		staged = clip.merged({"killer": bodies.id_for(_game, key)}, true)
	var weapon := String(info.get("weapon", ""))
	var def: GSWeaponDef = AirdriftArsenal.weapon_catalogue().get_def(StringName(weapon)) if weapon != "" else null
	shown["weapon"] = def.display_name if def != null and def.display_name != "" else weapon.capitalize()
	# The victim is the local body, on a layer their own camera culls, and play() copies that camera's mask.
	if view.play(staged, shown):
		view.camera.cull_mask |= 1 << (AirdriftRig.LAYER_LOCAL_BODY - 1)

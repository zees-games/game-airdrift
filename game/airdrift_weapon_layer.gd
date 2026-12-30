extends Node

## Deagles lying in the world: gs-weapon's drop layer under the `sv_weapon_drop*` rules, built on the
## server (simulates, hands weapons to an empty slot) and on a client (draws what it is told).

const AirdriftArsenal := preload("airdrift_arsenal.gd")
const AirdriftGame := preload("airdrift_game.gd")
const AirdriftPlayer := preload("airdrift_player.gd")

## The server owner's cvars; they outlive a map change, so the game owns them, not the layer.
var rules: GSWeaponDropRules = GSWeaponDropRules.new()
var drops: GSWeaponDrops = null
var game: AirdriftGame = null
## Server: whether each player's use key is down (set by the ask), and one [GSWeaponUseKey] per player.
var use_down: Dictionary = {}
var _keys: Dictionary = {}
## Client: the key over the weapon looked at, and the panel.
var _client_key: GSWeaponUseKey = GSWeaponUseKey.new()
var _view: GSWeaponPickupView = null


## Names itself and joins [param owner_game], on either side.
func setup(owner_game: AirdriftGame) -> void:
	game = owner_game
	name = "WeaponLayer"
	game.add_child(self)
	drops = GSWeaponDrops.new()
	drops.name = "WeaponDrops"
	rules.auto_pickup = true
	drops.rules = rules
	drops.is_authority = game.authoritative
	drops.draws = DisplayServer.get_name() != "headless"
	drops.collision_mask = game.ragdoll_rules.collision_mask
	# The knife is the fallback weapon and stays in hand.
	drops.keep_slots = [AirdriftArsenal.knife().slot]
	drops.look_of = _look
	add_child(drops)


## One drop key per player (server): it holds the key state for `sv_weapon_drop_key_hold`.
var _drop_keys: Dictionary[StringName, GSWeaponDropKey] = {}
## Players whose drop key is down now, stepped every tick for the hold.
var _down: Dictionary[StringName, bool] = {}


## The drop key tapped once: throws the weapon in hand along the aim when the hold is 0 (an older
## client sends a press only, which never completes a hold). Server side.
func throw_for(player_id: StringName) -> int:
	var thrown := _step_key(player_id, true, 0.0)
	var _released := _step_key(player_id, false, 0.0)
	_down.erase(player_id)
	return thrown


## The drop key goes down or up (server). A throw on the press (hold 0) returns its drop id, else 0;
## a held key throws from [method tick] once the hold is over.
func set_key(player_id: StringName, down: bool) -> int:
	if down:
		_down[player_id] = true
	else:
		_down.erase(player_id)
	return _step_key(player_id, down, 0.0)


## Forgets a player's hold: call on death, respawn and disconnect (a weapon switch resets itself).
func reset_key(player_id: StringName) -> void:
	var key: GSWeaponDropKey = _drop_keys.get(player_id)
	if key != null:
		key.reset()
	_drop_keys.erase(player_id)
	_down.erase(player_id)


func _step_key(player_id: StringName, pressed: bool, delta: float) -> int:
	var player: AirdriftPlayer = game.players.get(player_id)
	var arsenal := _arsenal(player_id)
	if drops == null or player == null or arsenal == null or not game.combat.health_of(player_id).alive:
		reset_key(player_id)
		return 0
	var key: GSWeaponDropKey = _drop_keys.get(player_id)
	if key == null:
		key = GSWeaponDropKey.new()
		_drop_keys[player_id] = key
	return key.step(drops, arsenal, player.eye_position(), player.aim_direction(),
		game.combat.entity_for(player_id), pressed, delta, null, player.controller.state.velocity)


## An armed player standing at a dropped weapon takes it when the slot is empty. Server side.
func tick(delta: float) -> void:
	if drops == null or not drops.is_authority or game.combat == null:
		return
	for held_id: StringName in _down.keys():
		var _thrown := _step_key(held_id, true, delta)
	if drops.count() == 0:
		return
	var near := drops.players_in_reach(game.players, 0.5, maxf(rules.pickup_radius_for(null), rules.use_radius_for(null) + EYE_REACH))
	for player_id: StringName in near:
		_reach_for(player_id, delta)
	for player_id: StringName in _using.keys():
		if not near.has(player_id):
			_reach_for(player_id, delta)
		if not bool(use_down.get(player_id, false)):
			_using.erase(player_id)


## How much further from a drop the eyes the use key looks from can be than the point half a metre over the feet.
const EYE_REACH := 1.0

## Players whose use key is down or was just let go: they are stepped with no drop near too, so a hold ends.
var _using: Dictionary[StringName, bool] = {}


## One player with a drop in reach, or a use key to follow: the key first, else a drop at their feet.
func _reach_for(player_id: StringName, delta: float) -> void:
	var player: AirdriftPlayer = game.players.get(player_id)
	var arsenal := _arsenal(player_id)
	if player == null or arsenal == null or arsenal.disabled or not game.combat.health_of(player_id).alive:
		return
	if use_step(player_id, arsenal, player, bool(use_down.get(player_id, false)), delta):
		return
	var _taken := drops.take_for(arsenal, player.controller.state.position + Vector3.UP * 0.5,
		game.combat.entity_for(player_id))


## The use key over a dropped weapon, the shared rules of [GSWeaponUseKey]. Server side; true while the key is busy with a drop.
func use_step(player_id: StringName, arsenal: GSWeaponArsenal, player: AirdriftPlayer, pressed: bool, delta: float) -> bool:
	var key: GSWeaponUseKey = _keys.get(player_id)
	if key == null:
		key = GSWeaponUseKey.new()
		_keys[player_id] = key
	return key.step(drops, arsenal, player.eye_position(), player.aim_direction(), game.combat.entity_for(player_id),
		pressed, delta, null, 0)


## The ask: the use key went down or up. Server side.
func set_use(player_id: StringName, down: bool) -> void:
	use_down[player_id] = down
	_using[player_id] = true


## Client, every frame: the panel over the weapon looked at; returns the crosshair ring fill, 0..1.
func update_prompt(player: AirdriftPlayer, arsenal: Object, pressed: bool, delta: float, key_text: String = "E") -> float:
	if drops == null or player == null:
		return 0.0
	if _view == null:
		_view = GSWeaponPickupView.new()
		_view.name = "PickupView"
		_view.visible = false
		game.add_child(_view)
	var info := {}
	if drops.count() > 0:
		info = drops.prompt_for(arsenal, player.eye_position(), player.aim_direction())
	var fill := _client_key.client_progress(info, pressed, delta, rules.hold_time)
	_view.key_text = key_text
	# One ring: the crosshair's; the panel's own world circle stays off.
	_view.show_prompt(info, 0.0)
	return fill


## Called as a player dies, before the combat layer disables the arsenal (a dead one gives up nothing).
func drop_dead(player_id: StringName) -> void:
	reset_key(player_id)
	var player: AirdriftPlayer = game.players.get(player_id)
	var arsenal := _arsenal(player_id)
	if drops == null or player == null or arsenal == null:
		return
	var state := player.controller.state
	var _gun := drops.drop_dead(arsenal, state.position + Vector3.UP, state.velocity * 0.5 + Vector3.UP * 2.0 + player.aim_direction(),
		game.combat.entity_for(player_id))


func clear() -> void:
	_keys.clear()
	_drop_keys.clear()
	_down.clear()
	_using.clear()
	if drops != null:
		drops.clear()


func describe() -> Dictionary:
	return {"drops": drops.count() if drops != null else 0, "authority": drops != null and drops.is_authority}


func _arsenal(player_id: StringName) -> GSWeaponArsenal:
	return game.combat.arsenal_of(player_id) if game.combat != null else null


func _look(_weapon_id: StringName) -> Node3D:
	var body := MeshInstance3D.new()
	var mesh := BoxMesh.new()
	mesh.size = Vector3(0.08, 0.14, 0.32)
	body.mesh = mesh
	return body

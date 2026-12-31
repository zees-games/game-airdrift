extends RefCounted

const AirdriftPlayer := preload("airdrift_player.gd")
const AirdriftRig := preload("airdrift_rig.gd")
const AirdriftArsenal := preload("airdrift_arsenal.gd")
const AirdriftWeaponIcons := preload("airdrift_weapon_icons.gd")

## AirdriftPlayer hooks for gs-replay's [GSKillcamHost]: how a drawn body is read and posed.

## Skip keys: jump, the key a runner's hand is already on.
const SKIP_ACTIONS: PackedStringArray = ["gs_fps_jump", "ui_cancel"]

## The hooks asked per body per frame (`GSSimAirdriftKillcamBody`), which also holds who is alive.
var _native: RefCounted = GSNativeHooks.make(&"GSSimAirdriftKillcamBody", "Airdrift's killcam bodies")


## Gives [param host] Airdrift's skip keys, cull layer and body hooks.
func configure(host: GSKillcamHost, game: Node) -> void:
	host.name = "FinalKillcam"
	host.log_channel = "g2g.killcam"
	host.camera_mode_fn = Callable(game.killview_rules, &"get").bind(&"camera")
	host.skip_actions = SKIP_ACTIONS
	# Entity ids, as the kill view's clips name them, so its stage lookup matches.
	_native.game = game
	host.id_of_fn = Callable(_native, &"id_of")
	host.players_fn = Callable(_native, &"every")
	host.player_for_fn = Callable(_native, &"player_for")
	host.weapon_name_fn = func(id: String) -> String:
		var def: GSWeaponDef = AirdriftArsenal.weapon_catalogue().get_def(StringName(id)) if id != "" else null
		return def.display_name if def != null and def.display_name != "" else id.capitalize()
	host.weapon_icon_fn = func(id: String) -> Texture2D: return AirdriftWeaponIcons.shared.menu_texture(StringName(id))
	# The local rig sits on its own layer, which a first-person view culls.
	host.camera_cull_extra = 1 << (AirdriftRig.LAYER_LOCAL_BODY - 1)
	host.state_fn = Callable(_native, &"state_of")
	host.place_body_fn = Callable(_native, &"place_body")
	host.restore_body_fn = restore_body
	host.can_play_fn = func(data: Dictionary) -> bool: return data.get("killer") != data.get("victim")


## The entity id of [param key], or a local one where the server never numbered it.
func id_for(_game: Node, key: StringName) -> int:
	return _native.id_for(key)


## The client calls this when a player dies or returns: a body is drawn only while alive.
func set_alive(id: StringName, alive: bool) -> void:
	_native.alive[id] = alive


static func restore_body(p: AirdriftPlayer, saved: Array) -> void:
	var rig: AirdriftRig = p.rig
	if rig == null:
		return
	rig.global_transform = saved[0]
	rig.visible = saved[1]
	if rig.person != null:
		rig.person.hide_head = saved[2]

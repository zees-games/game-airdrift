extends RefCounted
## Wires gs-game's in-game map editor to Airdrift: the camera, the aim ray in the map's own physics, the zones the map shows, and the live apply of a saved `map_zone` profile.


const AirdriftGame := preload("airdrift_game.gd")
const AirdriftUnits := preload("airdrift_units.gd")
const AirdriftTimerZones := preload("airdrift_timer_zone_provider.gd")

## How far the editor's aim reaches, in game units.
const REACH_UNITS := 16384.0


## Builds the mode under [param host] for [param wb]; null when the editor addon is absent or the workbench has no api. [param player_fn] returns the local player (a Node3D) or null.
static func attach(host: Node, wb: GSGameWorkbench, game: AirdriftGame, player_fn: Callable) -> GSGameMapEditMode:
	if wb == null or wb.api == null or game == null or not GSGameMapEditMode.available():
		return null
	var mode := GSGameMapEditMode.new()
	mode.name = "MapEdit"
	mode.workbench = wb
	mode.camera_fn = func() -> Camera3D: return host.get_viewport().get_camera_3d()
	mode.map_id_fn = func() -> String: return String(game.maps.current.id) if game.maps != null and game.maps.current != null else ""
	mode.ray_fn = func(from: Vector3, dir: Vector3) -> Dictionary: return _ray(player_fn.call(), from, dir)
	mode.shown_fn = func() -> Array: return []
	mode.zone_shown_fn = func() -> Array: return shown_zones(game)
	mode.zone_ids = GSTimerZone.Kind.keys().map(func(k: String) -> String: return k.to_lower())
	mode.typing_fn = func() -> bool: return GSGameWorkbench.text_has_focus(host.get_viewport().gui_get_focus_owner())
	mode.world_fn = func() -> Node: return player_fn.call().get_parent() if player_fn.call() != null else host
	host.add_child(mode)
	var rt := wb.api.runtime as GSProfileRuntime
	if rt != null:
		rt.profile_changed.connect(func(kind: String, id: String, _rev: int) -> void: apply_live(game, kind, id))
	return mode


## Adds GameSpice Timer's zones to [param mode] as their own tab, and returns [param mode]. A second call changes nothing.
static func offer_timer_zones(mode: GSGameMapEditMode, editor: GSTimerZoneEditor, offline: bool) -> GSGameMapEditMode:
	if mode != null and editor != null and mode.find_provider(GSTimerZoneCatalog.ID) == null:
		mode.register_provider(AirdriftTimerZones.new(editor, mode, offline))
	return mode


## Z: the editor opens on the timer zones, or closes when it is already showing them. False when it cannot show them here.
static func toggle_timer_zones(mode: GSGameMapEditMode) -> bool:
	if mode == null or mode.find_provider(GSTimerZoneCatalog.ID) == null:
		return false
	if mode.is_open() and mode.shell.model.active == mode.find_provider(GSTimerZoneCatalog.ID):
		mode.close()
		return true
	return show_timer_zones(mode)


## Opens the editor on the timer zones. False when it cannot show them here.
static func show_timer_zones(mode: GSGameMapEditMode) -> bool:
	if mode == null or mode.find_provider(GSTimerZoneCatalog.ID) == null:
		return false
	if not mode.is_open() and not mode.start().ok:
		return false
	mode.shell.model.open_tab(GSTimerZoneCatalog.ID)
	return mode.shell.model.active == mode.find_provider(GSTimerZoneCatalog.ID)


## The zones placed in the editor for the shown map as editor entries (id, pos, yaw, zone, size, enabled).
static func shown_zones(game: AirdriftGame) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	if game == null or game.maps == null or game.maps.current == null:
		return out
	for z: Dictionary in GSZoneOverrides.load_zones(game.map_zone_profiles, String(game.maps.current.id)):
		var at: Vector3 = z["position"]
		var size: Vector3 = z["size"]
		out.append({"id": z["id"], "pos": [at.x, at.y, at.z], "yaw": 0.0, "zone": z["zone"], "size": [size.x, size.y, size.z], "number": z["number"], "track": z["track"], "enabled": true})
	return out


## A shot trace in the player's physics space (the same mask the zone editor aims with).
static func _ray(player: Variant, from: Vector3, dir: Vector3) -> Dictionary[String, Vector3]:
	var out: Dictionary[String, Vector3] = {}
	if player == null or not (player is Node3D):
		return out
	var body := player as Node3D
	var query := PhysicsRayQueryParameters3D.create(from, from + dir * AirdriftUnits.to_metres(REACH_UNITS))
	query.collide_with_areas = false
	query.collision_mask = int(body.get("collision_mask"))
	var hit := body.get_world_3d().direct_space_state.intersect_ray(query)
	if not hit.is_empty():
		out["position"] = hit["position"]
		out["normal"] = hit["normal"]
	return out


## A saved `map_zone` profile for the shown map reaches the running timers (the authority only; a client mirrors the server's zones).
static func apply_live(game: AirdriftGame, kind: String, id: String) -> void:
	if game == null or kind != GSZoneOverrides.KIND or game.maps == null or game.maps.current == null:
		return
	if id == String(game.maps.current.id):
		game.refresh_map_zones()

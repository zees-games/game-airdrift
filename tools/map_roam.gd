extends GSGameMapRoam

## Airdrift's map roam (gs-game docs/map-roam.md) on the shared GSGameMapRoam: this file only builds one imported map (the manifest for collision,
## spawn and lighting, the gs-map world document for what is drawn) and names its spawns. tools/map_roam.sh drives it.

const AirdriftBspMap := preload("../game/airdrift_bsp_map.gd")
const AirdriftMapCatalogue := preload("../game/airdrift_map_catalogue.gd")
const AirdriftUnits := preload("../game/airdrift_units.gd")

## id -> the directory of a staged or mounted pack.
var _dirs: Dictionary[String, String] = {}


func _mount_pack(id: String, dir: String) -> GSResult:
	var map := AirdriftMapCatalogue.at_directory(StringName(id), dir)
	if map == null:
		return GSResult.fail("not_a_map", "%s holds no <id>.json and <id>.bin" % dir)
	_dirs[id] = dir.rstrip("/")
	return GSResult.success(null)


func _default_maps() -> PackedStringArray:
	return PackedStringArray(["surf_mesa"])


func _load_map(id: String, holder: Node3D) -> Dictionary:
	if not _dirs.has(id):
		return {}
	return await _built(id, _dirs[id], holder)


## The unconverted `<id>_orig` pack (gs-map-convert `regen --orig-textures`, staged by `--orig-packs`) dropped into user://maps as a local map and drawn
## the way the game draws one: gs-map's world with the original's own textures, the same brushes at the same coordinates as the converted map.
func _load_original(id: String, holder: Node3D) -> Dictionary:
	var src := _orig_packs.path_join(id + GSGameMapRoam.ORIG_SUFFIX)
	if _orig_packs == "" or not DirAccess.dir_exists_absolute(src) or not AirdriftMapCatalogue.can_drop():
		return {}
	AirdriftMapCatalogue.accept_dropped(PackedStringArray([src]))
	var entry := GSMapLocalMaps.find(StringName(id + GSGameMapRoam.ORIG_SUFFIX + GSMapLocalMaps.ID_SUFFIX))
	if entry.is_empty():
		return {}
	var def := GSMapLocalMaps.to_def(entry)
	def.meta["manifest"] = ""
	def.meta["local_prefix"] = str(entry["prefix"])
	var map := AirdriftBspMap.new()
	holder.add_child(map)
	if not map.build_from(def):
		return {}
	# The world is attached over frames; wait until it hangs under the map.
	for i in 1200:
		if map.global_world != null:
			break
		await holder.get_tree().process_frame
	print("map_roam: %s global world %s" % [def.id, "built" if map.global_world != null else "MISSING (nothing is drawn)"])
	return _result(map)


func _built(id: String, dir: String, holder: Node3D) -> Dictionary:
	var map := AirdriftBspMap.new()
	map.global_worlds = true
	map.world_prefix_override = "%s/worlds/%s/%s" % [dir, id, id]
	holder.add_child(map)
	if not map.build_from_path("%s/%s.json" % [dir, id]):
		return {}
	# The world document is built over frames; wait until it has hung under the map.
	for i in 600:
		if map.global_world != null:
			break
		await holder.get_tree().process_frame
	# Fail loudly: without the world document the legacy manifest meshes are drawn, which no player ever sees.
	print("map_roam: %s global world %s" % [id, "built" if map.global_world != null else "MISSING (drawing the legacy meshes)"])
	return _result(map)


func _result(map: AirdriftBspMap) -> Dictionary:
	var spawns: Array[Vector3] = [map.spawn_for(0)]
	# A surf map has no walkable floor for the tour, so each timer zone (start, stage, checkpoint, finish) is a viewpoint too.
	for entry: Variant in map.manifest.get("zones", []):
		var zone := entry as Dictionary
		if zone.has("min") and zone.has("max") and spawns.size() < 12:
			var lo: Array = zone["min"]
			var hi: Array = zone["max"]
			spawns.append(AirdriftUnits.vector_to_metres(Vector3((float(lo[0]) + float(hi[0])) / 2.0, float(lo[2]), (float(lo[1]) + float(hi[1])) / 2.0)))
	return {"scene": map, "body": map, "spawns": spawns, "nav_source": null}


## Textures come out of a pack's files at run time and have no resource path, so only a 1 or 2 px texture is the stand-in.
func _is_stand_in(tex: Texture2D) -> bool:
	return tex.get_width() <= 2 and tex.get_height() <= 2

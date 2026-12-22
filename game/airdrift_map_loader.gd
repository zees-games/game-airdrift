extends GSMapLoader
## gs-map's loader, plus the server's own disk maps that are announced under a name no origin has
## ([constant AirdriftMapCatalogue.UNPUBLISHED]): their files are already here, so nothing is fetched.
## Only the names given to [method serve_from_disk] are treated so; a host's announcement is not.
## Preloaded by path: a mounted pack's class_name is not registered in the host.

## content_id to the announced version.
var _on_disk: Dictionary[StringName, String] = {}


func serve_from_disk(map: GSMapDef) -> void:
	_on_disk[map.content_id] = map.effective_content_version()


func is_ready(map: GSMapDef) -> bool:
	if map != null and _serves(map):
		return ResourceLoader.exists(map.scene_path)
	return super(map)


func ensure_content(map: GSMapDef) -> GSResult:
	if map != null and _serves(map):
		return GSResult.success(false)
	return await super(map)


func _serves(map: GSMapDef) -> bool:
	return _on_disk.get(map.content_id, "") == map.effective_content_version()

extends RefCounted

## An imported map's textures (lightmap, surface textures, packed sky faces) read on the loader's worker threads
## through gs-core's GSThreadedReads (API 58), all asked before the first is needed, so the build waits for the
## slowest file instead of the sum of them. `airdrift_map_textures_threaded` off, or an older gs-core: plain loads.

const READS_SCRIPT := "res://addons/gs_core/loading/gs_threaded_reads.gd"
## gs-core's API level with GSThreadedReads. The shell may ship an older gs-core, so the class is loaded by path.
const NEEDS_LEVEL := 58
const SKY_FACES: PackedStringArray = ["rt", "lf", "bk", "ft", "up", "dn"]

## The GSThreadedReads, or null when the reads are plain loads.
var _reads: RefCounted = null


## Asks every texture [param manifest] in [param dir] names; returns how many reads started (0 when [param threaded]
## is off, gs-core is older than API 58, or the loader's threads are not usable, as on the web).
func request(manifest: Dictionary, dir: String, threaded: bool) -> int:
	if not threaded or GSAddonApi.build_level("gs_core") < NEEDS_LEVEL or not ResourceLoader.exists(READS_SCRIPT):
		return 0
	var paths := texture_paths(manifest, dir)
	if paths.is_empty():
		return 0
	_reads = (load(READS_SCRIPT) as GDScript).new()
	return int(_reads.call(&"request", paths, "Texture2D", true))


## The texture at [param path]: the thread's read when it was asked, else null (the caller loads it as before).
func take(path: String) -> Resource:
	if _reads == null or not bool(_reads.call(&"asked", path)):
		return null
	return _reads.call(&"take", path) as Resource


## Ends every read not taken, so the loader holds nothing the build skipped.
func drop() -> void:
	if _reads != null:
		_reads.call(&"drop")
	_reads = null


## Every texture file [param manifest] names under [param dir], each once, in the order the build needs them.
static func texture_paths(manifest: Dictionary, dir: String) -> PackedStringArray:
	var seen: Dictionary[String, bool] = {}
	var lm: Variant = manifest.get("lightmap", {})
	if lm is Dictionary and not str((lm as Dictionary).get("file", "")).is_empty():
		seen[dir.path_join(str((lm as Dictionary)["file"]))] = true
	var textures := dir.path_join("textures")
	var lighting: Variant = manifest.get("lighting", {})
	var faces: Variant = (lighting as Dictionary).get("sky_faces", null) if lighting is Dictionary else null
	if faces is Dictionary and (faces as Dictionary).size() >= SKY_FACES.size():
		for suffix in SKY_FACES:
			_add(seen, textures, str((faces as Dictionary).get(suffix, "")))
	var surfaces: Variant = manifest.get("surfaces", [])
	if surfaces is Array:
		for s: Variant in surfaces:
			if s is Dictionary:
				var d: Dictionary = s
				_add(seen, textures, str(d.get("texture", "")))
				if d.has("alpha_offset"):
					_add(seen, textures, str(d.get("texture2", "")))
	return PackedStringArray(seen.keys())


static func _add(seen: Dictionary[String, bool], textures: String, file: String) -> void:
	if not file.is_empty():
		seen[textures.path_join(file)] = true

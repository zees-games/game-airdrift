extends "airdrift_bsp_map_zones.gd"

const AirdriftPaths := preload("airdrift_paths.gd")

const AirdriftLighting := preload("airdrift_lighting.gd")
const AirdriftTextures := preload("airdrift_textures.gd")
const AirdriftStockSubstitutes := preload("airdrift_stock_substitutes.gd")
const AirdriftMapDressing := preload("airdrift_map_dressing.gd")
const AirdriftMapTextureReads := preload("airdrift_map_texture_reads.gd")
const AirdriftMapCatalogue := preload("airdrift_map_catalogue.gd")

## A map imported from a Source .bsp, built at load from a manifest anywhere on disk.
##
## `tools/bsp_import.py` writes a `<id>.json`, a `<id>.bin` and a lightmap atlas; this
## turns them into geometry, materials and timer zones.
##
## [b]There is no scene and no script per map, and that is what makes a map droppable.[/b]
## Every imported map is THIS scene -- one `imported_map.tscn` that ships inside the
## build -- pointed at a different manifest through [member GSMapDef.meta]. The
## alternative, a generated `<id>.gd` and `<id>.tscn` beside the data, cannot work for a
## map that arrives after the export: `res://` is a read-only PCK in a shipped build, so
## a scene that is not in it does not exist, and a script in a mounted gs-cloud pack
## cannot resolve `class_name` anyway -- this family measured that and wrote it down.
##
## So a map is data. It can sit in `res://maps/imported/` in a run from source, in
## `user://maps/` after something downloaded it, or at any absolute path an operator
## configured, and the loading path is identical for all three.
##
## [b]Why the mesh is built here and not imported as a scene.[/b] The baked lighting
## needs [constant Mesh.ARRAY_TEX_UV2] to survive to the shader, and every route
## through an importer reassigns what a second UV set means. Building it costs one
## pass over a [PackedByteArray] and keeps this repository's own convention: maps are
## made in code.

## An imported map is content an operator dropped in, so what goes wrong loading one is
## theirs to read: GSLog, not `push_error`, which reaches stderr and the editor's dock and
## neither the log file nor anything shipping it.
const CHANNEL := "g2g.bsp"
## Meta on a collision shape whose hull is not plain solid: "clip", "glass", "fence" or "sky".
const HULL_KIND_META := "hull_kind"

const VERTEX_FLOATS := 10          # position 3, normal 3, uv 2, uv2 2


## The manifest this map builds from. Set by [method build_from]; only an editor
## placement of this scene ever sets it by hand.
@export_file("*.json") var manifest_path: String = ""

## Lifts the baked darks so geometry stays readable. See the shader.
@export_range(0.0, 1.0) var ambient: float = 0.10
@export_range(0.0, 4.0) var light_boost: float = 1.35

## The same, for a surface drawn in the prototype set rather than in the map's own
## texture.
##
## [b]Higher, because a prototype tile has no darks of its own to lose.[/b] A texture the
## map carried is already a picture, so the baked lightmap only has to shade it. A
## prototype tile is one flat colour and a grid, and the dark one is #333 before the
## lightmap touches it -- in the parts of a surf map the compiler tone-mapped to black
## it comes out black, and the grid a player is reading their speed off goes with it.
##
## [b]0.32, chosen by rendering it.[/b] Three values were put through the client and
## looked at: at 0.0 the start room of surf_year3000 loses the grid on its floor and the
## ramps go from orange to brown; at 0.55 the difference from 0.32 is not visible,
## because by then the lightmap dominates everywhere it is not already black. So this
## is the amount that lifts the crushed darks and stops, which is the same job
## [member ambient] does and the same reason.
@export_range(0.0, 1.0) var prototype_ambient: float = 0.32

## Draw from the gs-map world document when one is found (see [member AirdriftConfig.global_worlds]). Set before [method build_from].
var global_worlds := false
## A world document prefix (no extension) to draw from instead of looking under `worlds/`; the map roam names a staged pack's.
var world_prefix_override := ""
## The [GSMapWorld] drawn in place of the manifest's surfaces, or null. Behind a closed load gate it is built over
## frames ([GSMapSlicedBuild]) and set when done; with no gate, or `--map_slice_ms=0`, in the same frame.
var global_world: GSMapWorld = null
## Whether a local map's solid world may be built over frames too. The host's stays one frame: its bodies are not
## all held by the cover. Set before [method build_from].
var slice_solid := false
## Read the manifest's textures on the loader's threads ([member AirdriftConfig.map_textures_threaded]). Set before [method build_from].
var textures_threaded := true
var _texture_reads := AirdriftMapTextureReads.new()
## The manifest's own `World` and `Props`/`Sky` meshes, hidden ([method _take_world]) once the world document draws.
var _legacy_world: Array[MeshInstance3D] = []
var _legacy_props: Array[MeshInstance3D] = []

## The mesh prefix of a map copied in by hand (`AirdriftMapCatalogue._local`), or empty for an imported one.
var local_prefix := ""
## Hulls by kind ("clip", "glass", "fence", "sky" -> how many), from the manifest's `collision.hull_kinds`. Empty for a manifest written before the importer recorded kinds, which loads as all solid.
var hull_kind_counts: Dictionary = {}
var _bounds_min := Vector3.ZERO
var _bounds_max := Vector3.ZERO
var _built := false
## Half the mean of the packed sky's four side faces, or a zero alpha when the map has none. Water with no measured colour of its own reflects the sky, so it takes that.
var _water_sky := Color(0, 0, 0, 0)


## Nothing is built on entering the tree.
##
## [GSMapSession] instantiates a map scene and adds it in one call, with no hook in
## between, so a node that built itself in `_ready()` would have to know which map it
## is before anybody could tell it. The host calls [method build_from] instead, from
## `changed`, which carries both the [GSMapDef] and the node -- and does so before it
## asks for [method timer_zones], which is the ordering this depends on.
func _build() -> void:
	if not manifest_path.is_empty():
		# An editor placement, or a preview: it was told a manifest up front.
		build_from_path(manifest_path)


## Build this map from the manifest named by a catalogue entry.
func build_from(map: GSMapDef) -> bool:
	if map == null:
		return false
	if not str(map.meta.get("local_prefix", "")).is_empty():
		return _build_local(String(map.id), str(map.meta["local_prefix"]))
	var path := str(map.meta.get("manifest", ""))
	if path.is_empty():
		GSLog.error(CHANNEL, "the catalogue entry names no manifest", {"map": String(map.id)})
		return false
	return build_from_path(path)


## Build this map from a manifest at any path: `res://`, `user://` or absolute.
func build_from_path(path: String) -> bool:
	if _built:
		return true
	manifest_path = path
	_built = true
	_construct()
	return not manifest.is_empty()


func _construct() -> void:
	if not _read_manifest():
		return
	var dir := manifest_path.get_base_dir()
	tier = int(manifest.get("tier", 3))
	_texture_reads.request_reads(manifest, dir, textures_threaded)

	var bounds: Dictionary = manifest.get("bounds", {})
	_bounds_min = _vec(bounds.get("min", [0, 0, 0]))
	_bounds_max = _vec(bounds.get("max", [0, 0, 0]))

	var spawn: Dictionary = manifest.get("spawn", {})
	# No lift added here: the manifest's destinations already carry one, applied at
	# the same boundary the axis swap is. Two lifts is a player dropped from waist
	# height onto every spawn, which reads as the map being badly made.
	fallback_spawn_units = _vec(spawn.get("origin", [0, 64, 0]))

	_water_sky = _sky_water_tint(manifest.get("lighting", {}), dir)
	var lm_info: Dictionary = manifest.get("lightmap", {})
	var lightmap: Texture2D = _load_texture(dir.path_join(str(lm_info.get("file", ""))))

	var blob := FileAccess.get_file_as_bytes(dir.path_join("%s.bin" % manifest.get("id", "")))
	if blob.is_empty():
		GSLog.error(CHANNEL, "the mesh binary is missing or empty", {
			"path": dir.path_join("%s.bin" % manifest.get("id", "")),
		})
		_texture_reads.drop_reads()
		return

	# One MeshInstance3D per 256 surfaces (the engine's cap); the first is named `World`.
	# Each drawn surface remembers its manifest index, so a skipped one cannot shift materials.
	var surfaces: Array = manifest.get("surfaces", [])
	# Props and the 3D skybox (`Sky`) are separate instances: the probes sampling `World`
	# for floors must not ask scenery whether a player can stand on it.
	var drawn := _build_meshes(surfaces, blob, dir, lightmap, "World")
	var props := _build_meshes(surfaces, blob, dir, lightmap, "Props")
	props.append_array(_build_meshes(surfaces, blob, dir, lightmap, "Sky"))

	var written := 0
	for mi in drawn + props:
		written += mi.mesh.get_surface_count()

	var solids := _build_collision(drawn, blob)
	if global_worlds:
		_legacy_world = drawn
		_legacy_props = props
		_draw_global_world()

	_apply_lighting(dir)
	_texture_reads.drop_reads()
	GSLog.info(CHANNEL, "imported map built", {
		"map": str(manifest.get("id", "?")),
		"surfaces": written,
		"surfaces_in_manifest": surfaces.size(),
		"mesh_instances": drawn.size() + props.size(),
		"collision_shapes": solids,
	})


## A local map: gs-map's [GSMapWorld] draws it and makes it solid, and [member manifest] is written to hold only the
## spawn, so the zones ([method _legacy_zones]) and the brush mechanics read it as an old import with nothing else.
## Its doors stand still: nothing here steps the world's movers.
func _build_local(id: String, prefix: String) -> bool:
	if _built:
		return not manifest.is_empty()
	_built = true
	local_prefix = prefix
	var options: Dictionary[String, Variant] = {"authoritative": false, "environment": false, "sounds": false, "map_id": id}
	# A `<map>_orig` local pack draws with its own textures (gs-map 24); every other map keeps the free ones.
	var surfaces := AirdriftMapCatalogue.local_surfaces(StringName(id))
	if surfaces != null:
		options["surfaces"] = surfaces
	var loaded := GSMapBspMesh.load_prefix(prefix)
	if not loaded.ok:
		GSLog.error(CHANNEL, "a local map would not build", {"map": id, "why": str(loaded.error)})
		return false
	var mesh: GSMapBspMesh = loaded.value
	# A copy without its `.doc.json` (the entity logic) is still a world to stand in, with no doors or triggers.
	var bare_doc: Dictionary[String, Variant] = {}
	if not FileAccess.file_exists(prefix + ".doc.json"):
		bare_doc = {"format": "gs-bsp-source", "version": 1, "entities": [], "commands": []}
	var spots := GSMapLocalMaps.spawns(mesh)
	var spot: Dictionary = spots[0] if not spots.is_empty() else {"origin": Vector3.ZERO, "yaw": 0.0}
	var at := AirdriftUnits.vector_to_units(spot["origin"])
	fallback_spawn_units = at
	manifest = {"id": id, "spawn": {"origin": [at.x, at.y, at.z], "yaw": float(spot["yaw"])}}
	_attach_world_later(self, _take_world, mesh, options, -1 if slice_solid else 0, bare_doc)
	AirdriftLighting.apply(self, {})
	GSLog.info(CHANNEL, "local map built", {"map": id, "prefix": prefix, "spawns": spots.size()})
	return true


## The map's own lighting (sun, ambient, fog, sky), not the hand-built maps' daylight.
func _apply_lighting(dir: String) -> void:
	AirdriftLighting.apply(self, manifest.get("lighting", {}))
	_apply_packed_sky(manifest.get("lighting", {}), dir)
	# Sky, glow and props for the areas the pack could not carry (maps/dressing/<id>.json).
	AirdriftMapDressing.apply(self, str(manifest.get("id", "")))


## Loads [member manifest] from [member manifest_path]; false (logged) when it cannot.
func _read_manifest() -> bool:
	if manifest_path.is_empty():
		push_error("AirdriftBspMap: no manifest_path")
		return false
	var text := FileAccess.get_file_as_string(manifest_path)
	if text.is_empty():
		GSLog.error(CHANNEL, "cannot read the manifest", {"path": manifest_path})
		return false
	var parsed: Variant = JSON.parse_string(text)
	if typeof(parsed) != TYPE_DICTIONARY:
		GSLog.error(CHANNEL, "not a manifest", {"path": manifest_path})
		return false
	manifest = parsed
	return true


## Where the world document for [param id] is, without extension, or "".
func _world_prefix(id: String) -> String:
	var prefix := world_prefix_override
	if prefix.is_empty():
		prefix = AirdriftPaths.rebase("res://worlds").path_join(id)
	return prefix if FileAccess.file_exists(prefix + ".json") and FileAccess.file_exists(prefix + ".bin") else ""


## Draws the map through gs-map's [GSMapWorld] and hides [param legacy], the manifest's own meshes: those stay built so
## probes find `World`, and collision, zones and spawns are still the manifest's.
func _draw_global_world() -> void:
	var id := str(manifest.get("id", ""))
	var prefix := _world_prefix(id)
	if prefix.is_empty():
		GSLog.info(CHANNEL, "no world document, drawing the manifest", {"map": id})
		return
	_attach_world_later(self, _take_world, prefix, {
		"authoritative": false, "collision": false, "environment": false, "sounds": false,
		"props": true, "map_id": id, "draw": true,
	}, -1, {})


## Builds the [GSMapWorld] of [param source] under [param at] and hands it to [param done]; a failed build is tried
## once more with [param bare_doc] when given. Static, so a map freed during a build over frames is left alone.
static func _attach_world_later(at: Node, done: Callable, source: Variant, options: Dictionary[String, Variant],
		budget_ms: int, bare_doc: Dictionary[String, Variant]) -> void:
	var id := str(options.get("map_id", ""))
	var built: GSResult = await GSMapSlicedBuild.world(at, source, {}, options, budget_ms)
	if not built.ok and not bare_doc.is_empty() and done.is_valid():
		options["doc"] = bare_doc
		built = await GSMapSlicedBuild.world(at, source, {}, options, budget_ms)
	if not built.ok:
		GSLog.warn(CHANNEL, "the world document would not build", {"map": id, "why": str(built.error)})
		return
	var world: GSMapWorld = built.value
	if not done.is_valid():
		world.free()
		return
	done.call(world)
	GSLog.info(CHANNEL, "built from the world document", {"map": id})


## Hangs [param world] as [member global_world] and hides the manifest's own meshes it replaces (not its `Sky`).
func _take_world(world: GSMapWorld) -> void:
	global_world = world
	world.name = "GlobalWorld"
	add_child(world)
	for mi: MeshInstance3D in _legacy_world:
		if is_instance_valid(mi):
			mi.visible = false
	for mi: MeshInstance3D in _legacy_props:
		if is_instance_valid(mi) and mi.name.begins_with("Props"):
			mi.visible = false


## Which instance family a manifest surface is drawn in: `World`, `Props` or `Sky`.
static func _family(s: Dictionary) -> String:
	if bool(s.get("skybox", false)):
		return "Sky"
	return "Props" if bool(s.get("prop", false)) else "World"


## Every manifest surface of one family, as instances of up to 256 surfaces each.
func _build_meshes(
	surfaces: Array, blob: PackedByteArray, dir: String, lightmap: Texture2D,
	base_name: String
) -> Array[MeshInstance3D]:
	var drawn: Array[MeshInstance3D] = []
	var mesh: ArrayMesh = null
	var sources := PackedInt32Array()
	for i in range(surfaces.size()):
		var s: Dictionary = surfaces[i]
		if _family(s) != base_name:
			continue
		var arrays := _surface_arrays(blob, s)
		if arrays.is_empty():
			continue
		if mesh == null or mesh.get_surface_count() >= RenderingServer.MAX_MESH_SURFACES:
			if mesh != null:
				drawn.append(_mesh_instance(mesh, sources, surfaces, dir, lightmap,
					base_name, drawn.size()))
			mesh = ArrayMesh.new()
			sources = PackedInt32Array()
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
		mesh.surface_set_name(mesh.get_surface_count() - 1, str(s.get("material", "?")))
		sources.append(i)
	if mesh != null:
		drawn.append(_mesh_instance(mesh, sources, surfaces, dir, lightmap, base_name,
			drawn.size()))
	return drawn


## One drawn chunk of the map: its mesh, and the material each surface's source asks for.
# hot-script: rules built once when a map or arena opens. Per-tick work here: WRITE IT IN RUST.
func _mesh_instance(
	mesh: ArrayMesh, sources: PackedInt32Array, surfaces: Array, dir: String,
	lightmap: Texture2D, base_name: String, index: int
) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.name = base_name if index == 0 else "%s%d" % [base_name, index + 1]
	# The sky is a backdrop nobody can reach: opted out of gs-core's collision audit.
	if base_name == "Sky":
		mi.set_meta(&"gs_no_collision", true)
	mi.mesh = mesh
	add_child(mi)
	for at in range(sources.size()):
		mi.set_surface_override_material(at, _material_for(surfaces[sources[at]], dir, lightmap))
	return mi


## The map's solid volume: one convex shape per brush, plus the displacements.
##
## [b]This is not built from the mesh, and building it from the mesh is the bug it
## replaces.[/b] It was `create_trimesh_collision()` over the drawn geometry, on the
## reasoning that a surf map is static and a trimesh is what a sweep wants. The premise
## is wrong: in a Source map the drawn faces are only the ones that ended up visible,
## and the solid is the brushes. A `nodraw` face is not drawn, a `toolsplayerclip` brush
## -- which is how every surf ramp in the genre is made smooth to ride -- is never drawn
## at all, and across the maps in `inspirations/` between 31% and 77% of the sides of a
## solid brush are one or the other. So the collider was a shell with most of itself
## missing and a player went through the map.
##
## [b]Convex per brush and not one trimesh, now that there is a choice.[/b] A concave
## shape is loose triangles and a sliding hull catches on every interior edge between
## them; on a 45-degree ramp at 3000 u/s that is a run ended by a bump that does not
## exist. A brush is convex by construction, so each one is a single surface with no
## interior edges -- which is the guarantee the genre's own player movement is built on.
## Displacements are the exception, because terrain is not convex: they stay triangles,
## welded across the map at import so at least the seams between them are shared.
##
## Returns how many shapes it made. A manifest with no `collision` block is one written
## before there was one -- `user://maps` is full of those the moment anybody downloads a
## map -- and falls back to the old trimesh, which is wrong in the way described above
## but is still a map somebody can walk around.
func _build_collision(drawn: Array[MeshInstance3D], blob: PackedByteArray) -> int:
	var info: Dictionary = manifest.get("collision", {})
	if info.is_empty():
		for mi in drawn:
			mi.create_trimesh_collision()
		return drawn.size()

	var body := StaticBody3D.new()
	body.name = "Solid"
	add_child(body)

	# Hull index -> kind for every hull that is not plain solid; the shapes stay in the one body with the layers they always had (surf rides on clip hulls being solid), and carry their kind as meta for the sight and shot rules to read.
	var kind_of := {}
	hull_kind_counts = {}
	var kinds: Dictionary = info.get("hull_kinds", {})
	for kind: String in kinds:
		hull_kind_counts[kind] = (kinds[kind] as Array).size()
		for index: Variant in kinds[kind]:
			kind_of[int(index)] = kind

	var made := 0
	var offset := int(info.get("hull_offset", 0))
	for _h in range(int(info.get("hull_count", 0))):
		if offset + 4 > blob.size():
			break
		var count := int(blob.decode_u32(offset))
		offset += 4
		var floats := blob.slice(offset, offset + count * 12).to_float32_array()
		offset += count * 12
		if floats.size() < count * 3:
			break
		var points := PackedVector3Array()
		points.resize(count)
		for v in range(count):
			# Genre units on the wire, metres in the scene -- the one boundary, as ever.
			points[v] = Vector3(floats[v * 3], floats[v * 3 + 1],
				floats[v * 3 + 2]) * AirdriftUnits.METRES_PER_UNIT
		var hull := ConvexPolygonShape3D.new()
		hull.points = points
		var shape := CollisionShape3D.new()
		shape.shape = hull
		if kind_of.has(_h):
			shape.set_meta(HULL_KIND_META, kind_of[_h])
		body.add_child(shape)
		made += 1

	# The converter's surface words as shape meta, for the footstep ray. Load time only.
	var words := GSMapBspMesh.from_data(manifest, blob)
	if words.ok:
		var _moved := (words.value as GSMapBspMesh).split_legacy_hulls(body, {})

	var vertex_count := int(info.get("displacement_vertex_count", 0))
	var index_count := int(info.get("displacement_index_count", 0))
	if vertex_count > 0 and index_count > 0:
		var voff := int(info.get("displacement_vertex_offset", 0))
		var coords := blob.slice(voff, voff + vertex_count * 12).to_float32_array()
		var ioff := int(info.get("displacement_index_offset", 0))
		var indices := blob.slice(ioff, ioff + index_count * 4).to_int32_array()
		var faces := PackedVector3Array()
		faces.resize(index_count)
		for i in range(index_count):
			var v := int(indices[i]) * 3
			if v + 2 >= coords.size():
				continue
			faces[i] = Vector3(coords[v], coords[v + 1],
				coords[v + 2]) * AirdriftUnits.METRES_PER_UNIT
		# `backface_collision` off: a displacement is terrain with a solid brush under
		# it, and a two-sided one catches a player who is already inside the ground
		# instead of letting them out of it.
		var terrain := ConcavePolygonShape3D.new()
		terrain.set_faces(faces)
		var shape := CollisionShape3D.new()
		shape.shape = terrain
		body.add_child(shape)
		made += 1

	return made


func _surface_arrays(blob: PackedByteArray, s: Dictionary) -> Array:
	var vcount := int(s.get("vertex_count", 0))
	var icount := int(s.get("index_count", 0))
	if vcount <= 0 or icount <= 0:
		return []
	var voff := int(s.get("vertex_offset", 0))
	var ioff := int(s.get("index_offset", 0))

	var floats := blob.slice(voff, voff + vcount * VERTEX_FLOATS * 4).to_float32_array()
	var positions := PackedVector3Array(); positions.resize(vcount)
	var normals := PackedVector3Array(); normals.resize(vcount)
	var uvs := PackedVector2Array(); uvs.resize(vcount)
	var uv2s := PackedVector2Array(); uv2s.resize(vcount)
	for v in range(vcount):
		var o := v * VERTEX_FLOATS
		# Genre units on the wire, metres in the scene -- the one boundary, as ever.
		positions[v] = Vector3(floats[o], floats[o + 1], floats[o + 2]) * AirdriftUnits.METRES_PER_UNIT
		normals[v] = Vector3(floats[o + 3], floats[o + 4], floats[o + 5])
		uvs[v] = Vector2(floats[o + 6], floats[o + 7])
		uv2s[v] = Vector2(floats[o + 8], floats[o + 9])

	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = positions
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_TEX_UV] = uvs
	arrays[Mesh.ARRAY_TEX_UV2] = uv2s
	arrays[Mesh.ARRAY_INDEX] = blob.slice(ioff, ioff + icount * 4).to_int32_array()

	# [b]A blend surface's alpha is its own block, not a field in the vertex.[/b] A
	# `WorldVertexTransition` material paints two textures and the map says how much of
	# the second shows at each vertex. Kept out of the ten floats every loader reads, so
	# a pack imported with it still loads in a game built before it -- one texture, as
	# before. The shader reads it as COLOR.a; see `_material_for`.
	if s.has("alpha_offset"):
		var aoff := int(s["alpha_offset"])
		var alphas := blob.slice(aoff, aoff + vcount * 4).to_float32_array()
		if alphas.size() == vcount:
			var colours := PackedColorArray(); colours.resize(vcount)
			for v in range(vcount):
				colours[v] = Color(1.0, 1.0, 1.0, alphas[v])
			arrays[Mesh.ARRAY_COLOR] = colours
	return arrays


func _material_for(s: Dictionary, dir: String, lightmap: Texture2D) -> ShaderMaterial:
	var mat := ShaderMaterial.new()
	# Opaque is the default; only surfaces the manifest marks translucent use the
	# transparent pass (everything drawn there was the bug).
	mat.shader = load(AirdriftPaths.rebase("res://game/airdrift_bsp_translucent.gdshader") if bool(s.get("translucent", false))
		else AirdriftPaths.rebase("res://game/airdrift_bsp_lightmapped.gdshader"))
	mat.set_shader_parameter("lightmap_tex", lightmap)
	mat.set_shader_parameter("light_boost", light_boost)
	mat.set_shader_parameter("ambient", ambient)

	var textured := _map_texture_material(mat, s, dir)
	if textured != null:
		return textured

	# No texture shipped (it lived in the source game's own files): draw the prototype
	# set, chosen by what the surface is FOR.
	# [b]Water draws as water.[/b] The source game's water materials are never in a map, so
	# a pool was the opaque grid: a floor the player sank through. See airdrift_bsp_water.gdshader.
	if is_water_material(str(s.get("material", ""))):
		return _water_material(s, lightmap)

	var role := _role(str(s.get("role", "FLOOR")))

	# [b]The map's own colour, when the importer found it.[/b] vrad left each texture's
	# average albedo in the .bsp, so a surface whose pixels could not ship still knows
	# what colour it was: the greyscale grid is painted that colour, and the map reads as
	# its own palette instead of four role greys. The grid stays for scale -- a flat fill
	# at 3000 u/s gives no sense of speed or distance. See `surface_colour` in
	# tools/bsp_import.py; a manifest written before it has no `colour` and falls through
	# to the role colours below.
	var colour: Variant = s.get("colour", null)

	# A free stand-in from the table, tinted toward the map's measured colour; here
	# rather than in the importer so published packs get it. See AirdriftStockSubstitutes.
	var stand_in := AirdriftStockSubstitutes.for_material(str(s.get("material", "")))
	if stand_in.is_empty() and s.has("base"):
		# The material is the mapper's own VMT over a stock texture (a model's glass);
		# the table knows the stock name. See `base` in tools/bsp_import.py.
		stand_in = AirdriftStockSubstitutes.for_material(str(s["base"]))
	var substituted := _stand_in_material(mat, stand_in, colour)
	if substituted != null:
		return substituted

	return _prototype_material(mat, colour, role)


func _map_texture_material(mat: ShaderMaterial, s: Dictionary, dir: String) -> ShaderMaterial:
	var texture_name := str(s.get("texture", ""))
	if not texture_name.is_empty():
		var tex := _load_texture(dir.path_join("textures").path_join(texture_name))
		# [b]A `$additive` material is added to what is behind it, not drawn over it[/b]
		# (the manifest's `additive`, `two_sided` for `$nocull`): its black is see-through.
		# Drawn opaque, surf_lt_unicorn's spawn was inside black sheets. A new material on
		# its own shader, because the blend is a render mode. See airdrift_bsp_additive.gdshader.
		if tex != null and bool(s.get("additive", false)):
			mat.shader = load(AirdriftPaths.rebase("res://game/airdrift_bsp_additive_two_sided.gdshader"
				if bool(s.get("two_sided", false)) else "res://game/airdrift_bsp_additive.gdshader"))
			mat.set_shader_parameter("albedo_tex", tex)
			return mat
		if tex != null:
			mat.set_shader_parameter("albedo_tex", tex)
			mat.set_shader_parameter("has_albedo", true)
			mat.set_shader_parameter("tint", Color.WHITE)
			mat.set_shader_parameter("uv_scale", 1.0)
			var second := str(s.get("texture2", ""))
			var tex2 := _load_texture(dir.path_join("textures").path_join(second)) \
				if not second.is_empty() and s.has("alpha_offset") else null
			if tex2 != null:
				mat.set_shader_parameter("albedo2_tex", tex2)
				mat.set_shader_parameter("has_albedo2", true)
			return mat
	return null


func _stand_in_material(mat: ShaderMaterial, stand_in: Dictionary, colour: Variant) -> ShaderMaterial:
	if not stand_in.is_empty() and AirdriftStockSubstitutes.is_glass(stand_in):
		# Glass: the grid in the map's colour, see-through, as the original was. A new
		# material on the translucent twin, because the pass is the shader's, not a
		# parameter's. See AirdriftStockSubstitutes.is_glass.
		var glass := Color(0.55, 0.62, 0.66)
		if colour is Array and (colour as Array).size() >= 3:
			glass = Color(float(colour[0]), float(colour[1]), float(colour[2]))
		mat.shader = load(AirdriftPaths.rebase("res://game/airdrift_bsp_translucent.gdshader"))
		mat.set_shader_parameter("albedo_tex", AirdriftTextures.grid_texture())
		mat.set_shader_parameter("has_albedo", true)
		mat.set_shader_parameter("tint", AirdriftStockSubstitutes.glass_tint(stand_in, glass))
		mat.set_shader_parameter("uv_scale", 1.0 / float(AirdriftTextures.SQUARES_PER_TILE))
		mat.set_shader_parameter("ambient", prototype_ambient)
		mat.set_meta(&"stand_in", "glass")
		return mat
	if not stand_in.is_empty():
		var kenney := _load_texture(AirdriftPaths.rebase(AirdriftStockSubstitutes.texture_path(stand_in)))
		if kenney != null:
			var measured := Color(0.5, 0.5, 0.5)
			if colour is Array and (colour as Array).size() >= 3:
				measured = Color(float(colour[0]), float(colour[1]), float(colour[2]))
			mat.set_shader_parameter("has_albedo", true)
			mat.set_shader_parameter("tint", AirdriftStockSubstitutes.tint_for(stand_in, measured))
			# Prototype UVs are in 64-unit squares; a tile spans `units` across and
			# `units * aspect` up. Half of Kenney's walls are 64x128, and drawn square
			# their brick courses came out as thin as planks.
			var across := float(stand_in.get("units", 128.0))
			if str(stand_in.get("filter", "nearest")) == "linear":
				# A photographic CC0 stand-in (concrete, metal: Kenney has neither) wants
				# the linear, mipmapped, anisotropic sampler; nearest makes it shimmer at
				# speed. Square textures only, which is what albedo_tex's one scale allows.
				mat.set_shader_parameter("albedo_tex", kenney)
				mat.set_shader_parameter("uv_scale", 64.0 / across)
			else:
				mat.set_shader_parameter("pixel_tex", kenney)
				mat.set_shader_parameter("pixel_art", true)
				mat.set_shader_parameter("pixel_scale", Vector2(64.0 / across,
					64.0 / (across * float(stand_in.get("aspect", 1.0)))))
			mat.set_shader_parameter("ambient", prototype_ambient)
			mat.set_meta(&"stand_in", str(stand_in.get("texture", "")))
			return mat
	return null


func _prototype_material(mat: ShaderMaterial, colour: Variant, role: AirdriftTextures.Role) -> ShaderMaterial:
	if colour is Array and (colour as Array).size() >= 3:
		mat.set_shader_parameter("albedo_tex", AirdriftTextures.grid_texture())
		mat.set_shader_parameter("has_albedo", true)
		mat.set_shader_parameter("tint", Color(float(colour[0]), float(colour[1]), float(colour[2])))
		mat.set_shader_parameter("uv_scale", 1.0 / float(AirdriftTextures.SQUARES_PER_TILE))
		mat.set_shader_parameter("ambient", prototype_ambient)
		return mat

	var installed := AirdriftTextures.installed_texture(role)
	mat.set_shader_parameter("albedo_tex",
		installed if installed != null else AirdriftTextures.grid_texture())
	mat.set_shader_parameter("has_albedo", true)
	# An installed set carries its own colour per role; the generated grid is greyscale
	# and the role tint is the only thing telling a ramp from a wall in it. Same rule as
	# [method AirdriftTextures.material_for], and it has to be the same rule, or a surf ramp
	# is one colour in a hand-built map and another in an imported one.
	mat.set_shader_parameter("tint", Color.WHITE if installed != null
		else AirdriftTextures.ROLE_COLOURS.get(role, Color(0.42, 0.44, 0.48)))
	# The mesh carries UVs in 64-unit grid squares; this is the tile's share of it.
	mat.set_shader_parameter("uv_scale", 1.0 / float(
		AirdriftTextures.INSTALLED_SQUARES_PER_TILE if installed != null
		else AirdriftTextures.SQUARES_PER_TILE))
	mat.set_shader_parameter("ambient", prototype_ambient)
	return mat


## Whether a material name is water: its file name (the last path segment) says `water`
## -- `nature/water_canals03`, `liquids/militiawater`, `dev/dev_waterbeneath2`,
## `nature/sewer_water001` -- and it is not a waterfall, which is a wall of falling texture
## a player does not swim in. About 190 surfaces across the 51 held maps.
static func is_water_material(material: String) -> bool:
	var last := material.to_lower().get_file()
	# "vatten" is a mapper's Swedish water (tony/hejvatten2); an ocean surface is water too.
	var wet := last.contains("water") or last.contains("vatten") or last.begins_with("oceansurface")
	return wet and not last.contains("waterfall")


## Water in the map's own colour where the importer measured one that is not grey (most
## stock water measures as a dark teal; an untextured one reads a neutral grey, which as
## water looks like dishwater), else the shader's teal.
func _water_material(s: Dictionary, lightmap: Texture2D) -> ShaderMaterial:
	var mat := ShaderMaterial.new()
	mat.shader = load(AirdriftPaths.rebase("res://game/airdrift_bsp_water.gdshader"))
	mat.set_shader_parameter("lightmap_tex", lightmap)
	mat.set_shader_parameter("light_boost", light_boost)
	mat.set_shader_parameter("ambient", ambient)
	var colour: Variant = s.get("colour", null)
	if colour is Array and (colour as Array).size() >= 3:
		var c := Color(float(colour[0]), float(colour[1]), float(colour[2]))
		if c.s > 0.25 and c.v > 0.04:
			mat.set_shader_parameter("tint", Color(c.r, c.g, c.b, 1.0).lightened(0.15))
			mat.set_meta(&"water", true)
			return mat
	# [b]Otherwise the sky it reflects.[/b] The shader's fixed teal drew surf_summit's
	# pale blue river as saturated cyan (52,159,178 against the footage's 121,167,207);
	# half the side faces' mean through the same lightmap path lands on the footage.
	if _water_sky.a > 0.0:
		mat.set_shader_parameter("tint", _water_sky)
	mat.set_meta(&"water", true)
	return mat


func _role(name: String) -> AirdriftTextures.Role:
	match name:
		"RAMP": return AirdriftTextures.Role.RAMP
		"START": return AirdriftTextures.Role.START
		"END": return AirdriftTextures.Role.END
		"PLATFORM": return AirdriftTextures.Role.PLATFORM
		"BONUS": return AirdriftTextures.Role.BONUS
		_: return AirdriftTextures.Role.FLOOR


## A texture, through the resource loader rather than through [method Image.load_from_file].
##
## [b]`Image.load_from_file` on a `res://` path works in a run from source and ships
## nothing.[/b] An export packs the *imported* `.ctex`, not the `.png` the importer
## consumed, so the file the call names is not in the build and every texture in the
## map comes back null — in the browser client, which is the one target that cannot be
## debugged by looking at it. Godot says so in a warning nobody reads. `load()` takes
## the imported resource and is correct in both.
## The map's own six-face sky, over the procedural one [AirdriftLighting] built, when the
## importer found one in its pakfile (`lighting.sky_faces`; tools/bsp_import.py
## packed_sky_faces). Thirty-one held maps carry one, and every one was drawn as a single
## colour picked from a table of sky names: surf_beginner2's sunset as a blue noon.
func _apply_packed_sky(lighting: Dictionary, dir: String) -> void:
	var faces: Variant = lighting.get("sky_faces", null)
	if not (faces is Dictionary) or (faces as Dictionary).size() < 6:
		return
	var mat := ShaderMaterial.new()
	mat.shader = load(AirdriftPaths.rebase("res://game/airdrift_sky.gdshader"))
	for suffix: String in ["rt", "lf", "bk", "ft", "up", "dn"]:
		var tex := _load_texture(dir.path_join("textures").path_join(str((faces as Dictionary).get(suffix, ""))))
		if tex == null:
			GSLog.warn(CHANNEL, "a packed sky face did not load; the sky stays a colour", {"face": suffix})
			return
		mat.set_shader_parameter("face_" + suffix, tex)
	for child in get_children():
		var world := child as WorldEnvironment
		if world == null or world.environment == null:
			continue
		var env := world.environment
		if env.sky == null:
			env.sky = Sky.new()
		env.sky.sky_material = mat
		env.background_mode = Environment.BG_SKY


## What water reflects: half the mean colour of the packed sky's four side faces (the
## horizon band is what a surface seen at a grazing angle mirrors; the top face is the
## zenith, bluer than any water). Alpha 0 when the map has no packed sky, so the shader's
## own default stands. Measured on surf_summit's footage: the side mean is (0.58, 0.79,
## 0.99), the footage's river (0.47, 0.65, 0.81), and the pipeline's lightmap factor
## for that scene is 1.65, so 0.5 of the side mean is what reproduces it.
func _sky_water_tint(lighting: Dictionary, dir: String) -> Color:
	var faces: Variant = lighting.get("sky_faces", null)
	if not (faces is Dictionary) or (faces as Dictionary).size() < 6:
		return Color(0, 0, 0, 0)
	var sum := Vector3.ZERO
	for suffix: String in ["rt", "lf", "bk", "ft"]:
		var tex := _load_texture(dir.path_join("textures").path_join(str((faces as Dictionary).get(suffix, ""))))
		var img: Image = tex.get_image() if tex != null else null
		if img == null:
			return Color(0, 0, 0, 0)
		if img.is_compressed():
			img.decompress()
		img.convert(Image.FORMAT_RGB8)
		img.resize(4, 4, Image.INTERPOLATE_BILINEAR)
		for y in 4:
			for x in 4:
				var c := img.get_pixel(x, y)
				sum += Vector3(c.r, c.g, c.b) / 16.0
	sum *= 0.5 / 4.0
	return Color(sum.x, sum.y, sum.z, 1.0)


func _load_texture(path: String) -> Texture2D:
	if path.is_empty():
		return null
	var read := _texture_reads.take_read(path)
	if read is Texture2D:
		return read
	if ResourceLoader.exists(path):
		var res: Resource = load(path)
		if res is Texture2D:
			return res
	# Outside res://, or not yet imported: this is a development-time path only.
	if not FileAccess.file_exists(path):
		return null
	var img := Image.load_from_file(path)
	if img == null:
		return null
	img.generate_mipmaps()
	return ImageTexture.create_from_image(img)

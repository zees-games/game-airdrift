extends RefCounted

## The courses a solo game in the shell offers on M, beside the ones it ships.
##
## The list is the maps collection as the origin publishes it (`<owner>/airdrift-maps/collection.json`,
## read by [method AirdriftGame.offer_collection] once the game is up) plus [constant IDS], each fetched when picked.
## [constant IDS] is what M offers until then and when no origin answers: gs-server-deploy's
## `cfg.example/content.yml` stock list, which `examples/headless_client.gd` holds in step.

## Where a pack lives: the stock list's owner.
const OWNER := "gamemann"

## The service the client shell publishes for a solo session (`TmcSolo.MAPS_SERVICE`). Looked
## up by name and duck-typed: nothing in a pack may name a shell class.
const SERVICE := &"gs_solo"

## The maps collection a solo game offers, under [constant OWNER].
const COLLECTION := "airdrift-maps"

## The newest `collection.json` format this build reads.
const COLLECTION_FORMAT := 1

const IDS: PackedStringArray = [
	"surf_mesa",
	"surf_beginner2",
	"surf_kitsune",
	"surf_aquaflow",
	"surf_arcade",
	"surf_interference",
	"surf_summit",
	"surf_year3000",
	"surf_greensway",
	"surf_life_of_duck",
	"surf_stonework3",
	"bhop_ananas",
	"bhop_aztec",
	"bhop_badges",
	"bhop_badges_mini",
	"bhop_evolve",
	"bhop_fur",
	"bhop_fury_2",
	"bhop_grove",
	"bhop_interloper",
	"bhop_platformer_fxd",
	"bhop_monster_jam",
	"bhop_pandora2_fix",
	"bhop_pit",
	"bhop_supernova",
	"bhop_tesquo_v2",
]


## The native start menu's map picker (`maps_script` in `start.json`); each is fetched by the game when it starts there.
# hot-script: lists the maps when the start menu asks
static func start_menu_maps() -> Array[Dictionary]:
	var rows: Array[Dictionary] = []  # perf-lint: allow alloc built once, when the menu opens
	for id in IDS:
		var kind := id.get_slice("_", 0)
		rows.append({"id": id, "name": id.trim_prefix(kind + "_").capitalize(), "group": kind.capitalize(),  # perf-lint: allow all built once, when the menu opens
			"pack": "%s/%s" % [OWNER, id], "delivery": "game"})  # perf-lint: allow string_build built once, when the menu opens
	return rows


## The shell's solo session, or null when this game is not running inside one.
static func session() -> Object:
	return GSRegistry.get_service(SERVICE)


## The course this game was started on: the solo session's, else the start menu's choice (by path: an older gs-game has
## none). Empty for the game's own first course.
# hot-script: read when a session opens, never per tick
static func asked_start_map() -> String:
	var solo := session()
	var start := str(solo.get(&"start_map")) if solo != null and &"start_map" in solo else ""  # perf-lint: allow all read once, at the start
	var path := "res://addons/gs_game/runtime/gs_game_start_options.gd"
	return str(load(path).start_map()) if start == "" and ResourceLoader.exists(path) else start  # perf-lint: allow all read once, at the start


## True for a course id a solo session may start on: the shell already checked it, but a map
## id becomes a pack path, so this game does not trust it blindly.
static func valid_start_map(id: String) -> bool:
	return id != "" and RegEx.create_from_string("^[a-z0-9][a-z0-9_-]{0,63}$").search(id) != null


## The map ids of [param collection]'s `collection.json` body `{format, id, version, packs:
## ["<owner>/<map>"]}`: packs under [param owner] only, since a map is fetched under one owner.
static func collection_maps(body: Variant, collection: String, owner: String) -> GSResult:
	if not (body is Dictionary) or not ((body as Dictionary).get("packs") is Array):
		return GSResult.fail(GSError.CODE_PARSE, "%s: collection.json has no packs list." % collection)
	var doc := body as Dictionary
	var format := int(doc.get("format", 0)) if (doc.get("format") is int or doc.get("format") is float) else 0
	if format < 1 or format > COLLECTION_FORMAT:
		return GSResult.fail(GSError.CODE_VERSION, "%s: collection.json format %s is not one this build reads." % [collection, str(doc.get("format"))])
	if str(doc.get("id", collection)) != collection:
		return GSResult.fail(GSError.CODE_INVALID, "%s: collection.json says it is %s." % [collection, str(doc.get("id"))])
	var re := RegEx.create_from_string("^[a-z0-9][a-z0-9_-]{0,63}$")
	var out := PackedStringArray()
	for pack: Variant in (doc["packs"] as Array):
		var parts := str(pack).split("/")
		if pack is String and parts.size() == 2 and parts[0] == owner and re.search(parts[1]) != null and not out.has(parts[1]):
			out.append(parts[1])
	return GSResult.success(out)

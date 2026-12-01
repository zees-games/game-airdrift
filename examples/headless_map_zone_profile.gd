extends GSGameCheckSuite

## Zones from the map editor's `map_zone` profile as timer zones: the kind by name, the box from centre and size, unknown kinds dropped, a clashing set refused whole.
## Run: godot --headless --path . res://examples/headless_map_zone_profile.tscn

const AirdriftMapZoneProfile := preload("../game/airdrift_map_zone_profile.gd")
const CHECKS := 7


func _ready() -> void:
	GSLog.set_level(GSLog.Level.FATAL)
	_run.call_deferred()


func _typed(entry: Dictionary) -> Dictionary[String, Variant]:
	var out: Dictionary[String, Variant] = {}
	out.assign(entry)
	return out


func _run() -> void:
	print("Airdrift: map zone profile")
	var start := GSZoneOverrides.entry(Vector3(0, 2, 0), "START", Vector3(8, 4, 8))
	var entries := GSZoneOverrides.zones_of({"a": start, "b": GSZoneOverrides.entry(Vector3(40, 2, 0), "END", Vector3(8, 4, 8))})
	_check(entries.size() == 2, "the profile gives two live entries")
	var zone := AirdriftMapZoneProfile.zone_from(_typed(entries[0]))
	_check(zone != null and zone.kind == GSTimerZone.Kind.START, "an entry's zone name is the kind")
	_check(zone != null and zone.from.is_equal_approx(Vector3(-4, 0, -4)) and zone.to.is_equal_approx(Vector3(4, 4, 4)), "position is the centre and size the extents")
	var odd := AirdriftMapZoneProfile.zone_from(_typed({"zone": "NOT_A_KIND", "position": Vector3.ZERO, "size": Vector3.ONE}))
	_check(odd == null, "an unknown kind is dropped, not defaulted to a start line")
	var merged := AirdriftMapZoneProfile.merged(null, entries)
	_check(merged != null and merged.zones.size() == 2, "a map with no zones of its own takes the placed ones")
	var base := GSTimerZoneSet.new()
	var _s := base.add(AirdriftMapZoneProfile.zone_from(_typed(entries[0])))
	var both := AirdriftMapZoneProfile.merged(base, [entries[1]] as Array[Dictionary])
	_check(both.zones.size() == 2 and base.zones.size() == 1, "placed zones are added to a copy of the map's own")
	var clash := AirdriftMapZoneProfile.merged(base, [entries[0]] as Array[Dictionary])
	_check(clash == base, "a second start on the same track leaves the map's own zones as they were")
	_report(CHECKS)

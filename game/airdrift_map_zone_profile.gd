extends RefCounted
## Zones an admin placed in the map editor (gs-spawn's `map_zone` profile) as timer zones: an entry's zone name is a GSTimerZone.Kind name, its position the box centre and its size the full extents, in metres.


## The timer zone of one [method GSZoneOverrides.zones_of] entry, or null when the kind is not one this build knows or the zone fails its own validation.
static func zone_from(entry: Dictionary[String, Variant]) -> GSTimerZone:
	var name := String(entry.get("zone", "")).to_upper()
	if not GSTimerZone.Kind.has(name):
		return null
	var at: Vector3 = entry["position"]
	var half := (entry["size"] as Vector3) * 0.5
	var zone := GSTimerZone.make(GSTimerZone.Kind[name], int(entry.get("track", GSTimerTrack.MAIN)))
	var _box := zone.set_box(at - half, at + half)
	zone.number = float(entry.get("number", 0.0))
	return zone if zone.validate().ok else null


## [param base] with the entries of [param entries] added; the set unchanged (and [param base] returned) when one entry would make it invalid, so a bad placement never costs the map its own zones.
static func merged(base: GSTimerZoneSet, entries: Array[Dictionary]) -> GSTimerZoneSet:
	if entries.is_empty():
		return base
	var out := GSTimerZoneSet.new()
	if base != null:
		var parsed := GSTimerZoneSet.from_json(base.to_json())
		if not parsed.ok:
			return base
		out = parsed.value
	var typed: Dictionary[String, Variant]
	for entry in entries:
		typed.assign(entry)
		var zone := zone_from(typed)
		if zone != null:
			var _added := out.add(zone)
	return out if out.problems().is_empty() else base

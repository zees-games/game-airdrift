extends GSSimAirdriftWeaponNet

## Carries the weapon layer over the link: the server's three signals out as events, a joiner's
## snapshot, and a client's events back into the layer's mirror calls. [member sink] is
## `(peer_id, kind, body)`, peer 0 meaning every ready peer, so a check can wire one end to the other.

const AirdriftArsenal := preload("../airdrift_arsenal.gd")
const AirdriftEvents := preload("airdrift_events.gd")
const AirdriftWeaponLayer := preload("../airdrift_weapon_layer.gd")
const EXTENT := AirdriftEvents.NPC_EXTENT

var sink: Callable = Callable()
var _watched: GSWeaponDrops = null


func _init(to: Callable = Callable()) -> void:
	sink = to


## Server, every tick: follows whichever layer the game has now (a map change builds a new one).
func watch(layer: AirdriftWeaponLayer) -> void:
	var drops: GSWeaponDrops = layer.drops if layer != null else null
	if drops == _watched:
		return
	_watched = drops
	if drops != null:
		drops.dropped.connect(_on_dropped)
		drops.settled.connect(_on_settled)
		drops.removed.connect(_on_removed)


## Every weapon lying about, at rest where it lies, for a joiner.
func send_snapshot(peer_id: int, layer: AirdriftWeaponLayer) -> void:
	if layer == null or layer.drops == null:
		return
	for entry in layer.drops.snapshot():
		sink.call(peer_id, AirdriftEvents.Kind.WEAPON_DROP,
			_drop_body(entry["state"], int(entry["id"]), entry["at"], Vector3.ZERO, float(entry["life"]), bool(entry["rest"])))


static func write_settled(id: int, at: Transform3D) -> PackedByteArray:
	var w := GSNetWriter.new()
	w.write_varint(id)
	_write_pose(w, at)
	return w.to_bytes()


static func read_drop(reader: GSNetReader) -> Dictionary:
	var out := {"id": reader.read_varint(), "weapon": reader.read_varint(),
		"magazine": reader.read_varint(), "reserve": reader.read_varint()}
	out["at"] = _read_pose(reader)
	out["velocity"] = reader.read_vector3_range(-64.0, 64.0, 12)
	out["seconds"] = reader.read_varint()
	out["rest"] = reader.read_bool()
	out["ok"] = reader.ok()
	return out


static func read_settled(reader: GSNetReader) -> Dictionary:
	var out := {"id": reader.read_varint(), "at": _read_pose(reader)}
	out["ok"] = reader.ok()
	return out


static func read_gone(reader: GSNetReader) -> Dictionary:
	var out := {"id": reader.read_varint()}
	out["ok"] = reader.ok()
	return out


static func _write_pose(w: GSNetWriter, at: Transform3D) -> void:
	w.write_vector3_range(at.origin, -EXTENT, EXTENT, 20)
	w.write_quaternion(at.basis.get_rotation_quaternion(), 9)


static func _read_pose(reader: GSNetReader) -> Transform3D:
	var origin := reader.read_vector3_range(-EXTENT, EXTENT, 20)
	return Transform3D(Basis(reader.read_quaternion(9)), origin)

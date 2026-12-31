extends RefCounted

## The wire format's tail: the avatar and map-list encoders; every other body is native.
## Path-based base of airdrift_events.gd (no class_name), which inherits it all.

const AVATAR_BYTES := 4096


static func _w() -> GSNetWriter:
	return GSNetWriter.new()


static func write_avatar(avatar: GSAvatar) -> PackedByteArray:
	var writer := _w()
	writer.write_string(JSON.stringify(avatar.to_dict()) if avatar != null else "", AVATAR_BYTES)
	return writer.to_bytes()


## Where a hunter may be when it is announced, in this game's units. A surf map is large;
## the snapshot carries the real position a tick later, this only places the body.
const NPC_EXTENT := 65536.0


## What the map list may occupy. 42 maps are about 4 KB; a server with three hundred
## gets the first ones that fit rather than a list cut in half.
const MAPS_BYTES := 32768


static func write_maps(rows: Array) -> PackedByteArray:
	var list := rows.duplicate()
	var text := JSON.stringify(list)
	while text.to_utf8_buffer().size() > MAPS_BYTES and not list.is_empty():
		list.pop_back()
		text = JSON.stringify(list)
	var writer := _w()
	writer.write_string(text, MAPS_BYTES)
	return writer.to_bytes()

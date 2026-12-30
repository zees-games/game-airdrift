extends GSNetBehaviour

## A hunter over the wire: where it is, which way it faces, how hurt it is, what it is doing.
##
## gs-npc's [GSNpcNetSync] fields, on this game's net behaviour — the split that addon
## exists to make, since gs-npc cannot name gs-net. Server-authoritative and never
## predicted: a hunter's position comes out of a navigation graph and a brain, neither of
## which a client could reproduce, so the client interpolates and draws.
##
## [b]Hunters were not replicated at all before this.[/b] They ran on the server and a
## connected runner was hit by hunters they could not see; only an offline game or a
## listen server ever showed one.

## The server's row. Null on a client.
var npc: GSNpcInstance = null

## The body this moves: the server's hunter, or a client's mirror of it.
var body: Node3D = null

var net_x: float = 0.0
var net_y: float = 0.0
var net_z: float = 0.0
var net_yaw: int = 0
var net_health: int = 0
var net_state: int = 0


## `GSSimBodyMirror`: reads every hunter of a server into its behaviour, and draws a client's from it. A script that
## extends this one and has a `pull`, `_draw` or `_net_*` of its own keeps it.
static var _native: RefCounted = null


static func mirror() -> RefCounted:
	if _native == null:
		_native = GSNativeHooks.make(&"GSSimBodyMirror", "hunters do not reach the wire")

	return _native


func _register_net_vars() -> void:
	var native := mirror()

	if native != null:
		native.bind(self, "airdrift_npc_net.gd", "npc")

	for spec in GSNpcNetSync.specs():
		var field := replicate(spec["property"], GSNetVar.Type[spec["type"]])

		if int(spec["bits"]) > 0:
			field.bits(int(spec["bits"]))

		if bool(spec["interpolated"]):
			field.interpolated()


## Reads this hunter now, for its spawn; the bridge reads all of them once a tick.
func pull() -> void:
	var native := mirror()

	if native != null:
		native.pull(self)


func _draw() -> void:
	var native := mirror()

	if native != null:
		native.draw(self)

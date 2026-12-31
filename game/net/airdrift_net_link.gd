extends GSGameNetLink

const AirdriftNetLink := preload("airdrift_net_link.gd")

## This game's link: the shared skeleton in [GSGameNetLink] (snapshot, event, input and request
## calls, the counters, the loopback seam, the perf network table) plus what is its own: voice with
## a separate client-to-server frame call, whose server-to-client receiver takes no sender.
##
## Godot refuses an RPC unless both ends declare the same set of `@rpc` methods and routes it by
## node path. One script on both ends makes the set identical by construction; the node is named
## [constant NODE_NAME] on both, under a parent named the same ([GSServer] and [GSClientLink],
## both `Server`).
##
## Voice rides [constant GSGameNetLink.CHANNEL_VOICE], apart from the snapshots, so a talk spurt
## never delays movement on a server where a run is counted in ticks. The calls are declared
## `unreliable`; what that becomes on the wire (UDP on a desktop, TCP in a browser) is the
## transport's decision, and this file names neither.

## The node name both ends must use. It is the routing, so it is a constant.
const NODE_NAME := &"G2G"


func _init() -> void:
	# The log channel GSGameNetLink logs under (legacy id, see CLAUDE.md).
	channel = "g2g.link"


## Builds the link; the caller places it (see [GSGameLink.attach]).
static func attached_to(_parent: Node, p_bridge: Node, server: bool) -> AirdriftNetLink:
	var link := AirdriftNetLink.new()
	link.bridge = p_bridge
	link.is_server = server
	return link


## The authority sends a relayed frame to one listener.
@rpc("authority", "unreliable", "call_remote", CHANNEL_VOICE)
func _net_voice(payload: PackedByteArray) -> void:
	ingest(&"voice", payload)


## The server takes the speaker's peer id from the transport.
@rpc("any_peer", "unreliable", "call_remote", CHANNEL_VOICE)
func _net_voice_frame(payload: PackedByteArray) -> void:
	ingest(&"voice_frame", payload)

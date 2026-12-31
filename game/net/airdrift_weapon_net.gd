extends GSSimAirdriftWeaponNet

## Carries the weapon layer over the link: the server's three signals out as events, a joiner's
## snapshot, and a client's events back into the layer's mirror calls. [member sink] is
## `(peer_id, kind, body)`, peer 0 meaning every ready peer, so a check can wire one end to the other.

const AirdriftWeaponLayer := preload("../airdrift_weapon_layer.gd")

var sink: Callable = Callable()
var _watched: GSWeaponDrops = null


func _init(to: Callable = Callable()) -> void:
	sink = to


## Server, when gs-sim sees the game's layer change: follows whichever layer the game has now (a map change builds a new one).
func watch(layer: AirdriftWeaponLayer) -> void:
	var drops: GSWeaponDrops = layer.drops if layer != null else null
	if drops == _watched:
		return
	_watched = drops
	if drops != null:
		drops.dropped.connect(_on_dropped)
		drops.settled.connect(_on_settled)
		drops.removed.connect(_on_removed)

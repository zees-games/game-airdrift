extends GSFpsMoveMode

const AirdriftUnits := preload("airdrift_units.gd")

## Climbing a ladder the way the competitive shooters do it, on the ladder volumes an
## imported map carries (world brushes with ladder contents; see `tools/bsp_mechanics.py`).
##
## [b]What a ladder is in those games:[/b] a thin invisible brush against a wall. A player
## whose hull touches it, and who is pushing into it or is off the ground, is ON it: no
## gravity, forward climbs toward where they are looking (look up and press forward to go
## up, look down to go down), strafe moves along the wall, jump lets go and pushes off it.
## Speed is the climb speed, 200 units a second, whatever the run speed is.
##
## Data, not an area, for [GSFpsSwimMode]'s reason: a box list gives a client replaying
## prediction the same answer the server had. gs-sim puts a player on (`GSSimCourseTick`) and
## runs the climb (the motor's step, on these values); a subclass with an `update(motor, state)`
## or a [method _simulate] of its own is asked instead.
##
## Not in gs-player-controller, deliberately: this game is delivered as a pack, so it
## names no new class there, and a ladder the way this genre climbs one is this genre's.

## The ladder boxes, world space, metres.
var volumes: Array[AABB] = []

var climb_speed: float = AirdriftUnits.to_metres(200.0)

## Speed a jump pushes a climber off the ladder, away from it.
var jump_off_speed: float = AirdriftUnits.to_metres(270.0)

## How far past the hull a ladder still counts as touched.
var reach: float = AirdriftUnits.to_metres(2.0)

## How much of the push into the face is lost, and none is here: read by gs-sim's ladder step.
var dampen: float = 0.0

## The tick a climber last jumped off, so the ladder they are still touching does not
## take them straight back. One per player: every player has their own mode.
var _jumped_off_tick: int = -1000


func _name() -> StringName:
	return &"ladder"


func _uses_crouch() -> bool:
	return false


## gs-sim runs the whole tick of this mode (see the class comment).
func _simulate(_state: GSFpsState, _command: GSFpsCommand, _delta: float, _motor: GSFpsMotor) -> void:
	pass


func describe() -> Dictionary:
	var out := super.describe()
	out["volumes"] = volumes.size()
	return out

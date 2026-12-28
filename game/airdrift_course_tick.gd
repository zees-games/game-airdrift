extends RefCounted
## The work around a server's player moves, in gs-sim's [code]GSSimCourseTick[/code]: what the map does to each player
## after the move, and the figures [code]airdrift_progress.gd[/code] files. Every player's controller is connected
## straight to it (see [member AirdriftPlayer.after]); a class that redefines a step has it called for its own rows.

const AirdriftMapMechanics := preload("airdrift_map_mechanics.gd")

## The [code]GSSimCourseTick[/code].
var native: Object = AirdriftMapMechanics.make_course()


## Starts the tick's moves. With [param hulls_live] each player's map work follows their own move: where bodies stop each
## other the next mover's sweep has to find this one where the map left it. Else all of it is done in [method close].
func open(mechanics: AirdriftMapMechanics, hulls_live: bool) -> void:  # hot-script: opens the native pass, once a tick
	native.call(&"open", mechanics, hulls_live)  # perf-lint: allow dynamic_call a native class reached by name, once a tick


## [param is_static] is the game's [code]world_is_static[/code].
func close(is_static: bool) -> void:  # hot-script: closes the native pass, once a tick
	native.call(&"close", is_static)  # perf-lint: allow dynamic_call a native class reached by name, once a tick

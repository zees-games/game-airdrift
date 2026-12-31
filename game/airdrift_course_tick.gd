extends RefCounted
## The work around a server's player moves, in gs-sim's [code]GSSimCourseTick[/code]: what the map does to each player
## after the move, and the figures [code]airdrift_progress.gd[/code] files. Every player's controller is connected
## straight to it (see [member AirdriftPlayer.after]); a class that redefines a step has it called for its own rows.

const AirdriftMapMechanics := preload("airdrift_map_mechanics.gd")

## The [code]GSSimCourseTick[/code].
var native: Object = AirdriftMapMechanics.make_course()

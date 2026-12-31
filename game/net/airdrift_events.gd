extends "airdrift_events_tail.gd"

const AirdriftConfig := preload("../airdrift_config.gd")
const AirdriftMovement := preload("../airdrift_movement.gd")

## The wire format for everything that is not a snapshot or an input.
##
## Encoders and decoders in pairs, because they have to be exact inverses and nothing
## checks that for you — the headless net suite round-trips each of them.
##
## [b]Movement travels as the CONFIG, not as the tunables.[/b] A client rebuilds its
## tunables from the same [AirdriftConfig] fields through the same [AirdriftMovement] the server
## used, so the two derive bit-identical values — which is what prediction needs. A
## fingerprint rides with it so a mismatch is one log line rather than a week of "the
## netcode feels bad".

enum Kind {
	## Tick rate, who you are, the movement, the server tick. NOT the map: see [constant MAP].
	HELLO,
	## A player joined, or changed: name, peer, net id, avatar, style, track.
	JOIN,
	LEAVE,
	## The movement changed under everybody. Carries the config fields.
	MOVEMENT,
	## One message of gs-map's map-change protocol, host to peer: announce, load or abort.
	## A [GSMapMessage] as JSON. See AirdriftNetBridge's
	## "Map changes" section. It used to be a bare map id sent AFTER the server had
	## changed, which a client resolved against its own build.
	MAP,
	## A player's run state changed: started, stopped, paused. A GSTimerNet.RunState.
	TIMER,
	## A player finished. A GSTimerNet.Finish plus the rank.
	FINISH,
	## Somebody set a record worth announcing.
	RECORD,
	## Text for everyone: a stage split, a refusal, a vote result.
	NOTICE,
	## The map vote: a sound cue to play, or a second of the countdown before a ballot.
	## Last, because a kind is its index on the wire.
	VOTE,
	## The map's time left, from the vote's clock: sent when it changes rather than
	## counted, so an extend reaches the HUD. Last, for the same reason.
	CLOCK,
	## A hunter now exists, or is being described to a client that just connected: its net
	## id, its kind, where it is. Its movement comes in snapshots. Appended: a kind is its
	## index on the wire.
	NPC,
	## A hunter is gone — killed, reclaimed or cleared.
	NPC_GONE,
	## Where one player stands on the board they are on: their best, the record, their
	## rank and the board's size. Server to that player only — a client has no store to
	## ask. Appended: a kind is its index on the wire.
	STANDING,
	## What a client is allowed to do on its own screen, and which chat commands it can type:
	## `sv_flashlight`, `sv_allow_thirdperson`, and the public command list the help screen
	## draws. On admit and whenever one of them changes. Appended, for the reason above.
	RULES,
	## Every map the server has, for the M screen: `[{id, name, tier, kind, rotation,
	## current}]` as JSON. Sent only to a player holding the changemap flag, on asking.
	## Appended, for the reason above.
	MAPS,
	## Who this client is watching, server to that client only: the target's player key
	## (empty for nobody) and the camera mode. The client's own spectator manager is a
	## mirror, told rather than asked, and its camera follows the target from the poses it
	## already has. Appended.
	SPECTATE,
	## Who is watching a player: their key and the names of their spectators, to that
	## player and to everybody watching them. Only sent while `sv_spec_list` is on; an
	## empty list clears it. Appended.
	SPECTATORS,
	## A hit the server applied, to the player who fired it only: the victim's entity id, the
	## health it took, where it landed, whether it killed and whether it was the head. The
	## hit marker and the damage numbers are drawn from this, never predicted. Appended.
	HIT,
	## A player died, to everybody: who, and how their body falls (gs-player-char's
	## [GSPlayerDeath], the server's pick, last and optional). Every client copies a ragdoll
	## from the figure it draws and hides the figure. Appended.
	DEATH,
	## A dead player is alive again, at a start: every client shows the figure it hid on
	## DEATH. Appended.
	ALIVE,
	## What a staged map's splits panel compares one player against: their best and the
	## record as cumulative splits with their totals, and their best time per section.
	## Server to that player only (a client has no store), on spawn, style change and a
	## filed run or section. Appended.
	STAGE_REF,
	## A player was killed, to everybody: killer (0 for the world), victim, weapon and head.
	## The final killcam notes the last one. Appended.
	KILL,
	## The deathmatch ended: the killcam's length and the top of the board, to everybody.
	## Appended.
	MATCH_END,
	## A weapon went off, to everybody: the shooter's session id, the weapon and where. The
	## other clients play its report (and the room tail, by their own roof). Appended.
	SHOT,
	## The replay of the killer's view, to the victim only: a GSKillViewClip body. Appended.
	KILLVIEW,
	## A deagle left a hand or a corpse: id, weapon, ammo, pose, throw, seconds left, at rest. Also one per lying weapon at signon.
	WEAPON_DROP,
	## A dropped weapon came to rest: its id and the pose to snap to.
	WEAPON_SETTLED,
	## A dropped weapon is gone, taken or expired: its id.
	WEAPON_GONE,
	## A piece of the server's zone set, for a client with the zone editor (GSTimerZoneSync). Appended.
	ZONES,
}

enum Ask {
	## I have loaded and can receive. Tell me everything.
	READY,
	## Put me on this style (index into the server's ordered table).
	STYLE,
	## Put me on this track.
	TRACK,
	## Here is my avatar.
	AVATAR,
	## Put me back at the start.
	RESTART,
	## Rock the vote.
	RTV,
	## Save a checkpoint (0), teleport to it (1), clear them (2).
	CHECKPOINT,
	## One message of gs-map's map-change protocol, peer to host: progress or ready.
	## Last, because a kind is its index on the wire.
	MAP,
	## The M screen: an empty id asks for the map list, an id asks to change to it. Both
	## are refused unless the asker holds the changemap flag. Appended.
	MAPS,
	## Spectating, from a click rather than a chat line: one of the SPECTATE_* steps.
	## Appended.
	SPECTATE,
	## The victim skips the kill view and asks to respawn; the server releases the hold. Appended.
	RESPAWN,
	## The drop key: body one byte, 1 down and 0 up (the server holds it for the throw); no body is a tap.
	DROP_WEAPON,
	## The use key went down (1) or up (0): the E-key pickup rules. Appended.
	USE_KEY,
	## One zone editor op (GSTimerZoneSync), peer to host: a sync request or an edit. Appended.
	ZONES,
}

## [constant Ask.SPECTATE]'s body. Numbered rather than signed because the wire's integer is a
## varint and a varint is never negative.
const SPECTATE_STOP := 0
const SPECTATE_NEXT := 1
const SPECTATE_PREVIOUS := 2
const SPECTATE_BEST := 3
## The free-roam key: into a free camera, or back onto a player.
const SPECTATE_ROAM := 4

## [constant Ask.RESTART]'s body. An empty body reads as [constant RESTART_TRACK], which is
## exactly what every client before the body existed meant by R.
##
## TRACK: the start of the track you are on. STAGE: the start of the stage you are in, or
## the track's start when you are in none. MAIN: the main track's start zone, from anywhere
## (a bonus included) — the double tap.
const RESTART_TRACK := 0
const RESTART_STAGE := 1
const RESTART_MAIN := 2

const TEXT_BYTES := 256


static func kind_name(kind: int) -> String:
	var names := Kind.keys()
	return String(names[kind]) if kind >= 0 and kind < names.size() else "?"


# --- NOTICE / RECORD -------------------------------------------------------

static func write_text(player_id: int, text: String) -> PackedByteArray:
	var writer := _w()
	writer.write_varint(player_id)
	writer.write_string(text, TEXT_BYTES)
	return writer.to_bytes()

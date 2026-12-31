extends GSSimAirdriftNet
const TimerState := GSTimerNet.RunState
const _timer_run_type := GSTimerRun
const _movement_type := preload("../airdrift_movement.gd")

const _io_result := GSResult
const Death := GSPlayerDeath
const Identity := GSNetIdentity
const _avatar_type := GSAvatar
const _log_type := GSLog
const _clip_type := GSKillViewClip
const _reader_type := GSNetReader

const AirdriftConfig := preload("../airdrift_config.gd")
const AirdriftEvent := preload("airdrift_event.gd")
const AirdriftEvents := preload("airdrift_events.gd")
const AirdriftGame := preload("../airdrift_game.gd")
const AirdriftHullView := preload("airdrift_hull_view.gd")
const AirdriftKillView := preload("airdrift_killview.gd")
const AirdriftMapCatalogue := preload("../airdrift_map_catalogue.gd")
const AirdriftNetCommand := preload("airdrift_net_command.gd")
const AirdriftNetLink := preload("airdrift_net_link.gd")
const AirdriftPlayer := preload("../airdrift_player.gd")
const AirdriftPlayerBodies := preload("../airdrift_player_bodies.gd")
const AirdriftPlayerNet := preload("airdrift_player_net.gd")
const AirdriftNpcNet := preload("airdrift_npc_net.gd")
const AirdriftHunters := preload("../airdrift_hunters.gd")
const AirdriftRequest := preload("airdrift_request.gd")
const AirdriftWeaponNet := preload("airdrift_weapon_net.gd")
const SeatWire := preload("airdrift_seat_wire.gd")

## Joins a [AirdriftGame] to a [GSNetManager]: the only file in this project that names both.
## gs-net simulates per entity but this game ticks as a whole, so [method ensure_game_ticked]
## lets the first behaviour through run the game and the rest find it done.

const CHANNEL := "g2g.net"
const ACK_BYTES := 4

## Commands in every input packet: this tick's and the four before it, so one lost packet costs
## no tick. One copy ran 80% of ticks on the right command at 20% loss over ENet; three gave
## 99-100%, five closed the rest.
const INPUT_COPIES := 5

## The client has been told who it is. [param player_id] is the session id.
signal hello_received(player_id: int)
signal roster_changed(player_id: int)
## A finish announced by the authority. [param rank] 0 means it was not filed.
signal finish_received(player_id: int, time: float, rank: int)
signal notice_received(player_id: int, text: String)
## The map vote's cue and countdown second, from [method AirdriftEvents.read_vote]. Client side.
signal vote_received(info: Dictionary)
## The vote's clock changed: [member clock_view] has just adopted [param state]. Client
## side.
signal clock_received(state: Dictionary)

## The local player's standing, from the server: [code]{pb, wr, rank, total}[/code].
signal standing_received(player_id: int, standing: Dictionary)

## The local player's splits comparison, from the server: [method AirdriftGame.stage_reference]'s
## shape. The client has no store, so this is the only way its panel learns a best.
signal stage_reference_received(player_id: int, reference: Dictionary)

## What the server allows on this client's own screen, and the chat commands it answers:
## [code]{flashlight, thirdperson, commands}[/code]. Client side. See [method rules_body].
signal rules_received(rules: Dictionary)
## This client cannot follow the server to the map it announced: refused by gs-map's trust
## rules, not fetchable, or not loadable. Client side. [AirdriftClient] leaves the server on it,
## because a client on a world the server is not simulating is corrected into the air every tick.
signal map_refused(map_id: StringName, reason: String)
## The map-change protocol put this client on a map. Client side.
signal map_loaded(map: GSMapDef)

var game: AirdriftGame = null
var net: GSNetManager = null
var killview: AirdriftKillView = null

## The dropped-weapon events; its sink is the bridge's own send.
var weapon_net := AirdriftWeaponNet.new(_weapon_sink)
var link: AirdriftNetLink = null

## [code]func(bytes: PackedByteArray) -> void[/code]. Where a received voice frame goes on a client.
## A callable, not a typed reference: this file must not name gs-voice, or a build without
## the addon fails to parse.
var voice_in_fn: Callable = Callable()

## [code]func(speaker_peer: int, bytes: PackedByteArray) -> void[/code]. Where a
## client's captured audio goes on a server. [AirdriftServices] points it at
## `GSVoiceRouter.relay`.
var voice_relay_fn: Callable = Callable()

## [code]func(player_id: StringName) -> void[/code]. What a client's RTV request does on the server.
## Empty falls back to [method AirdriftGame.rock_the_vote], wrong on a server with a ballot: the
## module points this at the vote so `!rtv` and the wire request are one vote.
var rtv_fn: Callable = Callable()

## [code]func() -> Dictionary[/code], in [method GSVoteClockView.state_of]'s shape: the map's time
## left, told to a joining peer. Server side; empty sends nothing and the client shows its own
## session's clock.
var clock_fn: Callable = Callable()

## [code]func() -> Array[/code] of [code][name, help][/code]: the commands a player may type in chat.
## Server side, pointed at the console by the module (the bridge never names it); empty
## sends no list.
var commands_fn: Callable = Callable()

## `(session_id: int) -> bool`: whether that player may change the map. Set by the module
## from the session's changemap flag; unset, nobody may (a bridge with no module has no
## admins to ask about).
var may_change_map_fn: Callable = Callable()

## The server's half of the zone editor. Set by the module, which says who may edit; unset, a zone op is dropped.
var zone_host: GSTimerZoneHost = null

## A piece of the server's zone set arrived (client side).
signal zones_chunk_received(bytes: PackedByteArray)

## `(peer: int) -> void`: a peer was admitted (it said READY and was seated). Set by the module to send the workbench's rows.
var peer_ready_fn: Callable = Callable()

## The server's map list arrived, for the M screen.
signal maps_received(rows: Array)

## The server said whom this client is watching: a player key and their name, or an
## empty key for nobody. Client side; the mirror is already updated when it fires.
signal spectate_received(target: StringName, target_name: String)

## The server said who is watching [param target]. Client side.
signal spectators_received(target: StringName, names: PackedStringArray)

## Somebody's weapon went off (any player, the local one included); the server's word.
signal shot_received(player: StringName, weapon: StringName, at: Vector3)

## A hit of this client's player that the server applied (see [signal AirdriftCombat.hit_landed]).
signal hit_received(victim: int, amount: float, point: Vector3, killed: bool, headshot: bool)

## The server's replay of this client's death: the clip and who/what killed them.
signal killview_received(clip: Dictionary, info: Dictionary)

## A player died: their key, and how the body falls (null from a server that did not say).
signal death_received(player_id: StringName, death: GSPlayerDeath)

## A dead player is alive again: their key.
signal alive_received(player_id: StringName)

## A kill on the server: player keys (empty for the world), the weapon id and whether it was the head.
signal kill_received(killer: StringName, victim: StringName, weapon: String, headshot: bool)

## The deathmatch ended: the killcam's seconds and the top of the board.
signal match_end_received(killcam_sec: float, rows: Array)

## The map's time left as the server last described it. Client side; what the HUD draws.
## Never adopted means never told, which the HUD answers with the local clock.
var clock_view: GSVoteClockView = GSVoteClockView.new()

## Which session this process is. Zero on a server.
var local_player_id: int = 0

## The host half of gs-map's map-change protocol. Server side; built by [method attach]
## and handed to the game as [member AirdriftGame.map_sync]. See "Map changes" below.
var map_host: GSMapSyncHost = null

## The peer half. Client side; built by [method attach].
var map_client: GSMapSyncClient = null

## Where the clock learns the link's length in milliseconds (`GSClientLink.ping_ms()`); gs-net
## cannot measure it. Unfed, the clock assumes an instant link and stamps commands for ticks
## already simulated. Read on every snapshot.
var rtt_source: Callable = Callable()


var _entities: Node = null
var _behaviours: Dictionary = {}
var _player_of_peer: Dictionary = {}
var _peer_of_player: Dictionary = {}
var _ready_peers: Dictionary = {}
## Server: peers whose READY came before their seat ([method add_player]); over ENet with loss
## READY can overtake `loaded`, and a READY dropped here left the client waiting for a world
## for ever. Admitted when seated.
var _ready_unseated: Dictionary = {}

## Client: the longest frame whose every tick the engine still simulates. See
## [method _keep_up_through_slow_frames].
const SLOW_FRAME_SECONDS := 0.25
var _tick: int = 0
var _adding: bool = false
var _game_ticked_for: int = -1
var _client_ticked_for: int = -1
## Client: the tick being predicted fresh (not replayed), and the last tick the timers were fed.
var _fresh_tick: int = -1
var _timers_fed_for: int = -1

## Client: the map id of the announce being handled, for [signal map_refused]. gs-map
## reports a refused announce with no map, because it refused to make one.
var _map_handling: StringName = &""

## Client: whether that announce is of a server's own unpublished files, which no client can download.
var _map_unpublished: bool = false

## Client: the map the server is simulating, as its last `load` said. See [method in_transit].
var _server_map: StringName = &""

## Client: how far the announced map's download has got, 0..1. For the loading cover.
var map_fetch_fraction: float = 0.0

## A style index -> id table both ends build identically. See [GSTimerNet].
var _style_ids: Array[StringName] = []

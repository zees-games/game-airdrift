![Airdrift banner](https://raw.githubusercontent.com/zees-games/game-airdrift/main/docs/banner.png)

A 3D surf and bunny-hop timer game for [Godot 4.7+](https://godotengine.org/), built on the [**GameSpice**](https://gamespice.net) platform and addon collection. This is highly inspired by classic competitive shooter movement and includes some classic Surf Timer and Bunny Hop maps (WIP) from the genre!

![Preview](https://github.com/zees-games/game-airdrift/blob/main/images/preview.gif?raw=true)

*Play on the test server [here](https://moddingcommunity.com/airdrift/s/g2gfast01/play).*

The project and its assets are open source under the MIT license. Only the back-end web infrastructure is not; if you use your own authentication back end instead of GameSpice, you build that part yourself.

Airdrift is part of Zee's Games, a set of open source multiplayer games that share the GameSpice platform and run on live servers. Claude Code wrote it, and the project is MIT licensed. Bug reports are welcome on the [issue tracker](https://github.com/zees-games/game-airdrift/issues).

## Screenshots

Real gameplay captured on a GPU. Click an image for full size.

<table>
<tr>
<td width="50%"><img src="https://raw.githubusercontent.com/zees-games/game-airdrift/main/docs/screenshots/surf-ramp.png" alt="Riding a surf ramp mid-run at 1226 u/s on a converted Source map."><br><sub>Riding a surf ramp mid-run at 1226 u/s on a converted Source map.</sub></td>
<td width="50%"><img src="https://raw.githubusercontent.com/zees-games/game-airdrift/main/docs/screenshots/bhop-flat.png" alt="Bunny hopping a flat map, with the timer and strafe sync on screen."><br><sub>Bunny hopping a flat map, with the timer and strafe sync on screen.</sub></td>
</tr>
<tr>
<td width="50%"><img src="https://raw.githubusercontent.com/zees-games/game-airdrift/main/docs/screenshots/hud-speed-sync.png" alt="The timer HUD: speed, jumps, strafes and sync percentage."><br><sub>The timer HUD: speed, jumps, strafes and sync percentage.</sub></td>
<td width="50%"><img src="https://raw.githubusercontent.com/zees-games/game-airdrift/main/docs/screenshots/start-zone.png" alt="Standing in the start zone before the timer starts."><br><sub>Standing in the start zone before the timer starts.</sub></td>
</tr>
<tr>
<td width="50%"><img src="https://raw.githubusercontent.com/zees-games/game-airdrift/main/docs/screenshots/style-select.png" alt="Choosing a style (normal, sideways, low gravity, prebhop and more)."><br><sub>Choosing a style (normal, sideways, low gravity, prebhop and more).</sub></td>
<td width="50%"><img src="https://raw.githubusercontent.com/zees-games/game-airdrift/main/docs/screenshots/leaderboard.png" alt="The scoreboard with each runner's style, best time and rank."><br><sub>The scoreboard with each runner's style, best time and rank.</sub></td>
</tr>
<tr>
<td width="50%"><img src="https://raw.githubusercontent.com/zees-games/game-airdrift/main/docs/screenshots/map-select.png" alt="The map list, paged, with the course type and tier."><br><sub>The map list, paged, with the course type and tier.</sub></td>
<td width="50%"><img src="https://raw.githubusercontent.com/zees-games/game-airdrift/main/docs/screenshots/converted-source-map.png" alt="A converted Source map, with its own textures and sky."><br><sub>A converted Source map, with its own textures and sky.</sub></td>
</tr>
</table>

## Download / Getting started

Download the bundle from the [Releases page](https://github.com/zees-games/game-airdrift/releases). It needs nothing but Godot: every addon is already inside, copied at a pinned commit. Bundles are attached from the next release on; until the Releases page lists a `-bundle.zip`, use the developer path below.

1. Install [Godot 4.7+](https://godotengine.org/download).
2. Download `game-airdrift-<version>-bundle.zip` and unzip it.
3. In Godot, choose Import, pick `project.godot` in the unzipped folder, and press play. The first open imports every asset, which takes a few minutes.

| File in the bundle | What it is |
| --- | --- |
| `README-FIRST.txt` | These steps |
| `REQUIRED_ADDONS.md` | Every addon the game needs: repository, ref, exact commit and licence |
| `SHA256SUMS` (beside the zip) | Checksums of every release file |

The bundle holds the game and the content it ships with. Large map, model and sound packs stay on the content server and are not in the download.

A plain `git clone` of this repository does not run on its own: the addons are separate repositories and are not in it. Started that way, the game names the missing addons and links here.

### For developers: GameSpice bootstrap

You need [Godot 4.7+](https://godotengine.org/download). The game is built from many GameSpice addons, each in its own repository. The easiest way to get everything is [gs-bootstrap](https://github.com/gamespice-platform/bootstrap), which clones every project and links the addons in:

```bash
git clone https://github.com/gamespice-platform/bootstrap.git
cd bootstrap
./bootstrap.sh
cd projects/game-airdrift
./game.sh
```

On Windows, run `bootstrap.ps1` and open the project in Godot.

| Command | What it does |
| --- | --- |
| `./game.sh` | Play offline, in a window |
| `./game.sh online` | Start a local server and the browser client, and print the link |
| `./game.sh online down` | Stop them |
| `./game.sh server` | Start a local dedicated server only |
| `./game.sh test` | Check every script and run every test suite |
| `./game.sh help` | All options |

`online` and `server` use [gs-server-deploy](https://github.com/gamespice-platform/server-deploy), which bootstrap clones next to this project. Run its `./setup.sh` once first.

## What works today

| Feature | State |
| --- | --- |
| Surf and bunny-hop movement with a run timer | works |
| Maps from airdrift-maps and fc-surf-dm-maps | partial |
| Local online play and dedicated server | works |
| Headless test suite (`./game.sh test`) | works |

## How it plays

Each map has a start zone and an end zone. Leaving the start zone starts your timer; reaching the end stops it. Your best time on each map, track and style is a record, and the fastest on the server is the world record. Some maps have stages and bonus tracks.

Movement uses the classic units and cvars (`sv_airaccelerate`, `sv_autobunnyhopping` and so on), so surfing and strafing feel familiar.

Styles make a run harder: normal, sideways, half-sideways, backwards, low gravity and prebhop. A run made with an admin's help (noclip, a speed change and so on) is never saved.

The game ships with three maps: `bhop_g2g_intro`, `bhop_g2g_stages` and `surf_g2g_intro`. The classic maps live in [airdrift-maps](https://github.com/zees-games/airdrift-maps), and a server downloads them on demand.

## Controls

Every key can be rebound under **Esc, Controls**; bindings are saved on your device.

| Key | Action |
| --- | --- |
| **WASD** | Move |
| **Space** | Jump (hold it if the server allows auto-hop) |
| **Ctrl** | Duck |
| **F5** | First or third person |
| **F** | Flashlight (only you see it) |
| **O** | Hide every other player and the record ghost |
| **Tab** (hold) | Scoreboard: style, best time and rank on this map, time on the server, ping |
| **N** | Change style |
| **R** | Back to the start of your stage (or track). Press twice quickly for the main start zone |
| **C** / **V** | Save a practice checkpoint / go back to it |
| **Y** / **U** | Chat / team chat |
| **M** | Map list: pick a map with 1-7 or a click, 8 and 9 turn the page. See "Map changes" below |
| **Z** | Zone editor (offline, or an admin); see [Zones](#zones) |
| **H** | Help: every key and chat command |
| **P** | Next HUD theme |
| **Left / right click** | While spectating: previous / next player |
| **G** | While spectating: free camera (WASD, Space / Ctrl up and down, Shift fast, Alt slow), and back onto a player |
| **Esc** | Menu: settings, key bindings, help |
| **`** | Console; `settings` lists every setting |

**Map changes (M).** Offline, and on a server you started yourself, the choice changes the map. On a public server staff change it (`sv_map_menu_flag` picks the admin flag), the only player on the server changes it too (`sv_map_menu_alone`, on by default), and anybody else's choice is a vote of the players there (at least `sv_map_menu_vote_min`, default 2; bots never count).

**Menu options.** Under **Esc, HUD & theme** you pick one of six themes, switch each timer line on or off, set its size and corner, and drag the timer, keys, status line and spectator list wherever you want them (saved to your account). The menu also has your style, field of view, a frame-rate cap (unlimited by default), V-Sync, render scale and volumes. `show_own_body 1` draws your own character in first person (off by default, also in the menu). In a browser, **H** also lists the keys the browser keeps for itself, such as Ctrl+W.

### Chat commands

| Commands | What they do |
| --- | --- |
| `!r`, `!rs`, `!s <n>`, `!track bonus 1` | Restart, restart this stage, go to stage n, pick a track |
| `!wr` / `!top`, `!pb [name]`, `!rank`, `!rr`, `!wrcp`, `!prinfo` | Records: fastest times, personal best, rank, latest records, stage records, your attempts here |
| `!profile` / `!p`, `!players`, `!stats`, `!mapsdone`, `!mapsleft`, `!tier` | Profiles, who is online, stats, map progress, map tier |
| `!style`, `!rtv`, `!end`, `!pause`, `!unpause`, `!autorestart` | Style, map vote, end the run, pause, auto restart |
| `!restore` | Take back a run you dropped by disconnecting |
| `!spec`, `!spec <name>`, `!spec free`, `!spec off` | Watch whoever is furthest into a run, a named player, a free camera, or stop |

While you watch somebody, the list of others watching them is on the right. A server turns that off with `sv_spec_list 0`; you can hide it under **Esc, HUD & theme**.

## Running a server

Settings are cvars. Set them in the server config, on the command line, or live from the console. `cvarlist sv_` lists them all. The values below are the defaults.

| Cvar | Default | What it does |
| --- | --- | --- |
| `sv_autobunnyhopping` | 1 | Hold jump to keep hopping |
| `sv_airaccelerate` | 1000 | Air acceleration for every map |
| `sv_gravity` | 800 | Gravity |
| `sv_maxvelocity` | 3500 | Speed limit |
| `sv_crestlaunch` | 1.25 | Speed needed (times run speed) for a ramp top to launch you; 0 is never |
| `sv_allow_thirdperson` | 1 | Players may use third person |
| `sv_flashlight` | 1 | Players may use their own flashlight |
| `sv_spec_list` | 1 | Players see who is spectating them; 0 makes spectating anonymous |
| `mp_freeroam` | 1 | Spectators may fly a free camera; 0 keeps them on players |
| `mp_freeroam_speed` | 12 | Free camera speed, metres a second |
| `mp_forcecamera` | 0 | 1 or 2 restricts the camera and switches free roam off |
| `sv_stagger_snapshots` | 0 | 1 spreads snapshot work over the ticks between snapshots (lower worst tick on a full server) |
| `sv_replay_bot` | 1 | The server record runs as a visible ghost |
| `sv_map_sync_timeout` | 30 | Seconds a map change waits for slow clients |
| `sv_deathmatch` | 0 | Players can shoot each other |
| `mp_killcam_time` | 7 | Seconds of final killcam when a deathmatch ends (0 is off) |
| `sv_hunters` | 0 | Monsters walk the course |
| `sv_props` | 0 | Players can place practice blocks |
| `sv_ragdoll` | 1 | A dead player falls as a ragdoll; 0 is a quick fall |
| `sv_map_rotation_file` | `cfg/maps.yml` | Which installed maps rotate |
| `airdrift_zone_editor_max_number` | 99 | Highest stage or checkpoint number the editor's **]** reaches; default 99, 0 = unlimited. Past it the key refuses with a notice |
| `airdrift_zone_editor_max_height` | 2048 | Tallest zone the editor builds, in units; default 2048, 0 = unlimited. Past it the editor refuses with a notice |
| `airdrift_zone_mark_max_height` | 4096 | Tallest zone `airdrift_zone_mark x y z height` accepts; default 4096, 0 = unlimited. A taller request is refused, never shortened |
| `mp_teamblock` / `mp_enemyblock` | 0 / 1 | gs-team block rules, with `!block` and `!noblock`. Runners are not solid to each other, so these matter only once players are made solid |

A player killed in deathmatch or by a hunter falls as a ragdoll ([gs-player-char](https://github.com/gamespice-platform/player-char)) until they are back at the start. `sv_ragdoll_style` picks ragdoll, stiff, topple or hide; `sv_ragdoll_time` and `sv_ragdoll_max` say how long and how many; `sv_ragdoll_reactions` weights the falls.

### Every setting as a file, a cvar and a panel

Each field of the server configuration (`game/airdrift_config.gd`, with its description and range) is also an `airdrift_<field>` cvar, unless it already has an `sv_` one. Layers, weakest first:

1. the code default
2. `cfg/game/game-airdrift/config_<group>/game.yml` (`config_server`, `config_modes`, `config_movement`, `config_content`)
3. `cfg/server/game/game-airdrift/config_<group>/game.yml`
4. `AIRDRIFT_*` environment (the old `G2G_*` is still read; the new one wins)
5. `--airdrift-*` arguments (the old `--g2g-*` likewise)
6. live cvars and the workbench

A dedicated server refuses to start on an unknown key or a bad value. Per-map movement lives in `cfg/game/game-airdrift/gs_map/map/<map>.yml`. `airdrift_config_dump` lists every field with the layer it came from; `airdrift_config_diff save` writes what you changed as a file to copy into the defaults. The gs-workbench tuning panel (F9 in debug builds; `workbench http` for a loopback page when `workbench.enabled` is set in `cfg/server.yml`) edits the same fields. An exported build needs `*.html` in the preset's `include_filter`.

### Which maps rotate

List the maps you want in `cfg/maps.yml` (named rotations, wildcards and `sv_map_rotation <name>`; see gs-map `docs/rotation.md`). A map you leave out stays installed: `airdrift_map <id>` still loads it and **M** lists it as "not in rotation", but it never comes round on its own and is not offered in votes.

```yaml
mode: random          # or sequential
cooldown: 2           # maps that must pass before one comes back
maps:
  - bhop_eazy
  - bhop_evolve
  - surf_mesa
```

`.yaml`, `.json` (`{"maps": [...]}` or a plain list) and one-map-per-line `.txt`, `.cfg` or `.ini` files also work. With no file every map rotates, except combat surf maps. `airdrift_maps_reload` re-reads it. Played offline alone, a map has no time limit; `--airdrift-offline-map-seconds 1800` sets one.

When the map changes, every client is told first, downloads the map if it needs to, and the server switches once everybody is ready (or after `sv_map_sync_timeout`).

### Console commands

| Command | What it does |
| --- | --- |
| `airdrift_status` | What the server is doing |
| `airdrift_map <id>` | Change the map, or list them with no id |
| `airdrift_maps_reload` | Pick up maps added to `maps/` without a restart |
| `airdrift_top` | Fastest times on this map |
| `airdrift_ghost` | What the record ghost is running |
| `airdrift_vote` | Open a map vote now |
| `airdrift_hunt [clear\|spawn <id>]` | Show, clear or place hunters |
| `airdrift_place_clear` | Clear every placed block |
| `airdrift_settier`, `airdrift_rescore`, `airdrift_deleterecord <name> [track] [style]`, `airdrift_wipeplayer <id>` | Admin: record management |

Every command and cvar had an older `g2g_` name, and that name still works: an old command runs the same handler (it is not listed), and an old cvar is an alias of the new one, so an existing `server.cfg` keeps working. Use the `airdrift_` names in new configs; an old cvar name cannot take a value with spaces in it.

### Records

Records are kept in files under `user://airdrift/records` unless you give the server a database. SQLite needs the [godot-sqlite](https://github.com/2shady4u/godot-sqlite) extension. PostgreSQL and MySQL go through [gs-sql](https://github.com/gamespice-platform/sql)'s HTTP gateway, which lets several servers share one leaderboard. In the server config:

```json
{
  "records_database": "mysql",
  "records_database_url": "http://10.0.0.5:8780",
  "records_database_token": "keep this in the file, not on the command line",
  "records_table_prefix": "gs_timer_",
  "records_cache_seconds": 10,
  "points_formula": "curve",
  "points_weighting": 0.975,
  "enforce_stages": true,
  "resume_seconds": 600,
  "report_to_backbone": true
}
```

`points_formula` is `curve`, `tiered` or `placement`. If the database will not open, the server logs an error and uses files for that session. `report_to_backbone` is on by default: times and ranking points, with player names, are published to the server's page on GameSpice when the server has a backbone client; set it to `false` to keep them on the server. Stats and achievements report the same way (`stats_report 0` turns that off).

Signed-in players earn app points for finishing a map, a personal best and a server record (event keys `map_finished`, `personal_best`, `server_record`). What each is worth is set in the server's points config (`user://app_points.json` or `GS_POINTS_*`).

### Admin commands

These come from [gs-moderation](https://github.com/gamespice-platform/moderation): `!noclip`, `!freeze`, `!slay`, `!blind`, `!beacon` and the rest. Any run that noclip, speed or gravity touches is not saved. `burn` is turned off because there is nothing to burn on a course.

### The map vote

The next-map vote is [gs-vote](https://github.com/gamespice-platform/vote). The defaults (shown below) are in `game/airdrift_vote.gd`. To change them, create `user://cfg/airdrift_vote.json`, or use `GS_VOTE_*` environment variables or `--vote-*` arguments:

```json
{ "end_vote": true, "vote_lead_sec": 120, "include_extend": true, "extend_seconds": 600, "max_extends": 3 }
```

`end_vote: false` turns the end-of-map vote off and `include_extend: false` removes "extend" from the ballot. gs-vote's README lists every setting.

## Maps

### Importing a map

The importer reads BSP version 20 maps. Put the `.bsp` files in `../inspirations/airdrift/` and run:

```bash
tools/import_maps.sh      # imports anything new, skips what is current
tools/bsp_preview.sh      # renders each map from its spawn
```

Imported maps land in `maps/imported/`, a link to the airdrift-maps checkout. A running server picks up new ones with `airdrift_maps_reload`.

Collision comes from the map's brushes, so invisible player clips and surf ramp clips work as the mapper meant. Surfaces are coloured by angle: standable, slidey and wall each look different.

The map's own volumes work too: teleports keep your run going, boosters push, water is swum in (hold jump to come up), ladders are climbed, conveyors carry you, and a bunny-hop block sends you back if you stand on it. Blocks are timed per player. [`docs/brush-entities.md`](docs/brush-entities.md) covers every brush entity.

**Combat maps.** Some surf maps are for fighting, not timing. Their zones file says `"kind": "arena"` and they live in [fc-surf-dm-maps](https://github.com/zees-games/fc-surf-dm-maps) for Fatal Contact's deathmatch, not in airdrift-maps. `tools/bsp_import.py` writes such a map there. If one is installed here anyway it stays loadable, **M** marks it "combat", and it is left out of the rotation and the vote unless `cfg/maps.yml` lists it.

### Zones

Most surf and bunny-hop maps name their own start, end, stages and bonuses, and the importer reads those. For a map that does not, write zones in `maps/zones/<id>.json` (see [`maps/zones/README.md`](maps/zones/README.md)) or draw them in the game.

Zones are glowing boxes: green start, red finish, amber stages, cyan and magenta for a bonus. **Esc, General, Zones** turns them off.

**Z** (or **Esc, Gameplay, Zone editor**) opens the zone editor, which is GameSpice Timer's. Aim at the floor; the box snaps to a 16-unit grid and follows your aim. Every zone kind can be placed with its parameters, and existing zones selected, moved, resized and deleted.

| Key | What it does |
| --- | --- |
| **E** or left click | Put a corner, or confirm a move or resize |
| **G** or right click | Select the zone you aim at |
| **1**-**6** | Start, end, stage, checkpoint, stop, pit; **F** cycles every kind |
| **T** | Main track, bonus 1, bonus 2, ... |
| **[** / **]** | Stage or checkpoint number (up to 99 by default; `airdrift_zone_editor_max_number`, 0 = unlimited) |
| **B** | Box or prism |
| **PgUp** / **PgDn**, or the wheel | Height, 16 units at a time (up to 2048 by default; `airdrift_zone_editor_max_height`, 0 = unlimited) |
| **Arrows** | Nudge the selected zone (**Shift** for a bigger step) |
| **M** / **V** | Move / resize the selected zone |
| **X** | Set the selected zone's destination to where you stand |
| **Del** | Delete the selected zone |
| **Backspace** / **Y** | Undo / redo |
| **Tab** | Free the cursor to use the panel |
| **Enter** | Save |
| **Z** or **Esc** | Close (Esc cancels a draw first) |

Offline it saves to `user://zones/<map>.json`, which the game loads in place of the map's own zones. On a server the server applies each edit, saves it and sends it to the other players (saving needs the changemap flag). Nothing is republished. The console commands still work:

```
airdrift_zone start          // start drawing a start zone
airdrift_zone_mark           // stand on one corner
airdrift_zone_mark           // then the other
airdrift_zone stage main 1   // the next zone: stage 1 of the main track
airdrift_zone_save           // write them to disk
```

`airdrift_zone_undo` removes the last one and `airdrift_zone_list` lists them.

## Testing

```bash
./game.sh test                  # every script parses, then every suite runs
./game.sh test headless_run     # one suite
```

| Suite | What it covers |
| --- | --- |
| `headless_run` | Movement, the timer, zones, and bots running every built-in map |
| `headless_net` | A server and a client in one process |
| `headless_maps` | The map catalogue, map changes and the vote |
| `headless_presentation` | What a client draws and plays |
| `headless_stack` | The whole addon stack together |
| `headless_imported` | Every imported map loads and has its zones |
| `headless_mechanics` | Teleports, sinking blocks, pushes and water on every imported map |
| `headless_config` | Every config field as a cvar and a profile |
| `headless_workbench` | gs-workbench over the config: an edit, and the export as defaults |
| `dedicated` | A real server: boots, loads the game, runs its commands |

[`CLAUDE.md`](CLAUDE.md) has the design decisions and the reasoning behind them.

## Built on

The addons in `addons/` come from the GameSpice platform: [gs-achievements](https://github.com/gamespice-platform/achievements), [gs-animation](https://github.com/gamespice-platform/animation), [gs-audio](https://github.com/gamespice-platform/audio), [gs-auth](https://github.com/gamespice-platform/auth), [gs-bot](https://github.com/gamespice-platform/bot), [gs-bot-record](https://github.com/gamespice-platform/bot-record), [gs-browser](https://github.com/gamespice-platform/browser), [gs-camera](https://github.com/gamespice-platform/camera), [gs-chat](https://github.com/gamespice-platform/chat), [gs-cloud](https://github.com/gamespice-platform/cloud), [gs-combat](https://github.com/gamespice-platform/combat), [gs-console](https://github.com/gamespice-platform/console), [gs-core](https://github.com/gamespice-platform/core), [gs-effects](https://github.com/gamespice-platform/effects), [gs-entity](https://github.com/gamespice-platform/entity), [gs-fx](https://github.com/gamespice-platform/fx), [gs-game](https://github.com/gamespice-platform/game), [gs-input](https://github.com/gamespice-platform/input), [gs-leaderboard](https://github.com/gamespice-platform/leaderboard), [gs-lighting](https://github.com/gamespice-platform/lighting), [gs-loadout](https://github.com/gamespice-platform/loadout), [gs-map](https://github.com/gamespice-platform/map), [gs-match](https://github.com/gamespice-platform/match), [gs-menu](https://github.com/gamespice-platform/menu), [gs-mobile](https://github.com/gamespice-platform/mobile), [gs-moderation](https://github.com/gamespice-platform/moderation), [gs-net](https://github.com/gamespice-platform/net), [gs-npc](https://github.com/gamespice-platform/npc), [gs-npc-ai](https://github.com/gamespice-platform/npc-ai), [gs-npc-ai-director](https://github.com/gamespice-platform/npc-ai-director), [gs-peer-to-peer](https://github.com/gamespice-platform/peer-to-peer), [gs-physics](https://github.com/gamespice-platform/physics), [gs-platform](https://github.com/gamespice-platform/platform), [gs-player](https://github.com/gamespice-platform/player), [gs-player-char](https://github.com/gamespice-platform/player-char), [gs-player-class](https://github.com/gamespice-platform/player-class), [gs-player-controller](https://github.com/gamespice-platform/player-controller), [gs-profile](https://github.com/gamespice-platform/profile), [gs-profiler](https://github.com/gamespice-platform/profiler), [gs-props](https://github.com/gamespice-platform/props), [gs-replay](https://github.com/gamespice-platform/replay), [gs-save](https://github.com/gamespice-platform/save), [gs-server](https://github.com/gamespice-platform/server), [gs-server-query](https://github.com/gamespice-platform/server-query), [gs-settings](https://github.com/gamespice-platform/settings), [gs-sim](https://github.com/gamespice-platform/sim), [gs-spawn](https://github.com/gamespice-platform/spawn), [gs-spectate](https://github.com/gamespice-platform/spectate), [gs-sql](https://github.com/gamespice-platform/sql), [gs-stats](https://github.com/gamespice-platform/stats), [gs-team](https://github.com/gamespice-platform/team), [gs-timer](https://github.com/gamespice-platform/timer), [gs-ui](https://github.com/gamespice-platform/ui), [gs-user](https://github.com/gamespice-platform/user), [gs-user-avatar](https://github.com/gamespice-platform/user-avatar), [gs-voice](https://github.com/gamespice-platform/voice), [gs-vote](https://github.com/gamespice-platform/vote), [gs-weapon](https://github.com/gamespice-platform/weapon), [gs-workbench](https://github.com/gamespice-platform/workbench). The SQLite records backend uses the [godot-sqlite](https://github.com/2shady4u/godot-sqlite) extension.

## More from Zee's Games

Every game below runs on the same GameSpice addons as this one, which makes them a good way to see what the platform can do.

| Game | What it is | Source |
| --- | --- | --- |
| [Fatal Contact](https://zeesgames.com/fatal-contact) | Fast first-person deathmatch with GunGame and classic Surf Deathmatch maps. | [game-fatal-contact](https://github.com/zees-games/game-fatal-contact) |
| [Playlot](https://zeesgames.com/playlot) | A physics sandbox: spawn props, NPCs and weapons and build whatever you like. | [game-playlot](https://github.com/zees-games/game-playlot) |
| [Hungario](https://zeesgames.com/hungario) | Steer a hungry monster, eat to grow and outlast everyone else. | [game-hungario](https://github.com/zees-games/game-hungario) |
| [Buses From Hell](https://zeesgames.com/buses-from-hell) | Survive one or more crazy bus drivers trying to run you over. | [mg-buses-from-hell](https://github.com/zees-games/mg-buses-from-hell) |
| [Smash Copter](https://zeesgames.com/smash-copter) | Stay on wobbly platforms while a cannon rains props down on you. | [mg-smash-copter](https://github.com/zees-games/mg-smash-copter) |
| [Zombie Zone](https://zeesgames.com/zombie-zone) | Co-op zombie survival: escape through the city or survive waves. | [game-zombie-zone](https://github.com/zees-games/game-zombie-zone) |
| [Hide n Seek](https://zeesgames.com/hide-n-seek) | Hide as yourself; every hider caught joins the hunt. | [game-hide-n-seek](https://github.com/zees-games/game-hide-n-seek) |
| [Prop Hunt](https://zeesgames.com/prop-hunt) | Disguise as furniture and keep still while blindfolded hunters search. | [game-prop-hunt](https://github.com/zees-games/game-prop-hunt) |
| [Murder Mystery](https://zeesgames.com/murder-mystery) | Everybody looks the same. One of them has a knife. | [game-murder-mystery](https://github.com/zees-games/game-murder-mystery) |
| [Deathrun](https://zeesgames.com/deathrun) | Run a trap-filled course while the activators press every button they have. | [game-deathrun](https://github.com/zees-games/game-deathrun) |
| [Wipeout](https://zeesgames.com/wipeout) | Obstacle courses over water: sweeper arms, big balls and a fight at the finish. | [mg-wipeout](https://github.com/zees-games/mg-wipeout) |
| [Dangerous Delivery](https://zeesgames.com/dangerous-delivery) | Haul loads up mountain roads with no guard rails. Riskier runs pay more. | [mg-dangerous-delivery](https://github.com/zees-games/mg-dangerous-delivery) |
| [Look At Me](https://zeesgames.com/look-at-me) | Two dark houses, fifty levels, and witches walking every room. | [mg-look-at-me](https://github.com/zees-games/mg-look-at-me) |

Every game, its maps and its servers: [zeesgames.com](https://zeesgames.com).

## Documentation

- [`docs/brush-entities.md`](docs/brush-entities.md): Every brush entity class and what the importer and AirdriftMapMechanics make of it.
- [`docs/client.md`](docs/client.md): Field of view, the camera and the player's own body, avatars, keys, the pointer, menus (gs-menu), the HUD, the flashlight, presentation and sound,...
- [`docs/comment-notes.md`](docs/comment-notes.md): The longer reasoning that used to sit above code in the files below, kept here when the comment was cut to its summary.
- [`docs/gamebanana-ranking.md`](docs/gamebanana-ranking.md): Candidate maps for import, ranked, and why each was or was not taken.
- [`docs/history.md`](docs/history.md): Bugs this game found and how they looked.
- [`docs/imported-maps.md`](docs/imported-maps.md): The importer: scale and axes, zones and the zones file, pits, spawns, the solid as convex brushes, roles from slope, what brush entities do,...
- [`docs/map-delivery.md`](docs/map-delivery.md): The catalogue with no list, airdrift-maps and owners, pack versions, the map-change protocol and the trusted template, rotation and the map list.
- [`docs/map-rendering.md`](docs/map-rendering.md): Lighting, the lightmap atlas, translucency, glass and water, stand-in textures and the prototype grid, skies, static prop lighting, the surface...
- [`docs/maps.md`](docs/maps.md): The three hand-built maps: the default map, geometry and zones from one list, export_zones, pits per route, the stages map, surface roles, the survey.
- [`docs/modes.md`](docs/modes.md): Layers over the timer: deathmatch, the fire bit, hunters, practice blocks, effects, spectating.
- [`docs/movement.md`](docs/movement.md): Genre units and the one conversion boundary, auto-bhop and the styles, the prestrafe, movement effects as styles, the player stack (spawns per...
- [`docs/netcode.md`](docs/netcode.md): The bridge, the movement config on the wire, the tick rate, drawing between ticks, what a connected player sees, wire rules, hunters, what a full...
- [`docs/not-yet.md`](docs/not-yet.md): What is declared but not built: Workshop maps load as timer courses only.
- [`docs/routes.md`](docs/routes.md): What a jump reaches (RUN and CHAIN), every bonus route and how its bot drives it, the route bot and replay follower for imported maps.
- [`docs/services.md`](docs/services.md): Admin tools (blind, beacon), chat and voice, the vote and its clock, the server browser, identity, statistics.
- [`docs/soak.md`](docs/soak.md): ./game.sh soak [map] [minutes] runs tools/soak.tscn: four of the game's course-riding bots (game/airdrift_bots.gd) on one map, driven by gs-bot's...
- [`docs/stock-props.md`](docs/stock-props.md): A map's pakfile carries only the models its mapper added; a prop that names a model from the original game's archives is counted and not drawn...
- [`docs/testing.md`](docs/testing.md): The suites and what each proves, lists asserted both ways, checks that could not fail, the tools.
- [`docs/timer.md`](docs/timer.md): What taints a run, the record's ghost and replays, stages and restarts and R, records, standings, the SQL store, points, statistics, how a run...
- [`docs/touch.md`](docs/touch.md): Phones and tablets: gs-mobile's stick, drag-look and buttons, the two samplers, the emulated mouse, the server's cvars.

## Status

- This game is still a big work in progress and in development. A lot of it works, but it is not ready for general release or use yet.
- [GameSpice](https://gamespice.net) and the games together are now over 1.5 million lines of code as a whole. There is a lot to it, and that is a big part of why things take time.
- It is developed by one person right now, [gamemann](https://github.com/gamemann).
- Expect rough edges, crashes and breaking changes.
- Report problems on the [issue tracker](https://github.com/zees-games/game-airdrift/issues).

## Credits

| Asset | Author / source | License | Where |
| --- | --- | --- | --- |
| Godot Engine logo (boot splash) | Andrea Calabró, [godotengine.org](https://godotengine.org/press/) | [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/) | `branding/splash.png` |
| Prototype textures | Kenney, Prototype Textures | CC0 | `textures/prototype/` (its README says which file came from where) |
| Players | Quaternius, [Zombie Apocalypse Kit](https://quaternius.com/packs/zombieapocalypsekit.html), coloured from Kenney's character kit skins | CC0 1.0 | gs-player-char |
| Avatar parts and hats | Kenney | CC0 | gs-player-char |
| Stand-in scenery | Kenney Food Kit, Holiday Kit, Nature Kit | CC0 | `props/kenney/` |
| Stand-in textures | Kenney, Retro Textures Fantasy | CC0 | `textures/stock/` |
| Concrete, metal and snow textures | [Concrete034](https://ambientcg.com/view?id=Concrete034), [Metal032](https://ambientcg.com/view?id=Metal032), [MetalPlates006](https://ambientcg.com/view?id=MetalPlates006), [Snow010A](https://ambientcg.com/view?id=Snow010A) from ambientCG, Lennart Demes | CC0 | `textures/stock/` (`LICENSE.txt` lists every file) |
| Footsteps | Kenney, Impact Sounds | CC0 | gs-audio, `addons/gs_audio/stock/CREDITS.md` |
| Ambience beds | Generated by gs-audio | none (synthesized) | gs-audio |
| Imported maps | Their authors, credited in [airdrift-maps](https://github.com/zees-games/airdrift-maps) | as stated there | airdrift-maps |

## License

MIT. See [LICENSE](LICENSE). The Kenney textures are CC0, which is public domain.

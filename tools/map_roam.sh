#!/usr/bin/env bash
# The map roam (gs-game docs/map-roam.md) with this game's tools/map_roam.conf. `--local-packs DIR` roams staged packs (airdrift-maps tools/stage_packs.sh) or the published dev-CDN packs fetched by tools/map_roam_fetch.sh DIR.
exec bash "$(dirname "$0")/../addons/gs_game/tools/gs_game_map_roam.sh" "$@"

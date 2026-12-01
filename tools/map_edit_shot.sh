#!/bin/bash
# F9 map-editor frames of the offline client; the harness is gs-game's. A map that ships in the repository, since a GPU box has no content cache.
export AIRDRIFT_INITIAL_MAP="${AIRDRIFT_INITIAL_MAP:-bhop_g2g_intro}"
exec bash "$(dirname "$0")/../addons/gs_game/tools/gs_game_map_edit_shot.sh" "$@"

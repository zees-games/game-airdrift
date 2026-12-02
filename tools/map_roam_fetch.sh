#!/usr/bin/env bash
# Fetches the PUBLISHED dev-CDN airdrift map packs into DIR as the flat layout `tools/map_roam.sh --local-packs DIR` roams, so the roam
# sees what players are sent rather than a staged checkout. Usage: tools/map_roam_fetch.sh DIR [map ...]   (default: every map in the collection)
# ORIGIN defaults to the dev CDN (local CA via SSL_CERT_FILE); set ORIGIN to another dev origin. Never point it at prod. Uses gs-cloud's tools/pack_fetch.py.
set -euo pipefail
dir=${1:?usage: map_roam_fetch.sh DIR [map ...]}; shift
origin=${ORIGIN:-https://x-tmc-storez/content}; export SSL_CERT_FILE=${SSL_CERT_FILE:-/opt/tmc-local-ca.crt}
[[ $origin == *content.gamespice.net* ]] && { echo "map_roam_fetch.sh: refusing the prod origin" >&2; exit 2; }
cloud=${GS_CLOUD:-$HOME/godot/gs-cloud}
[[ -f $cloud/tools/pack_fetch.py ]] || { echo "map_roam_fetch.sh: gs-cloud not found at $cloud (set GS_CLOUD)" >&2; exit 2; }
maps=("$@")
if ((${#maps[@]} == 0)); then
  mapfile -t maps < <(python3 -c 'import json,sys;[print(e["id"]) for e in json.load(open(sys.argv[1]))["maps"]]' "${AIRDRIFT_MAPS:-$HOME/godot/airdrift-maps}/maps.json" 2>/dev/null || true)
  ((${#maps[@]})) || { echo "map_roam_fetch.sh: name the maps (airdrift-maps/set AIRDRIFT_MAPS or name them)" >&2; exit 2; }
fi
mkdir -p "$dir"; tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
for m in "${maps[@]}"; do
  rm -rf "$tmp/$m"
  python3 "$cloud/tools/pack_fetch.py" "$origin" "gamemann/$m" "$tmp/$m" >/dev/null
  python3 - "$tmp/$m" "$dir/$m" << 'PY'
import json, os, shutil, sys
src, dst = sys.argv[1:]
man = json.load(open(os.path.join(src, "manifest.json")))
for f in man["files"]:
    sha = f["sha256"]; out = os.path.join(dst, f["path"])
    os.makedirs(os.path.dirname(out), exist_ok=True)
    shutil.copyfile(os.path.join(src, "objects", sha[:2], sha), out)
PY
  echo "fetched $m"
done

#!/usr/bin/env python3
"""Every res:// path a shipped .tscn/.tres names must resolve inside the pack as it is mounted.

A delivered pack mounts at res://gs_cloud/<owner>/<repo>/<ver>/. The publisher rebases a
`res://X` it finds in a scene only when X is a file IN the pack it was given, and the pack
zip (gs-ci package.sh --pack) has already dropped every imported source (.png, .glb, .wav),
keeping only its .import marker and the output under _imported/. So
`path="res://avatars/kenney/Textures/texture-m.png"` stays absolute, names a file that does
not exist on the host, and the scene fails to parse on every client: game-airdrift 0.1.40,
"No loader found for resource: res://avatars/kenney/Textures/texture-m.png".

A reference passes when it is:
  - res://addons/... or res://gs_cloud/... (the host's, or already a mount path);
  - relative (`kenney/Textures/texture-m.png`, resolved against the scene's folder: the
    loader does that at whatever mount point) and the target, or its .import marker, ships;
  - an absolute own path to a file that ships as itself (a script, a scene, a shader), not
    an imported source.
"What ships" is package.sh's rule: git-tracked files (plus source.lock.json's), minus the
excluded directory names anywhere, the excluded top-level roots and release.yml's
pack-exclude-dirs.
  python3 -I tools/test_pack_refs.py [ROOT]   exit 0 clean, 1 offenders listed
"""
import json
import os
import posixpath
import re
import subprocess
import sys

ROOT = os.path.abspath(sys.argv[1] if len(sys.argv) > 1 else os.path.join(os.path.dirname(os.path.abspath(__file__)), ".."))
# gs-ci scripts/package.sh: EXCLUDE_DIRS (a directory of that name at any depth) and EXCLUDE_ROOTS (top level only).
EXCLUDE_DIRS = {"addons", "examples", "tools", "screenshots", "images", "docs", ".github"}
EXCLUDE_ROOTS = {"examples", "tests", "tools", "docs", "ci", ".github", "screenshots", "reports", "art-src"}
EXT_PATH = re.compile(r'^\[ext_resource\b[^\]]*?\bpath="([^"]+)"', re.M)
RES_STRING = re.compile(r'"res://([^"]+)"')


def release_exclude_dirs() -> set:
    wf = os.path.join(ROOT, ".github", "workflows", "release.yml")
    if not os.path.isfile(wf):
        return set()
    m = re.search(r"^\s*pack-exclude-dirs:\s*['\"]?([^'\"\n#]*)", open(wf, encoding="utf-8").read(), re.M)
    return set(m.group(1).split()) if m else set()


def shipped_files() -> set:
    try:
        out = subprocess.check_output(["git", "-C", ROOT, "ls-files", "-z"], text=True, stderr=subprocess.DEVNULL)
        files = set(p for p in out.split("\0") if p)
    except (OSError, subprocess.CalledProcessError):
        # A synced copy without .git (the build boxes): every file on disk outside the
        # editor's own and host-linked folders. Untracked extras can only make this laxer.
        files = set()
        for dirpath, dirnames, filenames in os.walk(ROOT):
            dirnames[:] = [d for d in dirnames if not d.startswith(".") and d not in ("_imported", "gs_cloud")]
            rel_dir = os.path.relpath(dirpath, ROOT)
            for name in filenames:
                files.add(name if rel_dir == "." else rel_dir.replace(os.sep, "/") + "/" + name)
    lock = os.path.join(ROOT, "source.lock.json")
    if os.path.isfile(lock):
        for group in json.load(open(lock, encoding="utf-8")).get("source_files", {}).values():
            files.update(group)
    dirs = EXCLUDE_DIRS | release_exclude_dirs()
    kept = set()
    for rel in files:
        parts = rel.split("/")
        if parts[0] in EXCLUDE_ROOTS or any(p in dirs for p in parts[:-1]):
            continue
        kept.add(rel)
    return kept


def main() -> int:
    ships = shipped_files()
    bad = []
    checked = 0
    for rel in sorted(ships):
        if not rel.endswith((".tscn", ".tres")):
            continue
        text = open(os.path.join(ROOT, rel), encoding="utf-8", errors="replace").read()
        refs = set(EXT_PATH.findall(text)) | {"res://" + p for p in RES_STRING.findall(text)}
        for ref in sorted(refs):
            checked += 1
            if ref.startswith("res://"):
                target = ref[len("res://"):]
                if target.split("/", 1)[0] in ("addons", "gs_cloud") or target.startswith(".godot/"):
                    continue
                if target in ships and (target + ".import") not in ships:
                    continue
                if (target + ".import") in ships:
                    why = "an imported source the pack drops, so the publisher cannot rebase it; make it relative"
                else:
                    why = "not in the pack"
            elif "://" in ref:
                continue
            else:
                target = posixpath.normpath(posixpath.join(posixpath.dirname(rel), ref))
                if target in ships or (target + ".import") in ships:
                    continue
                why = "resolves to %s, which is not in the pack" % target
            bad.append("%s: %s (%s)" % (rel, ref, why))
    for b in bad:
        print("test_pack_refs: " + b)
    if bad:
        print("test_pack_refs: %d reference(s) a mounted pack cannot load" % len(bad))
        return 1
    print("test_pack_refs: %d references resolve inside the pack" % checked)
    return 0


if __name__ == "__main__":
    sys.exit(main())

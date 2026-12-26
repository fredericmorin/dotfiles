#!/usr/bin/env python3
"""Saves and restores which key and dial does what.

    ./layout.py save    copy this Mac's "Fred's Deck" profile into layout/
    ./layout.py open    import layout/ into the Stream Deck app, as a new profile
"""
import json
import pathlib
import shutil
import subprocess
import sys
import tempfile
import zipfile

PROFILE = "Fred's Deck"
LAYOUT = pathlib.Path(__file__).resolve().parent / "layout"
PROFILES = pathlib.Path.home() / "Library/Application Support/com.elgato.StreamDeck/ProfilesV3"


def read_json(path):
    return json.loads(path.read_text("utf-8"))


def save():
    found = [p.parent for p in PROFILES.glob("*.sdProfile/manifest.json") if read_json(p)["Name"] == PROFILE]
    if len(found) != 1:
        sys.exit(f'Expected one profile named "{PROFILE}", found {len(found)}.')

    shutil.rmtree(LAYOUT, ignore_errors=True)
    shutil.copytree(found[0], LAYOUT / found[0].name)
    for path in LAYOUT.rglob("manifest.json"):
        data = read_json(path)
        if "Device" in data:
            # The device ID contains the serial number, and this repo is public.
            data["Device"]["UUID"] = ""
        path.write_text(json.dumps(data, indent=2, ensure_ascii=False) + "\n", "utf-8")
    print(f"Saved to {LAYOUT}")


def open_layout():
    target = pathlib.Path(tempfile.mkdtemp()) / f"{PROFILE}.streamDeckProfile"
    with zipfile.ZipFile(target, "w", zipfile.ZIP_DEFLATED) as archive:
        for path in sorted(LAYOUT.rglob("*")):
            if path.is_file() and path.name != ".DS_Store":
                archive.write(path, path.relative_to(LAYOUT))
    subprocess.run(["open", str(target)], check=True)


commands = {"save": save, "open": open_layout}
if len(sys.argv) != 2 or sys.argv[1] not in commands:
    sys.exit(__doc__)
commands[sys.argv[1]]()

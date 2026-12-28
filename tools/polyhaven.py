# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

"""Fetch Poly Haven scans (CC0) into assets-src/polyhaven/<id>/.

Files are checked against the MD5 sums of the API. Game-ready versions are made
from them by tools/make_rock_textures.py and tools/blender_rocks.py.

  python -I tools/polyhaven.py texture marble_cliff_06 [ID ...] [--res 2k]
  python -I tools/polyhaven.py model mountainside [ID ...] [--res 1k]
"""
import argparse
import hashlib
import json
import sys
import urllib.parse
import urllib.request
from pathlib import Path

API = "https://api.polyhaven.com"
HOSTS = ("dl.polyhaven.org", "cdn.polyhaven.com")
OUT = Path(__file__).resolve().parent.parent / "assets-src" / "polyhaven"
AGENT = {"User-Agent": "asset-fetch/1.0"}
MAPS = {"Diffuse": "jpg", "nor_gl": "jpg", "Displacement": "png", "AO": "jpg", "Rough": "jpg"}


def get(url: str) -> bytes:
    with urllib.request.urlopen(urllib.request.Request(url, headers=AGENT), timeout=120) as r:
        return r.read()


def fetch(entry: dict, dest: Path) -> None:
    if urllib.parse.urlparse(entry["url"]).hostname not in HOSTS:
        sys.exit(f"unexpected host: {entry['url']}")
    if not dest.resolve().is_relative_to(OUT.resolve()):
        sys.exit(f"unexpected path: {dest}")
    if dest.exists() and hashlib.md5(dest.read_bytes()).hexdigest() == entry["md5"]:
        return
    data = get(entry["url"])
    if hashlib.md5(data).hexdigest() != entry["md5"]:
        sys.exit(f"checksum mismatch: {entry['url']}")
    dest.parent.mkdir(parents=True, exist_ok=True)
    dest.write_bytes(data)
    print(f"  {dest.relative_to(OUT)}  {len(data) / 1e6:.1f} MB")


def main() -> None:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("kind", choices=["texture", "model"])
    ap.add_argument("ids", nargs="+")
    ap.add_argument("--res", default="")
    a = ap.parse_args()
    for aid in a.ids:
        print(aid)
        files = json.loads(get(f"{API}/files/{urllib.parse.quote(aid, safe='')}"))
        if a.kind == "texture":
            res = a.res or "2k"
            for name, ext in MAPS.items():
                fetch(files[name][res][ext], OUT / aid / f"{name}.{ext}")
        else:
            res = a.res or "1k"
            g = files["gltf"][res]["gltf"]
            fetch(g, OUT / aid / f"{aid}_{res}.gltf")
            for rel, entry in g["include"].items():
                fetch(entry, OUT / aid / rel)
            for key in files:   # leaves: the glTF's colour maps come without them
                if key == "Alpha" or key.endswith("_alpha"):
                    fetch(files[key][res]["png"], OUT / aid / "textures" / f"{aid}_{key.lower()}_{res}.png")


if __name__ == "__main__":
    main()

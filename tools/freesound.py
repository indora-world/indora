# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

"""Minimal Freesound client for Indora ambience (CC0 sounds only).

Reads the API key from the FREESOUND_API_KEY environment variable (never printed).
Downloads the high-quality OGG preview (token auth cannot fetch originals) into
assets-src/freesound/<id>.ogg and keeps the metadata needed for the manifest in
assets-src/freesound/sounds.json.

  python tools/freesound.py search "birds forest morning" [--min 20] [--max 120] [-n 10]
  python tools/freesound.py get ID [ID ...]
"""
import argparse
import json
import os
import sys
import urllib.parse
import urllib.request
from pathlib import Path

API = "https://freesound.org/apiv2"
ROOT = Path(__file__).resolve().parent.parent
OUT = ROOT / "assets-src" / "freesound"
META = OUT / "sounds.json"
FIELDS = "id,name,username,license,duration,avg_rating,num_downloads,url,previews,tags,samplerate,channels"
CC0 = "http://creativecommons.org/publicdomain/zero/1.0/"


def key() -> str:
    k = os.environ.get("FREESOUND_API_KEY", "")
    if not k:
        sys.exit("FREESOUND_API_KEY is not set")
    return k


def call(path: str, params: dict) -> dict:
    url = f"{API}{path}?{urllib.parse.urlencode(params)}"
    req = urllib.request.Request(url, headers={"Authorization": f"Token {key()}", "User-Agent": "indora-asset-tool"})
    with urllib.request.urlopen(req, timeout=30) as r:
        return json.load(r)


def cmd_search(a):
    flt = 'license:"Creative Commons 0" duration:[%g TO %g]' % (a.min, a.max)
    r = call("/search/text/", {"query": a.query, "filter": flt, "fields": FIELDS, "page_size": a.n, "sort": "rating_desc"})
    for s in r.get("results", []):
        print(f"{s['id']:>7}  {s['duration']:6.1f}s  {s['avg_rating']:.1f}*  {s['num_downloads']:>6}dl  {s['channels']}ch  {s['name'][:60]}  ({s['username']})")


def cmd_get(a):
    OUT.mkdir(parents=True, exist_ok=True)
    meta = json.loads(META.read_text(encoding="utf-8")) if META.exists() else {}
    for sid in a.ids:
        s = call(f"/sounds/{sid}/", {"fields": FIELDS})
        if s["license"] != CC0:
            print(sid, "skipped: not CC0 (", s["license"], ")")
            continue
        dest = OUT / f"{sid}.ogg"
        req = urllib.request.Request(s["previews"]["preview-hq-ogg"], headers={"User-Agent": "indora-asset-tool"})
        with urllib.request.urlopen(req, timeout=60) as r:
            dest.write_bytes(r.read())
        meta[str(sid)] = {k: s[k] for k in ("id", "name", "username", "license", "duration", "url")}
        print(sid, "->", dest.name, f"{dest.stat().st_size // 1024} KB", s["name"])
    META.write_text(json.dumps(meta, indent=2, ensure_ascii=False), encoding="utf-8")


def main():
    p = argparse.ArgumentParser()
    s = p.add_subparsers(required=True)
    q = s.add_parser("search")
    q.add_argument("query")
    q.add_argument("--min", type=float, default=10)
    q.add_argument("--max", type=float, default=180)
    q.add_argument("-n", type=int, default=10)
    q.set_defaults(f=cmd_search)
    q = s.add_parser("get")
    q.add_argument("ids", nargs="+")
    q.set_defaults(f=cmd_get)
    a = p.parse_args()
    a.f(a)


if __name__ == "__main__":
    main()

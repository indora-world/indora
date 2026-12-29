# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

"""Sets the import options of textures. Run it after Godot has imported new
textures once, then let Godot import again:

    python tools/texture_import.py game/assets/vehicles game/assets/actors
    python tools/texture_import.py game/assets/buildings game/assets/rocks \
        game/assets/forest game/assets/boats game/assets/rider \
        game/assets/fantasy game/assets/previews

Vehicles and figures: graphics card compression for colour and normal maps.

Every other folder keeps the download small. Only pictures still imported
lossless change, and what a picture is comes from the models (.glb) that use it:
colour and glow maps become lossy, normal maps become BC7 (lossy compression
bends them more). Roughness maps stay lossless, their blocks show on smooth
surfaces in low sun, and so do pictures no model names: masks and other data
that shaders read. The menu pictures (previews) become lossy.
"""
import json
import re
import struct
import sys
from pathlib import Path

FIGURES = ("vehicles", "actors")


def model_roles(folder: Path) -> dict[str, set[str]]:
    """What each picture of the folder is to the materials that use it."""
    roles: dict[str, set[str]] = {}
    for glb in folder.rglob("*.glb"):
        data = glb.read_bytes()
        model = json.loads(data[20:20 + struct.unpack("<I", data[12:16])[0]])
        for material in model.get("materials", []):
            pbr = material.get("pbrMetallicRoughness", {})
            for role, use in (("colour", pbr.get("baseColorTexture")),
                              ("colour", material.get("emissiveTexture")),
                              ("normal", material.get("normalTexture")),
                              ("data", pbr.get("metallicRoughnessTexture")),
                              ("data", material.get("occlusionTexture"))):
                if use is None:
                    continue
                texture = model["textures"][use["index"]]
                source = texture.get("source")
                if source is None:
                    source = texture["extensions"]["EXT_texture_webp"]["source"]
                uri = model["images"][source].get("uri")
                if uri:
                    roles.setdefault((glb.parent / uri).as_posix(), set()).add(role)
    return roles


def figure_options(picture: Path) -> dict:
    normal = "_normal" in picture.name
    return {"compress/mode": 2, "compress/high_quality": "false" if normal else "true",
            "compress/normal_map": 1 if normal else 2, "mipmaps/generate": "true",
            "detect_3d/compress_to": 0}


def download_options(picture: Path, roles: set[str], text: str) -> dict:
    if not re.search(r"(?m)^compress/mode=0$", text):
        return {}
    lossy = {"compress/mode": 1, "compress/lossy_quality": 0.9, "detect_3d/compress_to": 0}
    if picture.parent.name == "previews" or roles == {"colour"}:
        return lossy
    if roles == {"normal"}:
        return {"compress/mode": 2, "compress/high_quality": "true", "compress/normal_map": 1,
                "detect_3d/compress_to": 0}
    return {}


for folder in map(Path, sys.argv[1:]):
    figures = folder.name in FIGURES
    roles = {} if figures else model_roles(folder)
    for f in sorted([*folder.rglob("*.webp.import"), *folder.rglob("*.png.import"), *folder.rglob("*.jpg.import")]):
        s = old = f.read_text(encoding="utf-8")
        picture = f.with_suffix("")
        options = figure_options(picture) if figures else download_options(picture, roles.get(picture.as_posix(), set()), s)
        for key, value in options.items():
            s = re.sub(rf"(?m)^{re.escape(key)}=.*$", f"{key}={value}", s)
        if s != old:
            f.write_text(s, encoding="utf-8", newline="\n")
            print("changed", f)

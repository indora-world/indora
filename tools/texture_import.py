# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

"""Sets the import options of figure and vehicle textures (graphics card
compression, mipmaps, normal map format). Run it after Godot has imported new
textures once, then let Godot import again:

    python tools/texture_import.py game/assets/vehicles game/assets/actors
"""
import re
import sys
from pathlib import Path

for folder in sys.argv[1:]:
    for f in sorted([*Path(folder).rglob("*.webp.import"), *Path(folder).rglob("*.png.import"), *Path(folder).rglob("*.jpg.import")]):
        s = old = f.read_text(encoding="utf-8")
        normal = "_normal" in f.name
        for key, value in {"compress/mode": 2, "compress/high_quality": "false" if normal else "true",
                           "compress/normal_map": 1 if normal else 2, "mipmaps/generate": "true",
                           "detect_3d/compress_to": 0}.items():
            s = re.sub(rf"(?m)^{re.escape(key)}=.*$", f"{key}={value}", s)
        if s != old:
            f.write_text(s, encoding="utf-8", newline="\n")
            print("changed", f)

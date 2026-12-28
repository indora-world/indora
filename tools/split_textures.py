# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

"""Keeps every texture of a model once: as a file next to the .glb, not inside it as well.

Blender packs the pictures into the .glb. Godot writes them out as files next to it and
uses those, so the packed ones would be a second copy in the repository. This takes them
out of the .glb and makes it point to the files; the meshes stay the same byte for byte.
Run it after converting a model, then tools/ai_label.py.

Usage: python -I tools/split_textures.py [folder or .glb ...] [--keep] [--check]
  default  all models under game/assets
  --keep   leave existing texture files as they are (for a retouched texture)
  --check  only report models with packed or missing textures
"""

import json
import struct
import sys
from pathlib import Path
from urllib.parse import quote, unquote

ROOT = Path(__file__).resolve().parents[1]
SUFFIX = {"image/jpeg": ".jpg", "image/png": ".png", "image/webp": ".webp"}
JSON_CHUNK, BIN_CHUNK = 0x4E4F534A, 0x004E4942


def read_glb(path: Path) -> tuple[dict, bytes]:
    data = path.read_bytes()
    size = struct.unpack("<I", data[12:16])[0]
    rest = data[20 + size :]
    if not rest:
        return json.loads(data[20 : 20 + size]), b""
    return json.loads(data[20 : 20 + size]), rest[8 : 8 + struct.unpack("<I", rest[:4])[0]]


def write_glb(path: Path, doc: dict, binary: bytes) -> None:
    text = json.dumps(doc, separators=(",", ":"), ensure_ascii=False).encode("utf-8")
    text += b" " * (-len(text) % 4)
    chunks = struct.pack("<II", len(text), JSON_CHUNK) + text
    if binary:
        chunks += struct.pack("<II", len(binary), BIN_CHUNK) + binary
    path.write_bytes(struct.pack("<4sII", b"glTF", 2, 12 + len(chunks)) + chunks)


def view_users(node, out: list) -> list:
    """Every object of the document that points to a buffer view."""
    if isinstance(node, dict):
        if isinstance(node.get("bufferView"), int):
            out.append(node)
        for value in node.values():
            view_users(value, out)
    elif isinstance(node, list):
        for value in node:
            view_users(value, out)
    return out


def split(path: Path, keep: bool) -> int:
    """Moves the packed pictures of a model into files; returns how many there were."""
    doc, binary = read_glb(path)
    views = doc.get("bufferViews", [])
    packed = [(i, image) for i, image in enumerate(doc.get("images", [])) if "bufferView" in image]
    if not packed:
        return 0
    if len(doc["buffers"]) != 1:
        sys.exit(f"{path}: more than one buffer is not supported")
    for i, image in packed:
        view = views[image.pop("bufferView")]
        start = view.get("byteOffset", 0)
        # the name Godot gives the file it writes out
        name = f"{path.stem}_{image.get('name') or i}{SUFFIX[image.pop('mimeType')]}"
        file = path.with_name(name)
        if not (keep and file.exists()):
            file.write_bytes(binary[start : start + view["byteLength"]])
        image["uri"] = quote(name)

    # pack what is left again: only the views something still points to
    users = view_users(doc, [])
    order = sorted({user["bufferView"] for user in users})
    out = bytearray()
    kept = []
    for old in order:
        view = views[old]
        start = view.get("byteOffset", 0)
        out += b"\0" * (-len(out) % 4)
        kept.append({**view, "byteOffset": len(out)})
        out += binary[start : start + view["byteLength"]]
    for user in users:
        user["bufferView"] = order.index(user["bufferView"])
    out += b"\0" * (-len(out) % 4)
    doc["bufferViews"] = kept
    doc["buffers"][0]["byteLength"] = len(out)
    write_glb(path, doc, bytes(out))
    return len(packed)


def problems(path: Path) -> list[str]:
    out = []
    for i, image in enumerate(read_glb(path)[0].get("images", [])):
        if "bufferView" in image:
            out.append(f"texture {image.get('name') or i} is packed into the model")
        elif not path.with_name(unquote(image["uri"])).is_file():
            out.append(f"texture {unquote(image['uri'])} is missing")
    return out


def main() -> None:
    paths = [Path(a) for a in sys.argv[1:] if not a.startswith("--")] or [ROOT / "game/assets"]
    models = sorted(m for p in paths for m in ([p] if p.suffix == ".glb" else p.rglob("*.glb")))
    if "--check" in sys.argv:
        bad = [f"{m.as_posix()}: {text}" for m in models for text in problems(m)]
        for line in bad:
            print(line)
        if bad:
            print("run: python -I tools/split_textures.py")
        sys.exit(1 if bad else 0)
    moved = sum(split(m, "--keep" in sys.argv) for m in models)
    print(f"{len(models)} models, {moved} packed textures moved out")


if __name__ == "__main__":
    main()

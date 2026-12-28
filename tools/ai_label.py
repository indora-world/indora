# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

"""Marks the generated models and pictures as made by an AI, in the files themselves.

Meshy writes a machine-readable label (XMP, IPTC digital source type) into what it
delivers. Blender and the picture tools drop it when they convert a model for the
game, so this puts it back: into the textures as XMP and into the .glb files under
`asset.extras`. The pictures and meshes stay the same byte for byte. Which files are
generated comes from assets-src/manifest.json. Run it after converting a model.

Usage: python -I tools/ai_label.py [repo] [--check]
"""

import json
import struct
import sys
import zlib
from pathlib import Path

MARK = b"trainedAlgorithmicMedia"
SOURCE_TYPE = "http://cv.iptc.org/newscodes/digitalsourcetype/trainedAlgorithmicMedia"
XMP = """<?xpacket begin="\ufeff" id="W5M0MpCehiHzreSzNTczkc9d"?>
<x:xmpmeta xmlns:x="adobe:ns:meta/">
 <rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#">
  <rdf:Description rdf:about=""
    xmlns:dc="http://purl.org/dc/elements/1.1/"
    xmlns:Iptc4xmpExt="http://iptc.org/std/Iptc4xmpExt/2008-02-29/"
    xmlns:meshy="https://www.meshy.ai/ns/aigc/1.0/"
    dc:publisher="Meshy"
    Iptc4xmpExt:DigitalSourceType="{source_type}"
    meshy:AIGenerated="true"
    meshy:Provider="Meshy"{content_id}/>
 </rdf:RDF>
</x:xmpmeta>
<?xpacket end="w"?>"""


def xmp(task: str) -> bytes:
    content_id = f'\n    meshy:ContentID="{task}"' if task else ""
    return XMP.format(source_type=SOURCE_TYPE, content_id=content_id).encode("utf-8")


def label_png(data: bytes, task: str) -> bytes:
    body = b"iTXt" + b"XML:com.adobe.xmp\0\0\0\0\0" + xmp(task)
    chunk = struct.pack(">I", len(body) - 4) + body + struct.pack(">I", zlib.crc32(body))
    return data[:33] + chunk + data[33:]  # behind the header chunk (8 + 25 bytes)


def label_jpg(data: bytes, task: str) -> bytes:
    body = b"http://ns.adobe.com/xap/1.0/\0" + xmp(task)
    at = 2
    if data[2:4] == b"\xff\xe0":  # the JFIF header stays first
        at = 4 + struct.unpack(">H", data[4:6])[0]
    return data[:at] + b"\xff\xe1" + struct.pack(">H", len(body) + 2) + body + data[at:]


def label_webp(data: bytes, task: str) -> bytes:
    chunks, at = [], 12
    while at + 8 <= len(data):
        size = struct.unpack("<I", data[at + 4 : at + 8])[0]
        chunks.append((data[at : at + 4], data[at + 8 : at + 8 + size]))
        at += 8 + size + (size & 1)
    kind, first = chunks[0]
    if kind == b"VP8X":
        chunks[0] = (kind, bytes([first[0] | 0x04]) + first[1:])
    else:
        if kind == b"VP8L":
            bits = struct.unpack("<I", first[1:5])[0]
            width, height, alpha = (bits & 0x3FFF) + 1, (bits >> 14 & 0x3FFF) + 1, bits >> 28 & 1
        else:
            width, height = (v & 0x3FFF for v in struct.unpack("<HH", first[6:10]))
            alpha = 0
        flags = 0x04 | (0x10 if alpha else 0)
        header = struct.pack("<I", flags) + (width - 1).to_bytes(3, "little") + (height - 1).to_bytes(3, "little")
        chunks.insert(0, (b"VP8X", header))
    chunks.append((b"XMP ", xmp(task)))
    body = b"".join(k + struct.pack("<I", len(d)) + d + b"\0" * (len(d) & 1) for k, d in chunks)
    return b"RIFF" + struct.pack("<I", len(body) + 4) + b"WEBP" + body


def label_glb(data: bytes, task: str) -> bytes:
    size = struct.unpack("<I", data[12:16])[0]
    doc = json.loads(data[20 : 20 + size])
    label = {"DigitalSourceType": SOURCE_TYPE, "AIGenerated": True, "Provider": "Meshy"}
    if task:
        label["ContentID"] = task
    doc["asset"].setdefault("extras", {}).update(label)
    text = json.dumps(doc, separators=(",", ":"), ensure_ascii=False).encode("utf-8")
    text += b" " * (-len(text) % 4)
    rest = data[20 + size :]
    return data[:8] + struct.pack("<III", 20 + len(text) + len(rest), len(text), 0x4E4F534A) + text + rest


LABEL = {".png": label_png, ".jpg": label_jpg, ".webp": label_webp, ".glb": label_glb}


def generated_files(root: Path) -> list[tuple[Path, str]]:
    """Every generated file with the id of the Meshy task it comes from."""
    manifest = json.loads((root / "assets-src/manifest.json").read_text(encoding="utf-8"))
    out = []
    for asset in manifest["assets"]:
        if not asset["source"].startswith("Meshy"):
            continue
        model = root / asset["path"]
        task = asset.get("model_task") or asset.get("refine_task") or ""
        out.append((model, task))
        out += [(f, task) for f in sorted(model.parent.glob(model.stem + "_*")) if f.suffix in LABEL]
    return out


def main() -> None:
    args = [a for a in sys.argv[1:] if not a.startswith("--")]
    root = Path(args[0] if args else ".").resolve()
    files = generated_files(root)
    missing = [(f, task) for f, task in files if MARK not in f.read_bytes()]
    if "--check" in sys.argv:
        for f, _ in missing:
            print(f"no AI label: {f.relative_to(root).as_posix()}")
        sys.exit(1 if missing else 0)
    for f, task in missing:
        f.write_bytes(LABEL[f.suffix](f.read_bytes(), task))
    print(f"{len(files)} generated files, {len(missing)} labelled now")


if __name__ == "__main__":
    main()

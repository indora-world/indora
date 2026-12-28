# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

"""Keep the sources tidy: copyright header, LF line endings, no BOM, no trailing spaces.

Usage:  python -I tools/normalize_sources.py <repo root>           fix every file
        python -I tools/normalize_sources.py <repo root> --check   list files that need a fix, exit 1 if any

Every tracked or new (not ignored) text file gets LF line endings and a final
newline; BOMs are removed except in PowerShell scripts (Windows PowerShell 5.1
needs one for non-ASCII text). Files whose format allows comments get the
copyright and SPDX header: GDScript, shaders, Rust, Python, PowerShell, TOML,
SQL, YAML, .gdextension, Docker, Caddy, git and editor config, and Markdown (as
HTML comments). JSON, CSV, scenes, project.godot and other generated or
editor-managed files carry no header; the LICENSE in the root covers them.
"""
import subprocess
import sys
from pathlib import Path

OWNER = "Indora GbR and the Indora contributors"
LINES = [f"Copyright (c) 2026 {OWNER}", "SPDX-License-Identifier: AGPL-3.0-or-later"]

# Comment prefix per file type for the header. Other types get no header: JSON
# and CSV have no comments, scenes and project files are rewritten by the editor.
PREFIX = {
    ".gd": "#", ".py": "#", ".ps1": "#", ".sh": "#", ".toml": "#", ".jungle": "#",
    ".gdshader": "//", ".gdshaderinc": "//", ".rs": "//", ".js": "//", ".mc": "//",
    ".css": "/*", ".html": "<!--", ".xml": "<!--",
    ".gdextension": ";", ".sql": "--", ".yaml": "#", ".yml": "#",
}
NAMED = {".gitignore": "#", ".gitattributes": "#", ".editorconfig": "#", "requirements.txt": "#",
         "Dockerfile": "#", ".dockerignore": "#", "Caddyfile": "#", ".env.example": "#"}
# Markdown: HTML comments (invisible when rendered); trailing spaces are kept
# because they are line breaks there.
MARKDOWN = {".md"}
BINARY = {".png", ".jpg", ".jpeg", ".glb", ".gltf", ".bin", ".ogg", ".wav", ".mp3", ".translation",
          ".ttf", ".otf", ".exr", ".hdr", ".ico", ".webp", ".res", ".scn", ".ctex", ".fbx", ".blend"}


def files(root: Path) -> list[Path]:
    out = subprocess.run(["git", "-C", str(root), "ls-files", "-co", "--exclude-standard", "-z"],
                         capture_output=True, check=True).stdout.decode("utf-8")
    return [root / p for p in out.split("\0") if p and (root / p).is_file()]


def header(prefix: str) -> list[str]:
    if prefix == "<!--":
        return [f"<!-- {line} -->" for line in LINES]
    if prefix == "/*":
        return [f"/* {LINES[0]}", f" * {LINES[1]} */"]
    return [f"{prefix} {line}" for line in LINES]


def is_old_header_line(line: str, prefix: str) -> bool:
    """An outdated copyright line, for example with an earlier owner line."""
    s = line.strip()
    if prefix == "<!--":
        if not (s.startswith("<!--") and s.endswith("-->")):
            return False
    elif prefix == "/*":
        if not (s.startswith("/*") or s.startswith("*")):
            return False
    elif not s.startswith(prefix):
        return False
    return "Copyright (c)" in s and "Florian" in s


def process(path: Path, check: bool) -> list[str]:
    ext = path.suffix.lower()
    if ext in BINARY:
        return []
    raw = path.read_bytes()
    if b"\0" in raw[:8000]:
        return []
    changes = []
    text = raw.decode("utf-8")
    if text.startswith("﻿"):
        text = text[1:]
        changes.append("bom")
    if "\r" in text:
        text = text.replace("\r\n", "\n").replace("\r", "\n")
        changes.append("eol")
    if path.name == "LICENSE":
        pass
    elif ext in PREFIX or path.name in NAMED or ext in MARKDOWN:
        lines = text.split("\n")
        if ext not in MARKDOWN:
            stripped = [l.rstrip() for l in lines]
            if stripped != lines:
                changes.append("trailing")
                lines = stripped
        prefix = "<!--" if ext in MARKDOWN else PREFIX.get(ext) or NAMED[path.name]
        at = 1 if lines and lines[0].startswith("#!") else 0
        block = header(prefix)
        if lines[at:at + len(block)] != block:
            lines = [l for i, l in enumerate(lines)
                     if not (at <= i < at + 6 and is_old_header_line(l, prefix))]
            block = header(prefix)
            if at < len(lines) and lines[at].strip() != "":
                block = block + [""]
            lines[at:at] = block
            changes.append("header")
        text = "\n".join(lines)
    text = text.rstrip("\n") + "\n" if text.strip() else text
    want_bom = ext == ".ps1"   # Windows PowerShell 5.1 reads BOM-less files as ANSI
    data = (("﻿" if want_bom else "") + text).encode("utf-8")
    if data == raw:
        return []
    if want_bom and not raw.startswith(b"\xef\xbb\xbf"):
        changes = [c for c in changes if c != "bom"] + ["bom added"]
    if not changes:
        changes.append("final newline")
    if not check:
        path.write_bytes(data)
    return changes


def main() -> None:
    root = Path(sys.argv[1])
    check = "--check" in sys.argv
    total = 0
    for p in files(root):
        ch = process(p, check)
        if ch:
            total += 1
            print(f"{p.relative_to(root)}: {', '.join(ch)}")
    print(f"{total} file(s) {'need changes' if check else 'changed'}")
    sys.exit(1 if check and total else 0)


if __name__ == "__main__":
    main()

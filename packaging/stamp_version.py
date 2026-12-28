# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later
"""Write the version of a release into the game's project settings.

The game shows it on the About page and at the start of its log. The release
workflow calls this before the export; do not commit the result, because the
version comes from the tag alone.

    python packaging/stamp_version.py 1.2.3 [folder with project.godot]
"""
import re
import sys
from pathlib import Path


def main() -> None:
    if len(sys.argv) not in (2, 3):
        sys.exit(__doc__)
    version = sys.argv[1]
    if not re.fullmatch(r"[0-9][0-9A-Za-z.+-]*", version):
        sys.exit(f"Not a version: {version!r}")
    folder = Path(sys.argv[2]) if len(sys.argv) == 3 else Path(__file__).parents[1] / "game"
    project = folder / "project.godot"
    text = project.read_bytes().decode("utf-8")
    text = re.sub(r"(?m)^config/version=.*\n", "", text)
    text, found = re.subn(r'(?m)^(config/name="[^"\n]*"\r?\n)', rf'\g<1>config/version="{version}"\n', text)
    if found != 1:
        sys.exit(f"No single config/name in {project}")
    project.write_bytes(text.encode("utf-8"))
    print(f"{project}: version {version}")


if __name__ == "__main__":
    main()

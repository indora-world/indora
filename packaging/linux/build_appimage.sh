#!/usr/bin/env bash
# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

# Assemble Indora.AppDir and build Indora-<version>-x86_64.AppImage.
# Usage: packaging/linux/build_appimage.sh <version> [export_dir] [output_dir]
set -euo pipefail

VERSION="${1:?Usage: build_appimage.sh <version> [export_dir] [output_dir]}"
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
EXPORT_DIR="${2:-$ROOT/build/linux}"
OUTPUT_DIR="${3:-$ROOT/dist}"

if ! command -v appimagetool >/dev/null 2>&1; then
    echo "appimagetool not found on PATH" >&2
    exit 1
fi

APPDIR="$(mktemp -d)"
trap 'rm -rf "$APPDIR"' EXIT

mkdir -p \
    "$APPDIR/usr/bin" \
    "$APPDIR/usr/share/applications" \
    "$APPDIR/usr/share/metainfo" \
    "$APPDIR/usr/share/icons/hicolor/scalable/apps" \
    "$APPDIR/usr/share/icons/hicolor/256x256/apps" \
    "$APPDIR/usr/share/licenses/indora"

install -m 0755 "$EXPORT_DIR/Indora.x86_64" "$APPDIR/usr/bin/Indora.x86_64"
install -m 0644 "$EXPORT_DIR/Indora.pck" "$APPDIR/usr/bin/Indora.pck"
install -m 0755 "$EXPORT_DIR/libindora_native.so" "$APPDIR/usr/bin/libindora_native.so"

install -m 0644 "$ROOT/packaging/linux/world.indora.Indora.desktop" \
    "$APPDIR/world.indora.Indora.desktop"
install -m 0644 "$ROOT/packaging/linux/world.indora.Indora.desktop" \
    "$APPDIR/usr/share/applications/world.indora.Indora.desktop"
install -m 0644 "$ROOT/packaging/linux/world.indora.Indora.metainfo.xml" \
    "$APPDIR/usr/share/metainfo/world.indora.Indora.metainfo.xml"

install -m 0644 "$ROOT/packaging/icons/hicolor/256x256/apps/world.indora.Indora.png" \
    "$APPDIR/world.indora.Indora.png"
install -m 0644 "$ROOT/packaging/icons/hicolor/256x256/apps/world.indora.Indora.png" \
    "$APPDIR/usr/share/icons/hicolor/256x256/apps/world.indora.Indora.png"
install -m 0644 "$ROOT/game/icon.svg" \
    "$APPDIR/usr/share/icons/hicolor/scalable/apps/world.indora.Indora.svg"
ln -sf world.indora.Indora.png "$APPDIR/.DirIcon"

install -m 0644 "$ROOT/LICENSE" "$APPDIR/usr/share/licenses/indora/LICENSE"
install -m 0644 "$ROOT/THIRD_PARTY_NOTICES.md" "$APPDIR/usr/share/licenses/indora/THIRD_PARTY_NOTICES.md"
install -m 0644 "$ROOT/THIRD_PARTY_LICENSES.md" "$APPDIR/usr/share/licenses/indora/THIRD_PARTY_LICENSES.md"

cat > "$APPDIR/AppRun" <<'EOF'
#!/usr/bin/env bash
set -euo pipefail
HERE="$(dirname "$(readlink -f "$0")")"
exec "$HERE/usr/bin/Indora.x86_64" "$@"
EOF
chmod 0755 "$APPDIR/AppRun"

mkdir -p "$OUTPUT_DIR"
OUT_PATH="$OUTPUT_DIR/Indora-${VERSION}-x86_64.AppImage"

# APPIMAGE_EXTRACT_AND_RUN=1 allows appimagetool to run in CI containers without FUSE.
ARCH=x86_64 APPIMAGE_EXTRACT_AND_RUN=1 appimagetool --no-appstream "$APPDIR" "$OUT_PATH"
echo "Built $OUT_PATH"

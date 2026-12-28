#!/usr/bin/env bash
# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later
#
# Installs every Linux package on a clean system of its family (a container), so
# a missing or misnamed dependency fails here, and starts the game on every map
# with the simulated trainer. The AppImage runs on the machine itself.
#
#   smoke_test.sh <dist dir>          test all packages (needs docker)
#   smoke_test.sh --run <command...>  only start the game through <command>
set -euo pipefail

# What Godot prints when the export lost a file or the native library does not load,
# and the game when nobody told it its version.
BAD='SCRIPT ERROR|SHADER ERROR|Parse Error|Failed loading resource|Can.t open dynamic library|GDExtension dynamic library not found|Cannot open file .res:|Indora development build'

run_game() {
    local args log
    log="$(mktemp)"
    # The "--sim" run is the normal game; the others ride one map each.
    for args in "--sim" "--route=lake" "--route=ring --style=volcano" "--route=castle_loop --style=fantasy"; do
        echo "--- $* -- $args"
        # shellcheck disable=SC2086
        if ! timeout 600 "$@" --headless --quit-after 600 -- $args >"$log" 2>&1; then
            cat "$log"
            echo "Game run failed: $args" >&2
            return 1
        fi
        cat "$log"
        if grep -E "$BAD" "$log"; then
            echo "Game printed an error: $args" >&2
            return 1
        fi
    done
}

if [[ "${1:-}" == "--run" ]]; then
    shift
    run_game "$@"
    exit
fi

DIST="$(cd "${1:?Usage: smoke_test.sh <dist dir>}" && pwd)"
SELF="$(readlink -f "${BASH_SOURCE[0]}")"

in_container() {   # image, install command
    echo "=== $1"
    docker run --rm -v "$DIST:/dist:ro" -v "$SELF:/smoke_test.sh:ro" "$1" \
        bash -c "set -e; $2; test -f /usr/share/licenses/indora/LICENSE; test -f /usr/share/licenses/indora/THIRD_PARTY_LICENSES.md; bash /smoke_test.sh --run indora"
}

# The two oldest systems the packages are meant for, then current ones.
in_container ubuntu:22.04 "apt-get update -q; DEBIAN_FRONTEND=noninteractive apt-get install -y -q /dist/*.deb"
in_container debian:bookworm "apt-get update -q; DEBIAN_FRONTEND=noninteractive apt-get install -y -q /dist/*.deb"
in_container ubuntu:24.04 "apt-get update -q; DEBIAN_FRONTEND=noninteractive apt-get install -y -q /dist/*.deb"
in_container debian:stable "apt-get update -q; DEBIAN_FRONTEND=noninteractive apt-get install -y -q /dist/*.deb"
in_container fedora:latest "dnf install -y /dist/*.rpm"
in_container opensuse/tumbleweed "zypper --non-interactive --no-gpg-checks install --allow-unsigned-rpm /dist/*.rpm"
in_container archlinux:latest "pacman -Syu --noconfirm; pacman -U --noconfirm /dist/*.pkg.tar.zst"

echo "=== AppImage"
chmod +x "$DIST"/*.AppImage
APPIMAGE_EXTRACT_AND_RUN=1 run_game "$DIST"/*.AppImage
echo "Linux package smoke test passed."

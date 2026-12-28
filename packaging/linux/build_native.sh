#!/usr/bin/env bash
# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later
#
# Builds the native library for the Linux packages. Runs as root in a
# debian:bookworm container (the release workflow) with the repository mounted,
# from native/.
set -euo pipefail
apt-get update -q
DEBIAN_FRONTEND=noninteractive apt-get install -y -q --no-install-recommends \
    binutils ca-certificates curl gcc libc6-dev pkg-config \
    libdbus-1-dev libxcb1-dev libgbm-dev libwayland-dev libclang-dev libxrandr-dev libpipewire-0.3-dev libegl-dev
curl -fsSL https://sh.rustup.rs | sh -s -- -y --profile minimal
. "$HOME/.cargo/env"
cargo build --release --locked
lib=target/release/libindora_native.so
# What the packages have to depend on, and the newest glibc symbols it asks for.
readelf -d "$lib" | grep NEEDED
objdump -T "$lib" | grep -o 'GLIBC_[0-9.]*' | sort -Vu | tail -1

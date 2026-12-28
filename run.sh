#!/usr/bin/env bash
# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

# Builds the native extension and starts Indora on Linux.
#   ./run.sh               play (extra args are forwarded to Godot)
#   ./run.sh --editor      open the Godot editor
#   ./run.sh --sim         play without the trainer: keyboard power, nothing saved
#   ./run.sh --release     build the native extension in release mode
# Set GODOT to use a Godot executable that is not on PATH.
set -euo pipefail

root="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

if [[ -d "$HOME/.cargo/bin" && ":$PATH:" != *":$HOME/.cargo/bin:"* ]]; then
	export PATH="$HOME/.cargo/bin:$PATH"
fi

find_godot() {
	if [[ -n "${GODOT:-}" ]]; then
		echo "$GODOT"
		return
	fi
	for candidate in godot godot4; do
		if command -v "$candidate" >/dev/null 2>&1; then
			command -v "$candidate"
			return
		fi
	done
	echo "Godot 4 not found: install godot (4.7+) or set GODOT=/path/to/godot" >&2
	exit 1
}

editor=0
sim=0
release=0
extra_args=()
while [[ $# -gt 0 ]]; do
	case "$1" in
		--editor|-e|-Editor)
			editor=1
			shift
			;;
		--sim|-Sim)
			sim=1
			shift
			;;
		--release|-r|-Release)
			release=1
			shift
			;;
		*)
			extra_args+=("$1")
			shift
			;;
	esac
done

godot="$(find_godot)"
if ! command -v cargo >/dev/null 2>&1; then
	echo "cargo not found: install Rust (rustup or system rust package)" >&2
	exit 1
fi

debug_so="$root/native/target/debug/libindora_native.so"
release_so="$root/native/target/release/libindora_native.so"
if [[ $release -eq 1 ]]; then
	(cd "$root/native" && cargo build --release)
	# Godot's editor/runner binary always loads the debug GDExtension entry.
	mkdir -p "$root/native/target/debug"
	ln -sf "$release_so" "$debug_so"
else
	if [[ -L "$debug_so" ]]; then
		rm -f "$debug_so"
	fi
	(cd "$root/native" && cargo build)
fi

disable_btusb_autosuspend() {
	local targets=()
	local dev ctrl
	for dev in /sys/bus/usb/drivers/btusb/*; do
		ctrl="$dev/../power/control"
		if [[ -f "$ctrl" && "$(cat "$ctrl" 2>/dev/null || true)" != "on" ]]; then
			targets+=("$(readlink -f "$ctrl")")
		fi
	done
	local param="/sys/module/btusb/parameters/enable_autosuspend"
	local need_param=0
	if [[ -f "$param" && "$(cat "$param" 2>/dev/null || true)" != "N" ]]; then
		need_param=1
	fi
	if [[ ${#targets[@]} -eq 0 && $need_param -eq 0 ]]; then
		return
	fi
	local uniq_targets=()
	if [[ ${#targets[@]} -gt 0 ]]; then
		mapfile -t uniq_targets < <(printf '%s\n' "${targets[@]}" | sort -u)
	fi
	local sudo_cmd=(sudo)
	if [[ ! -t 0 ]]; then
		sudo_cmd=(sudo -A)
	fi
	echo "Disabling btusb USB autosuspend for BLE stability..."
	if [[ $need_param -eq 1 ]]; then
		"${sudo_cmd[@]}" tee "$param" >/dev/null <<< "0" || true
	fi
	for ctrl in "${uniq_targets[@]}"; do
		"${sudo_cmd[@]}" tee "$ctrl" >/dev/null <<< "on" || true
	done
}

if [[ $editor -eq 0 && $sim -eq 0 ]]; then
	disable_btusb_autosuspend
fi

import_stamp="$root/game/.godot/.import_stamp"
needs_import=0
if [[ ! -f "$root/game/.godot/global_script_class_cache.cfg" || ! -f "$import_stamp" ]]; then
	needs_import=1
elif find "$root/game" -path "$root/game/.godot" -prune -o \
	-type f ! -name '*.import' ! -name '*.translation' \
	-newer "$import_stamp" -print -quit | grep -q .; then
	needs_import=1
fi
if [[ $editor -eq 0 && $needs_import -eq 1 ]]; then
	echo "Importing Godot project assets..."
	"$godot" --headless --path "$root/game" --import
	touch "$import_stamp"
fi

if [[ $sim -eq 1 ]]; then
	# A game argument: after Godot's own "--".
	[[ " ${extra_args[*]-} " == *" -- "* ]] || extra_args+=("--")
	extra_args+=("--sim")
fi

if [[ $editor -eq 1 ]]; then
	exec "$godot" --editor --path "$root/game" ${extra_args[@]+"${extra_args[@]}"}
else
	exec "$godot" --path "$root/game" ${extra_args[@]+"${extra_args[@]}"}
fi

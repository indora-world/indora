#!/usr/bin/env bash
# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

# Runs every automated check on Linux: the source check (headers, line endings),
# the Rust unit tests, and the headless Godot suites in game/tests.
# Exit code 0 only if all of them pass.
#   ./test.sh                everything
#   ./test.sh --godot-only   only the Godot suites (the extension must be built)
# The suites drive the game's simulator only: they never scan for or control a
# Bluetooth trainer.
set -uo pipefail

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

find_python() {
	for candidate in python3 python; do
		if command -v "$candidate" >/dev/null 2>&1; then
			command -v "$candidate"
			return
		fi
	done
	echo "python3 not found: install Python 3" >&2
	exit 1
}

godot_only=0
while [[ $# -gt 0 ]]; do
	case "$1" in
		--godot-only|-GodotOnly)
			godot_only=1
			shift
			;;
		*)
			echo "Unknown option: $1" >&2
			echo "Usage: ./test.sh [--godot-only]" >&2
			exit 2
			;;
	esac
done

godot="$(find_godot)"
failed=()

if [[ $godot_only -eq 0 ]]; then
	python_bin="$(find_python)"
	echo "== sources"
	if ! "$python_bin" -I "$root/tools/normalize_sources.py" "$root" --check; then
		failed+=("sources (run: python3 -I tools/normalize_sources.py .)")
	fi
	if ! "$python_bin" -I "$root/tools/legal_doc.py" "$root" --check; then
		failed+=("legal notices (run: python3 -I tools/legal_doc.py .)")
	fi
	if ! "$python_bin" -I "$root/tools/ai_label.py" "$root" --check; then
		failed+=("AI labels (run: python3 -I tools/ai_label.py .)")
	fi
	if ! "$python_bin" -I "$root/tools/split_textures.py" "$root/game/assets" --check; then
		failed+=("textures stored twice (run: python3 -I tools/split_textures.py)")
	fi

	echo "== third-party notices"
	if ! "$python_bin" -I "$root/tools/third_party_notices.py" "$root" --godot "$godot" --check; then
		failed+=("third-party notices (run: python3 -I tools/third_party_notices.py .)")
	fi

	echo "== cargo test"
	if ! command -v cargo >/dev/null 2>&1; then
		echo "cargo not found: install Rust (rustup or system rust package)" >&2
		exit 1
	fi
	if ! (cd "$root/native" && cargo build); then
		echo "cargo build failed" >&2
		exit 1
	fi
	if ! (cd "$root/native" && cargo test); then
		failed+=("cargo test")
	fi
fi

# Imports new assets and regenerates the translations from i18n/strings.csv.
"$godot" --headless --path "$root/game" --import >/dev/null

shopt -s nullglob
suites=("$root"/game/tests/test_*.gd)
IFS=$'\n' suites=($(printf '%s\n' "${suites[@]}" | sort))
unset IFS

for suite in "${suites[@]}"; do
	base="$(basename "$suite")"
	name="${base%.gd}"
	echo "== $name"
	if ! "$godot" --headless --path "$root/game" -s "tests/$base"; then
		failed+=("$name")
	fi
done

if [[ ${#failed[@]} -gt 0 ]]; then
	IFS=', '
	echo "FAILED: ${failed[*]}" >&2
	exit 1
fi

echo "All checks passed."

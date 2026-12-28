#!/usr/bin/env python3
# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

"""Disconnect (and optionally remove) devices BlueZ is weirdly connected to.

By default, targets devices that are currently connected in BlueZ and either:
  - not paired/bonded (typical for stuck BLE sensors like Wahoo TICKR, Garmin Fenix HR
    broadcast or smart trainers), or
  - expose known BLE fitness sensor service UUIDs (HRS, FTMS, CPS, CSC, Wahoo).

This avoids disconnecting normal paired peripherals (keyboards, mice, headphones, gamepads)
unless you explicitly match them by name/MAC or pass --all.

Examples:
  ./tools/ble_disconnect.py                  # disconnect weirdly connected BLE devices
  ./tools/ble_disconnect.py --list           # show all BlueZ devices and their state
  ./tools/ble_disconnect.py --dry-run        # preview what would be disconnected
  ./tools/ble_disconnect.py tickr fenix      # disconnect devices matching 'tickr' or 'fenix'
  ./tools/ble_disconnect.py --remove --stale # also forget cached unpaired BLE devices
"""

from __future__ import annotations

import argparse
import dataclasses
import re
import subprocess
import sys

FITNESS_UUID_PREFIXES = (
    "0000180d-",  # Heart Rate Service (HRS)
    "00001816-",  # Cycling Speed and Cadence (CSC)
    "00001818-",  # Cycling Power Service (CPS)
    "00001826-",  # Fitness Machine Service (FTMS)
    "a026",  # Wahoo vendor services
)

DEVICE_LINE_RE = re.compile(r"^Device\s+([0-9A-Fa-f:]{17})\s*(.*)$")
UUID_RE = re.compile(r"\(([0-9a-fA-F-]{36})\)")


@dataclasses.dataclass
class BluezDevice:
    mac: str
    name: str
    connected: bool = False
    le_connected: bool = False
    bredr_connected: bool = False
    paired: bool = False
    bonded: bool = False
    trusted: bool = False
    is_le: bool = False
    uuids: tuple[str, ...] = ()

    @property
    def any_connected(self) -> bool:
        return self.connected or self.le_connected or self.bredr_connected

    @property
    def has_fitness_uuid(self) -> bool:
        return any(u.startswith(FITNESS_UUID_PREFIXES) for u in self.uuids)

    @property
    def is_weirdly_connected(self) -> bool:
        if not self.any_connected:
            return False
        return (not self.paired) or (not self.bonded) or self.has_fitness_uuid

    @property
    def is_stale_unpaired_le(self) -> bool:
        return self.is_le and not self.paired and not self.bonded


def run_btctl(*args: str) -> subprocess.CompletedProcess[str]:
    return subprocess.run(
        ["bluetoothctl", *args],
        text=True,
        capture_output=True,
        check=False,
    )


def parse_bool(value: str) -> bool:
    return value.strip().lower() == "yes"


def get_device_info(mac: str, fallback_name: str) -> BluezDevice:
    res = run_btctl("info", mac)
    dev = BluezDevice(mac=mac, name=fallback_name)
    if res.returncode != 0:
        return dev

    uuids: list[str] = []
    for raw_line in res.stdout.splitlines():
        line = raw_line.strip()
        if not line:
            continue
        if line.startswith("Device ") and "(random)" in line:
            dev.is_le = True
            continue
        if ":" not in line:
            continue
        key, val = line.split(":", 1)
        key = key.strip()
        val = val.strip()
        if key == "Name" and val:
            dev.name = val
        elif key == "Alias" and val and not dev.name:
            dev.name = val
        elif key == "Connected":
            dev.connected = parse_bool(val)
        elif key == "LE.Connected":
            dev.le_connected = parse_bool(val)
            dev.is_le = True
        elif key == "BREDR.Connected":
            dev.bredr_connected = parse_bool(val)
        elif key == "LE.Connectable":
            dev.is_le = True
        elif key == "Paired":
            dev.paired = parse_bool(val)
        elif key == "Bonded":
            dev.bonded = parse_bool(val)
        elif key == "Trusted":
            dev.trusted = parse_bool(val)
        elif key == "UUID":
            match = UUID_RE.search(val)
            if match:
                uuids.append(match.group(1).lower())
    dev.uuids = tuple(uuids)
    return dev


def list_devices() -> list[BluezDevice]:
    res = run_btctl("devices")
    if res.returncode != 0:
        err = (res.stderr or res.stdout).strip()
        raise RuntimeError(f"bluetoothctl devices failed: {err}")

    devices: list[BluezDevice] = []
    for line in res.stdout.splitlines():
        match = DEVICE_LINE_RE.match(line.strip())
        if not match:
            continue
        mac, name = match.group(1).upper(), match.group(2).strip()
        devices.append(get_device_info(mac, name))
    return devices


def format_device(dev: BluezDevice) -> str:
    flags = []
    if dev.any_connected:
        flags.append("CONNECTED")
    else:
        flags.append("disconnected")
    flags.append("paired" if dev.paired else "unpaired")
    if dev.bonded:
        flags.append("bonded")
    if dev.is_le:
        flags.append("LE")
    if dev.has_fitness_uuid:
        flags.append("fitness")
    return f"{dev.mac}  {dev.name or '(unnamed)':<30}  [{', '.join(flags)}]"


def matches_filters(dev: BluezDevice, filters: list[str]) -> bool:
    haystack = f"{dev.mac} {dev.name}".lower()
    return any(f.lower() in haystack for f in filters)


def main() -> int:
    parser = argparse.ArgumentParser(
        description="Disconnect (and optionally remove) devices BlueZ is weirdly connected to."
    )
    parser.add_argument(
        "filters",
        nargs="*",
        help="Optional name or MAC substrings to target (e.g. tickr fenix).",
    )
    parser.add_argument(
        "-l", "--list",
        action="store_true",
        help="List all known BlueZ devices and their connection/pairing state, then exit.",
    )
    parser.add_argument(
        "-a", "--all",
        action="store_true",
        help="Target all currently connected devices (including paired peripherals).",
    )
    parser.add_argument(
        "-r", "--remove",
        action="store_true",
        help="Also remove matched devices from BlueZ cache after disconnecting.",
    )
    parser.add_argument(
        "--stale",
        action="store_true",
        help="Also target disconnected unpaired/unbonded LE devices (useful with --remove).",
    )
    parser.add_argument(
        "-n", "--dry-run",
        action="store_true",
        help="Show what would be done without disconnecting or removing anything.",
    )
    args = parser.parse_args()

    try:
        devices = list_devices()
    except FileNotFoundError:
        print("Error: bluetoothctl not found in PATH.", file=sys.stderr)
        return 1
    except RuntimeError as exc:
        print(f"Error: {exc}", file=sys.stderr)
        return 1

    if args.list:
        if not devices:
            print("No BlueZ devices found.")
            return 0
        for dev in devices:
            print(format_device(dev))
        return 0

    targets: list[BluezDevice] = []
    for dev in devices:
        if args.filters:
            if not matches_filters(dev, args.filters):
                continue
            if dev.any_connected or args.remove or args.stale:
                targets.append(dev)
        elif args.all:
            if dev.any_connected or (args.stale and dev.is_stale_unpaired_le):
                targets.append(dev)
        else:
            if dev.is_weirdly_connected or (args.stale and dev.is_stale_unpaired_le):
                targets.append(dev)

    if not targets:
        print("No matching connected/weird BlueZ devices found.")
        return 0

    exit_code = 0
    for dev in targets:
        print(format_device(dev))
        if dev.any_connected:
            if args.dry_run:
                print(f"  [dry-run] bluetoothctl disconnect {dev.mac}")
            else:
                res = run_btctl("disconnect", dev.mac)
                if res.returncode == 0:
                    print(f"  Disconnected {dev.name or dev.mac}")
                else:
                    msg = (res.stderr or res.stdout).strip()
                    print(f"  Failed to disconnect {dev.mac}: {msg}", file=sys.stderr)
                    exit_code = 1
        if args.remove:
            if args.dry_run:
                print(f"  [dry-run] bluetoothctl remove {dev.mac}")
            else:
                res = run_btctl("remove", dev.mac)
                if res.returncode == 0:
                    print(f"  Removed {dev.name or dev.mac} from BlueZ cache")
                else:
                    msg = (res.stderr or res.stdout).strip()
                    print(f"  Failed to remove {dev.mac}: {msg}", file=sys.stderr)
                    exit_code = 1

    return exit_code


if __name__ == "__main__":
    raise SystemExit(main())

# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

r"""BLE probe: find smart trainers / sensors / controllers, list their services, sample live data.

Usage:  tools\.venv\Scripts\python.exe tools\ble_probe.py [--seconds 10] [--sample 15] [--controller]
Read-only except for enabling notifications and the OpenBikeControl app-information
write; sends no trainer resistance commands.
"""
import argparse
import asyncio
import struct

from bleak import BleakClient, BleakScanner

FTMS = "00001826-0000-1000-8000-00805f9b34fb"
CPS = "00001818-0000-1000-8000-00805f9b34fb"
CSC = "00001816-0000-1000-8000-00805f9b34fb"
HRS = "0000180d-0000-1000-8000-00805f9b34fb"
HEADWIND_SVC = "a026ee0c-0a7d-4ab3-97fa-f1500f9feb8b"
OPENBIKE_SVC = "d273f680-d548-419d-b9d1-fa0472345229"
KNOWN = {
    FTMS: "FTMS",
    CPS: "Cycling Power",
    CSC: "Cycling Speed/Cadence",
    HRS: "Heart Rate",
    HEADWIND_SVC: "Wahoo Headwind",
    OPENBIKE_SVC: "OpenBikeControl",
}

CP_MEASUREMENT = "00002a63-0000-1000-8000-00805f9b34fb"
CP_FEATURE = "00002a65-0000-1000-8000-00805f9b34fb"
FTMS_FEATURE = "00002acc-0000-1000-8000-00805f9b34fb"
FTMS_BIKE_DATA = "00002ad2-0000-1000-8000-00805f9b34fb"
WAHOO_CONTROL = "a026e005-0a7d-4ab3-97fa-f1500f9feb8b"
HEADWIND_CONTROL = "a026e038-0a7d-4ab3-97fa-f1500f9feb8b"
OPENBIKE_BUTTON_STATE = "d273f681-d548-419d-b9d1-fa0472345229"
OPENBIKE_APP_INFO = "d273f683-d548-419d-b9d1-fa0472345229"


def parse_power(data: bytearray) -> str:
    flags = struct.unpack_from("<H", data, 0)[0]
    power = struct.unpack_from("<h", data, 2)[0]
    out = f"power={power} W"
    off = 4
    if flags & 0x01:
        off += 1  # pedal power balance
    if flags & 0x04:
        off += 2  # accumulated torque
    if flags & 0x10:
        revs, t = struct.unpack_from("<IH", data, off)
        out += f" wheel_revs={revs} t={t}"
        off += 6
    if flags & 0x20:
        crevs, ct = struct.unpack_from("<HH", data, off)
        out += f" crank_revs={crevs} t={ct}"
    return out


OPENBIKE_BUTTONS = {
    0x01: "Shift Up", 0x02: "Shift Down", 0x03: "Gear Set",
    0x10: "Up", 0x11: "Down", 0x12: "Left", 0x13: "Right",
    0x14: "Confirm", 0x15: "Back", 0x16: "Menu", 0x17: "Home",
    0x18: "Steer Left", 0x19: "Steer Right", 0x1A: "Brake",
    0x30: "Increase Difficulty", 0x31: "Decrease Difficulty",
    0x32: "Skip Interval", 0x33: "Pause", 0x34: "Resume", 0x35: "Lap",
    0x40: "Camera View", 0x44: "HUD Toggle", 0x45: "Map Toggle",
}


def encode_openbike_app_info(app_id: str = "ble-probe", app_version: str = "1") -> bytes:
    ids = [0x01, 0x02, 0x03, 0x10, 0x11, 0x12, 0x13, 0x14, 0x15, 0x16, 0x40]
    aid = app_id.encode()[:32]
    ver = app_version.encode()[:32]
    return bytes([0x04, 0x01, len(aid)]) + aid + bytes([len(ver)]) + ver + bytes([len(ids), *ids])


def parse_openbike_button_state(data: bytearray) -> str:
    if not data or data[0] != 0x01:
        return f"raw={bytes(data).hex()}"
    parts = []
    for i in range(1, len(data) - 1, 2):
        button_id, state = data[i], data[i + 1]
        name = OPENBIKE_BUTTONS.get(button_id, f"0x{button_id:02x}")
        parts.append(f"{name}={state}")
    return ", ".join(parts) if parts else f"raw={bytes(data).hex()}"


async def probe_controller(dev, name: str, sample_seconds: float) -> None:
    print(f"\nConnecting to OpenBikeControl controller {name} ({dev.address}) ...")
    async with BleakClient(dev) as client:
        buttons = client.services.get_characteristic(OPENBIKE_BUTTON_STATE)
        app_info = client.services.get_characteristic(OPENBIKE_APP_INFO)
        if buttons is None:
            print("Missing OpenBikeControl button-state characteristic.")
            return
        await client.start_notify(buttons, lambda _c, d: print("  " + parse_openbike_button_state(d)))
        if app_info is not None:
            info = encode_openbike_app_info()
            for i in range(0, len(info), 20):
                await client.write_gatt_char(app_info, info[i:i + 20], response=False)
            print("Sent app information.")
        else:
            print("Missing OpenBikeControl app-information characteristic.")
        print(f"Sampling controller buttons for {sample_seconds:.0f} s - press buttons ...")
        await asyncio.sleep(sample_seconds)
        await client.stop_notify(buttons)


async def probe_fan(dev, name: str, sample_seconds: float) -> None:
    print(f"\nConnecting to fan {name} ({dev.address}) ...")
    async with BleakClient(dev) as client:
        print("Services:")
        for svc in client.services:
            label = KNOWN.get(svc.uuid.lower(), svc.description)
            print(f"  [{svc.uuid}] {label}")
            for ch in svc.characteristics:
                extra = "  <-- Wahoo Headwind control/status" if ch.uuid.lower() == HEADWIND_CONTROL else ""
                print(f"      {ch.uuid}  {','.join(ch.properties)}  {ch.description}{extra}")
        ctrl = client.services.get_characteristic(HEADWIND_CONTROL)
        if ctrl is None:
            print("Missing Wahoo Headwind control characteristic (a026e038).")
            return
        if "read" in ctrl.properties:
            try:
                val = await client.read_gatt_char(ctrl)
                print(f"Initial status read: {val.hex()}")
            except Exception as exc:
                print(f"Initial read failed: {exc}")
        if "notify" in ctrl.properties or "indicate" in ctrl.properties:
            await client.start_notify(ctrl, lambda _c, d: print(f"  [status] raw={d.hex()} bytes={list(d)}"))
            print(f"Sampling Headwind notifications for {sample_seconds:.0f} s (press physical buttons to observe) ...")
            await asyncio.sleep(sample_seconds)
            await client.stop_notify(ctrl)


async def main(scan_seconds: float, sample_seconds: float, probe_controller_mode: bool, probe_fan_mode: bool) -> None:
    print(f"Scanning {scan_seconds:.0f} s ... (pedal or press a controller button to wake)")
    found = await BleakScanner.discover(timeout=scan_seconds, return_adv=True)
    candidates = []
    controllers = []
    fans = []
    for dev, adv in found.values():
        uuids = [u.lower() for u in adv.service_uuids]
        tags = [KNOWN[u] for u in uuids if u in KNOWN]
        name = adv.local_name or dev.name or ""
        lname = name.lower()
        is_fan = "Wahoo Headwind" in tags or "headwind" in lname
        is_controller = "OpenBikeControl" in tags
        has_trainer = (not is_fan) and (not is_controller) and ("FTMS" in tags or "Cycling Power" in tags or any(k in lname for k in ("kickr", "wahoo", "zwift hub", "victory")))
        if is_fan and "Wahoo Headwind" not in tags:
            tags.append("Wahoo Headwind")
        if is_controller:
            tags.append("Controller")
        if tags or has_trainer:
            print(f"  {dev.address}  {name!r:24} rssi={adv.rssi}  services={tags}")
            if is_fan:
                fans.append((dev, name, tags))
            elif is_controller:
                controllers.append((dev, name, tags))
            else:
                candidates.append((dev, name, tags))

    if probe_fan_mode:
        if not fans:
            print("No Wahoo Headwind fan found.")
            return
        dev, name, _ = fans[0]
        await probe_fan(dev, name, sample_seconds)
        return

    if probe_controller_mode:
        if not controllers:
            print("No OpenBikeControl controller or bridge found.")
            return
        dev, name, _ = controllers[0]
        await probe_controller(dev, name, sample_seconds)
        return

    if not candidates:
        print("No trainer / sensor found.")
        return

    trainer = next((c for c in candidates if "kickr" in c[1].lower() or "zwift hub" in c[1].lower()), None) or \
        next((c for c in candidates if "FTMS" in c[2] or "Cycling Power" in c[2]), None)
    if trainer is None:
        return
    dev, name, _ = trainer
    print(f"\nConnecting to {name} ({dev.address}) ...")
    async with BleakClient(dev) as client:
        print("Services:")
        for svc in client.services:
            label = KNOWN.get(svc.uuid.lower(), svc.description)
            print(f"  [{svc.uuid}] {label}")
            for ch in svc.characteristics:
                u = ch.uuid.lower()
                extra = ""
                if u == WAHOO_CONTROL:
                    extra = "  <-- Wahoo legacy control"
                print(f"      {ch.uuid}  {','.join(ch.properties)}  {ch.description}{extra}")

        for uuid, label in ((FTMS_FEATURE, "FTMS feature"), (CP_FEATURE, "CP feature")):
            ch = client.services.get_characteristic(uuid)
            if ch is not None:
                val = await client.read_gatt_char(ch)
                print(f"{label}: {val.hex()}")

        ch = client.services.get_characteristic(CP_MEASUREMENT)
        if ch is not None:
            print(f"\nSampling power for {sample_seconds:.0f} s - please pedal ...")
            await client.start_notify(ch, lambda _c, d: print("  " + parse_power(d)))
            await asyncio.sleep(sample_seconds)
            await client.stop_notify(ch)
        ch = client.services.get_characteristic(FTMS_BIKE_DATA)
        if ch is not None:
            print("\nFTMS Indoor Bike Data present (raw, 5 s):")
            await client.start_notify(ch, lambda _c, d: print("  " + d.hex()))
            await asyncio.sleep(5)
            await client.stop_notify(ch)


if __name__ == "__main__":
    ap = argparse.ArgumentParser()
    ap.add_argument("--seconds", type=float, default=10)
    ap.add_argument("--sample", type=float, default=15)
    ap.add_argument("--controller", action="store_true", help="Connect to an OpenBikeControl controller or bridge and print live button presses")
    ap.add_argument("--fan", action="store_true", help="Connect to a Wahoo Headwind fan and print characteristics and status notifications")
    a = ap.parse_args()
    asyncio.run(main(a.seconds, a.sample, a.controller, a.fan))

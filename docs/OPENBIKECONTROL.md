<!-- Copyright (c) 2026 Indora GbR and the Indora contributors -->
<!-- SPDX-License-Identifier: AGPL-3.0-or-later -->

# OpenBikeControl Controllers & Bridges

Indora supports the [OpenBikeControl](https://openbikecontrol.org/)
protocol over Bluetooth LE. Instead of pairing proprietary handlebar
controllers directly, Indora connects to an OpenBikeControl controller or
to a bridge such as [BikeControl](https://bikecontrol.app/) that translates
Zwift Click, Zwift Ride, Zwift Play, Di2, AXS and other inputs into the open
protocol.

The bridge owns the controller pairing and firmware quirks; Indora only
subscribes to button-state notifications and tells the bridge which actions the
game supports.

## Pairing

You need a computer or phone that can advertise as a Bluetooth LE peripheral
for the bridge, and Indora on a PC with Bluetooth LE.

1. **Pair your controller in the bridge.** Install BikeControl on a phone or a
   second computer and pair your Zwift Click, Zwift Ride, Zwift Play or other
   supported controller there. Complete any onboarding or firmware prompts the
   bridge shows.
2. **Start the OpenBikeControl bridge.** In BikeControl choose an
   **OpenBikeControl Compatible** trainer app and enable **Connect using
   Bluetooth**. The bridge advertises itself under a name such as
   `BikeControl` with the OpenBikeControl service UUID
   `d273f680-d548-419d-b9d1-fa0472345229`. Keep the bridge running while you
   ride.
3. **Start Indora and let it scan.** Indora looks for trainers and
   controllers automatically. Open **Devices** from the navigation bar (or the
   pause menu) if you want to watch the search.
4. **Connect the bridge.** The bridge appears under **Shifters**. Indora
   connects to the first one it finds and remembers it for later sessions; use
   **Connect** on the Devices page if you have several devices nearby.
5. **Check the handshake.** On connect Indora subscribes to Button State
   notifications and sends its App Information (`indora`, version and
   supported buttons). BikeControl should show the connected app ID
   `indora`. The Devices page shows the bridge as connected and virtual
   shifting switches on by itself.

No pairing code or account is needed in Indora. The bridge keeps the
physical controller pairing; Indora only sees the normalized button
events.

## Riding

Once the bridge is connected:

- **Shift Up / Shift Down** change the virtual gear in slope mode. Use
  **Settings → Swap shift buttons** if you want to invert the two directions.
- **Gear Set** selects a gear directly when the controller or bridge sends an
  analog gear position, clamped to your bike's configured gear range.
- **Navigation buttons** move through Indora's menus.
- **Camera View**, **Menu** and **Back** control the camera and pause menu as
  labelled.

Supported OpenBikeControl button IDs:

| Button ID | Action | In Indora |
|---|---|---|
| `0x01` | Shift Up | Virtual gear +1 (or inverted when swapped) |
| `0x02` | Shift Down | Virtual gear −1 (or inverted when swapped) |
| `0x03` | Gear Set | Direct virtual gear selection (analog value) |
| `0x10` / `0x11` | Up / Down | Menu navigation |
| `0x12` / `0x13` | Left / Right | Menu navigation |
| `0x14` | Select / Confirm | Menu confirm |
| `0x15` | Back / Cancel | Menu back |
| `0x16` | Menu | Open pause menu while riding |
| `0x40` | Camera View | Cycle camera while riding |

Buttons that the bridge does not map are ignored, and the bridge can send more
than one action in a single notification.

## How the connection works

- **Transport:** OpenBikeControl over Bluetooth LE (the mDNS/TCP transport is
  not implemented).
- **GATT service:** `d273f680-d548-419d-b9d1-fa0472345229`.
- **Button State (notify):** `d273f681-d548-419d-b9d1-fa0472345229`, parsed as
  `[0x01, button_id, state, ...]`; presses emit on the transition to pressed,
  and Gear Set accepts analog values `0x02..0xFF` (gear position + 1).
- **App Information (write):**
  `d273f683-d548-419d-b9d1-fa0472345229`, sent as `0x04` after subscribing,
  split into 20-byte BLE chunks when needed.
- **Game interface:** button events arrive through the existing shifter
  signal (`TrainerLink.shifter_*`), so no separate pairing UI is required.

Indora does not connect to proprietary controllers such as Zwift Click,
Zwift Ride or Zwift Play, and does not speak their protocols. Use a bridge to
bring them into Indora through OpenBikeControl. Virtual shifting uses the
game's own gears, applied as an offset on the grade sent to the trainer, so it
works with any trainer the game can control.

## Troubleshooting

- **The bridge does not appear in Devices:** make sure BikeControl is
  advertising in OpenBikeControl Bluetooth mode, is not already connected to
  another trainer app, and is on the same Bluetooth adapter as Indora.
  Press **Search again** on the Devices page.
- **Connected but no button presses:** check that BikeControl shows
  `indora` as the connected app, that the physical controller has a
  button mapping assigned, and that the controller is awake. The first press
  may be needed to wake some controllers.
- **The bridge was remembered but is missing:** Indora keeps scanning for
  remembered controllers and reconnects when the bridge is advertising again.
- **A Zwift Click does not show up by itself:** that is expected; pair it in the
  bridge instead.
- **Bluetooth diagnostics:** start Indora with `INDORA_BLE_DEBUG=1` to log
  OpenBikeControl button-state notifications, or run
  `python tools/ble_probe.py --controller` to test the bridge separately.

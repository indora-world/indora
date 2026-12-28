<!-- Copyright (c) 2026 Indora GbR and the Indora contributors -->
<!-- SPDX-License-Identifier: AGPL-3.0-or-later -->

# Local phone companion (PWA)

Indora can host a strictly local, opt-in Progressive Web App (PWA) on your
home Wi-Fi so any smartphone mounted on your handlebars acts as a live bike
computer and ride/workout/media/smart-home/meeting remote controller — with zero
cloud relay and no app-store install.

- **Off by default:** `Settings.companion_enabled` defaults to `false`. Zero
  listening sockets open until the player enables it under **Settings → Companion**.

## Architecture

- `game/scripts/net/companion_snapshot.gd` (`CompanionSnapshot`): canonical
  read-only ride/workout/route/media/smart-home/meeting snapshot builder.
  Never includes API tokens, URLs, or passwords.
- `game/scripts/net/companion_server.gd` (`CompanionServer`): single-port
  (`Settings.companion_port`, default `7380`) non-blocking HTTP + RFC 6455
  WebSocket server built on Godot's `TCPServer` and `StreamPeerTCP`.
- `game/scripts/ui/qr_code.gd` (`QrCode`): zero-dependency pure-GDScript QR code
  encoder (ISO/IEC 18004 Byte mode, Error Correction Level M, versions 1–6).
- `game/scripts/ui/companion_pair_modal.gd` (`CompanionPairModal`): overlay modal
  accessible mid-ride from `PauseScreen`.
- `game/companion/`: static PWA bundle (`index.html`, `style.css`, `app.js`,
  `manifest.webmanifest`, `sw.js`, `icon.svg`), packed into exported builds via
  `game/export_presets.cfg`.

## Security & Privacy Model

1. **Private-LAN source filter:** Every accepted TCP peer is checked against
   `CompanionServer.is_private_ip()` (`127.0.0.0/8`, `10.0.0.0/8`,
   `172.16.0.0/12`, `192.168.0.0/16`, `169.254.0.0/16`, `::1`, `fc00::/7`,
   `fe80::/10`, plus `::ffff:` IPv4-mapped forms) and dropped before HTTP parsing
   if outside private LAN ranges.
2. **Ephemeral credentials:** Each start or PIN regeneration creates a fresh
   in-memory 6-digit PIN and a 128-bit hex QR bootstrap token (`Crypto`). Nothing
   is written to `user://settings.cfg` or logs.
3. **URL fragment bootstrap:** The QR code encodes `http://<lan-ip>:<port>/#t=<qr_token>`.
   The fragment `#t=` is never sent in HTTP requests; `app.js` strips it via
   `history.replaceState` immediately and exchanges it via `POST /api/pair` for a
   128-bit session token stored in `sessionStorage`.
4. **Constant-time verification & brute-force rate limit:** PIN and token checks
   use constant-time byte comparison. `POST /api/pair` enforces a 5-attempt / 60 s
   limit (`HTTP 429`).
5. **Immediate revocation:** Clicking **New PIN / Disconnect all** or turning
   Companion off closes every active WebSocket with close code `4401` and
   invalidates all previously issued session tokens.
6. **Zero sensitive logging:** PINs, session tokens, chat messages, rider names,
   and client IP addresses are never logged or persisted.
7. **Server-side credential isolation:** Media, Home Assistant, and Meeting remote
   commands are proxied inside `main.gd` (`dispatch_companion_command`); tokens
   and local service URLs never leave Indora.

## HTTP & WebSocket Protocol (Protocol v1)

| Endpoint | Auth | Description |
|---|---|---|
| `GET /`, `/index.html`, `/style.css`, `/app.js`, `/manifest.webmanifest`, `/sw.js`, `/icon.svg` | None | Allowlisted static PWA bundle from `res://companion/` |
| `GET /api/info` | None | `{ "name": "Indora", "lang": "en"\|"de", "units": "metric"\|"imperial", "protocol": 1 }` |
| `POST /api/pair` | None (rate-limited) | Body `{ "pin": "123456" }` or `{ "qr_token": "<32hex>" }` → `200 { "token": "<32hex>" }`, `401`, or `429` |
| `GET /api/route` | `Bearer <token>` or `?token=` | Active route geometry: `{ version, id, name, length_m, climb_m, plan, profile, profile_step_m, segments }` |
| `GET /ws` | `Bearer <token>` or `?token=` | RFC 6455 WebSocket upgrade (`101 Switching Protocols`) on the same port |

### WebSocket Messages (JSON text frames)

- **Server → Client (4 Hz while connected):**
  `{ "t": "telemetry", "data": <CompanionSnapshot> }`
  A phone that has not read the last one yet gets the next one instead. After ten
  seconds without taking anything it is disconnected; the page connects again by itself.
- **Server → Client (on route / map change):**
  `{ "t": "route_changed", "version": <int>, "route_id": <string> }`
- **Client → Server (remote action):**
  `{ "t": "cmd", "cmd": "<name>", "args": { ... } }`
- **Server → Client (command acknowledgement):**
  `{ "t": "ack", "cmd": "<name>", "ok": <bool> }`

Supported `cmd` values:
- Core ride controls: `shift_up`, `shift_down`, `camera_cycle`, `toggle_pause`, `workout_skip`
- Workout controls: `workout_pause`, `workout_resume`, `workout_bias_up`, `workout_bias_down`
- Music controls: `media_toggle`, `media_next`, `media_prev`, `media_volume` (`{ volume: 0..100 }`,
  only if the snapshot's `media` has a `volume`: players on Windows don't tell theirs)
- Smart home controls: `ha_toggle`, `ha_trigger` (`{ entity_id: "automation.*" }`)
- Meeting controls: `meet_toggle_mute`, `screenshare_toggle`
- Online chat (only when an online ride is active): `chat_send` (`{ text: "..." }`, capped at 200 chars)

## HTTP Wake-Lock Caveat

Browsers restrict the Screen Wake Lock API (`navigator.wakeLock.request("screen")`)
to Secure Contexts (`https://` or `localhost`). Because the local LAN companion is
served over plain `http://<lan-ip>:<port>` without requiring users to install a
custom self-signed CA certificate on their phones, mobile browsers typically deny
Wake Lock. The PWA guards `navigator.wakeLock` safely in `try/catch` and shows a
subtle localized banner advising riders to increase their phone's screen
auto-lock timeout for long rides.

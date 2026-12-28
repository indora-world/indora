<!-- Copyright (c) 2026 Indora GbR and the Indora contributors -->
<!-- SPDX-License-Identifier: AGPL-3.0-or-later -->

# Online protocol

Protocol version **1** (`PROTOCOL` in `server/src/protocol.rs` and
`RealtimeClient.PROTOCOL` in the game). Change it with every incompatible
change; the server answers joins from other versions with `426 protocol`.
Operations and security: [SERVER.md](SERVER.md).

## HTTP API

JSON in and out, UTF-8, request bodies at most 16 KiB; unknown fields are
refused. Authenticated calls send `Authorization: Bearer <access token>`.
Responses that carry tokens have `Cache-Control: no-store`.

| Method and path | Body | Answer |
|---|---|---|
| `GET /v1/info` | | `{protocol, maps: {id: version}, tick_hz, source, online: {riders, maps: {id: riders}}}` |
| `POST /v1/auth/device` | `{device_id, secret, name?}` | Session (below). `name` is needed when the device is new: it creates the account |
| `POST /v1/auth/refresh` | `{refresh_token}` | Session with a new refresh token; the old one is spent |
| `POST /v1/auth/logout` | `{refresh_token}` | `204`; revokes that sign-in |
| `GET /v1/me` | | Account |
| `PATCH /v1/me` | `{name?, kit?, figure?}` | Account |
| `DELETE /v1/me` | | `204`; the account, its devices and sign-ins are deleted |
| `POST /v1/rides/join` | `{map, map_version, protocol, group?, weight_kg?}` | Join (below) |

`online` counts the riders on all realtime nodes, as of their last heartbeat
(at most 2 s old); `maps` lists only maps with riders. Only API nodes include
it. The game shows it in Settings → Online, on the home screen and in the ride
setup. It holds numbers only: who rides is visible only inside a ride.

`/internal/v1/heartbeat` and `/internal/v1/key` are node-to-node calls with the
service token; they exist only on an API node that has one.

- **device_id**: `gh-` and 36 hex characters, made by the game.
  **secret**: 32 random bytes, base64url without padding.
- **Session**: `{access_token, expires_in, refresh_token, account}`; the
  access token lasts 15 minutes, the refresh token 30 days.
- **Account**: `{id, name, kit, figure, created_at, last_seen_at}`. Names: 3–24
  characters, letters, digits, space and `-_.'`, at least two letters or
  digits. `kit` 0–15, `figure` 0–15 (0 male, 1 female).
  Everything the server stores about a rider is in here. `PATCH /v1/me` also
  takes the `weight_kg` older games send, and drops it. An account without a
  sign-in for 12 months is deleted.
- **weight_kg**: 30–200, for the plausibility checks of this ride (75 when
  missing). It travels in the ticket and is only kept in memory.
- **group**: missing = a public room on the map; `"new"` = a new group ride
  (the answer has its `code`); otherwise a group code (6 characters, case does
  not matter).
- **Join**: `{ws_url, ticket, room, map, code, tick_hz, expires_in}`. The
  ticket is valid for 60 seconds, once, on that node only.

### Errors

Every error is `{"error": "<code>"}` with a matching status, sometimes with
more fields.

| Status | Codes |
|---|---|
| 400 | `bad_request` (the body is not valid JSON or has unknown fields); `device_id`, `secret`, `name`, `kit`, `figure`, `weight_kg`, `map`, `group`, `refresh_token` (that field is invalid) |
| 401 | `no_token`, `bad_token` (missing, expired or wrong), `auth_failed` (device secret), `token_reused` (refresh token used twice: every token of that sign-in is revoked), `no_account` |
| 404 | `no_account`, `unknown_group`, `not_found` (this node has no API role) |
| 409 | `map_version` (the client's roads differ from the server's), `group_map` (+ `map`: the group rides elsewhere), `group_full`, `retry` |
| 413 | `too_large` (body over 16 KiB) |
| 415 | `content_type` (not `application/json`) |
| 426 | `protocol` (+ `protocol`: the server's version) |
| 429 | `rate_limited`: sign-ins per address, new accounts overall, joins per account, new group rides per account (3, then one per 5 minutes) |
| 503 | `no_capacity` (no realtime node available) |

The game retries transient failures (network, 429, 5xx) with back-off; the
others are shown to the player.

## Realtime connection

`GET <ws_url>` as a WebSocket upgrade with `Authorization: Bearer <ticket>`
(a header, so tickets do not end up in proxy logs). Refusals come as HTTP
answers before the upgrade:

| Status | Code | Meaning |
|---|---|---|
| 401 | `no_ticket`, `bad_ticket`, `ticket_used` | Join again for a new ticket |
| 421 | `wrong_node` | The ticket is for another node |
| 409 | `room_full` | Join again |
| 503 | `busy` | The node is at its connection limit |
| 404 | | This node has no realtime role |

One connection per account: a new connection closes the older one (`notice:
replaced`, close 1000). Messages are at most 4 KiB. The server pings every
10 seconds and closes a connection that is silent for 20.

### Client → server

**State** (binary, 15 bytes, little-endian), 5 times a second while riding:

| Offset | Type | Field |
|---|---|---|
| 0 | u8 | kind = 1 |
| 1 | u16 | sequence number (wraps) |
| 3 | 12 bytes | rider state (below) |

**Rider state** (12 bytes):

| Offset | Type | Field |
|---|---|---|
| 0 | u8 | route index (order of `Route.all()` on the map) |
| 1 | f32 | distance along the lap, metres (0 – 1 000 000) |
| 5 | i8 | lane: decimetres right of the centre line (±60) |
| 6 | u16 | speed, cm/s (≤ 40 m/s); while paused or waiting the speed the rider goes on with, others show them standing |
| 8 | u16 | power, W (≤ 3000) |
| 10 | u8 | cadence, rpm (≤ 220): how fast the legs turn, estimated while the trainer sends no believable value |
| 11 | u8 | flags: 1 paused, 2 waiting at the start, 4 standing; 128 unverified (set by the server only) |

Test vector (both test suites check it): `014d000300509a4410db03f5005b04` is
seq 77, route 3, distance 1234.5 m, lane 1.6 m, speed 9.87 m/s, 245 W, 91 rpm,
standing.

**Chat** (text): `{"t": "chat", "text": "..."}`, 1–200 characters after
cleaning.

Out-of-range values, wrong lengths and unknown messages count as strikes;
more than 20 close the connection. Beyond 30 messages per second (bursts of
60) messages are dropped; beyond one chat line every 2 seconds (bursts of 3)
the client gets `notice: rate_limited`.

### Server → client

**Snapshot** (binary), every tick (5 Hz):

| Offset | Type | Field |
|---|---|---|
| 0 | u8 | kind = 2 |
| 1 | u32 | tick |
| 5 | u32 | server time, ms (wraps; for interpolation and clock offset) |
| 9 | u8 | entry count n (≤ 255) |
| 10 | n × 14 bytes | rider id (u16) + rider state (12 bytes) |

A snapshot holds the 48 riders nearest to the receiver on every tick and every
other rider about once a second (`id % tick_hz == tick % tick_hz`), never the
receiver itself. Riders who sent nothing for 10 seconds are left out.

**Control messages** (text, JSON, field `t` is the type):

| `t` | Fields | When |
|---|---|---|
| `welcome` | `id` (yours), `room`, `map`, `code?`, `tick_hz`, `server_ms`, `riders: [{id, name, kit, figure}]` | First message |
| `roster` | `joined: [{id, name, kit, figure}]`, `left: [id]` | At most once per tick. Apply `left` first; `joined` entries are upserts and may repeat riders from the welcome or include yourself |
| `chat` | `id`, `name`, `text` | A chat line in the room (also your own) |
| `notice` | `code`: `rate_limited`, `unverified`, `replaced`, `shutdown` | Information; `replaced` and `shutdown` are followed by a close |

### Close codes

| Code | Reason | Client reaction |
|---|---|---|
| 1000 | `replaced` | Another connection of the account took over: do not reconnect |
| 1001 | `server shutdown` | Reconnect with back-off |
| 1008 | `removed` | Removed from the room (too slow, duplicate): reconnect with back-off |
| 1011 | `room closed` | Reconnect with back-off |

## Maps

`server/data/maps/<map>.json`, written by `game/tools/export_online_maps.gd`:

```json
{"format": 1, "map": "valley", "version": "124b85106b63862b", "step": 20,
 "routes": [{"id": "lake", "length_cm": 544000, "points": [[x, y, z], ...]}]}
```

Points are every `step` metres along the lap, in decimetres (integers);
`ceil(length / step)` of them, the lap closing back to the first. `version` is
the first 16 hex characters of the SHA-256 of the JSON of `{format, map, step,
routes}` with sorted keys; the game computes the same value from its own
routes (`OnlineMaps.version_of`).

## Changing the protocol

1. Bump `PROTOCOL` on both sides.
2. Update this page, the golden vector in `protocol.rs` and
   `tests/test_online.gd`.
3. Deploy the server first: old clients get `426 protocol` and a message to
   update.

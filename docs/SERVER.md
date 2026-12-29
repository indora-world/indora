<!-- Copyright (c) 2026 Indora GbR and the Indora contributors -->
<!-- SPDX-License-Identifier: AGPL-3.0-or-later -->

# Online server

`server/` is the game's own online backend, written in Rust: accounts, room
assignment, and the realtime rooms where riders see each other, draft and
chat. One binary runs everything on a single machine, and the same binary
scales out to separate API and realtime nodes. ROADMAP.md explains why this
replaced the earlier Nakama plan. The wire format is described in
[PROTOCOL.md](PROTOCOL.md).

## Overview

```
 game ──HTTPS──► API node ──── SQLite (accounts, devices, refresh tokens)
   │              │  ▲   room directory (in memory)
   │              │  └── heartbeats every 2 s, public key ── realtime node(s)
   │              ▼                                               ▲
   │        join: node + room + ticket (60 s, single use)         │
   └──────────────────────── WSS, ticket ──────────────────────────┘
                     rider state 5 Hz ▲ ▼ snapshots 5 Hz, roster, chat
```

1. **Sign-in**: the game creates a device id and a 32-byte secret on first
   use, for every server its own (`user://online.cfg`). `POST /v1/auth/device`
   returns a 15-minute access token and a 30-day refresh token. There is no
   e-mail address and no password.
2. **Join**: `POST /v1/rides/join` with map, map version and protocol. The API
   picks a room (public, a new group, or a group code) on the least loaded
   realtime node and signs a ticket for that node and room.
3. **Ride**: the game opens the node's WebSocket with the ticket, sends its
   state 5 times a second and receives snapshots of the riders around it.
   Remote riders are drawn 250 ms in the past and interpolated.

The server checks every state message against a port of the game's physics
(power, weight, grade, drafting). Riders who go faster than their power allows
or jump along the road are marked unverified; others see their name tag tinted.

## Code layout (`server/src/`)

| Module | Responsibility |
|---|---|
| `main.rs` | Process entry: logging, configuration, Ctrl+C / SIGTERM, `healthcheck` subcommand |
| `lib.rs` | `start()` / `Server::stop()`; background tasks (heartbeat, housekeeping, token purge) |
| `config.rs` | `INDORA_*` environment variables and their checks |
| `api.rs` | HTTP routes, errors, rate limits, client IPs behind a proxy, the WebSocket upgrade |
| `auth.rs` | Ed25519 JWS tokens (access, realtime ticket), device secrets, refresh-token hashing, key file |
| `db.rs` + `migrations/` | SQLite (WAL) through sqlx: accounts, devices, refresh-token families, open group rides. Never edit a migration that has been released, not even a comment: every database stores its checksum, and the server refuses to start when it differs. Add a new file instead |
| `directory.rs` | Realtime nodes, their rooms, group codes; room assignment |
| `realtime/mod.rs` | Connections: ticket check, one connection per account, reader / writer tasks, limits |
| `realtime/room.rs` | One task per room: joins, state, interest management, snapshots, roster, chat |
| `protocol.rs` | Binary rider state and snapshots, JSON control messages (`PROTOCOL = 1`) |
| `validate.rs` | Plausibility checks (physics model, teleports, W/kg windows) |
| `world.rs` | Route geometry exported from the game (`data/maps/*.json`), positions along a route |
| `ratelimit.rs`, `text.rs`, `metrics.rs` | Token buckets, name and chat cleaning, Prometheus counters |

Tests: unit tests in every module, `tests/e2e.rs` (real servers on free ports,
real WebSocket clients, including a three-node cluster), and
`game/tests/test_online.gd` (the game's own client code against a running
server, started by `test.ps1`).

## Running it locally

```powershell
cd server
cargo run --release
```

The server listens on `127.0.0.1:7350` with the database and signing key in
`server/data/`. In the game, open Settings → Online, enter
`http://127.0.0.1:7350` and pick "With others" in the ride setup. Plain `http`
is accepted for this computer only; every other address must use `https`.

Riders to meet without a second PC:

```powershell
cargo run --release --example bots -- --url=http://127.0.0.1:7350 --map=valley --route=0 --bots=6 --from=40 --seconds=300
```

From the command line (test mode, nothing saved):
`godot --path game -- --online=http://127.0.0.1:7350 [--group=new|CODE]`.

## Configuration

Every setting is an environment variable; nothing is read from files besides
the maps, the database and the key.

| Variable | Default | Meaning |
|---|---|---|
| `INDORA_ROLE` | `all` | `all`, `api` or `realtime` |
| `INDORA_BIND` | `127.0.0.1:7350` | Listen address (`0.0.0.0:7350` in the container) |
| `INDORA_PUBLIC_URL` | `http://<bind>` | Address clients reach this node at; a path is kept (`https://host/rt1`). Must be `https` for clients on other computers |
| `INDORA_DATABASE` | `data/indora.db` | SQLite file; `:memory:` for tests |
| `INDORA_KEY_FILE` | `data/signing.key` | Ed25519 signing key, created on first start; `ephemeral` = a new key per start (tests) |
| `INDORA_WORLD_DIR` | `data/maps` | Exported route geometry |
| `INDORA_API_URL` | none | Realtime nodes: where the API node is (heartbeats, public key) |
| `INDORA_SERVICE_TOKEN` | none | Shared secret between nodes, at least 32 characters; required with `INDORA_API_URL` |
| `INDORA_NODE_ID` | random | Stable node name (logs, cluster) |
| `INDORA_TRUSTED_PROXIES` | none | Comma-separated proxy IPs whose `X-Forwarded-For` is trusted |
| `INDORA_METRICS_TOKEN` | none | Bearer token for `/metrics`; without it only loopback may read them |
| `INDORA_ROOM_CAPACITY` | `200` | Riders per room (2–1000) |
| `INDORA_TICK_HZ` | `5` | Snapshots per second (1–20) |
| `INDORA_MAX_CONNECTIONS` | `5000` | Realtime connections per node |
| `INDORA_LOG_FORMAT` | text | `json` for structured logs |
| `RUST_LOG` | `info` | Log filter, e.g. `info,tower_http=warn` |

## Deployment

`server/deploy/` holds a ready setup for one Linux machine with Docker:
Caddy in front (automatic TLS certificates, HTTP/2 and HTTP/3), one API node
and two realtime nodes reached through `https://<domain>/rt1` and `/rt2`.

```sh
cd server/deploy
cp .env.example .env        # domain, service token, metrics token
docker compose up -d --build
```

- The image is distroless, runs as a non-root user with a read-only root file
  system, no capabilities and a health check (`indora-server healthcheck`).
- Caddy answers `/internal/*` and `/metrics` with 404 from outside; scrape
  `/metrics` on the backend network with the metrics token.
- **Backups**: the only state is the `api-data` volume (database and signing
  key). Copy it while the API node is stopped, or use `sqlite3 .backup`.
- **Key rotation**: replace `signing.key` and restart the API node, then the
  realtime nodes (they fetch the public key at start). Access tokens and
  tickets signed with the old key stop working; clients refresh automatically,
  because refresh tokens are database entries, not signed tokens.
- **Without Docker**: `cargo build --release`, copy `indora-server` and
  `data/maps/` to the host, run it behind any TLS proxy that forwards
  WebSockets, with `INDORA_BIND`, `INDORA_PUBLIC_URL` and `INDORA_TRUSTED_PROXIES` set.

### Uberspace

On an Uberspace 8 account (shared hosting, Arch Linux) the server runs without
Docker: `server/deploy/uberspace.sh` uploads the sources, builds them with the
host's Rust, installs a systemd user service on `<port>` and
publishes it under a path of one of the account's domains through an
Uberspace web backend (which handles TLS and WebSockets):

```sh
bash server/deploy/uberspace.sh <user>@<user>.uber.space https://<domain>/indora 7350
```

The game presets `https://indora.world/server` (its routes are `/server/v1/...`; the
web site of the domain stays at `/`). For that address add the domain to the account first
(`uberspace web domain add indora.world`) and point its A and AAAA records at the account,
then deploy with `https://indora.world/server` as the URL.

Run it again to update. On the host everything lives in `~/indora`
(`env` with the settings and the metrics token, `data/` with the database and
signing key, both kept across deploys). Logs: `journalctl --user -u
indora -f`. The account has its own network namespace: the port is
reachable only by Uberspace's proxy, whose address the script sets as the
trusted proxy so rate limits see the players' addresses.

Shutdown (SIGTERM, Ctrl+C) stops accepting connections, tells riders
(`notice: shutdown`, close code 1001; the game reconnects with back-off) and
waits up to 10 seconds.

### Backups

[backup.sh](../server/deploy/backup.sh) takes a snapshot of the database, the signing key and
the `env` file with the settings, for a server that runs without Docker. It uses SQLite's backup
command, so the server keeps running. Run it every day, for example with a systemd timer or
cron, and before every update:

```sh
INDORA_HOME=~/indora server/deploy/backup.sh
```

It expects `data/` and `env` in that folder and writes to `snapshots/<UTC time>/` in it, readable
by the account only; `INDORA_BACKUP_DIR` names another place.

- **Retention:** 14 days, because the game deletes accounts (`INDORA_BACKUP_DAYS`). Leave the
  folder out of other backups of the machine, or they keep deleted accounts for longer. The
  privacy notice has to name how long backups are kept.
- **Not covered:** the snapshots are on the same machine; copy them somewhere else to survive its
  loss. The program and the maps are not copied: build them from the sources.

To restore, stop the server and replace the files (this disconnects riders):

```sh
cd ~/indora
s=snapshots/<one of them>
mkdir -m 700 replaced && mv data/indora.db* replaced/
cp $s/indora.db $s/signing.key data/
```

The old `indora.db-wal` and `-shm` files have to go with the old database, or SQLite would apply
them to the restored one. A lost `env` is restored the same way. Start the server, and delete
`replaced` once it is fine. To go back to an older server after an update that added a migration,
take the snapshot from before the update: the old program does not start with a migrated database.

## Security

| Area | Measure |
|---|---|
| Transport | TLS at the proxy (HSTS); the game refuses non-https servers other than localhost, and non-wss realtime URLs from them; node-to-node HTTPS uses rustls with post-quantum key exchange preferred |
| Accounts | Device secret (256 bits) stored as a domain-separated SHA-256 hash, compared in constant time; no passwords to leak or reuse |
| Tokens | Ed25519 signatures (own minimal JWS: fixed algorithm, `kid`, audience, expiry checked); access 15 min; realtime tickets 60 s, bound to node and room, single use (`jti` remembered until expiry) |
| Refresh | Random 256-bit tokens, stored hashed, rotated on every use; a reused token revokes its whole family (stolen-token detection) |
| Abuse | Sign-in 20/min per IPv4 address or IPv6 /64 and 120/min per IPv6 /48 (so rotating IPv6 addresses does not help), at most 300 new accounts per hour overall, joins 30/min per account, new group rides 3 then one per 5 minutes per account and 20 000 open group codes in all, per-connection message budget (30/s) and chat budget, room-wide chat limit, strikes close the connection; 16 KiB bodies, 4 KiB WebSocket messages, 10 s HTTP timeout, 20 s idle timeout, connection cap per node |
| Input | Names and chat cleaned of control and bidirectional characters, length-limited; binary messages fixed-size and range-checked; request bodies with unknown fields are refused; malformed realtime messages count as strikes |
| Cheating | Server-side plausibility checks; flags are visible to other riders and counted in metrics |
| Slow clients | Bounded queues; snapshots are "latest wins"; a client that cannot keep up with events is dropped instead of slowing its room |
| Internal endpoints | Only on an API node with a service token (404 elsewhere); the token is checked in constant time before the body is read; hidden by the proxy |
| Errors | Short JSON codes only (`{"error": "bad_request"}`), never parser messages or internals |
| Privacy | Stored: account and device id, display name, kit colour, rider figure, time of creation and last sign-in, device secret hash, refresh-token hashes; of an open group ride its code and map, not who rides in it. No e-mail, no IP addresses, no heart rate, no weight (it comes with each join and stays in memory). The proxy or host in front may keep an access log of its own: the privacy notice has to say what it holds and for how long. `DELETE /v1/me` removes the account and everything tied to it; accounts without a sign-in for 12 months go by themselves. Deleted rows are overwritten in the database file; snapshots (14 days) and other backups keep them until they expire. The game asks for consent before the first ride on a server. The privacy notice for riders is in [LEGAL.md](LEGAL.md) |
| Supply chain | `Cargo.lock` committed; `cargo deny` rules in `server/deny.toml` (advisories, licences, sources; run `cargo deny check` when dependencies change); no OpenSSL, no `ring` |

## Scaling

- **Realtime nodes are stateless** and scale horizontally: add a node with
  `INDORA_ROLE=realtime`, `INDORA_API_URL` and the service token, route a path or host
  name to it, and the directory starts using it within 2 seconds. A node that
  stops sending heartbeats is dropped after 15 s; group codes on it move to a
  new room on the next join.
- **The API node** holds SQLite and the directory, so there is one of it. Its
  work is small (sign-ins, joins, heartbeats). If it restarts, rooms keep
  running and the directory, including group codes, is rebuilt from the next
  heartbeats. With `INDORA_ROLE=all` a restart ends the rooms too. For that,
  the codes of its open group rides are kept in the database (every minute and
  when the server stops), and the riders of a group meet again in a new room.
  Several API nodes would need a shared database (Postgres) and a shared
  directory: the module boundaries (`db.rs`, `directory.rs`) are where that
  change goes.
- **Rooms** each run in their own task. Interest management sends every
  rider the 48 nearest riders on every tick and the rest about once a second,
  so the bandwidth per rider stays bounded in large rooms.

Load test (`cargo run --release --example bots`, bots and server in one
process on one Windows PC, over real WebSocket connections):

| Bots | Room size | Rooms | States / s | Riders per snapshot | Per bot down | Slowest room tick | Flags, drops |
|---|---|---|---|---|---|---|---|
| 1000 | 200 | 7 | 4.8 k | 69 | 4.7 kB/s | 0.9 ms | 0, 0 |
| 3000 | 200 | 19 | 13.5 k | 69 | 4.5 kB/s | 6.8 ms | 0, 0 |
| 1000 | 1000 | 2 | 4.8 k | 174 | 11.7 kB/s | 8.0 ms | 0, 0 |

The tick budget at 5 Hz is 200 ms. The bots ride with the same physics model
as the server's checks, so "0 flags" also shows that honest riders are not
flagged.

## Operations

| Endpoint | Use |
|---|---|
| `GET /healthz` | Process is up |
| `GET /readyz` | Ready for traffic (database reachable on the API node); 503 otherwise |
| `GET /metrics` | Prometheus text: sign-ins, joins, connections, rooms, riders, messages, rate limits, slow clients, plausibility flags, slowest tick (`indora_*`) |
| `GET /v1/info` | Protocol version, map versions, tick rate, address of the source code (public) |

Logs go to stderr (text or JSON). They name no rider: no account ids, names,
chat text, tokens or IP addresses.

## Maps

The server knows the routes as point lists exported from the game. After
changing roads or routes, re-export and commit `server/data/maps/*.json`:

```powershell
godot --headless --path game -s res://tools/export_online_maps.gd
```

Each map has a version (hash of its data). The game computes the same hash at
run time and sends it when joining; a client with other roads gets
`409 map_version` instead of riding where others see it off the road.
`tests/test_online.gd` fails while the exported files are out of date.

## Licence and source

The server is part of Indora and licensed under AGPL-3.0-or-later (see
[LICENSE](../LICENSE)). Operators who run a modified server and let users
interact with it over a network must offer those users the Corresponding Source
under AGPL section 13; linking to this repository or publishing the deployed
changes satisfies that requirement.

## Known limits

- One API node (SQLite). Fine for thousands of riders; more needs Postgres.
- No moderation tools yet: no reporting, muting or blocking, no word filter.
  The chat is limited and cleaned, but not moderated.
- Power is self-reported: the checks catch impossible speeds and jumps, not a
  rider who claims a believable but false power. Good enough for group rides,
  not for prize races.
- Docker image and compose setup are written but were not run yet (the live
  server runs without Docker).

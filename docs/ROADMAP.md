<!-- Copyright (c) 2026 Indora GbR and the Indora contributors -->
<!-- SPDX-License-Identifier: AGPL-3.0-or-later -->

# Roadmap

## Vision

An indoor cycling game that people choose for the ride itself: accurate
trainer control and serious training, in worlds that are a pleasure to ride
through, especially on dark winter evenings, alone and with friends.

## Pillars

1. **Training first**: accurate trainer control, structured workouts, plans,
   honest progress tracking.
2. **A world worth riding**: lighting-driven beauty, varied landscapes,
   wildlife, sound; warm in tone even on the cold maps.
3. **Ride together**: group rides, races, ghosts and leaderboards; computer
   riders keep the roads alive when few people are online.
4. **Original**: own worlds, art, names and UI. Nothing copied from other
   games; own names for training metrics.

## Decisions

| Topic | Decision |
|---|---|
| Platforms | Windows, Linux and Android; the Bluetooth layer stays portable |
| Engine and code | Godot 4 with GDScript; a Rust extension for Bluetooth, FIT and heavy terrain work |
| Online | An own Rust server (`server/`) that anyone can host: one binary on a home machine or a VPS, more realtime nodes when needed. It checks every rider against a port of the game's physics and starts in a second for tests |
| Art | Stylised realism, driven by light; fictional places only |
| Languages | German and English from the start; more through `strings.csv` |
| Licences | AGPL-3.0-or-later. No paid engine or middleware and no royalties; free assets (CC0, CC BY with credit) first |
| Performance | 60 fps at 1080p on a GTX 1660 / RTX 2060 class GPU on Medium; Ultra for fast PCs |
| Privacy | No analytics, no tracking; nobody needs an account to ride alone |

## Next steps

What is done and what is missing: [STATUS.md](STATUS.md). Proposed order:

1. **First release**: packages for Windows, Linux and Android, tried on more PCs,
   phones and trainers.
2. **Moderation**: mute, report and block riders from inside the game.
3. **Structure**: a registry for maps, a smaller `main.gd`, the Godot suites in CI.
4. **Friends and races**: friends, races, leaderboards.
5. **Training extras**: workout editor, workouts by heart rate, spin-down
   calibration, adaptive plans, uploads.
6. **World extras**: photo mode, more routes on the existing maps, more weather.

## Risks

- **Bluetooth on Windows** differs between adapters and drivers; a trainer
  accepts one controlling app only. Clear messages in the UI, `tools/ble_probe.py`
  for diagnosis, and the simulator for everything else.
- **Art cohesion** of free, generated and procedural assets. Shared shaders,
  palettes per map, review by screenshots at several hours.
- **Open-world performance** in Godot. Chunks, LODs, batching, GPU grass,
  presets, and the `--perf` measurement before merging visual work.
- **Self-reported power** in races. Plausibility checks on the server; for races,
  power-curve history and verified trainers later.
- **Abuse on public servers**: rate limits, text cleaning and rules with a contact
  for reports are in place; tools inside the game come next.
- **Scope creep**: every step must be playable before the next starts.

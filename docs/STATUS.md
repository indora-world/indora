<!-- Copyright (c) 2026 Indora GbR and the Indora contributors -->
<!-- SPDX-License-Identifier: AGPL-3.0-or-later -->

# Project status

Indora is complete enough to ride and train with every day, and it is in active
development. This page says what works, what is missing and where the code needs
work. Plans are in [ROADMAP.md](ROADMAP.md).

## What works

**Trainer and sensors**
- Smart trainers over Bluetooth LE with FTMS or Wahoo's own control service: slope
  simulation and ERG target power, with an automatic release when the cadence collapses.
- Heart rate straps, controllable fans, rowing machines (Rower Data), and
  [OpenBikeControl](OPENBIKECONTROL.md) controllers and bridges.
- Virtual gears, applied as an offset on the grade sent to the trainer.
- A simulator for the keyboard whenever no trainer is connected.

**Riding**
- Speed from power, weight, grade, rolling and air resistance; drafting; braking for
  tight bends.
- Three maps with 28 routes in both directions, seven of them trails, laps, timed
  segments, 17 secrets, traffic, walkers and wildlife.
- [Rowing and paddling](WATER.md) on a river, a buoy course and a lake per map.
- Time of day from golden hour to moonlit night, and optional weather with rain and wet roads.
- Pace partners at any W/kg and a ghost of your best lap.

**Training**
- 18 workouts, 5 plans, a ramp test, and import of `.zwo`, `.erg` and `.mrc` files.
  Every workout can be ridden shorter or longer; the page shows its steps in watts and minutes.
- Power and heart-rate zones, records, a power curve, fitness, fatigue and form, a weekly
  goal, 22 achievements. Every saved ride is also a FIT file.

**Together**
- Public rooms and group rides with a code on the game's [own server](SERVER.md), with
  drafting, name tags and chat. Accounts need no e-mail address and no password.
- Whoever has been in a group longest leads it. The route can be changed during the ride,
  and the others are asked whether they ride along.
- Plausibility checks of power and speed on the server.

**At the desk**
- An in-ride phone with the media controls of the operating system, Home Assistant
  automations and meetings; a [companion page](COMPANION.md) for a real phone on the same network.
- German and English, metric and imperial; mouse, keyboard, gamepad, shifters and touch.

**Platforms**
- Windows and Linux, and the whole game as an [Android app](ANDROID.md).
- Packages are built by the [release workflow](RELEASING.md): a Windows installer and
  portable archive, `.deb`, `.rpm`, `.pkg.tar.zst` and an AppImage.

## What is missing

- **Online**: muting single riders, reporting from inside the game and a word filter
  (reports go by e-mail, and the chat can be hidden); friends, races and leaderboards;
  more than one API node (needs Postgres and a shared directory).
- **Training**: a workout editor, workouts by heart rate, adaptive plans, spin-down
  calibration, separate speed and cadence sensors, uploads to training platforms.
- **App**: remapping controls, automatic updates, iOS; the macOS build is prepared but untested.
- **World**: wind that follows the weather, snow and thunder, a photo mode. Far trees
  still look like cards, the town's houses are simple boxes, and there is no global illumination.

## What needs a closer look

The automated tests never touch Bluetooth and draw nothing. After a change in these areas,
or on hardware like this, a report is welcome:

- Slope and ERG mode on trainers of different makes, and rowing machines.
- Graphics cards in the class of a GTX 1660 and integrated graphics of laptops
  (goal: 60 fps at 1080p on Medium for the former).
- FIT files in the common training platforms.
- The Docker image and the Compose setup of the server.

## Where the code needs work

Ordered by how much it slows down changes.

1. **Map registration is spread out.** A new map touches ten classes (list in
   [ARCHITECTURE.md](ARCHITECTURE.md#maps)). Proposal: one `MapDefinition` per map that
   owns its generator, routes, secrets, look and dressing node.
2. **`main.gd` is large**: app flow, the ride loop, lap and segment timing, cameras and
   the debug command line. Proposal: split it into `RideSession`, `CameraRig` and
   `DebugCli`, and keep `main.gd` as the app controller.
3. **Large world files**: `world_gen.gd`, `world_builder.gd`, `volcano_town_dress.gd` and
   `landmarks.gd`. Proposal: move the valley into `maps/valley_map.gd` like the others.
4. **Continuous integration is partial.** It runs the source check and the server's
   checks, but not the Godot suites, which need Godot and the native extension.
5. **Internal metric names**: `RideStats.summary()` uses short keys that differ from the
   names on screen.
6. **Hand-written test harness**: the suites are plain `SceneTree` scripts with a
   `check()` helper. A free framework (GUT or gdUnit4) would give reports per test.
7. **Every developer needs the Rust toolchain**, because maps are generated with the
   native extension. A prebuilt library would lower the barrier for artists.

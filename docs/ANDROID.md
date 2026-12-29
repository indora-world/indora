<!-- Copyright (c) 2026 Indora GbR and the Indora contributors -->
<!-- SPDX-License-Identifier: AGPL-3.0-or-later -->

# Indora on Android

The Android app is the same game: one Godot project and the same Rust library as on the PC.
What differs on a phone is in a few places:

| Where | What |
| --- | --- |
| `game/scripts/core/mobile.gd` | Menu scale, finger-sized controls, safe area, file picker |
| `game/scripts/ui/touch_controls.gd` | The ride's buttons, sending the same input actions as keys |
| `packaging/android/` | Build script and the Java plugin that starts Bluetooth |
| `native/src/android.rs` | The Rust side of that plugin |

## What a phone does not have

These need a computer and are not on Android: the phone in the ride (its music, Home Assistant and
meeting screens, and with them the Music and Meetings settings), screen sharing, the system's media
keys, switching the audio output, window settings (full screen, vertical sync) and the direct
Bluetooth link to a watch or bike computer. The stream to Home Assistant and the phone companion are
included.

## How the phone's screens differ

- **Graphics** are not a choice: a phone always runs the lightest preset, whose 3D resolution follows
  what the graphics chip can do (`Quality.fixed()`). Only weather and the frame rate limit are in
  **Settings → Graphics**.
- **Settings** open as a list of tabs and each tab takes the whole screen; Back goes from a tab to the
  list first. There is no list of keys and buttons (a phone has none): the credits and licence are
  under **About**.
- **Training** keeps the route and **Start ride** in the panel. Bike (or boat), direction, laps, time of
  day, the rider and the company, online and trainer options are one list under **Ride settings**.
- **In the ride** the left side has the menu, camera and the extras of "more". On the right
  there is only one key, set in from the edge you hold the phone by. It brings out the keys that change
  the effort (power in the simulator or in ERG, or the gears) in a row to its left, and they go away
  again six seconds after the last press. A touch of the hand holding the phone can therefore not change
  the effort by accident. In a workout the keys stand higher, above its panel, in the place of the small
  lap under the map. There are no keys for the difficulty or for a workout's skip and ±5 %: a ride keeps
  the difficulty it was started with, a workout its targets (the menu has Stop workout), and on the
  road's slope without gears there is no key at all.
- **A swipe changes nothing.** Steppers and colour swatches act on a tap, when the finger lifts where
  it came down (`TouchTap`), so a list scrolls from anywhere. Number fields have no arrows to drag.
- **Text fields** bring the keyboard on a tap only, and the screen slides up so that the field stays
  above it (`KeyboardPan`).
- **Customising the rider** has back, the tabs and Done in one row, with colour names above the swatches.
  **Together** leaves out its pictures so that start and join fit, and the ride's top bar says the
  shorter "Kadenz" and "Puls" in German. The **companion pairing** window shows the code beside the
  address and PIN, with its buttons always in view.

## Requirements

- A phone or tablet with Android 7.0 (API 24) or later and Vulkan; 64-bit ARM.
- To build: the desktop requirements from [DEVELOPMENT.md](DEVELOPMENT.md), plus
  - Godot 4.7.2 with its Android export templates,
  - JDK 17,
  - the Android SDK with platform tools, build tools and an NDK (r28 or later),
  - the Rust targets: `rustup target add aarch64-linux-android x86_64-linux-android`.

Set `ANDROID_HOME` to the SDK and `JAVA_HOME` to the JDK, and give Godot the same two paths once
under *Editor Settings → Export → Android*.

## Build and install

```sh
python packaging/android/build_apk.py --godot /path/to/godot
```

This builds the Rust library and writes `build/android/Indora.apk`. The export runs on a copy
of the game in `game-android/`, where the textures the PC keeps uncompressed in graphics memory are compressed for the
phone's graphics memory (about 0.7 GB less during a ride); `game/` is not touched. The first build imports
everything and takes several minutes, later ones only what changed.

| Option | Effect |
| --- | --- |
| `--debug` | Debug build |
| `--emulator` | For an x86_64 emulator instead of a phone |
| `--install` | Install on the connected device (USB debugging on) |
| `--run` | Install and start |
| `--serial <id>` | Which device, if more than one is connected (`adb devices`) |

The APK is signed with the machine's Android debug key, made if missing. To sign with your own,
set `GODOT_ANDROID_KEYSTORE_RELEASE_PATH`, `..._USER` and `..._PASSWORD`.

On Windows keep the checkout in a short path: Gradle's intermediate files have long names.
If Gradle stops with *Java heap space* while packing the assets, run the command again.

## Bluetooth

**Devices** has a button that asks for the *Nearby devices* permission (on Android 11 and older:
location, which Android requires for a Bluetooth scan; the app does not use your position).
Android asks at most twice. After that the same button opens the system settings for Indora, where
it is under *Permissions*.

Trainers, rowing machines, heart rate straps, cadence sensors, controllers and fans connect
from **Devices**, as on a PC.

## Files

Rides are saved as FIT files in **Documents/Indora/Rides**, as on a PC, and survive
uninstalling the app. Android 10 and older keep apps out of Documents: there the files stay in
the app and are deleted with it. Either way, **Save a copy** after a ride writes the FIT file
where you choose, to upload or share it. **Workouts → Import a workout file** copies `.zwo`,
`.erg` or `.mrc` files into the app.

## Testing on a device

A debug build reads the game's test arguments (see [DEVELOPMENT.md](DEVELOPMENT.md)) from a file
in its own folder, as a phone has no command line:

```sh
adb shell "run-as world.indora.app sh -c 'echo --perf=20 > files/args.txt'"
adb shell am force-stop world.indora.app   # then start the app
adb shell run-as world.indora.app rm files/args.txt
```

`--perf=20` rides for 20 seconds and logs frame rate and memory (`adb logcat -s godot`).

The emulator always reports a hardware keyboard, and Godot then never opens the on-screen one. To
test typing, start it with `-qemu -append "i8042.nokbd=1"`, which leaves it without.

## Trying the phone layout on a PC

```sh
godot --path game -- --mobile=620 --size=2424x1080
```

`--mobile` takes the height of the menus in units (about 600 to 700 for phones, 1000 for tablets).

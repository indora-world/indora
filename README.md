<!-- Copyright (c) 2026 Indora GbR and the Indora contributors -->
<!-- SPDX-License-Identifier: AGPL-3.0-or-later -->

<h1>
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="assets-src/logo/logo_dark.svg">
    <img src="assets-src/logo/logo_light.svg" alt="Indora" width="260">
  </picture>
</h1>

**Winter outside. Golden evening light in here.**

<p>
  <a href="https://github.com/indora-world/indora/releases/latest/download/Indora-windows-x64-setup.exe"><img src="docs/images/download/button_windows.svg" alt="Download for Windows" height="60"></a>
  <a href="https://github.com/indora-world/indora/releases/latest/download/Indora-linux-x86_64.AppImage"><img src="docs/images/download/button_linux.svg" alt="Download for Linux" height="60"></a>
</p>
<p>
  <a href="https://github.com/indora-world/indora/releases/latest/download/Indora-linux-x86_64.deb"><img src="docs/images/download/button_deb.svg" alt="Download for Debian, Ubuntu and Mint" height="44"></a>
  <a href="https://github.com/indora-world/indora/releases/latest/download/Indora-linux-x86_64.rpm"><img src="docs/images/download/button_rpm.svg" alt="Download for Fedora and openSUSE" height="44"></a>
  <a href="https://github.com/indora-world/indora/releases/latest/download/Indora-linux-x86_64.pkg.tar.zst"><img src="docs/images/download/button_arch.svg" alt="Download for Arch and Manjaro" height="44"></a>
  <a href="https://github.com/indora-world/indora/releases/latest/download/Indora-windows-x64-portable.zip"><img src="docs/images/download/button_portable.svg" alt="Download the portable version for Windows" height="44"></a>
</p>

[Website](https://indora.world) · [All files](https://github.com/indora-world/indora/releases/latest) · [What works today](docs/STATUS.md) · [For developers](#for-developers)

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/hero_night.jpg">
  <img src="docs/images/hero_day.jpg" alt="A rider on a valley road below snowy peaks: in evening sun on a light page, with the bike light on under the stars on a dark one" width="100%">
</picture>

Indora is an **open source** indoor cycling game for your smart trainer. Clip in, pick a road
and ride: the trainer gets heavier as the road tilts up, lighter over the top, and the world
around you is worth looking at for the whole hour. When it is time to train, the same roads
carry structured workouts that keep your power on target.

## Open source, and your data is yours

- **Free software:** the game and its server are under the AGPL. Read the code, change it, and
  [run your own server](docs/SERVER.md) for your friends or your club.
- **Your rides stay with you:** rides, profile and heart rate are stored on your device, and
  every ride is also a FIT file that you can take anywhere.
- **No account needed:** only riding with others needs one. The game asks for your consent
  first, shows what the account holds, and deletes it when you say so.
- **No analytics, no tracking.** The home screen only asks the public server how many people
  are riding; to stay offline, clear the address under Settings → Online. All details are in
  the [privacy notice](docs/LEGAL.md#privacy-notice).

## Three worlds

| Alpine valley | Enchanted realm | Fire & ice |
|---|---|---|
| ![A road between a cliff and the evening sun](docs/images/map_alpine_valley.jpg) | ![A cobbled road through a tall stone arch, below a ringed planet](docs/images/map_enchanted_realm.jpg) | ![A rider passing a row of lava fountains at midnight](docs/images/map_fire_and_ice.jpg) |
| A lake between snowy peaks, with farms, a chapel and cows on the meadows | A castle on a crag, glowing mushrooms, floating islands and a dragon | Black beaches, icebergs, geysers and a fissure that throws lava |

From a short spin to a gran fondo with real climbs: every route is a loop you can ride in
both directions, and secrets are waiting beside the road.

| Off the road | On the water |
|---|---|
| ![A mountain biker on a stony forest trail](docs/images/trail.jpg) | ![A rowing scull on a lake below glowing peaks](docs/images/scull.jpg) |
| Take the mountain bike through forests and lava fields, over roots and stones and around banked bends. | Wild rivers, buoyed courses and open water for a scull, a kayak or a canoe, with a [rowing machine](docs/WATER.md) or the bike trainer. |

## Train with a purpose

![A sweet spot workout on the lake road, with the target power and the steps ahead](docs/images/workout.jpg)

- **18 workouts and 5 training plans**, a ramp test to find your FTP, and import of your own
  `.zwo`, `.erg` and `.mrc` files.
- **ERG mode** holds the target power and lets go when your legs do.
- **Every ride counts:** power curve, records, fitness, fatigue and form, a weekly goal and
  22 achievements.

## Ride together

![Two riders side by side on a coast road at sunset](docs/images/together.jpg)

Meet others in public rooms, or start a group ride and share its code, with chat on the way.
Sit on a wheel and drafting saves you watts, just as it does outside. No one around? Ride
with a pace partner, or chase the ghost of your own best lap.

## Everything at a glance

| Home | Routes | Progress |
|---|---|---|
| ![The home screen with the next ride, the week and the next workout](docs/images/home.jpg) | ![Choosing a route by its picture](docs/images/routes.jpg) | ![Level, weekly minutes, fitness and form of an example rider](docs/images/progress.jpg) |

- **Your trainer:** Bluetooth with FTMS or Wahoo control, for slopes and ERG. None yet? The
  keyboard simulator lets you look around.
- **Your gear:** heart rate strap, smart fan, rowing machine, gamepad, and
  [OpenBikeControl](docs/OPENBIKECONTROL.md) controllers for shifting and navigation.
- **Your rider:** a man or a woman, with your own colours, patterns and SVG prints for kit
  and bike.
- **Your screen:** Windows 10/11 or Linux, in every format up to 32:9, in English or German,
  kilometres or miles.

Indora is in active development. What is done and what is missing:
**[docs/STATUS.md](docs/STATUS.md)**. All pictures are taken in the game.

## Download

| | Your system | Package |
|:---:|---|---|
| <img src="docs/images/download/windows.svg" alt="" width="24"> | **Windows 10, 11** | [Installer](https://github.com/indora-world/indora/releases/latest/download/Indora-windows-x64-setup.exe) or [portable ZIP](https://github.com/indora-world/indora/releases/latest/download/Indora-windows-x64-portable.zip) |
| <img src="docs/images/download/linux.svg" alt="" width="24"> | **Linux** | [`.deb`](https://github.com/indora-world/indora/releases/latest/download/Indora-linux-x86_64.deb) for Debian, Ubuntu and Mint, [`.rpm`](https://github.com/indora-world/indora/releases/latest/download/Indora-linux-x86_64.rpm) for Fedora and openSUSE, [`.pkg.tar.zst`](https://github.com/indora-world/indora/releases/latest/download/Indora-linux-x86_64.pkg.tar.zst) for Arch and Manjaro, or the [AppImage](https://github.com/indora-world/indora/releases/latest/download/Indora-linux-x86_64.AppImage) for any other |
| <img src="docs/images/download/apple.svg" alt="" width="24"> | **macOS** | No package yet; developers can [build from source](docs/DEVELOPMENT.md), not tested so far |
| <img src="docs/images/download/apple.svg" alt="" width="24"> | **iPhone, iPad** | Planned |
| <img src="docs/images/download/android.svg" alt="" width="24"> | **Android** | No package yet; developers can [build from source](docs/ANDROID.md) |

All files and their checksums (`SHA256SUMS.txt`) are attached to the
[latest release](https://github.com/indora-world/indora/releases/latest). The Windows installer is
not signed yet, so Windows shows a warning when you open it: choose "More info", then
"Run anyway". Linux: the packages need glibc 2.35 or newer, such as Ubuntu 22.04, and the AppImage
has to be made executable before you start it.

In the game, F1 shows all controls.

## For developers

Install [Godot 4.7.2](https://godotengine.org) (standard build, not .NET) and Rust, as
described in the [first-time setup](docs/DEVELOPMENT.md#first-time-setup). Then one command
builds the native extension and starts the game:

| | Windows (PowerShell) | Linux (bash) |
|---|---|---|
| Build and start | `.\run.ps1` | `./run.sh` |
| Without a trainer: power with ↑/↓, nothing is saved | `.\run.ps1 -Sim` | `./run.sh --sim` |
| Open the Godot editor | `.\run.ps1 -Editor` | `./run.sh --editor` |
| All checks: sources, Rust tests, game test suites | `.\test.ps1` | `./test.sh` |

[CONTRIBUTING.md](CONTRIBUTING.md) explains how to take part.

## Documentation

| Document | Contents |
|---|---|
| [Status](docs/STATUS.md) and [roadmap](docs/ROADMAP.md) | What works, what is missing, and what comes next |
| [Development](docs/DEVELOPMENT.md) | Setup, conventions, tests, debug command line, assets and licences |
| [Architecture](docs/ARCHITECTURE.md) | How the game is put together, and how to add maps, routes, workouts and texts |
| [Android](docs/ANDROID.md) | What differs on a phone, building and installing |
| [Water](docs/WATER.md), [OpenBikeControl](docs/OPENBIKECONTROL.md), [phone companion](docs/COMPANION.md) | Boats and rowing machines, controllers, and the phone beside the game |
| [Server](docs/SERVER.md) and [protocol](docs/PROTOCOL.md) | Running your own online server, its API and its messages |
| [Contributing](CONTRIBUTING.md), [agreement](CLA.md) and [security](SECURITY.md) | How to take part, and how to report a vulnerability privately |
| [Legal](docs/LEGAL.md) and [third-party notices](THIRD_PARTY_NOTICES.md) | Imprint, privacy, rules and health notice; engine, crates and assets with their licences |

Questions and ideas: info@indora.world

## Licence

Copyright (c) 2026 Indora GbR and the [Indora contributors](AUTHORS.md). Indora is free
software under the [GNU Affero General Public License](LICENSE), version 3 or later.
Third-party parts keep their own licences.

The licence does not cover the Indora name and logo; forks are welcome under a name of their
own. All other product and company names are trademarks of their owners. Indora is not
affiliated with, sponsored by or endorsed by any of them.

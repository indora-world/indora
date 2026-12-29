<!-- Copyright (c) 2026 Indora GbR and the Indora contributors -->
<!-- SPDX-License-Identifier: AGPL-3.0-or-later -->

# Development guide

## First-time setup

| Needed for | Tool |
|---|---|
| Game and editor | Windows 10/11 x64 or Linux x64, [Godot 4.7.2](https://godotengine.org) (standard build, not .NET): `winget install GodotEngine.GodotEngine` on Windows, or your distro's `godot` package on Linux |
| Native extension | Rust stable (edition 2024): `rustup` + Visual Studio C++ Build Tools on Windows, or `rust`/`cargo` + `dbus` dev headers on Linux |
| Riding for real | A Bluetooth LE adapter and a smart trainer (FTMS or Wahoo control); without one the game runs a keyboard simulator |
| Online server (optional) | The same Rust toolchain; Docker for the deployment in `server/deploy/` |
| Asset tools (optional) | Python 3.12+ (`tools/requirements.txt`), Blender (rock decimation), ffmpeg (audio) |

1. Install the tools above. If Godot is not installed with winget, set `GODOT` to its
   executable, on Linux only if it is not on `PATH` as `godot` or `godot4`. Building
   `native/` needs the MSVC build tools on Windows, and on Linux `cargo`, `pkg-config`, a
   C linker and the headers for D-Bus and for screen captures; on Debian/Ubuntu
   `libdbus-1-dev libclang-dev libxcb1-dev libxrandr-dev libgbm-dev libwayland-dev
   libpipewire-0.3-dev libegl-dev`.
2. `.\run.ps1` / `./run.sh` (or `-Editor` / `--editor` to open the Godot editor)
   builds `native/` and starts the project. Because `game/.godot/` is gitignored,
   a fresh clone has no `global_script_class_cache.cfg` or imported assets yet;
   running `godot --path game` directly before importing fails with GDScript
   `Identifier "..." not declared in the current scope` parse errors. `run.sh`
   and `run.ps1` detect a missing `game/.godot/global_script_class_cache.cfg`
   or project files newer than the last import (`game/.godot/.import_stamp`)
   and run `godot --headless --path game --import` automatically on the next
   non-editor launch (the first import of `game/assets` takes a minute or two,
   while a refresh after pulling changes is usually quick).
   If you use a newer Godot version (e.g. 4.8 on Arch Linux), `--import` may
   add new default keys to tracked `*.import` files; discard that churn with
   `git checkout -- game/` rather than committing it. Pass `--release` to
   `./run.sh` to build `native/` in release mode (`cargo build --release`) and
   load the release library when starting the game.
3. `.\test.ps1` (Windows) or `./test.sh` (Linux) must end with "All checks passed".
4. Only for the asset tools:

   Windows (PowerShell):
   ```powershell
   python -m venv tools\.venv
   tools\.venv\Scripts\python.exe -m pip install -r tools\requirements.txt
   ```

   Linux (bash):
   ```bash
   python3 -m venv tools/.venv
   tools/.venv/bin/python -m pip install -r tools/requirements.txt
   ```

Close the trainer manufacturer's app while riding: a trainer accepts only one
controlling app.

## Repository layout

```
game/          Godot project
  scenes/        main.tscn, the only scene (everything else is built in code)
  scripts/       GDScript, by area (see docs/ARCHITECTURE.md)
  shaders/       terrain, road, water, sky, foliage, actor and effect shaders
  assets/        imported models, textures, audio (licences: THIRD_PARTY_NOTICES.md)
  i18n/          strings.csv: every UI text in English and German
  workouts/      built-in workouts (JSON)
  plans/         built-in training plans (JSON)
  tests/         headless test suites
  tools/         headless developer tools (map preview, grade scan, model inspector)
native/        Rust GDExtension: Bluetooth trainer link, FIT export, terrain and road bakes
server/        Rust online server: accounts, rooms, realtime riding (docs/SERVER.md)
  data/maps/     route geometry exported from the game
  deploy/        Docker Compose with Caddy (TLS), API and realtime nodes
tools/         Python and PowerShell tools: asset pipeline, source checks, notices, logo
packaging/     installers and app packages: Windows (Inno Setup), Linux (deb, rpm, AppImage), macOS, Android
assets-src/    asset sources and provenance (manifest.json, Meshy tasks, sound metadata), logo sources
docs/          project documentation (images/: pictures of the README)
.github/       CI, the CLA check and the release workflow
```

## Everyday workflow

1. Change code; keep each change small enough to review.
2. Run `.\test.ps1` / `./test.sh` (or `.\test.ps1 -GodotOnly` / `./test.sh --godot-only` while iterating on GDScript).
3. If the change is visible, check it with a screenshot (see below) at the hour
   and place it matters, and on Low quality as well as Ultra.
4. Commit with a message that says what changed and why.

## Conventions

**General**

- UTF-8, LF line endings, no trailing spaces, final newline
  (`.editorconfig`, `.gitattributes`).
- Every source file starts with the copyright header.
  `python -I tools\normalize_sources.py .` (Windows) or
  `python3 -I tools/normalize_sources.py .` (Linux) adds missing headers and
  fixes encodings and line endings; `test.ps1` and `test.sh` fail if a file
  needs it.
- English in code, comments and docs. Comments explain why, not what.
- Worlds are fictional: no real country, region or place names in game text,
  code, comments or docs. No trademarks of other companies in the game (other
  cycling apps, training metrics such as TSS / NP / IF, trainer brands in world
  text); the game uses its own names for its metrics.

**GDScript** (Godot style guide, plus)

- Static typing everywhere: typed `var`, `:=`, typed arrays and dictionaries,
  return types.
- A `##` doc comment under `extends` / `class_name` says what the class does;
  public functions get a `##` line when the name alone is not enough.
- Private members start with `_`. Files are `snake_case.gd`, classes
  `PascalCase` with `class_name` when used from other scripts.
- Tabs for indentation.
- No new scenes: build nodes in code, as the rest of the game does.
- Every visible text is a key in `game/i18n/strings.csv` with English and
  German; use `tr("KEY")`. Units go through `Settings` (metric / imperial).
- New debug behaviour hangs off a command-line flag in test mode, never off a
  key in the shipped game.

**Shaders**: `shader_type` first after the header comment; uniforms documented;
shared lighting through `horizon.gdshaderinc`.

**Rust**: `cargo fmt`, `cargo clippy`, unit tests next to the code
(`#[cfg(test)]`). Godot types only in `lib.rs`; the modules stay plain Rust so
they can be tested and reused. The server (`server/`) is a separate crate with
`clippy -D warnings`; it must never block a room task (no database or network
calls inside a room) and never log names, chat, tokens or IP addresses.

**Online protocol**: any change to messages, rider state or map export goes
into [PROTOCOL.md](PROTOCOL.md) in the same commit; incompatible changes bump
`PROTOCOL` on both sides.

## Tests

| Suite | Covers |
|---|---|
| `tools/normalize_sources.py --check` | Headers, encodings, line endings |
| `tools/ai_label.py --check` | Generated models and textures carry their AI label |
| `tools/split_textures.py --check` | Every model texture is stored once, next to the `.glb` |
| `cargo test` (`native/`) | BLE parsing, FIT encoding (decoded again with `fitparser`), road search, terrain bakes |
| `game/tests/test_progress.gd` | All maps: road network, no earth on the paved roads, every route (continuity, surface, rideable bends, segments, length), sites, secrets, traffic; history, records, achievements, levels, plans, `.erg` / `.mrc` import, ghosts, drafting |
| `game/tests/test_training.gd` | Ride statistics, workout library, `.zwo` import, workout player (targets, ERG release), ramp test |
| `game/tests/test_workout_ride.gd` | Workouts in the whole game: commands for the trainer, pause, results, nothing left of them in the next ride |
| `game/tests/test_bike.gd` | Bike model: every gear, chain length |
| `game/tests/test_files.gd` | Rides, ghosts, profile and settings when the game or the computer stops while a file is written |
| `game/tests/test_water.gd` | Rivers (downhill to the lake, bridges clear), water routes, boat physics, rowing readings |
| `game/tests/test_ride_menus.gd` | Menus during a ride: change of language, resume from the phone, a group that cannot be joined, settings with limits that belong together, keyboard focus |
| `game/tests/test_weather.gd` | Weather: Dry stays dry, Changeable visits every state and changes slowly, a forced state stays, streaks by quality |
| `game/tests/test_road_users.gd` | Turning round and off among other people, in the whole game: whoever is in sight rides on, nobody pops up, vanishes or jumps, and nobody is ridden through |
| `cargo test` (`server/`) | Unit tests per module (tokens, refresh rotation, codec, directory, rooms, plausibility checks on every exported route) and `tests/e2e.rs`: real servers, WebSocket clients, a three-node cluster |
| `game/tests/test_devices.gd` | Trainer, sensors and fan that fail, get lost and come back, with a stand-in for the radio |
| `game/tests/test_online.gd` | Codec against the golden vector, physics port, URLs and names, map versions, remote-rider interpolation and drafting; with `--server=<url>` also sign-in, join, snapshots, chat, group rides and account deletion against a running server |
| `game/tests/test_gamepad.gd` | The ride and the menus with a gamepad alone: what each button does, one push is one step, the D-pad gets to every control and to the end of long pages, on a computer and in the phone layout |
| `game/tests/test_coach.gd` | Coach and dramatic commentator: EN/DE line banks (>= 60 commentator lines each), no-repeat and cooldown pacing, strict privacy filtering, settings UI, and a local fake HTTP AI server testing live lines, post-ride reviews and silent fallback on errors |

`test.ps1` also runs `cargo fmt --check` and `clippy` on the server, starts a
throwaway server (`127.0.0.1:17351`, in-memory database, a new key) for
`test_online` and stops it afterwards. On Linux, `./test.sh` runs the source
check, `native/` build and tests, and all Godot suites; run the server checks
separately:

```bash
(cd server && cargo fmt --check && cargo clippy --all-targets -- -D warnings && cargo test)
```

On Windows, the examples below use `$env:GODOT`; set it to the console build of
Godot (`Godot_v4.7.2-stable_win64_console.exe`), which prints to the terminal
and returns exit codes. On Linux, use `godot` (or set `GODOT=/path/to/godot`).
Run one suite:

```powershell
# Windows (PowerShell)
& $env:GODOT --headless --path game -s tests/test_progress.gd
```

```bash
# Linux (bash)
${GODOT:-godot} --headless --path game -s tests/test_progress.gd
```

Suites print `PASS` / `FAIL` lines and exit with 1 on any failure. The message
`Parameter "material" is null` under the headless renderer is expected.

**Safety rule:** tests and debug runs must never scan for or control a real
trainer. Any command-line argument puts the game in test mode, which uses the
simulator only; keep it that way, and never call `TrainerLink` from a test.

**Determinism:** routes must not change shape once released (records and
ghosts depend on them). Save the `test_progress` output before a change to
shared world code and diff it afterwards; route lengths, climbs and sites must
match for maps you did not mean to change.

## Debug command line

Arguments after `--` start test mode: simulator only, nothing saved, straight
into a ride. Every flag needs a value (`--lock=1`; a bare `--lock` is ignored).

```powershell
# Windows (PowerShell)
& $env:GODOT --path game -- --style=volcano --route=saga --dist=8000 --hour=20 --cam=cinematic
```

```bash
# Linux (bash)
${GODOT:-godot} --path game -- --style=volcano --route=saga --dist=8000 --hour=20 --cam=cinematic
```

| Flag | Meaning |
|---|---|
| `--style=valley\|fantasy\|volcano` | Map (default valley in test mode) |
| `--route=<id>` | Route, e.g. `lake`, `col_rev`, `saga` (`Route.MAP_ROUTES`) |
| `--dist=<m>`, `--laps=<n>` | Start distance on the route; number of laps |
| `--hour=<h>`, `--clouds=<0..1>` | Time of day (default 19.4); cloud cover |
| `--weather=<state>` | `dry`, `haze`, `rain` or `after_rain`, fixed for the whole run (the Weather setting is ignored) |
| `--cam=<name>` | `chase`, `close`, `head`, `cinematic`, or a debug camera (`low`, `wide`, `side`, `vista`, `top`, `bike`, ...) |
| `--cam=secret --look=<id>` | Camera on a secret or scenery view (`Landmarks.views`), `--lookd` / `--lookh` distance and target height |
| `--power=<W>`, `--speed=<m/s>`, `--simmax=<W>` | Simulator power, initial speed, power cap |
| `--partner=<W/kg>`, `--ghost=1`, `--traffic=<n>` | Pace partner, ghost, number of other riders |
| `--hr=<bpm>` | Simulated heart-rate strap: rises from 95 to this value (default: no strap) |
| `--ftp=<W>`, `--maxhr=<bpm>`, `--weight=<kg>`, `--kit=<n>`, `--rider=male\|female` | Rider profile for this run |
| `--workout=<id>`, `--wt=<s>`, `--simulate=<s>`, `--end=1`, `--picker=1` | Start a workout at time t; ride s seconds instantly; open the summary; open the workout picker |
| `--menu=<screen>`, `--tab=<n>` | Open a menu: `home`, `firstrun`, `setup`, `options`, `group`, `group_route`, `customise`, `workouts`, `plans`, `progress`, `settings`, `profile`, `help`, `results`, `preparing` (the page while shaders are made); in the ride: `pause`, `change_route` |
| `--history=<file>` | Use a prepared history (see `tools/make_demo_history.py`) |
| `--journal=<file>`, `--ridesdir=<folder>` | Tests: keep the crash journal in this file (off in test mode otherwise); write FIT files to this folder |
| `--lang=en\|de` | Language |
| `--quality=0..3`, `--scale=<0.5..1>` | Graphics preset (Low to Ultra), render scale |
| `--lock=1` | Wait for the first pedal stroke as in a normal ride |
| `--sim` (no value; `run.ps1 -Sim`, `run.sh --sim`) | The normal game with the simulator instead of the trainer: ↑/↓ power (held: repeats, Shift: 50 W steps), Space coasts. Rides, FIT files, ghosts and profile changes are not saved; settings and screenshots taken by hand are. Not a test run: Bluetooth stays off, everything else behaves as in play |
| `--online=<url>`, `--group=new\|<code>` | Ride online on that server (public room, a new group ride, or a group) |
| `--server=<url>` | Online server address for this run only (menus show its state). Without it, test runs do not use the preset public server |
| `--shot=<file.png>`, `--shotframe=<n>`, `--size=<WxH>`, `--hud=0`, `--seq=<n>`, `--seqstep=<k>` | Save a screenshot after n frames (default 90) and quit; window size; hide the HUD; save n frames in a row, k frames apart |
| `--perf=<s>` | Ride s seconds at 1080p without vsync and print frame, GPU and script times. Low adapts its resolution: add `--scale=0.67` to compare runs. To measure a second GPU (the one on the processor), pass `--rendering-driver d3d12 --gpu-index 1 --gpu-profile` to Godot before the `--`; the last one prints the time of every render pass |
| `--off=<list>` | Switch features off to measure their cost: `vfog`, `fog`, `ssao`, `shadows`, `clouds`, `grass`, `trees`, `rocks`, `fsr`, `glow`, `ssr`, `ssil`, `grade`, `probe`, `cloth`, `undergrowth`; `treeshadows`, `rockshadows`, `undershadows`, `trailshadows`, `terrainshadows` leave the thing visible and stop its shadows |
| `--mobile=<units>`, `--phone=1`, `--keys=1` | Lay the menus and the ride out as on a phone (height in units, 600 to 700), e.g. with `--size=2424x1080`; open the music phone in the ride (not with `--mobile`: a phone has none); keep the effort keys of the ride out. On a device see [ANDROID.md](ANDROID.md) |
| `--camtest=<m/s>` | Ride the route with the chase camera and print its worst turn rates |
| `--audiorec=<file.wav>`, `--audiot=<s>`, `--mute=<buses>`, `--coastat=<s>` | Record the soundscape |
| `--fittest=<min>`, `--out=<file.fit>` | Simulate a ride and write its FIT file |
| `--check=1`, `--dump=<file>` | Print road grade checks; dump the heightmap |
| `--go=<s>` | With a `--menu`: start the ride after s seconds, with the loading screen |
| `--stalls=<steps>` | With `--menu=home`, in a window: go through steps such as `cold,home:8,go:55,end:3,quality:6:0` and print every picture that took over 200 ms (`tools/stall_log.gd` describes the steps). Start it with a new, empty user folder to measure a first start |
| `--tour=<list.json>`, `--tourdir=<folder>` | Take a list of pictures in one run: any place, hour and camera, with or without the ride display, or one place at many hours (the head of `tools/photo_tour.gd` describes the list; add `--size` and `--quality`) |
| `--hometour=<list.json>`, `--tourdir=<folder>` | With `--menu=home`: pictures of the scene behind the home screen, without the menu (`tools/photo_tour.gd`, `tools/make_previews.py`) |
| `--erosion=<droplets>`, `--fog=0`, `--event=<name>`, `--egg_t=<s>`, `--erupt=1` | Generation and look experiments; rider gestures; secret animation time; make the big geyser erupt |
| `--coach=<char>`, `--coach_line=<moment>` | Test-mode coach/commentator override (`friendly`, `encouraging`, `insulting`, `commentator`) and immediate sample line for a moment (`start`, `climb`, `record`, ...) |

Screenshots for review, e.g. a 4K shot without HUD on Ultra:

```powershell
# Windows (PowerShell)
& $env:GODOT --path game -- --style=fantasy --route=castle --dist=2500 --hud=0 --quality=3 --size=3840x2160 --shot=C:/temp/castle.png
```

```bash
# Linux (bash)
${GODOT:-godot} --path game -- --style=fantasy --route=castle --dist=2500 --hud=0 --quality=3 --size=3840x2160 --shot=/tmp/castle.png
```

If Vulkan fails to start on Windows, add `--rendering-driver d3d12` before
`--path`. On Linux, Vulkan is used by default (fall back to
`--rendering-driver opengl3` if needed); screenshots require a display server
(X11/Wayland) and cannot be taken with `--headless`.

### Graphics benchmark

`tools/gfx_bench.py` photographs fourteen fixed places (`rain_road` and `wet_town` in rain) and measures the GPU time of
five of them per preset, for a before / after comparison (needs numpy and Pillow;
set `GODOT` to the console build): `shots <label>`, `perf <label>`, `flicker <label>`, then
`sheet <old> <new>` and `report <old> <new>`. Other 3D programs distort the times.
`flicker` compares consecutive frames: still pictures hide shimmer, so run it too.

### Developer tools in `game/tools/`

```powershell
# Windows (PowerShell)
& $env:GODOT --headless --path game -s tools/map_preview.gd -- --map=volcano --out=C:/temp/volcano.png
& $env:GODOT --headless --path game -s tools/grade_scan.gd
& $env:GODOT --headless --path game -s tools/inspect_model.gd -- --model=res://assets/actors/cow.glb
& $env:GODOT --headless --path game -s tools/export_online_maps.gd
```

```bash
# Linux (bash)
${GODOT:-godot} --headless --path game -s tools/map_preview.gd -- --map=volcano --out=/tmp/volcano.png
${GODOT:-godot} --headless --path game -s tools/grade_scan.gd
${GODOT:-godot} --headless --path game -s tools/inspect_model.gd -- --model=res://assets/actors/cow.glb
${GODOT:-godot} --headless --path game -s tools/export_online_maps.gd
```

`export_online_maps.gd` writes the route geometry the server needs
(`server/data/maps/*.json`). Run it after any change to roads or routes and
commit the files; `test_online` fails until they match the game.

Close-ups of vehicles, people and animals on a plain stage in daylight:

```powershell
# Windows (PowerShell)
& $env:GODOT --path game -s tools/showroom.gd -- --out=C:/temp/show --views=front,side,rear --show=city:1,sports,rider,rider_woman,figure:cow:Eating:1.5
```

```bash
# Linux (bash)
${GODOT:-godot} --path game -s tools/showroom.gd -- --out=/tmp/show --views=front,side,rear --show=city:1,sports,rider,rider_woman,figure:cow:Eating:1.5
```

In the game, the debug cameras `--cam=vehicle`, `--cam=walkers` and
`--cam=herd` look at the nearest one (`--look=<kind>` for the herd, `--lookd=`
metres away, `--lookside=` from which side); `--spawn_vehicle=city:30:-1` and
`--spawn_walker=yappy:20` put one on the road or trail.

### Server

```powershell
cd server
cargo run --release                         # 127.0.0.1:7350, data in server/data/
cargo run --release --example bots -- --url=http://127.0.0.1:7350 --bots=6 --from=40 --seconds=300
cargo run --release --example bots -- 1000 30 200   # load test: bots, seconds, room size
```

In the game: Settings → Online → `http://127.0.0.1:7350`, then "With others"
in the ride setup. Configuration and deployment: [SERVER.md](SERVER.md).

`game/tools/` and `game/tests/` are excluded from exports.

## Assets and licences

Only assets that are free for commercial use without royalties:

- **CC0**: Poly Haven, ambientCG, Quaternius (via Poly Pizza), Kenney, Freesound (CC0 only).
- **CC BY 4.0** (Sketchfab) only with a credit in the game: add it to
  `HELP_CREDITS_TEXT` in `strings.csv`.
- **Meshy** (paid plan, output owned) for hero assets no free source has;
  credits are limited, so look at the design picture first and order the model
  only for accepted ones. Its files carry a machine-readable label that they were
  made by an AI, and that label has to stay: run `python -I tools/ai_label.py .`
  after converting a model (the test scripts check it).
- **No real brands**: vehicles are own designs. No make or model names in
  prompts, code or texts, no logos, and no design picture that resembles a
  real product.
- Fonts, export templates and anything else under a new licence: only add
  material whose licence is compatible with AGPL-3.0-or-later and permits
  redistribution in source form; note it in the manifest and notices first.

Textures are the largest part of the repository, and whatever is committed once
stays in every clone. So each one is stored once: `python -I tools/split_textures.py`
takes them out of a converted model (the test scripts check it). Save normal and
roughness maps as lossless WebP, not as JPEG: its blocks show on smooth metal in low sun.

Every asset gets an entry in `assets-src/manifest.json` (path, source, id,
url, licence, author; for Meshy the prompts and task ids; for CC BY assets also
`changes`, what was done to the original). Then regenerate the notices. The
generator needs cargo and Godot (`GODOT` or `--godot`); it fetches the crates of
every platform and writes `THIRD_PARTY_NOTICES.md`, `THIRD_PARTY_LICENSES.md` and
the copy of the latter the game shows (`game/legal/`); `test.ps1` / `test.sh` check
that all three are current:

```powershell
# Windows (PowerShell)
python -I tools\third_party_notices.py .
```

```bash
# Linux (bash)
python3 -I tools/third_party_notices.py .
```

API keys (`MESHY_API_KEY`, `SKETCHFAB_API_KEY`, `FREESOUND_API_KEY`) live in
user environment variables, never in files or logs. Raw downloads go to the
ignored `assets-src/<source>/` folders (raw Meshy models are ignored too; Meshy
deletes results after three days, so keep a copy); only game-ready files go to
`game/assets/`.

| Tool | Purpose |
|---|---|
| `tools/meshy.py` | Meshy API client: design picture, textured model, rig with clips (download, record tasks) |
| `tools/blender_vehicles.py` | Vehicles for the game from the raw models: size, wheels as own nodes, paint and lamp masks, `models.json` (Blender, headless) |
| `tools/blender_actors.py` | People and animals: clips, grazing and idle poses, jacket, jersey and mane masks, `actors.json` (Blender, headless) |
| `tools/blender_helmet.py` | The woman's vented road helmet, modelled in code; used by `blender_actors.py` |
| `tools/texture_import.py` | Import settings of the textures of new models and menu pictures: graphics card compression for figures and vehicles; lossy colour maps and BC7 normal maps for the rest, so the download stays small. Run it on the folders named at its top |
| `tools/freesound.py`, `tools/make_audio.py` | Fetch CC0 sounds; trim, normalise and loop them (ffmpeg) |
| `tools/blender_rocks.py` | Decimate rock scans for the game (Blender, headless) |
| `tools/blender_forest.py`, `tools/make_trail_textures.py` | Stumps, fallen wood and ferns for the trails from scans; ground textures of the trails. `blender_forest.py ... --herbs` writes only the herbs, `make_trail_textures.py` also their textures and the leaf litter of the wood |
| `tools/make_cards.py`, `tools/make_grass.py` | Leaf cards from scanned leaves; drawn grass and flower cards |
| `tools/blender_boughs.py` | Fir and pine boughs, rowan twigs and a shrub branch from scanned plants, beech sprays built from scanned leaves, rendered as colour, normal and occlusion pictures; `tools/make_cards.py . bough_card leaf_atlas` packs them into the two tree atlases (Blender, headless) |
| `tools/make_logo.py` | Draws the logo: `assets-src/logo/` (also shown by the README), the window icon, the mark in the top bar and the icon of the phone page. `game/boot_logo.png` is `logo_dark.svg` rendered 900 pixels wide |
| `tools/polyhaven.py`, `tools/make_rock_textures.py` | Fetch CC0 rock scans (checksums verified); bake the cliff and scree textures with the height maps `native/src/cliffs.rs` displaces |
| `tools/make_cloud_noise.py` | 3D noise textures for the cloud shader |
| `tools/fit_riders.py` | Fits the two rider models for the bike: skin weights at the hips (belly and waist keep their shape), `--build` for the athletic body; run it after replacing one, then `make_rider_masks.py` and `bake_jersey.py` |
| `tools/bake_jersey.py` | Simulates the folds of the jerseys in the wind with [NeDO](https://github.com/zhojyu/nedo) (external, Apache-2.0, `NEDO_DIR`; runs without an NVIDIA card) and bakes them into textures; needs the poses from `game/tools/dump_rider_pose.gd`, see the head of the file |
| `tools/make_kit_mask.py` | Mask of the painted jersey, for `bake_jersey.py` |
| `tools/make_rider_masks.py`, `tools/rider_garments.py` | Get the rider models ready for their clothes: finer mesh and smooth bone weights under the cloth, distances to hems, cuffs and seams per vertex, rest positions, helmet shell and skin mask. Run it after `fit_riders.py`; the numbers it prints belong into `RiderAvatar.FIT` |
| `tools/make_demo_history.py` | A 12-week demo history for screenshots and tests; a number after the file name gives another rider |
| `tools/ble_probe.py` | Read-only Bluetooth probe: list a trainer's services and sample data |
| `tools/normalize_sources.py` | Headers, encodings, line endings |
| `tools/split_textures.py` | Takes the textures out of the models, so each is stored once: as a file next to the `.glb`. Run it after converting a model, before `ai_label.py`; `--keep` leaves existing files alone, as needed for the retouched `rider_Image_0.jpg` after `fit_riders.py --build` (`--check` to verify) |
| `tools/ai_label.py` | Puts the label "made by an AI" back into generated models and textures after a conversion (`--check` to verify) |
| `tools/third_party_notices.py` | Regenerates `THIRD_PARTY_NOTICES.md` and `THIRD_PARTY_LICENSES.md` (`--check` to verify) |
| `tools/engine_licenses.gd` | Dumps the engine's own component list and licence texts for the generator |

## Git

- Small commits with a clear message: a subject line under about 70
  characters, then the why.
- Contributors must sign the [Contributor License Agreement](../CLA.md) before
  a pull request can be merged; see [CONTRIBUTING.md](../CONTRIBUTING.md).
- Never commit secrets, `game/.godot/`, `native/target/`, `server/target/`,
  server databases or signing keys, `server/deploy/.env`, `build/` or raw
  downloads (see `.gitignore`).
- `.github/workflows/ci.yml` runs basic checks on pushes to `main` and on
  pull requests, in one Linux job: the source headers and the server's fmt,
  clippy and tests. The native Windows build, the Godot suites, `cargo deny`
  and the Docker image are checked locally (`test.ps1` on Windows or
  `./test.sh` plus the `server/` cargo checks on Linux, and
  `cargo deny check` in `server/` when dependencies change).
- Every commit author in a pull request must have signed [CLA.md](../CLA.md),
  checked automatically by `.github/workflows/cla.yml` with `tools/cla.py`
  (signatures are stored on the `cla-signatures` branch).
- Binary assets are committed directly, without Git LFS. Keep them small, and do
  not commit raw downloads or work in progress.

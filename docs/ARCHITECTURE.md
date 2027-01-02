<!-- Copyright (c) 2026 Indora GbR and the Indora contributors -->
<!-- SPDX-License-Identifier: AGPL-3.0-or-later -->

# Architecture

Indora is a Godot 4.7 project (`game/`) with GDScript for the game itself
and one Rust GDExtension (`native/`) for the parts that need native speed or
operating-system access. The game has a single scene: `scenes/main.tscn` holds
one node running `scripts/main.gd`, and everything else (world, rider, HUD,
menus) is built in code at start-up. There are no hand-edited scenes to merge.

Every script starts with a `##` doc comment that says what it does; read those
first. This page explains how the pieces fit together.

## Modules

| Folder (`game/scripts/`) | Responsibility | Main classes |
|---|---|---|
| `main.gd` | App flow (home, ride, pause, summary), the frame loop, cameras, lap and segment timing, the debug command line | (the root node) |
| `core/` | Player settings and graphics presets | `Settings` (autoload), `Quality` |
| `audio/` | Procedural sounds, ride and ambience mix, UI and training cues | `Synth`, `SoundRig`, `Sfx` (autoload) |
| `ride/` | Trainer link, physics, routes, rider and bike, companions, vehicles, dog walkers, riders from the server | `TrainerService`, `RidePhysics`, `Route`, `RiderAvatar`, `BikeModel`, `PacePartner`, `GhostRider`, `Traffic`, `VehicleTraffic`, `VehicleModel`, `DogWalkers`, `Figure`, `RemoteRiders` |
| `net/` | Online play & local companion: HTTP API client, WebSocket client and codec, ride session, map export, local companion server & telemetry snapshot | `OnlineApi`, `RealtimeClient`, `OnlineRide`, `OnlineMaps`, `CompanionSnapshot`, `CompanionServer` |
| `training/` | Workouts, plans, ride statistics, rider profile | `Workout`, `WorkoutPlayer`, `RideStats`, `PowerAnalogy`, `RiderProfile` |
| `progress/` | History, records, fitness trend, achievements, levels, secrets found | `RideHistory` |
| `world/` | Map generation and dressing, sky, grass, wildlife, landmarks | `WorldGen`, `WorldBuilder`, `WorldStyle`, `SkyRig`, `Weather`, `GrassField`, `Wildlife`, `Landmarks`, `MapSecrets` |
| `world/maps/` | One generator per non-valley map | `RealmMap`, `VolcanoMap`, `VolcanoTown` |
| `world/*_dress.gd`, `fantasy_realm.gd` | Map-specific scenery on top of the shared dressing | `FantasyRealm`, `VolcanoDress`, `VolcanoTownDress` |
| `ui/` | HUD, menu stack, charts, shared theme, companion pairing widgets | `RideHud`, `MenuLayer`, `MenuScreen`, `Ui`, `Charts`, `WorkoutPanel`, `RideSummaryView`, `OnlinePanel`, `OnlineStatusRow`, `QrCode`, `CompanionPairModal` |
| `ui/screens/` | One class per menu screen | `HomeScreen`, `RideSetupScreen`, `WorkoutScreen`, `ProgressScreen`, `SettingsScreen`, ... |

Shaders live in `game/shaders/`; `horizon.gdshaderinc` is shared by everything
lit outdoors (baked terrain shadows and sky occlusion).

### Native extension (`native/`)

| Module | Godot class | What it does |
|---|---|---|
| `ble.rs`, `openbikecontrol.rs` | `TrainerLink` (Node) | Bluetooth LE on its own thread (tokio + btleplug): scan, connect, FTMS or Wahoo control for slope and ERG, Cycling Power, cadence, heart rate, and OpenBikeControl controllers/bridges for virtual shifting and navigation. Talks to Godot only through command and event queues. |
| `fit.rs` | `RideRecorder` | 1 Hz ride samples, writes a FIT activity (virtual ride) |
| `terrain.rs` | `TerrainBake` (static) | Hydraulic erosion, terrain refinement, horizon maps, chunk meshes |
| `roadpath.rs` | `TerrainBake.road_path` | Grade-aware A* road search over a heading lattice |

`TrainerLink` and `RideRecorder` are optional at run time (the game falls back
to the simulator and skips the FIT file), but `TerrainBake` is required: no map
can be generated without the extension. Rust code never touches the scene
tree; keep it that way so the trainer code stays portable to Linux and mobile.

## A frame of riding

```
TrainerService ── power, cadence, heart rate ──► RidePhysics ── speed ──► distance on Route
   ▲   (TrainerLink or keyboard simulator)                                      │
   │                                                                            ▼
   ├── slope mode: smoothed grade of the route ◄────────────── Route samples (every metre)
   └── ERG mode: target watts ◄── WorkoutPlayer ◄── Workout          │
                                                                     ▼
            RiderAvatar, PacePartner, GhostRider, Traffic placed on the road surface
                                       │
            camera ◄───────────────────┤
            RideHud, WorkoutPanel ◄────┤   RideStats (1 Hz) ──► RideRecorder (FIT)
            SoundRig ◄─────────────────┘   Landmarks.update() ──► secrets found
```

`main.gd` runs the physics in `_physics_process` (fixed 60 Hz) and the
presentation in `_process`. Speed always comes from the rider's power through
`RidePhysics`, never from the trainer's flywheel, so every trainer is equal.
Drafting lowers the air resistance behind the partner or other riders.

Everyone else on the road is at a distance along a route too. When the player
turns off or round, `remap_route()` puts those on the player's new route whose
road it takes (`Route.spot_on()`). The others in sight go on along the old one
(`Npc.route`, `Pair.route`, `VehicleTraffic.leaving`) and come back onto the
player's as soon as the two meet again (`Route.joins()`). Far or near is
measured as the crow flies, since a road that winds comes close by again. While
the player turns, `main.gd` tells everybody where on the road they really are
(`_on_course()`) and which part of it they need (`RideNavigator.crossing()`).

## Online

The server lives in `server/` ([SERVER.md](SERVER.md), wire format in
[PROTOCOL.md](PROTOCOL.md)). In the game:

- `OnlineApi` (a node under `main`) holds the device credentials of each server
  (`user://online.cfg`), signs in, refreshes tokens and asks for a room.
- `OnlineRide` runs one online ride: join, connect, reconnect with back-off,
  send the rider's state at 5 Hz from `_physics_process`, and hand chat,
  notices and status to the HUD (`OnlinePanel`: connection, rider count,
  group code and the names of the others in the ride).
- `OnlineStatusRow` is the line with a coloured dot in Settings → Online,
  the home screen and the ride setup: whether the server answers
  (`OnlineApi.check_server`, `GET /v1/info`) and how many riders are online,
  in all and in the chosen world. It checks again every 20 s.
- `RealtimeClient` is the WebSocket and the binary codec; `RemoteRiders`
  keeps a short history per rider, draws them 250 ms in the past on the road
  (`Route.road_frame`), shows name tags, and gives `main.gd` the draft behind
  them and their map markers.
- Riders are identified by route index and lap distance, not by world
  positions, so the server can check them against the same routes. The server
  gets those routes from `tools/export_online_maps.gd`; the game sends their
  hash (`OnlineMaps.version_of`) when joining.

Offline play never touches the network. Online is off until the player
enters a server address in Settings → Online; from then on the menus ask the
server for its state (no account needed, nothing sent but the request).

## Local Companion

Indora supports an independent, opt-in Local Phone Companion PWA (off by
default in `Settings` and never active in tests): a single-port local LAN HTTP +
RFC 6455 WebSocket server paired via QR code or 6-digit PIN
([COMPANION.md](COMPANION.md)). It consumes `CompanionSnapshot` and dispatches
core ride controls through `main.gd`'s `dispatch_companion_command()`.

## Maps

A map is one `WorldStyle` id (`valley`, `fantasy`, `volcano`). Each map has its
own land, roads, routes and look; the map is chosen in the ride setup and
saved in the settings. Building a map has two stages:

1. **Generate** (`WorldGen`, pure data, seed 7): heightmap (4096 m square,
   513² at 8 m, refined to 1025² at 4 m), erosion, the road network (roads,
   junctions, carving into the terrain), building sites, trees and
   map-specific `features` for the dressing. The valley is built inside
   `WorldGen`; the other maps live in `world/maps/` and drive the same tools
   (`loop_through`, `detour`, `climb_to`, `hairpins_to`, `way_down`, `trail`,
   `try_site`, ...). The last step (`_clear_roads()`) lowers the ground wherever it
   still reaches over a paved road.
2. **Dress** (`WorldBuilder` and friends, scene nodes): terrain chunks (16 × 16)
   with LODs, road and junction meshes, water, trees (MultiMesh, near and far
   LODs), grass and flowers (`GrassField`), buildings, rocks, then the map's own
   scenery node (`FantasyRealm`, `VolcanoDress`), `Wildlife`, `Landmarks` and
   `SoundRig`.

The menus need no map: `RouteCatalog` reads the routes of every map from
`game/routes/*.json` and `Previews` the pictures from `game/assets/previews/`.

`MapBuild` makes stage 1 and the scenery of stage 2 (all `WorldBuilder.steps()`
but the trails) on a thread of its own, in a tree outside the scene. Two things
follow for code that runs there: it must not need the scene tree, and shader
globals go through `WorldBuilder.shared`, as another map may be on screen. Every
mesh it makes or reads waits for the renderer on the main thread, so `MapBuild.help()`
runs each frame, and `Landmarks.Batch` gathers simple shapes as arrays.

- **Home screen**: `main._home_frame()` orders the chosen map, puts it in place
  (`_stand()`), shows it piece by piece behind the still picture (`Previews.of_home`)
  and lets `MenuBackdrop` fade into `HomeScene`: the player's avatar, a friend and
  a camera on a fixed stretch of road. Behind the other pages nothing is drawn.
- **Ride**: `main.start_ride()` takes the same `MapBuild`, finished or not, and runs
  the rest (`_ride_steps`: trails, animals, landmarks, rock faces, sounds) behind
  `LoadingScreen`, with a frame between the steps. `built_map` names the map that is
  ready to ride; it stays for the next ride.
- **New shaders**: the first pictures after an update, and the change between Low and
  the other presets (`GFX_LEAN`), make shaders for 1 to 12 seconds on a slow computer,
  in one piece. `main._prepare_graphics()` puts the `LoadingScreen` in front before that
  starts and draws the world behind it until nothing new is made
  (`Quality.pipelines_made()`). `Settings.shaders_ready` keeps which sets
  (`Quality.shader_set()`) exist already, so that a normal start shows nothing.

After a change to roads, routes or land run `game/tools/export_routes.gd`
(`tests/test_menu.gd` fails until then).

**Determinism rule.** Records, ghosts and segment times are stored per route,
so a route must keep its exact shape once released. Generation must not depend
on frame timing, dictionary order or anything outside the seed. The valley must
stay bit-identical: before committing a change to shared generation code, diff
the `test_progress` output before and after (route lengths, climbs, sites). If a
released route has to change, give it a new id; the old one goes to
`Route.OLD_ROUTES` so that past rides keep their name. New roads are appended
after all existing ones, trails included: the shape of a trail depends on its
place in `WorldGen.roads`. `WorldGen.gentle()` draws a quiet road through given
points, without a path search.

Map-specific code is spread over a few registries today (see
[STATUS.md](STATUS.md), technical debt). Adding a map touches:

| Where | What |
|---|---|
| `WorldStyle.IDS` and `WORLD_<ID>` in `strings.csv` | The id and its display name |
| `world/maps/<name>_map.gd` | `generate(gen)`, `height()`, `erosion_weight()`, `rock_weight()`, `routes(w)` |
| `WorldGen.generate()`, `_base_height()`, `_erosion_weight()`, rock weight | Dispatch to the new map |
| `Route.all()` and `Route.MAP_ROUTES` | Its routes, in menu order |
| `WorldBuilder` (`style` flags), `SkyRig.set_style()`, `Wildlife`, `GrassField`, `SoundRig` | Its look, light, animals, grass and ambience |
| `Landmarks.MAP_SECRETS`, `Landmarks.CLIMB_IDS`, `MapSecrets` | Secrets and the climbing roads that get km stones and guardrails |
| `game/tests/test_progress.gd` | Every map in `Route.MAP_ROUTES` gets the generic route checks (both directions, names, rideable bends, segments) automatically; add checks for the map's own features |

## Routes

A `Route` is a list of legs along roads (`[road index, from s, length]`; a
negative length rides against the road's direction), joined at junctions with
rounded corners. It is sampled every metre (position, road, road distance,
direction) so the rider rides the real road surface, and analysed for its timed
segments (hardest climb, a sprint). Routes are ridden as laps from the
start / finish line. `Route.make()` is the only constructor; the tests check
every route for continuity, rideable bends, surface and segments.

Every route is a round course: no turning back and no stretch of road ridden
twice in a lap (the tests check it). A climb therefore needs a second road down
the other side: `WorldGen.way_down()`.

**Trails.** `WorldGen.trail()` lays a mountain-bike trail between two points of
paved roads: a path through waypoints that winds from side to side and rolls
over the ground, with banked bends (`Road.bank`), roots and stones
(`Road.roots`, `Road.stones`). `WorldGen.road_surface()` includes all of them, so
the wheels feel what `TrailBuilder` draws. `_fit_trails()` cuts a narrow bench for
the trail into the fine terrain grid; `trail.gdshader` fades the strip into the
land, and the grass field reads its distance map (`gt_trail`) to grow up to the
worn line. `WorldGen.TRAIL_WOODS` lists the trails that get more forest around
them.

## Secrets and landmarks

`Landmarks` places roadside details and the secrets of the valley;
`MapSecrets` builds the other maps' secrets with the same helpers. A secret is
an id with a world position the rider has to come near (`SPOT_RANGE`, default
range otherwise). `RideHistory.SECRETS` is the master list (achievement "find
them all"), and each has `SECRET_<ID>` text in `strings.csv`. Every secret has a
debug view (`--cam=secret --look=<id>`) for screenshots.

## Training

- `Workout`: steps with power targets as FTP fractions (`steady`, `ramp`,
  `free`, optional cadence and cue text). Loaded from `game/workouts/*.json`
  and from `Documents/Indora/Workouts` (`.zwo`, `.erg`, `.mrc`). `resized(minutes)`
  gives the same workout in another length: intervals stay as they are, the number of
  rounds (`rounds_in`, read from the steps) and the easy riding change.
- Plans: `game/plans/*.json`, weeks of workout ids; `RideHistory.active_plan`
  remembers progress and the home screen offers the next workout.
- `WorkoutPlayer`: target watts, skip, intensity bias, ERG release when the
  cadence collapses, compliance, the ramp-test FTP result.
- `RideStats`: averages, weighted power, intensity, training load, work, best
  powers, time in seven zones. Metric names are the game's own (no trademarked
  terms).

## Persistence

| Data | Where | Owner |
|---|---|---|
| Settings (audio, graphics, controls, map) | `user://settings.cfg` | `Settings` |
| Rider profile (name, weight, FTP, figure, rider/bike colours, helmet, patterns, SVG overlays, skin tone) | `user://profile.cfg` | `RiderProfile` |
| History, records, achievements, secrets, plan | `user://history.json` | `RideHistory` |
| Ride in progress (removed once saved or discarded) | `user://ride_journal.jsonl` | `RideJournal` |
| Ghost laps | `user://ghosts/<route>.json` | `GhostRider` |
| Online device id, secret and refresh token of each server | `user://online.cfg` | `OnlineApi` |
| FIT files | `Documents/Indora/Rides` | `RideRecorder` via `main.finish_ride()` |
| Screenshots | next to the FIT file; those taken by hand also without one | `RideScreenshots` via `main.finish_ride()` |
| Imported workouts | `Documents/Indora/Workouts` | `Workout` |

Settings, profile, history and ghosts go through `SafeFile`: a new version is
written aside before it takes the old one's place, and the old one stays as
`.bak`, so a crash while saving costs the last change at most.

`user://` is `%APPDATA%\Godot\app_userdata\Indora` on Windows. Test mode
(any command-line argument) reads the settings and profile but writes nothing
(`transient`), starts with an empty history unless a test passes
`--history=<file>`, and writes no FIT file (unless given `--ridesdir`).

While riding, the samples and the state of the ride are appended to the journal
every 10 s. The state names the route being ridden, which turns, U-turns and the
pause menu change (the other direction is a route of its own). A journal left behind by a crash is offered at the next start
(`RecoveryScreen`): ride on, save as it is, or discard. Simulator rides are not
journalled.

## UI

`MenuLayer` is a stack of full-screen `MenuScreen`s over the live world; Esc or
gamepad B goes back. Each screen builds itself in `build()` from the shared
`Ui` helpers and theme, so keyboard, mouse and gamepad focus work the same
everywhere. Arrow keys, D-pad and stick go where `MenuKeys` leads: to what is
level with the selected control, and up and down through its card and its list
before they leave them. Where no control follows, the page scrolls. A new page
needs no code for this. Every visible text is a key in `game/i18n/strings.csv`
(English and German); `tr()` resolves it.

## Rendering and performance

- Quality presets Low to Ultra (`Quality.PRESETS`) change render scale (FSR 2
  from Medium up, TAA at full resolution, where FSR 2 made fine detail flicker), shadows, fog, SSAO / SSIL, tree and grass distance and density,
  and the number of other riders. They apply live. Before the player chose one,
  `Quality.suggest()` picks it by the name and kind of the graphics adapter.
- Colours: AgX tone mapping, then the 33³ table built by `ColorGrade` (olive
  vegetation, cool shadows, warm lights). Change the look there, not per material.
- At night the one shadow-casting light is the moon (`SkyRig.moon_dir()`).
- `ContactShadow` darkens the ground under wheels and feet where cloud shade
  leaves no sun shadow; it also works on Low, which has no SSAO.
- Tree shadows: within `full_shadows` metres of the camera (set per preset, no
  limit on Low) a tree casts with its leaf cards, beyond that with a solid stand-in
  (`TreeShadows`, one mesh per cell). `foliage_card.gdshader` and
  `tree_shadow.gdshader` swap them tree by tree from the shader global
  `tree_shadow`. An instance alpha below one marks a tree that has a stand-in, so
  shrubs and island trees made from the same meshes keep their card shadows. Do not
  give the cells second MultiMeshes for this: thousands of small instance buffers
  took 590 MB of graphics memory and 4 ms a frame on an integrated GPU.
- Conifers near the camera are built from bough cards (`bough_card`: fir and pine
  boughs, a dead twig and a top shoot rendered from scanned saplings), one card a
  branch. `UV` picks the atlas cell, `UV2.x` runs from trunk to tip. Each of the
  five kinds has two variants, chosen per 128 m cell by a hash, never from the
  shared `rng`, so that trees keep their places.
- Broadleaf crowns take their cards from `leaf_atlas` (four beech sprays built from
  scanned leaves, three rowan twigs cut from a scanned tree; `UV` picks the cell).
  Rowans have no places of their own: `_grows_rowan` lets them stand in for the
  birches of some cells, or for the beeches of some cells at the edge of the wood.
- Water mirrors through a partly metallic surface. `METALLIC` and `ALBEDO` in
  `water.gdshader` are solved together so that the mirror tint never scatters
  light; otherwise the lake turns milky.
- The riders' jerseys flutter in the headwind. The folds are simulated beforehand
  (`tools/bake_jersey.py`, a neural cloth solver) and played back by
  `actor.gdshader` as a loop of 16 frames: normals from `*_cloth.png`, the lift of
  each vertex from `*_lift.png`. `RiderAvatar` sets pace and strength by speed. The
  lift is stored by vertex number (`CUSTOM0.w`), so bake again after changing a rider
  model; `make_rider_masks.py` only fills in the points it adds.
- The riders' clothes are drawn, not painted. `tools/rider_garments.py` measures each
  rider: how far every vertex is from hem, cuff, collar, leg band and side seam, in
  metres along the cloth. The distances travel in the model (`TEXCOORD_4..7`), the cut in
  `RiderAvatar.FIT`. From them `rider_kit.gdshaderinc` draws hems, zip, pockets, seams,
  stitches and mesh, so edges stay sharp at every distance and in every colour. Prints
  (`garment_print()` in `garments.gdshaderinc`, SVGs) are laid out on simple shapes
  instead: a tube with an arch over the shoulders for the body, tubes for sleeves and
  legs, which keeps lines straight. On the shorts they end at a seam below the hip.
  `make_rider_masks.py` also splits long edges under the clothes and smooths the bone
  weights there; with uneven weights the cloth shears when the rider bends over and
  every straight line on it turns into a zigzag.
- The riders' legs and waist deform past linear skinning during the pedal stroke.
  `tools/make_rider_masks.py` writes rest-pose XYZ and helmet-shell masks
  into extra vertex channels (`TEXCOORD_1/2/3`, per vertex and averaged over UV
  seams so seams stay closed); `RiderAvatar` sends the pedal phase, knee bend, hip
  flex, glutes, breathing and effort to `actor.gdshader`, which restores knee
  volume, adds a patella, flexes quads/hamstrings/calves and fills the waist
  against the lean. The helmet shell takes its base colour, pattern and SVG print
  from the customiser, and `BikeModel` models detailed front and rear derailleurs
  with a parallelogram, adjustable pivots, clutch and cage. The meshes are worked out
  for the first bike of a kind and shared by the others, which only bring their own
  colours: riders in the traffic change their bikes while you ride past.
- `actor.gdshader` also shades people (`person` = 1, set by `RiderAvatar`; not on
  Low). Skin is found in the shader, not painted: warm, moderately saturated, not
  dark and not kit (`kit_mask`). It gets light that wraps round the terminator with
  a red edge, roughness near 0.5 with fine noise, and a sweat sheen from `sweat`
  (0..1, follows the effort slowly, `RiderAvatar._sweat`). Kit and dark fabric get
  a fine weave in the normal (only while a thread spans a few pixels, or it would
  shimmer) and a faint sheen at grazing angles. Bikes use `clearcoat` (a second,
  sharp highlight on frame, accent and carbon) and `dirt` (trail dust by model
  height, mountain bikes only). `RiderAvatar` adds a slow weight shift on the
  saddle and turns the head into a bend before the bike leans.
- Villages and roadsides: `house.gdshader` (the fishing town's houses) gives the walls damp
  patches, dirty corners, 2 cm plaster grain and a splash zone above the plinth; windows get
  cross bars, sills, rain stains and flower boxes, and on High and Ultra (`floor_detail`),
  within 60 m, a parallax room behind the glass. `road.gdshader` lets weeds grow in cracks and
  along the asphalt's rim near the camera (not on Low). `Landmarks._yard_props` puts woodpiles,
  benches, bins, hay bales, barrels and crates beside the valley's farms and chapel and the
  town's houses: its own random stream (seed 4471, the shared ones decide trees and rocks),
  level ground only, never near a road or street, one `Yards` batch per cell cut off at 170 m.
  Views for screenshots: `--cam=secret --look=yard_farmhouse`, `yard_barn`, `town`.
- `tools/gfx_bench.py` takes the same fourteen pictures (two of them in rain) and five GPU timings on
  every run, and measures how much the picture flickers; use it before and after
  every visual change.
- Low is for GPUs on the processor and works differently ("lean"):
  - `shaders/gfx.gdshaderinc` is replaced by `#define GFX_LEAN` at runtime, which
    recompiles every shader that includes it. Lean shaders read the horizon map
    and the cloud shadows per vertex, skip the normal maps of plants and take
    fewer samples on terrain and trails. Other presets compile as before.
  - No temporal pass (its motion vectors draw the scene a second time): FSR 1
    and SMAA instead of FSR 2.
  - Shadows have hard edges: soft ones are drawn as random dots, which only a
    temporal pass blends together.
  - Clouds at a quarter of the resolution; the sky's reflection map is made anew
    every 5 s instead of every frame. The sky shader must not use `TIME` or
    `POSITION` there (`sky_eye` from `SkyRig` instead), as either one makes the
    engine redo that map in every frame.
  - `AutoResolution` lowers the 3D resolution in steps while the GPU needs more
    than 29 ms, and raises it again below 18 ms. The HUD stays sharp.
- Terrain chunks have levels of detail that keep all nodes on the rim
  (`terrain::chunk_lods`), so neighbours of any level meet without cracks.
- Terrain, trees and buildings sample the baked horizon map for shadows of
  distant mountains; clouds cast moving shadows through the same include.
- Grass is GPU-placed around the camera from a height texture and a mask. Ground and
  blades take their large-scale colour from the same function (`meadow_tone` in
  `landuse.gdshaderinc`), so they match wherever the grass ends.
- Undergrowth (shrubs, saplings, young spruces) stands only near roads and trails.
  It has its own random numbers: trees and rocks keep their places when it changes.
  Shrubs are upright branches from the ground under a few uneven clumps of cards
  from `leaf_atlas` (`SHRUBS`: hazel, bramble, sapling).
- Herbs (nettle, periwinkle, dandelion, broad-leaved weeds; `_scatter_herbs`, own
  random numbers again) come from scanned plants: one scan per kind and 128 m cell,
  no shadows, 60 m on Ultra, 45 m on High, 25 m on Medium, none on Low. They shrink
  away in `foliage_card.gdshader` (`far_fade`) instead of cross-fading. A few fallen
  branches lie in the wood (High and Ultra).
- The floor of the wood: `_canopy_mask` writes where crowns stand over the ground
  (2 m cells, global `gt_canopy`). On High and Ultra, `terrain.gdshader` lays moss and
  leaf litter there and `grass_field.gdshader` thins and shortens the grass.
- Light without SDFGI (too dear, and unstable at speed): `ground_bounce` in
  `horizon.gdshaderinc` adds the sunlight the ground throws back to surfaces that face
  down or sideways (terrain, buildings, figures, foliage cards; Medium and up), from
  the global `gt_bounce`, which `SkyRig` sets from the map's mean ground colour, the
  sun and its height. `under_trees` dims the fill light by a fifth and tints it green
  where `gt_canopy` says a crown is overhead (High and Ultra). SSAO has a 0.8 m
  radius: contact in grass, at wheels and at the foot of walls rather than wide halos.
  The sun's `light_angular_distance` stays 0.6: 0.5 made the fine road markings of the
  ring road shimmer (twice the frame-to-frame swing in the flicker gate).
- Calm in the distance: beyond about 100 m the terrain takes its slope (light, rock,
  grass, snow) from `land_nrm`, a picture of all slopes with mipmaps
  (`WorldBuilder.land_normals`), because the triangle a far pixel happens to hit is
  another one every frame. Far water is a little rougher for the same reason: a pixel
  there mirrors many ripples, not one. Lines thinner than a pixel (foam) get as wide as
  a pixel and paler. Low has no temporal pass, so it takes back the sharper mipmaps the
  engine picks at a reduced render scale (`Quality.calm_textures`). `sun_brdf` is capped, or a
  glint becomes infinite and glow makes a bright block of it.
- Weather (`world/weather.gd`, setting "Weather": Dry or Changeable; ride physics and
  training are not touched). `Weather` moves four numbers (wetness, rain, overcast, haze)
  towards the look of a state (dry, haze, rain, after rain) over 75 s or more, and
  publishes `wetness` and `rain` as shader globals. `SkyRig.overcast` covers the sky
  (cloud cover up, sun weaker with softer shadows, less colour, no sun disc) and
  `SkyRig.haze` thickens the fog; in the valley a mist lies on the morning (5 to 9
  o'clock) in any weather. Wet surfaces (`wet_albedo`, `wet_rough` in
  `horizon.gdshaderinc`: road, path, trail, terrain, buildings; grass and leaves a little
  darker) are up to 35 % darker and glossy; on the road, puddles stand in flat dips
  (low road noise) with rings from the drops (`rain_rings`, also on the lake), none on Low.
  The rain is one `GPUParticles3D` that follows the camera (3000 streaks on Ultra, 1500
  High, 600 Medium, none on Low): thin cards stretched along the drops' velocity relative
  to the camera (`rain.gdshader`), never thinner than a pixel so that they do not
  flicker. Pollen in backlight (`air_dust.gdshader`, High and Ultra, 200 specks) and a
  few falling leaves where `WorldBuilder.canopy_at` says a wood stands are particles too.
  The sound is a looped `Synth` "rain" bed that makes the other ambience give way.
  Debug: `--weather=dry|haze|rain|after_rain` fixes a state.
- Far objects are batched (`Landmarks.Batch`) or MultiMesh-instanced; animals
  and riders animate only near the camera.
- People and animals are `Figure`s: one skinned mesh with clips whose playback
  speed follows the ground speed (`actors.json`), so feet do not slide. Herds
  share one material per coat. Vehicles (`VehicleModel`) are a body mesh plus
  wheel nodes; one shader paints them by mask and lights their lamps.
- Measure with `--perf=15` (see [DEVELOPMENT.md](DEVELOPMENT.md)); target is
  60 fps at 1080p on Medium on a GTX 1660 class GPU.

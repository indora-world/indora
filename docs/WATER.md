<!-- Copyright (c) 2026 Indora GbR and the Indora contributors -->
<!-- SPDX-License-Identifier: AGPL-3.0-or-later -->

# On the water

Each of the three maps has a whitewater river running into its lake, and three
routes for a rowing scull, a kayak or a canoe (the scull is the default, what a rowing
machine is for):

| Kind | Route | What it is |
|---|---|---|
| `river` | Alpine Rapids, Glimmer Falls Run, Meltwater Run | From the source down the rapids, out over the lake and round its buoy loop (1 or 2 times, so that a run is about 3.5 to 4 km and lasts 15 to 20 minutes), to the finish arch; the picture fades and the next run starts at the top |
| `buoys` | Buoy Course, Mirror Circuit, Iceberg Slalom | A marked loop on the lake |
| `open` | Open Water, Mirror Drift, Lagoon Drift | Waypoints picked anew for every ride (no lap records) |

The river is part of the world, so riders on the road see it too, with its
bridges, slalom gates, rafts, ducks and the rest.

A run starts 18 m down the river, under a start arch, with bunting further down
and boats pulled up on the banks, so there is water behind the boat. White water
holds the hull back (twice the drag) and the current is gentle, about 1 to 1.4 m/s
on the rapids. The way from the river mouth joins the buoy loop where it runs
along it; the arch stands on the loop, so every lap of the lake ends under it and
the last one ends the run (`WaterRoute.lake_course`, `lake_laps`).

## How it fits together

| File | What it does |
|---|---|
| `scripts/water/waterway.gd` | The river's course, its water level and the bed carved into the land (roads keep their height and cross on bridges) |
| `scripts/water/water_route.gd` | The water routes. Kept apart from `Route.all()`: the online server only knows the roads |
| `scripts/water/water_world.gd` | River surface, falls, bridges, boulders, gates, buoys, other crews, ducks and toys |
| `scripts/water/boat_avatar.gd` | Hulls with posed paddlers and rowers, self-inflating collar and bow lamp |
| `tools/blender_scull.py` | The racing scull: the generated hull (`assets-src/meshy/scull`) with the moulded-in shoes and seat cut away, plus slide rails, stretcher and riggers built here; without that file the hull is modelled in code |
| `scripts/water/boat_wake.gd` | What a boat does to the water: foam and shade round the hull, bow wave, V and churned trail (`shaders/boat_wake.gdshader`), puddles where a blade pulled (`shaders/ripple.gdshader`), droplets, bow spray in white water |
| `scripts/water/boat_ride.gd` | The player's boat: steering round what floats ahead, splashes, the fade between runs |

Boats move by their own physics (`RidePhysics.set_boat`): power against water
drag, a scull faster than a kayak, a kayak faster than a canoe, plus the current of
the river. The trainer stays on flat ground.

### The scull

The boat is a 6.5 m shell (a real one is 8.2 m: shorter turns better in a river). Its hull
is a Meshy model squeezed to a racing shape; the oars and the sliding seat are
built in code so that they fit the animation exactly.

The rower faces the stern, sits on a slide and works two oars. A stroke is
40 % drive, 60 % recovery: the legs push, the back swings, the arms draw the
handles in while the blades sweep to the stern; on the way back the arms go
first, then the back, then the seat. The blades are squared in the water, turned
flat and lifted for the recovery. The hands are placed by the body and the oar
follows them (`BoatAvatar._oar_angle`), so a hand is never off its handle
(`tests/test_water.gd` checks it through a whole stroke). The figures have no
fingers, so each hand is rolled palm down (`Figure.roll`) and lies on its handle;
the left gate stands 2.5 cm higher so the handles pass over each other. The
rower is drawn at 86 % next to the slim shell and wears the life collar like the
other boats, in yellow on an orange or red jacket so that it shows. The stroke rate is the
rowing machine's own; with a bike trainer it is read off the cadence.

### The water itself

Cheap, and shaped by the quality preset. Nothing is simulated; the look is made by shaders.

- **Lake** (`shaders/water.gdshader`): a third normal map, taken very large, says where
  wind ruffles the surface and where it lies calm, so the lake has patches of mirror
  and of ripple. Near the camera two fine ripple layers add the small glints. The foam
  at the shore moves in and out with little waves and a thin line marks where the last
  one broke; over the shallows a bright net of caustics plays on the bed (by day,
  fading with depth and distance). Fine ripples and caustics are left out of the Low
  preset (`GFX_LEAN`).
- **Boats** (`BoatWake`): one flat alpha-blended quad round each boat (foam collar and a
  soft shade at the waterline, the bow wave, the two ridges of the V and the trail
  behind) that streams aft with the speed *through* the water: the river's current is
  taken off. A scull leaves less of a wake than a raft. On the player's boat each
  blade that is in the water leaves a ring and a patch of churn (a pool of 20 small
  quads, which drift with the current) and throws droplets at the catch and the
  release. Crews near the camera get the wake but no puddles.
- **River**: spray over the bow of a fast boat in white water and a mist where the source
  fall lands.
- **Low preset**: no droplets, no spray, no mist, half the puddles
  (`BoatWake.lean`, set by `Quality.apply`).

Cost, measured at 1080p on a Radeon RX 9070 XT: GPU render time on the lake
5.08 ms before, 5.24 ms after (High), on the rapids 7.04 and 7.12 ms, on Ultra 6.91 and
7.01 ms.

## Rowing machines and ergs

A rower that offers the Bluetooth Fitness Machine Service (`0x1826`) with
Rower Data (`0x2AD1`) connects like a trainer. Stroke rate, power and heart
rate are used; stroke count, pace and resistance are decoded
(`parse_rower_data` in `native/src/ble.rs`, with tests). The stroke rate drives
the crew and is recorded in place of the cadence. Bike trainers and the
keyboard simulator can paddle too: their cadence sets the stroke rate.

Not tried with a real rowing machine yet.

### Ergometers without the standard service

Some ergometers speak their maker's own protocol, for instance the Concept2 PM5
(base UUID `CE060000-43E5-11E4-916C-0800200C9A66`). Supporting one means an
adapter next to the FTMS path in `ble.rs` that produces the same
`Event::Rowing` (stroke rate, stroke count, pace, power, resistance) and
`Event::HeartRate`; nothing above that layer has to change. Its characteristics
and byte layout must be taken from the maker's published interface definition.
No maker or model names appear in the game's texts.

## Not yet

- Riding together on the water (the server has no water routes).
- A pace partner and a ghost boat.
- A swan (concept picture in `assets-src/meshy/swan/`).

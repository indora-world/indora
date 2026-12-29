<!-- Copyright (c) 2026 Indora GbR and the Indora contributors -->
<!-- SPDX-License-Identifier: AGPL-3.0-or-later -->

# Contributing to Indora

Contributions are welcome. Indora is licensed under the GNU Affero General
Public License, version 3 or (at your option) any later version
(AGPL-3.0-or-later).

## Contributor License Agreement (CLA)

Before any pull request can be merged, every commit author must accept the
[Contributor License Agreement](CLA.md). Under the CLA, contributors assign
copyright (or, where assignment is not permitted—such as under German law,
§ 29 UrhG—grant exclusive exploitation rights with a grant-back license) to
the Indora GbR.

When you open a pull request, the automated **CLA Assistant** workflow checks
you and all commit authors. If you have not signed yet, the check fails; reply on
the pull request with this sentence and nothing else, and it runs again:

```text
I have read the Indora GbR CLA and I agree to it.
```

Signatures are recorded once in the repository's `cla-signatures` branch.

## How to work

These hints are for everybody, whether you write the code yourself or an AI assistant
helps you. Setup, conventions and all commands are in
[docs/DEVELOPMENT.md](docs/DEVELOPMENT.md); read the part you need first:

| You touch | Read first |
|---|---|
| Any code | [Conventions](docs/DEVELOPMENT.md#conventions), [Architecture](docs/ARCHITECTURE.md) |
| Something you can see | [Debug command line](docs/DEVELOPMENT.md#debug-command-line) for pictures of any place and hour |
| Roads, routes, maps | Determinism under [Tests](docs/DEVELOPMENT.md#tests), then export the maps for the server |
| Online play, `server/` | [Protocol](docs/PROTOCOL.md), [Server](docs/SERVER.md) |
| Phone layout, Android | [Android](docs/ANDROID.md) |
| Models, textures, sounds | [Assets and licences](docs/DEVELOPMENT.md#assets-and-licences) |

1. **Every change starts with an issue.** Look for one, and if there is none, create it
   before you start; GitHub offers a form for a bug and one for an idea. For a bug you
   want to fix, write it once you can reproduce it, with the command that shows it,
   what you measured and the likely cause with a link to the code. From the command
   line, use the names of the form's fields as headings.
2. **Show that you are working on it.** When you start, assign the issue to yourself
   and give it the label `WIP`, so that nobody does the same work twice:
   `gh issue edit <number> --add-assignee @me --add-label WIP`. Without write access,
   leave a comment instead. If somebody is already assigned, ask them first. If you
   stop, take both away again.
3. **Branch from the current `main`**, one topic per branch (`fix/…`, `feat/…`,
   `docs/…`).
4. **Reproduce before you fix, and measure.** "Up to 19 cm above the road" can be
   checked again afterwards, "looks odd" cannot. Fix the cause, not only the place
   where it showed.
5. **Keep the change small.** Leave code alone that has nothing to do with it, and
   open an issue for other bugs you find on the way.
6. **Add a test** to `game/tests/` or next to the Rust code if the bug could come
   back unnoticed. It has to fail without your fix.
7. **Look at the result**, not only at the tests. Still pictures hide flicker and
   jumps, so check moving things and shaders in motion (`--seq`,
   `tools/gfx_bench.py flicker`).

Always:

- **Tests and debug runs never reach a real trainer.** Start the game with at least
  one argument after `--` (that selects the simulator), and never call `TrainerLink`
  from a test.
- No keys, passwords, private addresses, names of riders or paths of your computer in
  code, commits, issues, pull requests or pictures.
- The person who sends a change is its author, whatever tools helped. Read it, try it
  and be able to explain it. An AI is not listed as author or co-author.

Things that cost time if you don't know them:

- In a fresh clone or worktree, build `native/` and import the project once
  (`./run.sh --sim` or `.\run.ps1 -Sim` does both and starts the game without
  Bluetooth; `godot --headless --path game --import` only imports). Until then, and
  after adding a script with a `class_name`, Godot reports "Identifier not declared".
- Every flag after `--` needs a value (`--lock=1`), except `--sim`.
- Pictures need a window; `--headless` cannot take them.
- `test.ps1` starts a server on a fixed port, and `test_customise` writes to the
  user folder: don't run either of them twice at the same time. The other suites can
  run side by side.

## Before you send a pull request

- Run the checks: `./test.sh` on Linux, or `.\test.ps1` on Windows, plus
  `cargo fmt --check`, `cargo clippy --locked --all-targets -- -D warnings`,
  `cargo test --locked` and `cargo deny check` in `server/` when touching the
  server.
- Run `python3 -I tools/normalize_sources.py . --check`. If it reports changes,
  run it without `--check` to apply the standard copyright and SPDX headers,
  line endings and formatting.
- New or changed assets need a compatible licence (CC0, CC-BY with attribution,
  or your own work), an entry in `assets-src/manifest.json`, and a regenerated
  `THIRD_PARTY_NOTICES.md` and `THIRD_PARTY_LICENSES.md` (`python3 -I tools/third_party_notices.py .`).
  A CC BY asset also needs a `changes` entry when it was modified.
- CI covers only the source headers and the server. The game suites run on your
  computer, so say in the pull request which ones ran.

## What a pull request contains

There is a template for a [fix](.github/PULL_REQUEST_TEMPLATE/fix.md), one for a
[feature](.github/PULL_REQUEST_TEMPLATE/feature.md) and a
[short one](.github/pull_request_template.md) for everything else. GitHub fills in the
short one; to change to another, open the Preview tab and click its name.

Write it for somebody who plays the game and has not seen the code:

- **Title:** what is better now, not what you did to the code. "Keep turns and
  rounded junction corners on the road", not "Refactor turn_target()".
- **`Fixes #123`** for each issue it closes.
- **What was wrong / What happens now**, or for a feature what it does: a few short
  points. Give numbers before and after where you measured something.
- **Pictures** for every change you can see, see below.
- **Tests:** what ran and the result, and also what you did *not* try, for example
  a real trainer or a phone. Don't write that something works if you only expect it.
- **Left as it is:** known gaps, if there are any.

### Pictures

- Before and after, side by side in a table, from the same place, hour, camera and
  window size. A new feature needs only the "after".
- In the world: Low (`--quality=0`) and Ultra (`--quality=3`), and a night picture
  if light plays a part. Add `--hud=0` unless the display is the point.
- Menus and displays: English and German (`--lang=en`, `--lang=de`), and the phone
  layout (`--mobile=640 --size=2424x1080`) if the page exists there.
- Movement: a few frames in a row (`--seq`), or numbers.
- **Menus show the profile of the person at this computer**: name, weight, FTP, rides.
  Let the game use an empty user folder for the picture: set `APPDATA` (Windows) or
  `XDG_DATA_HOME` (Linux) to a new, empty folder for that one command.
- Look at every picture before you upload it. It has to show the change, and no
  private data.

```bash
godot --path game -- --style=fantasy --route=realm --dist=700 --hour=12 --hud=0 \
  --quality=3 --size=1280x720 --shot=../screenshots/day-after.png
```

`screenshots/` is ignored by git; create it first. The path counts from `game/`.

Pictures don't belong in a commit: they would stay in every clone. Drag them into the
description on GitHub, or let a current GitHub CLI upload them. Write the description
to a file that starts as a copy of the template, name the pictures in it, and attach
each one:

```markdown
| | Before | After |
|---|---|---|
| Day, Ultra | ![Day, before](./day-before.png) | ![Day, after](./day-after.png) |
```

```bash
gh pr create --title "..." --body-file screenshots/description.md \
  --attach screenshots/day-before.png --attach screenshots/day-after.png
```

`gh pr edit 123` takes the same options for a pull request that is already open.

## Code of Conduct

Please follow the [Code of Conduct](CODE_OF_CONDUCT.md) in all project spaces.

<!-- Copyright (c) 2026 Indora GbR and the Indora contributors -->
<!-- SPDX-License-Identifier: AGPL-3.0-or-later -->

# Releasing

A release is a tag. Pushing `v1.2.3` runs
[`.github/workflows/release.yml`](../.github/workflows/release.yml), which builds
every package, tests the Windows and Linux ones and puts them on a **draft**
GitHub release. Nothing is public until someone publishes that draft.

## Cutting a release

1. Merge what belongs in it into `main` and wait for CI.
2. Tag and push. A version with a suffix (`v1.2.3-rc.1`) becomes a pre-release.

   ```sh
   git switch main && git pull
   git tag -a v1.2.3 -m "Indora 1.2.3"
   git push origin v1.2.3
   ```

3. Watch the run: `gh run watch`. If a job fails, fix it, delete the tag
   (`git push --delete origin v1.2.3`, `git tag -d v1.2.3`) and the draft, and
   tag again.
4. Play it. Install on a real machine and ride a few minutes with a real
   trainer; the automated tests only use the simulator and draw nothing.
5. Edit the draft's notes and publish it.
6. Try the download buttons in the README and on [indora.world](https://indora.world/#download).
   They lead to the files of the latest release, which GitHub finds by name, so a file must
   keep its name from release to release. Drafts and pre-releases don't count.

To try the workflow without a release, start it by hand
(`gh workflow run release.yml -f version=0.1.0-dev`). The packages are then at the
bottom of the run's page for one day. In a private repository they use up the Actions
storage of the account, which is counted over the month; files of a release don't.

The version comes from the tag alone; no file has to be edited. The workflow writes
it into the project settings before each export
([`stamp_version.py`](../packaging/stamp_version.py)). The game shows it under
Settings, "About & legal", and prints it at the start of `godot.log`; any other build
says "Development build".

## What it builds

| Platform | Files |
|---|---|
| Windows x64 | `Indora-windows-x64-setup.exe` (English and German, per user or for everyone, with uninstaller) and `Indora-windows-x64-portable.zip` |
| Debian, Ubuntu, Mint | `Indora-linux-x86_64.deb` |
| Fedora, openSUSE | `Indora-linux-x86_64.rpm` |
| Arch, SteamOS | `Indora-linux-x86_64.pkg.tar.zst` |
| Any Linux | `Indora-linux-x86_64.AppImage` |

`SHA256SUMS.txt` lists all of them, and the build provenance is attested.
Linux packages need glibc 2.35 or newer.

## What the pipeline checks

- Every build: the export fails if Godot reports a script error.
- Windows ([`smoke_test.ps1`](../packaging/windows/smoke_test.ps1)): silent
  install, the native library needs no Visual C++ runtime, the installed game
  starts and rides on all three maps without errors and knows its version, silent
  uninstall.
- Linux ([`smoke_test.sh`](../packaging/linux/smoke_test.sh)): each package
  installs on a clean Ubuntu, Debian, Fedora, openSUSE and Arch container,
  which proves the dependency list, and the game starts and rides there and knows
  its version; the AppImage runs on the build machine.

The runs are headless with the simulated trainer: graphics, sound and Bluetooth
are not tested.

## macOS

The macOS build (a universal `.dmg`) is switched off. Set the repository
variable `RELEASE_MACOS` to `true` to add it; no test covers it, and macOS
runners use up Actions minutes ten times as fast as Linux ones.

## Signing

Without secrets the builds are unsigned (ad-hoc signed on macOS). Players then
see a SmartScreen warning on Windows ("More info", then "Run anyway") and would
have to clear the quarantine flag on macOS. To sign, set the repository variable
`SIGNING_PROVIDER` and the secrets described at the top of
[`packaging/windows/sign.ps1`](../packaging/windows/sign.ps1); the macOS secrets
are listed in the release workflow.

## Changing the pieces

- Installer: [`packaging/windows/Indora.iss`](../packaging/windows/Indora.iss)
  (Inno Setup 6). Its pictures come from `python tools/make_installer_art.py`,
  the icons from `python tools/generate_icons.py` (needs `rsvg-convert`).
- Linux packages: [`packaging/linux/nfpm.yaml`](../packaging/linux/nfpm.yaml) and
  [`build_appimage.sh`](../packaging/linux/build_appimage.sh). The native library
  is built on Debian 12 by
  [`build_native.sh`](../packaging/linux/build_native.sh).
- Godot export presets: `game/export_presets.cfg`. A file the game reads that is
  not a Godot resource (JSON, web files) has to match the presets'
  `include_filter`.
- Godot's version is pinned in the workflow; change it together with the one in
  [DEVELOPMENT.md](DEVELOPMENT.md).

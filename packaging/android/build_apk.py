#!/usr/bin/env python3
# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later
"""Build the Android app: the Rust library, a copy of the game with its pictures
in phone formats, Godot's Android project with our additions, and the APK in
build/android/.

  python packaging/android/build_apk.py                  phone (arm64), release
  python packaging/android/build_apk.py --emulator       x86_64 emulator
  python packaging/android/build_apk.py --debug --install --run

Needs: Rust with the Android targets, the Android SDK and NDK, JDK 17, and
Godot with its Android export template. See docs/ANDROID.md.
"""

import argparse
import json
import os
import re
import shutil
import subprocess
import sys
import zipfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
HERE = Path(__file__).resolve().parent
GAME = ROOT / "game"
# A copy of game/ beside it, so that res://../native still finds the library.
STAGE = ROOT / "game-android"
TEMPLATE = STAGE / "android" / "build"
OUT = ROOT / "build" / "android"
PACKAGE = "world.indora.app"
ACTIVITY = f"{PACKAGE}/com.godot.game.GodotAppLauncher"
API = 24    # the APK's minSdk, so the library loads on every phone it installs on
WINDOWS = os.name == "nt"

PERMISSIONS = """
    <uses-permission android:name="android.permission.BLUETOOTH" android:maxSdkVersion="30" />
    <uses-permission android:name="android.permission.BLUETOOTH_ADMIN" android:maxSdkVersion="30" />
    <uses-permission android:name="android.permission.ACCESS_FINE_LOCATION" android:maxSdkVersion="30" />
    <uses-permission android:name="android.permission.BLUETOOTH_SCAN" android:usesPermissionFlags="neverForLocation" />
    <uses-permission android:name="android.permission.BLUETOOTH_CONNECT" />
    <uses-feature android:name="android.hardware.bluetooth_le" android:required="false" />

"""
PLUGIN = """
        <meta-data
            android:name="org.godotengine.plugin.v2.Indora"
            android:value="world.indora.app.IndoraPlugin" />
"""


def fail(message: str) -> None:
    sys.exit(f"build_apk: {message}")


def run(cmd: list, **kwargs) -> subprocess.CompletedProcess:
    print("+", " ".join(str(c) for c in cmd), flush=True)
    result = subprocess.run([str(c) for c in cmd], **kwargs)
    if result.returncode != 0:
        fail(f"{Path(str(cmd[0])).name} failed with exit code {result.returncode}")
    return result


def android_sdk() -> Path:
    for var in ("ANDROID_HOME", "ANDROID_SDK_ROOT"):
        if os.environ.get(var) and Path(os.environ[var]).is_dir():
            return Path(os.environ[var])
    fail("set ANDROID_HOME to the Android SDK")


def android_ndk(sdk: Path) -> Path:
    for var in ("ANDROID_NDK_HOME", "ANDROID_NDK_ROOT"):
        if os.environ.get(var) and Path(os.environ[var]).is_dir():
            return Path(os.environ[var])
    versions = sorted((sdk / "ndk").glob("*"),
                      key=lambda p: [int(x) if x.isdigit() else 0 for x in p.name.split(".")])
    if not versions:
        fail('no NDK found; install one with sdkmanager "ndk;28.1.13356709"')
    return versions[-1]


def ndk_env(ndk: Path, triple: str) -> dict:
    host = "windows-x86_64" if WINDOWS else (
        "darwin-x86_64" if sys.platform == "darwin" else "linux-x86_64")
    tools = ndk / "toolchains" / "llvm" / "prebuilt" / host / "bin"
    clang = tools / f"{triple}{API}-clang{'.cmd' if WINDOWS else ''}"
    ar = tools / f"llvm-ar{'.exe' if WINDOWS else ''}"
    if not clang.exists():
        fail(f"{clang} not found")
    under = triple.replace("-", "_")
    return dict(os.environ, **{
        f"CARGO_TARGET_{under.upper()}_LINKER": str(clang),
        f"CC_{under}": str(clang),
        f"AR_{under}": str(ar),
    })


def build_library(ndk: Path, triple: str, release: bool) -> None:
    cmd = ["cargo", "build", "--manifest-path", ROOT / "native" / "Cargo.toml",
           "--no-default-features", "--target", triple]
    if release:
        cmd.append("--release")
    run(cmd, env=ndk_env(ndk, triple))


def btleplug_java() -> Path:
    """The Java half of btleplug's Android backend, shipped inside the crate."""
    meta = json.loads(subprocess.check_output(
        ["cargo", "metadata", "--format-version", "1", "--filter-platform",
         "aarch64-linux-android", "--manifest-path", str(ROOT / "native" / "Cargo.toml")]))
    for package in meta["packages"]:
        if package["name"] == "btleplug":
            path = Path(package["manifest_path"]).parent / "src/droidplug/java/src/main/java"
            if path.is_dir():
                return path
    fail("btleplug's Java sources were not found")


def godot_version(godot: str) -> str:
    text = subprocess.check_output([godot, "--version"], text=True).strip()
    parts = text.split(".")
    for i, part in enumerate(parts):
        if part in ("stable", "rc", "beta", "dev") or part.startswith(("rc", "beta", "dev")):
            return ".".join(parts[:i + 1])
    fail(f"cannot read the Godot version from {text!r}")


def template_zip(godot: str, version: str) -> Path:
    places = []
    if os.environ.get("GODOT_TEMPLATES"):
        places.append(Path(os.environ["GODOT_TEMPLATES"]))
    home = Path(shutil.which(godot) or godot).resolve().parent
    if (home / "_sc_").exists() or (home / "._sc_").exists():    # self-contained Godot
        places.append(home / "editor_data" / "export_templates" / version)
    if WINDOWS:
        base = Path(os.environ["APPDATA"]) / "Godot"
    elif sys.platform == "darwin":
        base = Path.home() / "Library/Application Support/Godot"
    else:
        base = Path.home() / ".local/share/godot"
    places.append(base / "export_templates" / version)
    for place in places:
        if (place / "android_source.zip").is_file():
            return place / "android_source.zip"
    fail(f"Godot's Android export template for {version} is not installed "
         f"(looked in {', '.join(map(str, places))})")


def patch(path: Path, anchor: str, addition: str, before: bool = True) -> None:
    text = path.read_text(encoding="utf-8")
    at = text.find(anchor)
    if at < 0:
        fail(f"{path.name}: {anchor!r} not found; Godot's template has changed")
    if not before:
        at += len(anchor)
    path.write_text(text[:at] + addition + text[at:], encoding="utf-8", newline="\n")


def phone_import(rel: str, text: str) -> str:
    """The import settings of one picture for a phone. Pictures the PC does not
    keep in a GPU format (lossless or lossy) would take four times the graphics
    memory or more: they become GPU formats. Smooth gradients (normals, heights)
    get the finer, larger one if their name says so. Normal maps the PC stores
    as BC7 (tools/texture_import.py) get the same treatment as the rest here.
    Pictures of the menus stay as they are."""
    if not rel.startswith("assets/") or rel.startswith(("assets/previews/", "assets/ui/")):
        return text
    if 'importer="texture"' not in text:
        return text
    name = rel.rsplit("/", 1)[-1].lower()
    fine = "normal" in name or "height" in name
    if all(f"\n{line}\n" in text for line in ("compress/mode=2", "compress/high_quality=true", "compress/normal_map=1")):
        if not fine:
            text = text.replace("compress/high_quality=true", "compress/high_quality=false")
        return text.replace("compress/normal_map=1", "compress/normal_map=0")
    if not re.search(r"(?m)^compress/mode=[01]$", text):
        return text
    text = re.sub(r"(?m)^compress/mode=[01]$", "compress/mode=2", text)
    if fine:
        text = text.replace("compress/high_quality=false", "compress/high_quality=true")
    return text


def stage_project() -> None:
    """Brings game-android/ up to date with game/. Only files that changed are
    copied, so Godot's import of the others is kept."""
    listing = STAGE / ".staged.json"
    before = json.loads(listing.read_text(encoding="utf-8")) if listing.is_file() else {}
    now = {}
    for folder, folders, files in os.walk(GAME):
        here = Path(folder)
        if here == GAME:
            folders[:] = [f for f in folders if f not in (".godot", "android")]
        for name in files:
            source = here / name
            rel = source.relative_to(GAME).as_posix()
            stat = source.stat()
            now[rel] = [stat.st_mtime_ns, stat.st_size]
            target = STAGE / rel
            if before.get(rel) == now[rel] and target.is_file():
                continue
            target.parent.mkdir(parents=True, exist_ok=True)
            if name.endswith(".import"):
                text = phone_import(rel[:-len(".import")], source.read_text(encoding="utf-8"))
                target.write_text(text, encoding="utf-8", newline="\n")
            else:
                shutil.copy2(source, target)
    for rel in before.keys() - now.keys():
        (STAGE / rel).unlink(missing_ok=True)
    STAGE.mkdir(exist_ok=True)
    listing.write_text(json.dumps(now), encoding="utf-8")


def prepare_template(godot: str, ndk: Path) -> None:
    """A fresh copy of Godot's Android project plus our Java code and permissions."""
    version = godot_version(godot)
    source = template_zip(godot, version)
    if TEMPLATE.exists():
        # Gradle's intermediate paths pass 260 characters: Windows needs the long form.
        shutil.rmtree("\\\\?\\" + str(TEMPLATE.resolve()) if WINDOWS else TEMPLATE)
    TEMPLATE.mkdir(parents=True)
    with zipfile.ZipFile(source) as archive:
        archive.extractall(TEMPLATE)
    (TEMPLATE / "gradlew").chmod(0o755)
    (TEMPLATE / ".gdignore").write_text("", encoding="utf-8")
    (TEMPLATE.parent / ".build_version").write_text(version, encoding="utf-8")

    java = TEMPLATE / "src" / "main" / "java"
    shutil.copytree(HERE / "java", java, dirs_exist_ok=True)
    shutil.copytree(btleplug_java(), java, dirs_exist_ok=True)

    manifest = TEMPLATE / "src" / "main" / "AndroidManifest.xml"
    patch(manifest, "<application", PERMISSIONS.lstrip("\n") + "    ")
    patch(manifest, "</application>", PLUGIN.lstrip("\n") + "    ")

    # Godot's template names one NDK; use the installed one instead of fetching another.
    config = TEMPLATE / "config.gradle"
    lines = config.read_text(encoding="utf-8").split("\n")
    hits = [i for i, line in enumerate(lines) if line.strip().startswith("ndkVersion")]
    if len(hits) != 1:
        fail("config.gradle: ndkVersion not found; Godot's template has changed")
    indent = lines[hits[0]][:len(lines[hits[0]]) - len(lines[hits[0]].lstrip())]
    lines[hits[0]] = f"{indent}ndkVersion         : '{ndk.name}',"
    config.write_text("\n".join(lines), encoding="utf-8", newline="\n")


def debug_keystore() -> Path:
    """Android's usual debug key; made once if this machine has none."""
    path = Path.home() / ".android" / "debug.keystore"
    if not path.is_file():
        java_home = os.environ.get("JAVA_HOME")
        keytool = str(Path(java_home) / "bin" / "keytool") if java_home else "keytool"
        path.parent.mkdir(parents=True, exist_ok=True)
        run([keytool, "-genkeypair", "-keystore", path, "-storepass", "android",
             "-keypass", "android", "-alias", "androiddebugkey", "-keyalg", "RSA",
             "-keysize", "2048", "-validity", "10000",
             "-dname", "CN=Android Debug,O=Android,C=US"])
    return path


def export(godot: str, preset: str, apk: Path, release: bool) -> None:
    env = dict(os.environ)
    kind = "RELEASE" if release else "DEBUG"
    if not env.get(f"GODOT_ANDROID_KEYSTORE_{kind}_PATH"):
        # No key of your own given: sign with the debug key (fine for your own phone).
        env[f"GODOT_ANDROID_KEYSTORE_{kind}_PATH"] = str(debug_keystore())
        env[f"GODOT_ANDROID_KEYSTORE_{kind}_USER"] = "androiddebugkey"
        env[f"GODOT_ANDROID_KEYSTORE_{kind}_PASSWORD"] = "android"
    # A Gradle daemon would outlive the build, and Godot's console launcher on
    # Windows waits for every process it started.
    env["GRADLE_OPTS"] = (env.get("GRADLE_OPTS", "") + " -Dorg.gradle.daemon=false").strip()
    apk.parent.mkdir(parents=True, exist_ok=True)
    apk.unlink(missing_ok=True)
    run([godot, "--headless", "--path", STAGE, "--import"], env=env)
    run([godot, "--headless", "--path", STAGE,
         "--export-release" if release else "--export-debug", preset, apk], env=env)
    if not apk.is_file():
        fail("Godot reported success but wrote no APK; see its messages above")


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    parser.add_argument("--emulator", action="store_true", help="build for x86_64")
    parser.add_argument("--debug", action="store_true", help="debuggable build")
    parser.add_argument("--install", action="store_true", help="install with adb")
    parser.add_argument("--run", action="store_true", help="start the app (with --install)")
    parser.add_argument("--serial", help="adb device, if more than one is attached")
    parser.add_argument("--godot", default=os.environ.get("GODOT", "godot"))
    args = parser.parse_args()

    sdk = android_sdk()
    ndk = android_ndk(sdk)
    triple = "x86_64-linux-android" if args.emulator else "aarch64-linux-android"
    release = not args.debug
    build_library(ndk, triple, release)
    stage_project()
    prepare_template(args.godot, ndk)
    name = "Indora" + ("-emulator" if args.emulator else "") + ("-debug" if args.debug else "")
    apk = OUT / f"{name}.apk"
    export(args.godot, "Android Emulator" if args.emulator else "Android", apk, release)
    print(f"APK: {apk} ({apk.stat().st_size / 1e6:.0f} MB)")

    if args.install:
        adb = [sdk / "platform-tools" / ("adb.exe" if WINDOWS else "adb")]
        if args.serial:
            adb += ["-s", args.serial]
        # Godot's export may have stopped the adb server: let it find the device again.
        run(adb + ["wait-for-device"])
        run(adb + ["install", "-r", apk])
        if args.run:
            run(adb + ["shell", "am", "start", "-n", ACTIVITY])


if __name__ == "__main__":
    main()

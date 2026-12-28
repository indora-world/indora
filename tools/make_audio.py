# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

"""Turns the CC0 Freesound previews into game-ready OGG files.

Loudness-normalised, trimmed, and for loops a seamless crossfade of the tail into the
head. 3D sources (placed in the world) are mono.

  python tools/make_audio.py [name ...]   (needs ffmpeg on PATH or FFMPEG=...)
"""
import os
import shutil
import subprocess
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
SRC = ROOT / "assets-src" / "freesound"
DST = ROOT / "game" / "assets" / "audio"
FFMPEG = os.environ.get("FFMPEG") or shutil.which("ffmpeg") or "ffmpeg"

# name: (freesound id, start s, length s, loop, mono, loudness LUFS)
SOUNDS = {
    "amb_birds_morning": (614404, 5, 90, True, False, -24),
    "amb_meadow_village": (692048, 3, 90, True, False, -24),
    "amb_insects": (529573, 2, 75, True, False, -27),
    "amb_lake": (568819, 10, 60, True, True, -27),
    "amb_stream": (588179, 1, 44, True, True, -22),
    "amb_cowbells_far": (457570, 1, 40, True, False, -26),
    "amb_cowbells_near": (646637, 1, 47, True, True, -20),
    "sfx_church_bell": (846302, 0, 25, False, True, -20),
    "amb_leaves": (378725, 1, 34, True, True, -24),
    "amb_skylark": (387426, 2, 70, True, True, -24),
    # Vehicles: an engine at a steady speed each (pitched by the game) and tyres on asphalt.
    "veh_engine_hatch": (481726, 1, 24, True, True, -22),
    "veh_engine_suv": (481662, 0.7, 4.8, True, True, -22),
    "veh_engine_sports": (481688, 0.4, 4.4, True, True, -22),
    "veh_engine_dirtbike": (450030, 4, 22, True, True, -22),
    "veh_engine_sportbike": (450030, 34, 18, True, True, -22),
    "veh_road": (817389, 4, 34, True, True, -22),
}
XFADE = 3.0
XFADES = {"veh_engine_hatch": 1.0, "veh_engine_suv": 0.5, "veh_engine_sports": 0.5, "veh_engine_dirtbike": 1.0,
          "veh_engine_sportbike": 1.0}
# Played faster than recorded (the lengths above are after that).
SPEED = {"veh_engine_sportbike": 1.45}
# Extra clean-up per sound (before loudness normalisation).
EXTRA = {
    # Heard from outside, a car engine is a muffled hum; the old recordings also hiss and crackle.
    "veh_engine_hatch": "adeclick,lowpass=f=1300,lowpass=f=2200,",
    "veh_engine_suv": "adeclick,lowpass=f=1100,lowpass=f=1800,",
    "veh_engine_sports": "adeclick,lowpass=f=3200,",
    "veh_engine_dirtbike": "lowpass=f=4200,",
    # The same engine turning faster.
    "veh_engine_sportbike": "aresample=44100,asetrate=44100*%s,aresample=44100,lowpass=f=4800," % SPEED["veh_engine_sportbike"],
    # Only the rush of the tyres, not the microphone's rumble.
    "veh_road": "highpass=f=220,highpass=f=220,lowpass=f=4500,",
    # Close-up lapping water: tame the sharp plops (they read as clicks), keep it distant and soft.
    "amb_lake": "lowpass=f=1800,lowpass=f=2600,acompressor=threshold=-30dB:ratio=6:attack=0.5:release=80:makeup=1,",
    # Leaves: crackly twigs in the recording; soften the transients.
    "amb_leaves": "adeclick,lowpass=f=6500,acompressor=threshold=-26dB:ratio=3:attack=1:release=60,",
}
# After normalisation (times are seconds from the trim start).
POST = {
    # A bee hums past the microphone at about 45 s: duck it, and keep the low hum out.
    "amb_meadow_village": ",highpass=f=260,volume='1-0.8*exp(-pow((t-46)/2.0,2))':eval=frame",
}


def run(args):
    subprocess.run([FFMPEG, "-v", "error", "-y", *args], check=True)


def main():
    DST.mkdir(parents=True, exist_ok=True)
    only = set(os.sys.argv[1:])
    for name, (sid, start, length, loop, mono, lufs) in SOUNDS.items():
        if only and name not in only:
            continue
        src = SRC / f"{sid}.ogg"
        out = DST / f"{name}.ogg"
        ch = ["-ac", "1"] if mono else ["-ac", "2"]
        norm = f"highpass=f=90,highpass=f=90,{EXTRA.get(name, '')}loudnorm=I={lufs}:TP=-2:LRA=11{POST.get(name, '')}"
        if loop:
            xfade = XFADES.get(name, XFADE)
            # [mid] + crossfade([tail] -> [head]): the end flows into the start.
            total = length + xfade
            fc = (f"[0:a]atrim={start}:{start + total * SPEED.get(name, 1.0)},asetpts=PTS-STARTPTS,{norm},aresample=44100,asplit=3[a][b][c];"
                  f"[a]atrim={xfade}:{length},asetpts=PTS-STARTPTS[mid];"
                  f"[b]atrim={length}:{total},asetpts=PTS-STARTPTS[tail];"
                  f"[c]atrim=0:{xfade},asetpts=PTS-STARTPTS[head];"
                  f"[tail][head]acrossfade=d={xfade}:c1=qsin:c2=qsin[xf];"
                  f"[mid][xf]concat=n=2:v=0:a=1[out]")
        else:
            fc = f"[0:a]atrim={start}:{start + length},asetpts=PTS-STARTPTS,{norm},aresample=44100,afade=t=out:st={length - 2}:d=2[out]"
        run(["-i", str(src), "-filter_complex", fc, "-map", "[out]", *ch, "-c:a", "libvorbis", "-q:a", "4", str(out)])
        print(f"{name:22s} {out.stat().st_size // 1024:5d} KB  {'loop' if loop else 'one-shot'}  {'mono' if mono else 'stereo'}")


if __name__ == "__main__":
    main()

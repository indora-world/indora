# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

"""Writes a plausible 12-week ride history (for screenshots and tests).

  python tools/make_demo_history.py OUT.json [seed]        (another seed: another rider)

Dates are relative to now, so weekly charts and trends always look current.
Load it with:  godot --path game -- --history=OUT.json --menu=progress
"""
import json
import math
import random
import sys
import time

CURVE = [5, 15, 30, 60, 180, 300, 600, 1200, 1800, 3600]
WORKOUTS = [("sweet_spot_3x10", "Sweet spot 3 × 10", 3480), ("foundation_45", "Foundation 45", 2700),
            ("tempo_3x12", "Tempo 3 × 12", 3300), ("over_unders", "Over-unders", 3660),
            ("vo2_5x3", "VO2max 5 × 3", 3120), ("threshold_2x15", "Threshold 2 × 15", 3480)]


def main(out, seed=5):
    rng = random.Random(seed)
    now = time.time()
    rides = []
    ftp = 225
    for day in range(84, 0, -1):
        if rng.random() > 0.42:
            continue
        date = now - day * 86400 + rng.uniform(17, 20) * 3600 - 12 * 3600
        progress = (84 - day) / 84.0
        ftp_now = ftp + 18 * progress
        kind = rng.random()
        if kind < 0.45:
            wid, wname, secs = rng.choice(WORKOUTS)
            avg = ftp_now * rng.uniform(0.68, 0.8)
            route = "lake"
        else:
            wid, wname = "", ""
            secs = rng.choice([2400, 3000, 3600, 4500, 5400])
            avg = ftp_now * rng.uniform(0.62, 0.74)
            route = rng.choice(["lake", "lake", "lake_rev"])
        wp = avg * rng.uniform(1.03, 1.1)
        inten = wp / ftp_now
        speed = 8.3 + (avg - 150) / 60.0
        dist = speed * secs
        laps_n = int(dist / 5440)
        lap_base = 5440 / speed
        best = {}
        for d in CURVE:
            if d <= secs:
                # Typical power-duration shape (multiples of FTP), log-interpolated.
                pts = [(5, 3.3), (15, 2.8), (30, 2.2), (60, 1.75), (180, 1.3), (300, 1.18), (600, 1.1), (1200, 1.04), (1800, 1.0), (3600, 0.95)]
                f = dict(pts)[d]
                early = 1.12 if d <= 60 and day > 45 else 1.0      # the best sprints are older than six weeks
                best[str(d)] = round(ftp_now * f * early * rng.uniform(0.8, 0.98))
        rides.append({
            "date": date, "route": route, "seconds": secs, "distance": dist, "climbed": laps_n * 112 + rng.uniform(0, 80),
            "avg": round(avg), "max": round(ftp_now * rng.uniform(2.6, 3.6)), "wp": round(wp),
            "load": round(secs / 3600 * inten * inten * 100), "kj": round(avg * secs / 1000), "avg_hr": 0,
            "ftp": round(ftp_now), "best": best, "workout": wname, "workout_id": wid, "ramp": False,
            "compliance": rng.uniform(0.75, 0.97) if wid else 0.0,
            "laps": [lap_base * rng.uniform(0.97, 1.06) for _ in range(laps_n)],
            "segments": {f"{route}:climb": rng.uniform(170, 230), f"{route}:sprint": rng.uniform(34, 44)},
            "partner_s": rng.choice([0, 0, 900]), "ghost_beaten": False,
        })
    records = {}

    def rec(key, value, date, higher):
        old = records.get(key)
        if old is None or (value > old["value"] if higher else value < old["value"]):
            records[key] = {"value": value, "date": date}

    for r in rides:
        for d, v in r["best"].items():
            rec("p" + d, v, r["date"], True)
        rec("longest", r["seconds"], r["date"], True)
        rec("distance", r["distance"], r["date"], True)
        rec("climb", r["climbed"], r["date"], True)
        for t in r["laps"]:
            rec("lap:" + r["route"], t, r["date"], False)
        for sid, t in r["segments"].items():
            rec("seg:" + sid, t, r["date"], False)
    ach = {}
    first = rides[0]["date"]
    for a in ["first_ride", "first_workout", "ride_1h", "dist_100", "dist_500", "climb_1000", "first_lap", "laps_10",
              "segment_pr", "partner", "week_goal", "level_5", "level_10"]:
        ach[a] = first + rng.uniform(0, 60) * 86400
    data = {"rides": rides, "records": records, "achievements": ach, "weekly_goal_min": 180,
            "active_plan": {"id": "ftp_builder", "start": now - 9 * 86400}}
    # Two plan workouts done since the plan started.
    for r in rides[-2:]:
        pass
    json.dump(data, open(out, "w", encoding="utf-8"), indent=1)
    print(len(rides), "rides ->", out)


if __name__ == "__main__":
    main(sys.argv[1], int(sys.argv[2]) if len(sys.argv) > 2 else 5)

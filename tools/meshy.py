# Copyright (c) 2026 Indora GbR and the Indora contributors
# SPDX-License-Identifier: AGPL-3.0-or-later

"""Minimal Meshy API client for Indora figures, vehicles and buildings.

Reads the API key from the MESHY_API_KEY environment variable (never printed).
Task ids, prompts and downloaded files go to assets-src/meshy/ (tasks.json + one
folder per asset), so the manifest can record the source of every asset.

  python tools/meshy.py balance
  python tools/meshy.py image NAME "PROMPT" [--pose a-pose] [--aspect 16:9] [--model nano-banana-2-1]
  python tools/meshy.py model NAME ["TEXTURE PROMPT"] [--polycount 20000] [--model meshy-t2.5]
  python tools/meshy.py rig NAME [--height 1.78] [--fingers] [--animal]
  python tools/meshy.py status [--wait]         # poll open tasks, download what is finished

A new asset starts with a picture: look at it (no badges, no lettering, nothing
that copies a real product) before paying for the model. Never name a brand or a
real product in a prompt.

Credits (Dec 2026): image 4, textured model 15 (meshy-t2.5) or 30 (meshy-7.5),
rigging 5 (people with Mixamo bones, animals with their own; walk and run come
with it). The stages "preview" and "refine" in tasks.json are from the old API.
"""
import argparse
import json
import os
import sys
import time
import urllib.request
from pathlib import Path

API = "https://api.meshy.ai/openapi"
ROOT = Path(__file__).resolve().parent.parent
OUT = ROOT / "assets-src" / "meshy"
TASKS = OUT / "tasks.json"


def key() -> str:
    k = os.environ.get("MESHY_API_KEY", "")
    if not k and sys.platform == "win32":
        import winreg
        try:
            with winreg.OpenKey(winreg.HKEY_CURRENT_USER, "Environment") as h:
                k = winreg.QueryValueEx(h, "MESHY_API_KEY")[0]
        except OSError:
            pass
    if not k:
        sys.exit("MESHY_API_KEY is not set")
    return k


def call(method: str, path: str, body: dict | None = None) -> dict:
    data = json.dumps(body).encode() if body is not None else None
    req = urllib.request.Request(API + path, data=data, method=method)
    req.add_header("Authorization", "Bearer " + key())
    req.add_header("Content-Type", "application/json")
    try:
        with urllib.request.urlopen(req, timeout=60) as r:
            return json.loads(r.read() or b"{}")
    except urllib.error.HTTPError as e:
        sys.exit(f"{method} {path} -> HTTP {e.code}: {e.read().decode(errors='replace')[:400]}")


def load() -> dict:
    return json.loads(TASKS.read_text()) if TASKS.exists() else {}


def save(t: dict) -> None:
    OUT.mkdir(parents=True, exist_ok=True)
    TASKS.write_text(json.dumps(t, indent=2))


def download(url: str, dest: Path) -> None:
    dest.parent.mkdir(parents=True, exist_ok=True)
    with urllib.request.urlopen(url, timeout=300) as r:
        dest.write_bytes(r.read())


def cmd_balance(_):
    print(call("GET", "/v1/balance"))


def start(name: str, stage: str, path: str, body: dict) -> None:
    tasks = load()
    r = call("POST", path, body)
    tid = r.get("id") or r.get("result")
    tasks.setdefault(name, {})[stage] = {"id": tid, "params": body, "created": time.strftime("%Y-%m-%d %H:%M")}
    save(tasks)
    print(name, stage, "task", tid)


def cmd_image(a):
    body = {"ai_model": a.model, "prompt": a.prompt, "background": "transparent"}
    if a.pose:
        body["pose_mode"] = a.pose
    else:
        body["aspect_ratio"] = a.aspect
    start(a.name, "image", "/v2/text-to-image", body)


def cmd_model(a):
    body = {"input_task_id": load()[a.name]["image"]["id"], "ai_model": a.model, "target_polycount": a.polycount,
            "texture_model": "meshy-7", "enable_pbr": True, "texture_resolution": a.texture, "target_formats": ["glb"]}
    if a.model.startswith("meshy-7"):
        body["should_remesh"] = True
    if a.texture_prompt:
        body["texture_prompt"] = a.texture_prompt
    start(a.name, "model", "/v2/image-to-3d", body)


def cmd_rig(a):
    stages = load()[a.name]
    body = {"input_task_id": stages["model" if "model" in stages else "refine"]["id"], "height_meters": a.height}
    if a.animal:
        body["animation_type"] = "quadruped"
    else:
        body["skeleton_template"] = "mixamo"
        if a.fingers:
            body["include_fingers"] = True
    start(a.name, "rig_fingers" if a.fingers else "rig", "/v2/rigging", body)


def cmd_status(a):
    while poll() and a.wait:
        time.sleep(8)


def save_files(name: str, stage: str, out: dict) -> None:
    d = OUT / name
    for i, url in enumerate(out.get("image_urls") or []):
        download(url, d / f"{name}_{stage}{i or ''}.png")
    urls = out.get("model_urls") or {}
    if urls.get("glb"):
        download(urls["glb"], d / f"{name}_{stage}.glb")
    if out.get("thumbnail_url"):
        download(out["thumbnail_url"], d / f"{name}_{stage}_preview.png")
    if stage.startswith("rig"):
        suffix = stage[3:]          # "" or "_fingers"
        if out.get("rigged_character_glb_url"):
            download(out["rigged_character_glb_url"], d / f"{name}_rigged{suffix}.glb")
        anims = out.get("basic_animations") or {}
        for k in ("walking_glb_url", "running_glb_url"):
            if anims.get(k):
                download(anims[k], d / f"{name}_{k.split('_')[0]}{suffix}.glb")


def poll() -> bool:
    """Checks the open tasks once; True while some are still running."""
    tasks = load()
    running = False
    for name, stages in tasks.items():
        for stage, t in stages.items():
            if t.get("done"):
                continue
            r = call("GET", f"/v2/tasks/{t['id']}")
            st = r.get("status")
            print(f"{name:16s} {stage:8s} {st} {r.get('progress')}%", flush=True)
            if st == "SUCCEEDED":
                save_files(name, stage, r.get("output") or {})
                t["done"] = True
                t["credits"] = r.get("consumed_credits")
            elif st in ("FAILED", "CANCELED", "EXPIRED"):
                t["done"] = True
                t["error"] = r.get("task_error")
                print("   ", r.get("task_error"))
            else:
                running = True
    save(tasks)
    return running


def main():
    p = argparse.ArgumentParser()
    s = p.add_subparsers(dest="cmd", required=True)
    s.add_parser("balance").set_defaults(f=cmd_balance)
    q = s.add_parser("status")
    q.add_argument("--wait", action="store_true", help="until nothing is running any more")
    q.set_defaults(f=cmd_status)
    q = s.add_parser("image")
    q.add_argument("name")
    q.add_argument("prompt")
    q.add_argument("--pose", choices=["a-pose", "t-pose"])
    q.add_argument("--aspect", default="16:9")
    q.add_argument("--model", default="nano-banana-2-1")
    q.set_defaults(f=cmd_image)
    q = s.add_parser("model")
    q.add_argument("name")
    q.add_argument("texture_prompt", nargs="?")
    q.add_argument("--polycount", type=int, default=20000)
    q.add_argument("--texture", default="2k", choices=["2k", "4k"])
    q.add_argument("--model", default="meshy-t2.5")
    q.set_defaults(f=cmd_model)
    q = s.add_parser("rig")
    q.add_argument("name")
    q.add_argument("--height", type=float, default=1.78)
    q.add_argument("--fingers", action="store_true", help="add finger bones")
    q.add_argument("--animal", action="store_true", help="a four-legged animal")
    q.set_defaults(f=cmd_rig)
    a = p.parse_args()
    a.f(a)


if __name__ == "__main__":
    main()

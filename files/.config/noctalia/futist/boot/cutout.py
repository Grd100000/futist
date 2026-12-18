#!/usr/bin/env python3
"""Cut every roster character out of its portrait clip with BiRefNet (ComfyUI's background-removal model).

Writes ~/.cache/futist-boot/<key>-mask.npy: uint8 (frames, H, W) alpha, which make-boot.py reads.
Characters that already have a mask are skipped. Run with ComfyUI's Python (GPU, ~20 s per clip):
  /mnt/models/comfyui/.venv/bin/python ~/.config/noctalia/futist/boot/cutout.py [KEY ...]
"""
import os
import subprocess
import sys

import numpy as np

COMFY = "/mnt/models/comfyui"
MODEL = os.path.join(COMFY, "models/background_removal/birefnet.safetensors")
import json  # noqa: E402

PORTRAIT = os.path.expanduser("~/.config/noctalia/futist/portrait")
CACHE = os.path.expanduser("~/.cache/futist-boot")
roster = json.load(open(os.path.join(PORTRAIT, "roster.json")))
want = sys.argv[1:] or [e["key"] for e in roster if not os.path.exists(os.path.join(CACHE, e["key"] + "-mask.npy"))]
jobs = [(e["key"], os.path.join(PORTRAIT, e["clip"])) for e in roster if e["key"] in want]
if not jobs:
    sys.exit("all roster characters already have masks")

sys.argv = [sys.argv[0]]
sys.path.insert(0, COMFY)
os.chdir(COMFY)
import torch  # noqa: E402
import comfy.bg_removal_model as bgm  # noqa: E402

model = bgm.load(MODEL)
os.makedirs(CACHE, exist_ok=True)
for key, clip in jobs:
    probe = subprocess.run(["ffprobe", "-v", "error", "-select_streams", "v:0", "-show_entries", "stream=width,height",
                            "-of", "csv=p=0", clip], check=True, capture_output=True, text=True).stdout
    w, h = map(int, probe.strip().split(","))
    raw = subprocess.run(["ffmpeg", "-v", "error", "-i", clip, "-f", "rawvideo", "-pix_fmt", "rgb24", "-"],
                         check=True, capture_output=True).stdout
    frames = np.frombuffer(raw, np.uint8).reshape(-1, h, w, 3)
    masks = np.empty(frames.shape[:3], np.uint8)
    with torch.no_grad():
        for i, f in enumerate(frames):
            img = torch.from_numpy(f.astype(np.float32) / 255)[None]
            masks[i] = (model.encode_image(img)[0].float().cpu().numpy().clip(0, 1) * 255).astype(np.uint8)
    out = os.path.join(CACHE, key + "-mask.npy")
    np.save(out, masks)
    print(key, masks.shape, "->", out, flush=True)

#!/usr/bin/env python3
"""Build the Futist login screen's look into a staging folder (default ~/.cache/futist/greeter-assets):
login-dark.png / login-light.png (lock/make-lock.py --login), palette.json (the desktop's current colours)
and meta.json (machine label, your display name, default user and session).
futist-greeter-sync copies the folder into /usr/local/share/futist-greeter/assets (with your password)."""
import json
import os
import shutil
import subprocess
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.dirname(HERE))
import futistconf  # noqa: E402

out = os.path.abspath(sys.argv[1] if len(sys.argv) > 1 else os.path.expanduser("~/.cache/futist/greeter-assets"))
os.makedirs(out, exist_ok=True)
subprocess.run([sys.executable, os.path.join(os.path.dirname(HERE), "lock", "make-lock.py"), "--login", out],
               check=True, stdout=subprocess.DEVNULL)
pal = os.path.expanduser("~/.local/state/futist/palette.json")
if os.path.exists(pal):
    shutil.copyfile(pal, os.path.join(out, "palette.json"))
else:
    with open(os.path.join(out, "palette.json"), "w") as f:
        json.dump({"mode": "dark"}, f)
conf = futistconf.load()
user = os.environ.get("USER", "")
meta = {"host": futistconf.label("identity.host", conf), "default_user": user,
        "names": {user: conf["identity"]["name"]} if conf["identity"]["name"] else {},
        "default_session": "hyprland-uwsm.desktop"}
with open(os.path.join(out, "meta.json"), "w") as f:
    json.dump(meta, f)
print(out)

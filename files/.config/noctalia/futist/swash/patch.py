#!/usr/bin/env python3
"""Make a copy of swash whose floating toolbar groups are square Futist containers.

swash builds the style of its floating groups (.overlay-pill) at runtime and adds it above user
CSS, so ~/.config/gtk-4.0/gtk.css can't change their 14px radius or white outline. This copies the
binary and swaps those few CSS strings for equal-length ones; everything else is untouched.
Usage: patch.py /usr/bin/swash ~/.cache/futist/swash   (the ~/.local/bin/swash wrapper runs it)
"""
import os
import sys

# (original, replacement, expected count) - replacements are padded to the same byte length
SWAPS = [
    # the group fill: mix(a, a, x) is just a, so the opacity setting no longer matters (@ob is in gtk4.css)
    (b"alpha(black, %.2f)", b"mix(@ob,@ob,%.2f) ", 2),
    (b"border: 1px solid alpha(white, 0.12)", b"border: 1px solid @futist_line       ", 1),
    (b"border-radius: 14px", b"border-radius:  0px", 1),
    (b"border-color: alpha(white, 0.16); }", b"border-color: @futist_line       ; }", 1),
]

src, dst = sys.argv[1], sys.argv[2]
data = open(src, "rb").read()
for old, new, count in SWAPS:
    assert len(old) == len(new), old
    if data.count(old) != count:
        sys.exit(f"swash changed upstream, not patching: {old!r} found {data.count(old)}x")
    data = data.replace(old, new)
os.makedirs(os.path.dirname(dst), exist_ok=True)
tmp = dst + ".tmp"
with open(tmp, "wb") as f:
    f.write(data)
os.chmod(tmp, 0o755)
os.replace(tmp, dst)

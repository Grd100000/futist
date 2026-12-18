#!/usr/bin/env python3
"""Put the Futist options into a limine.conf (run by install.sh as root; safe to run again).

    patch-conf.py LIMINE_CONF FUTIST_CONF WALLPAPER

- Backs up LIMINE_CONF once, to LIMINE_CONF.pre-futist (the undo).
- Drops an earlier Futist block (between the `# >>> futist` / `# <<< futist` markers).
- In the global section (before the first `/` entry) comments out other lines that set an option the
  Futist block sets, as `# futist-replaced: ...`; every other line, and every entry, is left as it was.
- Inserts the block just before the first entry (global options must come before it), with the
  wallpaper path pinned to its BLAKE2b hash.
"""
import hashlib
import os
import shutil
import sys

BEGIN, END = "# >>> futist (boot/limine/install.sh)", "# <<< futist"


def opt(line):
    s = line.strip()
    if not s or s.startswith("#") or s.startswith("/") or ":" not in s:
        return None
    return s.split(":", 1)[0].strip().lower()


def patch(text, block, wall_hash):
    lines = text.splitlines()
    # remove an earlier block, and undo our own commenting so it is redone against the new block
    out, skip = [], False
    for ln in lines:
        if ln.strip() == BEGIN:
            skip = True
            continue
        if skip:
            skip = ln.strip() != END
            continue
        out.append(ln[len("# futist-replaced: "):] if ln.startswith("# futist-replaced: ") else ln)
    lines = out
    block = [ln + ("#" + wall_hash if ln.startswith("wallpaper:") and wall_hash else "")
             for ln in block.strip().splitlines()]
    ours = {opt(ln) for ln in block} - {None}
    ours |= {k.replace("colour", "color") for k in ours} | {k.replace("color", "colour") for k in ours}
    first = next((i for i, ln in enumerate(lines) if ln.lstrip().startswith("/")), len(lines))
    head = ["# futist-replaced: " + ln if opt(ln) in ours else ln for ln in lines[:first]]
    while head and not head[-1].strip():
        head.pop()
    return "\n".join(head + ([""] if head else []) + [BEGIN] + block + [END, ""] + lines[first:]) + "\n"


def main():
    conf, futist, wall = sys.argv[1:4]
    text = open(conf).read()
    if not os.path.exists(conf + ".pre-futist"):
        shutil.copy2(conf, conf + ".pre-futist")
    h = hashlib.blake2b(open(wall, "rb").read()).hexdigest()
    new = patch(text, open(futist).read(), h)
    tmp = conf + ".futist-tmp"
    open(tmp, "w").write(new)
    os.replace(tmp, conf)
    first = next((i for i, ln in enumerate(new.splitlines()) if ln.lstrip().startswith("/")), None)
    print("".join(ln + "\n" for ln in new.splitlines()[:first]), end="")


if __name__ == "__main__":
    main()

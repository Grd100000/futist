#!/usr/bin/env python3
"""More Futist themes: Noctalia custom palettes built on Futist's own lightness ladder.

Every colour in palettes/Futist.json is measured in OKLCH (perceptual lightness, chroma, hue). A theme
keeps Futist's lightness for each role, so contrast and depth stay exactly Futist's, and swaps in its
own hues and chroma. Then each result is fitted into sRGB and checked: ink, meta text, accent, text
on accent and outlines must reach Futist's own contrast ratios (or the minimums in resolve.py).

  python3 make-palettes.py          # write palettes/Futist-<Name>.json for every theme below
  python3 make-palettes.py --check  # print the contrast table only

Pick one in Noctalia (Settings > Theme > Custom) or: noctalia msg color-scheme-set custom Futist-Ember
Fixed in every theme (DESIGN.md): amber #d6b46a (except Solar, whose markers are orange), the agent
signal colours, the glitch colours, and red for errors. Accents stay away from red so destructive
things still read as destructive.
"""
import json
import math
import sys
from pathlib import Path

PALETTES = Path.home() / ".config/noctalia/palettes"
BASE = json.loads((PALETTES / "Futist.json").read_text())

# name: surface hue + chroma scale, accent hue + chroma scale, secondary / tertiary hues
THEMES = {
    "Ember":   dict(surf_h=55,  surf_c=0.9, acc_h=45,  acc_c=1.05, sec_h=60,  ter_h=75,
                    note="orange on warm graphite"),
    "Glacier": dict(surf_h=225, surf_c=1.0, acc_h=210, acc_c=0.95, sec_h=220, ter_h=200,
                    note="cyan on cold slate"),
    "Nebula":  dict(surf_h=305, surf_c=1.2, acc_h=295, acc_c=1.0,  sec_h=320, ter_h=280,
                    note="violet on plum black"),
    "Aurora":  dict(surf_h=185, surf_c=1.0, acc_h=150, acc_c=0.95, sec_h=170, ter_h=195,
                    note="green on deep teal"),
    "Ion":     dict(surf_h=340, surf_c=0.9, acc_h=350, acc_c=1.0,  sec_h=330, ter_h=10,
                    note="magenta-pink on graphite"),
    "Lunar":   dict(surf_h=250, surf_c=0.35, acc_h=245, acc_c=0.45, sec_h=240, ter_h=230,
                    note="silver-blue, nearly monochrome"),
    # second set: the rest of the wheel (no yellow/gold/coral: amber markers and red errors own
    # those) and more varied surfaces, from tinted navy and sea to earthy and near-black
    "Citrine":  dict(surf_h=110, surf_c=1.1, acc_h=125, acc_c=1.0,  sec_h=110, ter_h=140,
                     note="lime on olive graphite"),
    "Lagoon":   dict(surf_h=205, surf_c=2.0, acc_h=182, acc_c=0.95, sec_h=195, ter_h=170,
                     note="teal on a deep sea surface"),
    "Abyss":    dict(surf_h=258, surf_c=3.0, acc_h=232, acc_c=1.1,  sec_h=245, ter_h=220,
                     note="electric sky blue on deep navy"),
    "Orchid":   dict(surf_h=300, surf_c=0.4, acc_h=312, acc_c=0.75, sec_h=300, ter_h=325,
                     note="lavender on neutral grey"),
    "Sakura":   dict(surf_h=20,  surf_c=0.7, acc_h=0,   acc_c=0.7,  sec_h=350, ter_h=15,
                     note="soft pink on warm grey"),
    "Moss":     dict(surf_h=95,  surf_c=1.3, acc_h=135, acc_c=0.6,  sec_h=110, ter_h=150,
                     note="muted olive green, earthy"),
    "Midnight": dict(surf_h=280, surf_c=2.6, acc_h=258, acc_c=0.6,  sec_h=265, ter_h=290,
                     note="soft periwinkle on an indigo-tinted black"),
    "Plasma":   dict(surf_h=320, surf_c=0.5, acc_h=322, acc_c=1.3,  sec_h=300, ter_h=340,
                     note="hot violet-magenta on near-black"),
    # third set: a tinted background with an accent from across the wheel, and a true monochrome
    # (secondary sits near the accent, tertiary near the background: the portrait gets a duotone)
    "Synthwave": dict(surf_h=310, surf_c=2.6, acc_h=205, acc_c=1.1,  sec_h=215, ter_h=320,
                      note="cyan on plum"),
    "Bloom":     dict(surf_h=160, surf_c=2.4, acc_h=355, acc_c=0.85, sec_h=345, ter_h=150,
                      note="pink on deep forest"),
    "Beacon":    dict(surf_h=255, surf_c=2.6, acc_h=50,  acc_c=1.0,  sec_h=60,  ter_h=245,
                      note="orange on navy"),
    "Frost":     dict(surf_h=240, surf_c=1.2, acc_h=168, acc_c=0.75, sec_h=180, ter_h=230,
                      note="mint on cold slate"),
    "Atlas":     dict(surf_h=78,  surf_c=2.2, acc_h=255, acc_c=0.9,  sec_h=240, ter_h=70,
                      note="ink blue on warm sand, like a printed map"),
    "Velvet":    dict(surf_h=0,   surf_c=2.6, acc_h=192, acc_c=0.9,  sec_h=200, ter_h=10,
                      note="teal on wine"),
    "Dusk":      dict(surf_h=285, surf_c=2.0, acc_h=55,  acc_c=0.65, sec_h=40,  ter_h=290,
                      note="soft peach on deep violet"),
    # yellow: only reads as yellow when it's bright, so it gets its own accent lightness and dark
    # text on the accent; amber markers would vanish next to it, so they turn orange (the meters
    # then run yellow > orange > red)
    "Solar":     dict(surf_h=85,  surf_c=0.8, acc_h=98,  acc_c=1.0,  sec_h=80,  ter_h=70,
                      acc_L={"dark": 0.87, "light": 0.62}, acc_h_mode={"light": 80}, on_acc_dark=True,
                      warm={"dark": "#ee8a3a", "light": "#c8641a"},
                      note="yellow on warm graphite, orange markers"),
    "Mono":      dict(surf_h=0,   surf_c=0.0, acc_h=0,   acc_c=0.0,  sec_h=0,   ter_h=0,  ink_c=0.0,
                      note="pure greyscale, no hue at all"),
}

# roles that take the surface hue, the accent hue, the secondary/tertiary hues; the rest keep Futist's
SURFACE_ROLES = {"surface", "surface_container", "on_surface", "on_surface_variant", "outline_variant",
                 "hover", "on_hover", "background", "foreground", "selection_fg", "black", "white"}
ACCENT_ROLES = {"primary", "cursor", "blue", "selection_bg"}
TEXT_ON = {"on_primary", "cursor_text", "on_secondary", "on_tertiary"}


# ------------------------------------------------------------------ OKLCH
def srgb_to_lin(v):
    return v / 12.92 if v <= 0.04045 else ((v + 0.055) / 1.055) ** 2.4


def lin_to_srgb(v):
    return 12.92 * v if v <= 0.0031308 else 1.055 * v ** (1 / 2.4) - 0.055


def hex_to_oklch(h):
    r, g, b = (srgb_to_lin(int(h.lstrip("#")[i:i + 2], 16) / 255) for i in (0, 2, 4))
    l = (0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b) ** (1 / 3)
    m = (0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b) ** (1 / 3)
    s = (0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b) ** (1 / 3)
    L = 0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s
    a = 1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s
    bb = 0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s
    return L, math.hypot(a, bb), math.degrees(math.atan2(bb, a)) % 360


def oklch_to_rgb(L, C, H):
    a, b = C * math.cos(math.radians(H)), C * math.sin(math.radians(H))
    l = (L + 0.3963377774 * a + 0.2158037573 * b) ** 3
    m = (L - 0.1055613458 * a - 0.0638541728 * b) ** 3
    s = (L - 0.0894841775 * a - 1.2914855480 * b) ** 3
    return (4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s,
            -1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s,
            -0.0041960863 * l - 0.7034186147 * m + 1.7076147010 * s)


def oklch_to_hex(L, C, H):
    """Fit into sRGB by lowering chroma (keeps lightness and hue)."""
    lo, hi = 0.0, C
    rgb = oklch_to_rgb(L, C, H)
    if any(v < -1e-4 or v > 1 + 1e-4 for v in rgb):
        for _ in range(30):
            mid = (lo + hi) / 2
            if all(-1e-4 <= v <= 1 + 1e-4 for v in oklch_to_rgb(L, mid, H)):
                lo = mid
            else:
                hi = mid
        rgb = oklch_to_rgb(L, lo, H)
    return "#" + "".join(f"{round(max(0, min(1, lin_to_srgb(max(0, v)))) * 255):02x}" for v in rgb)


def luminance(h):
    r, g, b = (srgb_to_lin(int(h.lstrip("#")[i:i + 2], 16) / 255) for i in (0, 2, 4))
    return 0.2126 * r + 0.7152 * g + 0.0722 * b


def contrast(a, b):
    la, lb = sorted((luminance(a), luminance(b)), reverse=True)
    return (la + 0.05) / (lb + 0.05)


# ------------------------------------------------------------------ build
def recolour(role, hexc, t):
    L, C, H = hex_to_oklch(hexc)
    if role in SURFACE_ROLES:
        return oklch_to_hex(L, C * t["surf_c"], t["surf_h"])
    if role in ACCENT_ROLES:
        return oklch_to_hex(L, C * t["acc_c"], t["acc_h"])
    if role == "secondary":
        return oklch_to_hex(L, C * t["acc_c"], t["sec_h"])
    if role == "tertiary":
        return oklch_to_hex(L, C * t["acc_c"], t["ter_h"])
    if role in TEXT_ON:   # near-black / white text on a coloured block: follow the block's hue
        src = {"on_primary": "acc_h", "cursor_text": "acc_h", "on_secondary": "sec_h", "on_tertiary": "ter_h"}[role]
        return oklch_to_hex(L, C * t.get("ink_c", 1.0), t[src])   # ink_c 0: untinted text (Mono)
    return hexc   # error, on_error, terminal red/green/yellow/magenta/cyan: Futist's own


def walk(node, t, key=None):
    if isinstance(node, dict):
        return {k: walk(v, t, k) for k, v in node.items()}
    if isinstance(node, str) and node.startswith("#"):
        return recolour(key, node, t)
    return node


def nudge(fg, bg, ratio):
    """Push fg's lightness away from bg until the contrast is at least `ratio`."""
    L, C, H = hex_to_oklch(fg)
    up = luminance(bg) < 0.18
    out = fg
    for _ in range(60):
        if contrast(out, bg) >= ratio:
            break
        L = min(1, L + 0.01) if up else max(0, L - 0.01)
        out = oklch_to_hex(L, C, H)
    return out


# minimum contrast per pair: Futist's own ratio or resolve.py's floor, whichever is lower
CHECKS = [("on_surface", "surface", 9), ("on_surface_variant", "surface", 4.5), ("primary", "surface", 3.5),
          ("on_primary", "primary", 4.5), ("outline_variant", "surface", 1.3), ("surface_container", "surface", 1.05)]


def build(name, t):
    pal = {"version": 2, "base": f"Futist-{name}", "_": f"Futist {name}: {t['note']}. Generated by "
           "futist/colors/make-palettes.py from Futist.json's lightness ladder; edit there."}
    for mode in ("light", "dark"):
        p = walk(BASE[mode], t)
        if "acc_L" in t:   # an accent that needs its own lightness (yellow)
            L, C, H = hex_to_oklch(p["primary"])
            C = max(C, hex_to_oklch(BASE[mode]["primary"])[1] * t["acc_c"])
            H = t.get("acc_h_mode", {}).get(mode, t["acc_h"])   # dark yellow drifts olive: warm it
            p["primary"] = oklch_to_hex(t["acc_L"][mode], C, H)
        if t.get("on_acc_dark"):   # dark text on the accent in both modes
            p["on_primary"] = oklch_to_hex(0.2, 0.03, t["acc_h"])
        if "warm" in t:            # the marker colour, when amber would clash with the accent
            p["warm"] = t["warm"][mode]
        for fg, bg, ratio in CHECKS:
            floor = min(ratio, contrast(BASE[mode][fg], BASE[mode][bg]))
            p[fg] = nudge(p[fg], p[bg], floor)
        p["on_hover"] = p["on_surface"]
        term = p["terminal"]
        term.update(foreground=p["on_surface"], cursor=p["primary"], cursor_text=p["on_primary"])
        term["normal"]["blue"] = p["primary"]
        pal[mode] = p
    return pal


def report(name, pal):
    rows = []
    for mode in ("dark", "light"):
        p = pal[mode]
        rows.append(f"  {mode:5} " + "  ".join(f"{fg[:12]}/{bg[:7]} {contrast(p[fg], p[bg]):4.1f}" for fg, bg, _ in CHECKS))
    return f"{name}  accent {pal['dark']['primary']} / {pal['light']['primary']}\n" + "\n".join(rows)


def main():
    for name, t in THEMES.items():
        pal = build(name, t)
        print(report(name, pal))
        if "--check" not in sys.argv:
            (PALETTES / f"Futist-{name}.json").write_text(json.dumps(pal, indent=2) + "\n")
    print(report("Futist (reference)", BASE))


if __name__ == "__main__":
    main()

#!/usr/bin/env python3
"""Turn Noctalia's active colour scheme into the Futist palette every Futist piece reads.

Noctalia renders templates/futist-scheme.json (the active scheme, any source: the Futist palette, a
built-in or community scheme, or colours from the wallpaper) into ~/.local/state/futist/scheme.json
on every scheme or dark/light change, then runs this. It writes, in ~/.local/state/futist:

  palette.json        the Futist palette, same shape as palettes/Futist.json (light/dark roles) plus
                      Futist's own tokens (hover, select, raised, line, dim, panel, warm). The bar, keyboard,
                      portrait, lock, wallpapers, screensaver, boot splash and icons read this.
  futist-colors.css, futist-content-colors.css, cider-colors.css
                      the --o-* variables (both modes) for Firefox's window, Firefox's own pages, Cider

and ~/.config/hypr/futist-colors.lua from templates/futist-hypr.lua.

When the source is a custom palette file (the Futist palette), its hand-tuned values win, so Futist
looks exactly as designed; other schemes get the same tokens derived, then nudged until text,
accents and outlines keep enough contrast (Futist's look depends on it).
"""
import colorsys
import json
import re
import sys
from pathlib import Path

HOME = Path.home()
STATE = HOME / ".local/state/futist"
NOCTALIA = HOME / ".config/noctalia"
WARM = "#d6b46a"            # Futist's amber marker: the same in every scheme unless a palette sets `warm`

# the roles palette.json carries over from the scheme (Futist.json's keys)
ROLES = ["primary", "on_primary", "secondary", "on_secondary", "tertiary", "on_tertiary", "error",
         "on_error", "surface", "on_surface", "on_surface_variant", "surface_container", "outline_variant"]


# ------------------------------------------------------------------ colour maths
def rgb(h):
    h = h.lstrip("#")
    return tuple(int(h[i:i + 2], 16) / 255 for i in (0, 2, 4))


def hexc(c):
    return "#" + "".join(f"{round(max(0, min(1, v)) * 255):02x}" for v in c)


def mix(a, b, t):
    a, b = rgb(a), rgb(b)
    return hexc(tuple(x + (y - x) * t for x, y in zip(a, b)))


def luminance(h):
    def lin(v):
        return v / 12.92 if v <= 0.04045 else ((v + 0.055) / 1.055) ** 2.4
    r, g, b = (lin(v) for v in rgb(h))
    return 0.2126 * r + 0.7152 * g + 0.0722 * b


def contrast(a, b):
    la, lb = sorted((luminance(a), luminance(b)), reverse=True)
    return (la + 0.05) / (lb + 0.05)


def ensure(fg, bg, ratio):
    """Move fg's lightness away from bg (keeping its hue) until the contrast is at least `ratio`."""
    if contrast(fg, bg) >= ratio:
        return fg
    h, l, s = colorsys.rgb_to_hls(*rgb(fg))
    up = luminance(bg) < 0.18          # dark background: lighten; light background: darken
    for _ in range(100):
        l = min(1, l + 0.01) if up else max(0, l - 0.01)
        c = hexc(colorsys.hls_to_rgb(h, l, s))
        if contrast(c, bg) >= ratio or l in (0, 1):
            return c
    return c


# ------------------------------------------------------------------ the palette
def theme_settings():
    """Noctalia's [theme] as it is now (settings changed in its window included), else config.toml."""
    import subprocess
    import tomllib
    try:
        out = subprocess.run(["noctalia", "msg", "config-get", "theme"], capture_output=True,
                             text=True, timeout=3).stdout
        return tomllib.loads(out)
    except Exception:
        try:
            return tomllib.loads((NOCTALIA / "config.toml").read_text()).get("theme", {})
        except Exception:
            return {}


def custom_palette(theme):
    """The palette file Noctalia is using, if the source is a custom palette."""
    if theme.get("source") != "custom" or not theme.get("custom_palette"):
        return None
    path = NOCTALIA / "palettes" / f"{theme['custom_palette']}.json"
    try:
        return json.loads(path.read_text())
    except Exception:
        return None


def resolve(scheme, mode, custom):
    s = scheme[mode]
    p = {r: s[r] for r in ROLES}
    bg, ink = p["surface"], p["on_surface"]
    p.update(hover=mix(bg, ink, 0.07), on_hover=ink)
    if custom and mode in custom:
        # the hand-tuned palette wins wherever it says something (and keeps its terminal colours)
        p.update({k: v for k, v in custom[mode].items() if isinstance(v, (str, dict))})
    else:
        # guardrails for schemes Futist wasn't designed against
        p["on_surface"] = ensure(p["on_surface"], bg, 9)
        p["on_surface_variant"] = ensure(p["on_surface_variant"], bg, 4.5)
        p["primary"] = ensure(p["primary"], bg, 3.5)                # accent marks and accent text
        p["on_primary"] = ensure(p["on_primary"], p["primary"], 4.5)
        p["error"] = ensure(p["error"], bg, 3.5)
        p["on_error"] = ensure(p["on_error"], p["error"], 4.5)
        p["outline_variant"] = ensure(p["outline_variant"], bg, 1.45)  # outlines must stay visible
        if contrast(p["surface_container"], bg) < 1.06:             # containers must read against bg
            p["surface_container"] = mix(bg, p["on_surface"], 0.04)
    bg, ink = p["surface"], p["on_surface"]
    p.update(
        warm=p.get("warm") or WARM,      # a custom palette may set its own (Futist-Solar: orange)
        # selected fill: the palette's own terminal selection when it has one (Futist's), else derived
        select=(p.get("terminal") or {}).get("selection_bg") or mix(bg, p["primary"], 0.22),
        raised=mix(bg, ink, 0.11),                 # resting button block
        line=p["outline_variant"],
        dim=mix(bg, ink, 0.62),
        # the face of the big panels on the wallpaper, lock and portrait: in dark mode a step between
        # surface and container (#121419 in Futist), in light mode the container itself
        panel=mix(bg, p["surface_container"], 0.55) if luminance(bg) < 0.18 else p["surface_container"],
    )
    return p


# ------------------------------------------------------------------ outputs
def write_css(pal):
    def block(p, ind="  "):
        return "\n".join(ind + l for l in [
            f"--o-bg: {p['surface']};", f"--o-face: {p['surface_container']};",
            f"--o-line: {p['line']};", f"--o-ink: {p['on_surface']};",
            f"--o-ink2: {p['on_surface_variant']};", f"--o-accent: {p['primary']};",
            f"--o-on-accent: {p['on_primary']};", f"--o-hover: {p['hover']};",
            f"--o-select: {p['select']};", f"--o-error: {p['error']};",
            f"--o-warm: {p['warm']};",
        ])
    head = "/* Generated by futist/colors/resolve.py from the active Noctalia colour scheme. Do not edit. */\n"
    d, l = pal["dark"], pal["light"]
    # Firefox's window (userChrome.css imports it; Firefox follows the system light/dark preference)
    (STATE / "futist-colors.css").write_text(
        head + f":root {{\n{block(d)}\n}}\n"
        f"@media (prefers-color-scheme: light) {{\n  :root {{\n{block(l, '    ')}\n  }}\n}}\n")
    # Firefox's own pages only (userContent.css imports it; websites are left alone)
    (STATE / "futist-content-colors.css").write_text(
        head + '@-moz-document url-prefix("about:"), url-prefix("resource://pdf.js"), '
        'regexp(".*\\\\.[pP][dD][fF]([?#].*)?") {\n'
        f"  :root {{\n{block(d, '    ')}\n  }}\n"
        f"  @media (prefers-color-scheme: light) {{\n    :root {{\n{block(l, '      ')}\n    }}\n  }}\n}}\n")
    # Cider (install.sh puts it in front of cider/futist.css; Cider marks light mode on the body)
    (STATE / "cider-colors.css").write_text(
        head + f":root, body {{\n{block(d)}\n}}\nbody.body--light {{\n{block(l)}\n}}\n")


def write_hypr(pal, mode):
    src = (NOCTALIA / "templates/futist-hypr.lua").read_text()
    p = pal[mode]

    def sub(m):
        role, fmt = m.group(1), m.group(2)
        v = p.get(role) or p.get("surface")
        return v.lstrip("#") if fmt == "hex_stripped" else v
    out = re.sub(r"\{\{\s*colors\.([a-z_]+)\.default\.(hex_stripped|hex)\s*\}\}", sub, src)
    out = out.replace("Generated by Noctalia from templates/futist-hypr.lua",
                      "Generated by futist/colors/resolve.py from templates/futist-hypr.lua")
    (HOME / ".config/hypr/futist-colors.lua").write_text(out)


def main():
    STATE.mkdir(parents=True, exist_ok=True)
    scheme = json.loads((STATE / "scheme.json").read_text())
    mode = scheme.get("mode") if scheme.get("mode") in ("dark", "light") else "dark"
    theme = theme_settings()
    custom = custom_palette(theme)
    pal = {m: resolve(scheme, m, custom) for m in ("dark", "light")}
    source = theme.get("source", "custom")
    name = {"custom": theme.get("custom_palette"), "builtin": theme.get("builtin"),
            "community": theme.get("community_palette"), "wallpaper": theme.get("wallpaper_scheme")}.get(source)
    out = {"_": "Generated by futist/colors/resolve.py from the active Noctalia colour scheme. Do not edit.",
           "source": source, "scheme": name, "mode": mode, **pal}
    tmp = STATE / "palette.json.tmp"
    tmp.write_text(json.dumps(out, indent=2) + "\n")
    tmp.replace(STATE / "palette.json")          # readers watch this file: swap it in whole
    write_css(pal)
    write_hypr(pal, mode)
    # GTK can't read palette.json: its marker colour for the current mode (gtk.css imports this)
    (STATE / "gtk-colors.css").write_text(
        "/* Generated by futist/colors/resolve.py. Do not edit. */\n"
        f"@define-color futist_warm {pal[mode]['warm']};\n")
    print("futist palette:", source, name, mode, file=sys.stderr)


if __name__ == "__main__":
    main()

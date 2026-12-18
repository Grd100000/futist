#!/usr/bin/env python3
"""Futist icon themes: folders and file types drawn in the Futist language (see ~/.github/DESIGN.md).

Writes ~/.local/share/icons/Futist-Dark and Futist-Light. Both inherit Adwaita, so only folders, places,
file types and the one-colour sidebar icons (SYMBOLIC) change; app icons stay as they are. on-theme.sh switches between
them with Noctalia's dark/light mode, and rebuilds them when the colour scheme changes: colours come from the
active Noctalia scheme (~/.local/state/futist/palette.json); with the Futist palette, from PALETTES below.

  python3 make-icons.py            # build both themes
  python3 make-icons.py --sheet F  # also write a contact sheet PNG to F

Shapes are drawn on a 64-unit grid and scaled per size; small sizes drop the text.
"""
import math
import subprocess
import sys
from pathlib import Path

import cairo

OUT = Path.home() / ".local/share/icons"
SIZES = [16, 24, 32, 48, 64, 96, 128, 256]
MONO = "IBM Plex Mono"
COND = "IBM Plex Sans Condensed"

PALETTES = {
    "Dark": dict(bg="#0e1014", body="#232934", edge="#3a4351", ink="#dde1e8", ink2="#8a93a3",
                 accent="#7088ff", on_accent="#0a0f24", warm="#d6b46a", on_warm="#0a0f24",
                 error="#e06a62", on_error="#0a0f24", plain="#c6ccd6", on_plain="#0e1014",
                 rule="#4a5465"),
    "Light": dict(bg="#e8eaed", body="#fbfbfc", edge="#b4bbc6", ink="#1b2130", ink2="#5d6575",
                  accent="#3a55d0", on_accent="#ffffff", warm="#d6b46a", on_warm="#0a0f24",
                  error="#c2413a", on_error="#ffffff", plain="#2a3242", on_plain="#ffffff",
                  rule="#c9ced6"),
}



def scheme_palettes():
    """The icon colours for the active Noctalia scheme (as futist/colors/resolve.py resolved it).
    With the Futist palette the hand-tuned PALETTES above are used as they are."""
    import json
    try:
        pal = json.loads((Path.home() / ".local/state/futist/palette.json").read_text())
    except Exception:
        return PALETTES
    if pal.get("source") == "custom" and pal.get("scheme") == "Futist":
        return PALETTES

    def mix(a, b, t):
        a, b = (tuple(int(h.lstrip("#")[i:i + 2], 16) for i in (0, 2, 4)) for h in (a, b))
        return "#" + "".join(f"{round(x + (y - x) * t):02x}" for x, y in zip(a, b))
    out = {}
    for variant, mode in (("Dark", "dark"), ("Light", "light")):
        c = pal[mode]
        bg, ink = c["surface"], c["on_surface"]
        dark = mode == "dark"
        body = mix(mix(bg, ink, 0.10), c["primary"], 0.05) if dark else mix(bg, "#ffffff", 0.85)
        out[variant] = dict(
            bg=bg, body=body, edge=mix(bg, ink, 0.2), ink=ink, ink2=c["on_surface_variant"],
            accent=c["primary"], on_accent=c["on_primary"], warm=c.get("warm", "#d6b46a"), on_warm="#0a0f24",
            error=c["error"], on_error=c["on_error"], plain=mix(ink, bg, 0.08),
            on_plain=bg if dark else mix(bg, "#ffffff", 0.85), rule=mix(bg, ink, 0.26 if dark else 0.12))
    return out


PALETTES = scheme_palettes()

# ------------------------------------------------------------------ what to draw
# folders: icon name -> code printed on the body (None = plain folder), tab colour
FOLDERS = {
    "folder": (None, "accent"),
    "inode-directory": (None, "accent"),
    "folder-documents": ("DOC", "accent"),
    "folder-download": ("DL", "accent"),
    "folder-music": ("AUD", "accent"),
    "folder-pictures": ("IMG", "accent"),
    "folder-videos": ("VID", "accent"),
    "folder-publicshare": ("PUB", "accent"),
    "folder-templates": ("TPL", "accent"),
    "folder-projects": ("PRJ", "accent"),
    "folder-remote": ("NET", "accent"),
    "network-workgroup": ("NET", "accent"),
    "user-desktop": ("DSK", "accent"),
    "user-home": ("HOME", "accent"),
    "user-bookmarks": ("★", "warm"),
    "folder-drag-accept": (None, "accent"),
    "folder-open": (None, "accent"),
    "user-trash": ("DEL", "error"),
    "user-trash-full": ("DEL", "error"),
}

# files: icon name -> (tag text, tag colour). Colours: accent = documents and code,
# warm = things that run, plain = media, archives and everything else
FILES = {
    # documents
    "text-x-generic": ("TXT", "accent"), "text-plain": ("TXT", "accent"),
    "text-x-preview": ("TXT", "accent"), "text-markdown": ("MD", "accent"),
    "text-x-readme": ("MD", "accent"),
    "x-office-document": ("DOC", "accent"), "x-office-document-template": ("DOT", "accent"),
    "application-vnd.oasis.opendocument.text": ("ODT", "accent"),
    "application-vnd.openxmlformats-officedocument.wordprocessingml.document": ("DOC", "accent"),
    "x-office-spreadsheet": ("XLS", "accent"), "x-office-spreadsheet-template": ("XLT", "accent"),
    "text-csv": ("CSV", "accent"), "text-x-csv": ("CSV", "accent"),
    "x-office-presentation": ("PPT", "accent"), "x-office-presentation-template": ("PPT", "accent"),
    "x-office-drawing": ("ODG", "accent"), "x-office-addressbook": ("VCF", "accent"),
    "application-pdf": ("PDF", "accent"), "application-epub+zip": ("EPUB", "accent"),
    # code and data
    "text-html": ("HTML", "accent"), "text-css": ("CSS", "accent"),
    "application-json": ("JSON", "accent"), "application-xml": ("XML", "accent"),
    "text-xml": ("XML", "accent"), "application-x-yaml": ("YML", "accent"),
    "application-yaml": ("YML", "accent"), "application-toml": ("TOML", "accent"),
    "text-x-python": ("PY", "accent"), "text-x-python3": ("PY", "accent"),
    "text-rust": ("RS", "accent"), "text-x-rust": ("RS", "accent"),
    "text-x-csrc": ("C", "accent"), "text-x-chdr": ("H", "accent"), "text-x-c++src": ("CPP", "accent"),
    "text-x-go": ("GO", "accent"), "text-x-java": ("JAVA", "accent"), "text-x-lua": ("LUA", "accent"),
    "text-javascript": ("JS", "accent"), "application-javascript": ("JS", "accent"),
    "application-x-javascript": ("JS", "accent"), "application-typescript": ("TS", "accent"),
    "text-x-qml": ("QML", "accent"), "application-sql": ("SQL", "accent"), "text-x-sql": ("SQL", "accent"),
    "text-x-log": ("LOG", "accent"), "text-x-patch": ("DIFF", "accent"),
    "application-x-sqlite3": ("DB", "accent"), "application-vnd.sqlite3": ("DB", "accent"),
    # things that run
    "application-x-executable": ("EXE", "warm"), "application-x-msdownload": ("EXE", "warm"),
    "application-x-ms-dos-executable": ("EXE", "warm"), "application-x-msi": ("MSI", "warm"),
    "text-x-script": ("SH", "warm"), "application-x-shellscript": ("SH", "warm"),
    "text-x-shellscript": ("SH", "warm"), "application-x-sharedlib": ("LIB", "warm"),
    "application-x-firmware": ("FW", "warm"), "application-x-addon": ("ADD", "warm"),
    "application-x-desktop": ("APP", "warm"), "application-vnd.appimage": ("APP", "warm"),
    "application-x-appimage": ("APP", "warm"), "application-x-object": ("OBJ", "warm"),
    # media (images, video and most audio show a thumbnail instead)
    "image-x-generic": ("IMG", "plain"), "image-svg+xml": ("SVG", "plain"),
    "audio-x-generic": ("AUD", "plain"), "video-x-generic": ("VID", "plain"),
    "font-x-generic": ("FNT", "plain"), "model": ("3D", "plain"),
    # archives and disk images
    "package-x-generic": ("PKG", "plain"), "application-zip": ("ZIP", "plain"),
    "application-x-tar": ("TAR", "plain"), "application-x-compressed-tar": ("TGZ", "plain"),
    "application-gzip": ("GZ", "plain"), "application-x-gzip": ("GZ", "plain"),
    "application-x-xz": ("XZ", "plain"), "application-x-xz-compressed-tar": ("TXZ", "plain"),
    "application-zstd": ("ZST", "plain"), "application-x-zstd-compressed-tar": ("TZST", "plain"),
    "application-x-bzip2": ("BZ2", "plain"), "application-x-7z-compressed": ("7Z", "plain"),
    "application-x-rar": ("RAR", "plain"), "application-vnd.rar": ("RAR", "plain"),
    "application-x-iso9660-image": ("ISO", "plain"), "application-x-cd-image": ("ISO", "plain"),
    "application-vnd.debian.binary-package": ("DEB", "plain"),
    "application-x-rpm": ("RPM", "plain"), "x-package-repository": ("REPO", "plain"),
    "application-x-torrent": ("TOR", "plain"),
    # the rest
    "application-certificate": ("CRT", "plain"), "application-pgp-keys": ("KEY", "plain"),
    "application-x-generic": ("BIN", "plain"), "application-octet-stream": ("BIN", "plain"),
    "inode-symlink": ("LNK", "plain"), "unknown": ("?", "plain"),
}


# ------------------------------------------------------------------ drawing helpers
def rgb(hexstr, alpha=1.0):
    h = hexstr.lstrip("#")
    return tuple(int(h[i:i + 2], 16) / 255 for i in (0, 2, 4)) + (alpha,)


def poly(cr, pts):
    cr.move_to(*pts[0])
    for p in pts[1:]:
        cr.line_to(*p)
    cr.close_path()


def slant(cr, x, y, w, h, lean):
    """A parallelogram leaning right: the top edge shifted right by `lean`."""
    poly(cr, [(x + lean, y), (x + w, y), (x + w - lean, y + h), (x, y + h)])


def fill(cr, color, alpha=1.0):
    cr.set_source_rgba(*rgb(color, alpha))
    cr.fill()


def label(cr, s, cx, cy, size, color, font=MONO, max_w=None, italic=False):
    """Text centred on (cx, cy); shrinks to fit max_w. Units are the 64-grid."""
    cr.select_font_face(font, cairo.FONT_SLANT_ITALIC if italic else cairo.FONT_SLANT_NORMAL,
                        cairo.FONT_WEIGHT_BOLD)
    cr.set_font_size(size)
    ext = cr.text_extents(s)
    if max_w and ext.x_advance > max_w:
        cr.set_font_size(size * max_w / ext.x_advance)
        ext = cr.text_extents(s)
    cr.move_to(cx - ext.x_advance / 2, cy + ext.height / 2 - (ext.height + ext.y_bearing))
    cr.set_source_rgba(*rgb(color))
    cr.show_text(s)


# ------------------------------------------------------------------ the two shapes
def draw_folder(cr, px, P, code, tab, name):
    small = px <= 24
    # back plate edge, tab, body
    tab_col = P[tab]
    slant(cr, 7, 10, 22, 8, 3)                         # tab
    fill(cr, tab_col)
    slant(cr, 3, 16, 58, 40, 9)                        # body
    fill(cr, P["edge"])
    slant(cr, 4.6, 17.4, 55, 37.2, 8.6)
    fill(cr, P["body"])
    if not small:
        # a thin rule under the top edge, like a panel header line
        slant(cr, 13, 22, 44, 1.2, 0.3)
        fill(cr, P["rule"])
    if name == "folder-drag-accept":
        slant(cr, 3, 16, 58, 40, 9)
        cr.set_line_width(2.5)
        cr.set_source_rgba(*rgb(P["accent"]))
        cr.stroke()
    if name == "user-trash-full" and not small:
        for i, w in enumerate((30, 24, 34)):
            slant(cr, 12 + i * 2, 28 + i * 6, w, 3.2, 1)
            fill(cr, P["ink2"], 0.55)
    if code and px >= 48:  # too small to read below 48px
        if code == "~":
            label(cr, "~", 33, 37, 30, P["ink"], font=MONO)
        elif code == "★":
            label(cr, "★", 33, 37, 22, P["warm"], font="DejaVu Sans")
        else:
            # mono code bottom-left, like a section label
            label(cr, code, 30, 41 if name != "user-trash-full" else 49, 13,
                  P["ink2"] if tab != "error" else P["error"], max_w=34)
    # accent underline along the bottom edge on the drag target
    if name == "folder-drag-accept":
        slant(cr, 3, 53, 52, 3, 0.7)
        fill(cr, P["accent"])


def draw_file(cr, px, P, code, tag):
    small = px <= 24
    lean = 6
    # page: a tall slant with its top-right corner cut
    def page(inset):
        x0, y0, x1, y1 = 10 + inset, 4 + inset, 54 - inset, 60 - inset
        cut = 10
        right_at = lambda y: x1 - lean * (y - y0) / (y1 - y0)
        poly(cr, [(x0 + lean, y0), (x1 - cut, y0), (right_at(y0 + cut), y0 + cut),
                  (right_at(y1), y1), (x0, y1)])
    page(0)
    fill(cr, P["edge"])
    page(1.5)
    fill(cr, P["body"])
    if not small:
        # text rows
        for i, w in enumerate((26, 20, 24)):
            y = 14 + i * 6
            slant(cr, 17 - i * 0.65, y, w, 2.2, 0.3)
            fill(cr, P["rule"])
    # type tag: a slanted block stuck across the lower page, overhanging the left edge
    tag_col, on = P[tag], P["on_" + tag]
    th = 14 if not small else 18
    ty = 38 if not small else 34
    slant(cr, 4, ty, 42 if not small else 46, th, 4)
    fill(cr, tag_col)
    if code and px >= 48:  # too small to read below 48px
        label(cr, code, 24.5, ty + th / 2, 11.5, on, max_w=32)


def render(kind, name, spec, px, P):
    surf = cairo.ImageSurface(cairo.FORMAT_ARGB32, px, px)
    cr = cairo.Context(surf)
    cr.scale(px / 64, px / 64)
    fo = cairo.FontOptions()
    fo.set_antialias(cairo.ANTIALIAS_GRAY)
    fo.set_hint_style(cairo.HINT_STYLE_SLIGHT)
    cr.set_font_options(fo)
    if kind == "places":
        draw_folder(cr, px, P, spec[0], spec[1], name)
    else:
        draw_file(cr, px, P, spec[0], spec[1])
    return surf


# ------------------------------------------------------------------ symbolic icons (sidebars, buttons)
# One-colour SVGs on a 16-unit grid; GTK tints them with the text colour. Each icon is a list of
# parts, each part a list of closed shapes filled even-odd, so shapes inside a part become holes.
def P(x, y, w, h, lean):
    """Slant leaning right, `w` wide along the bottom edge."""
    return [(x + lean, y), (x + w, y), (x + w - lean, y + h), (x, y + h)]


def bar(x, y, w, h, lean):
    """Thin slanted bar: `w` is its width at every height."""
    return [(x + lean, y), (x + lean + w, y), (x + w, y + h), (x, y + h)]


def circle(cx, cy, r):
    return ("circle", cx, cy, r)


FOLDER_TAB = P(2.2, 2.2, 5.4, 2.0, 0.6)  # a small gap above the body, like the accent tab
FOLDER_BODY = P(0.5, 5, 15, 9.5, 2.5)


def folder(*holes, extra=()):
    return [[FOLDER_TAB], [FOLDER_BODY, *holes], *extra]


SYMBOLIC = {
    "folder-symbolic": folder(),
    "folder-download-symbolic": folder(P(7.5, 6.4, 1.7, 3.2, 0), [(5.4, 9.6), (11.3, 9.6), (8.35, 12.6)]),
    "folder-documents-symbolic": folder(bar(5.6, 6.9, 6.4, 1.1, 0.25), bar(5.2, 9.1, 5.2, 1.1, 0.25),
                                        bar(4.8, 11.3, 6.6, 1.1, 0.25)),
    "folder-pictures-symbolic": folder([(3.9, 12.6), (7.1, 8.1), (10.3, 12.6)], P(10.2, 6.7, 2.3, 2.1, 0.45)),
    "folder-videos-symbolic": folder([(6.1, 6.7), (6.1, 12.7), (11.1, 9.7)]),
    "folder-music-symbolic": folder(P(4.4, 10.6, 3.4, 2.2, 0.5), P(7.2, 6.5, 1.1, 4.1, 0),
                                    P(8.3, 6.5, 2.7, 1.3, 0)),
    "folder-publicshare-symbolic": folder([(5.4, 9.4), (11.3, 9.4), (8.35, 6.4)], P(7.5, 9.4, 1.7, 3.2, 0)),
    "folder-templates-symbolic": folder(P(5.2, 6.7, 2.8, 2.4, 0.45), P(8.8, 6.7, 2.8, 2.4, 0.45),
                                        P(4.7, 9.9, 2.8, 2.4, 0.45), P(8.3, 9.9, 2.8, 2.4, 0.45)),
    "folder-remote-symbolic": folder([(4.4, 6.8), (6.2, 6.8), (8.5, 9.7), (6.2, 12.6), (4.4, 12.6), (6.7, 9.7)],
                                     [(7.9, 6.8), (9.7, 6.8), (12.0, 9.7), (9.7, 12.6), (7.9, 12.6), (10.2, 9.7)]),
    "user-home-symbolic": folder([(4.3, 9.5), (8.3, 6.3), (12.3, 9.5)], P(5.2, 9.5, 6.2, 3.1, 0)),
    "user-desktop-symbolic": folder(P(4.3, 6.5, 8.4, 4.7, 0.8), P(7.0, 11.7, 2.6, 1.0, 0),
                                    extra=[[P(5.6, 7.5, 5.8, 2.7, 0.5)]]),
    "user-trash-symbolic": [[P(6, 0.9, 4.2, 1.3, 0.3)], [P(1.5, 2.6, 13, 1.7, 0.5)],
                            [P(2.5, 5, 11, 10, 2), bar(5.0, 7, 1.1, 6, 1.2), bar(7.6, 7, 1.1, 6, 1.2),
                             bar(10.2, 7, 1.1, 6, 1.2)]],
    "user-trash-full-symbolic": [[P(6, 0.9, 4.2, 1.3, 0.3)], [P(1.5, 2.6, 13, 1.7, 0.5)], [P(2.5, 5, 11, 10, 2)]],
    "drive-harddisk-symbolic": [[P(0.5, 4.5, 15, 7.5, 2), P(10.9, 7.6, 1.8, 1.5, 0.3),
                                 bar(3.4, 7.7, 5.6, 1.3, 0.3)]],
    "media-eject-symbolic": [[[(2.8, 9.2), (13.2, 9.2), (8.6, 3.2)]], [P(2.2, 10.8, 11.4, 2.2, 0.6)]],
    "document-open-recent-symbolic": [[P(0.8, 1.5, 14.6, 13, 3), P(2.9, 3.2, 10.5, 9.6, 2.2)],
                                      [bar(7.2, 4.8, 1.3, 3.3, 0.45)], [P(7.1, 8.1, 3.9, 1.3, 0)]],
    "tag-symbolic": [[P(0.6, 4, 14.8, 8, 2.2), P(3.6, 7.1, 1.9, 1.8, 0.4)]],
    "system-search-symbolic": [[circle(6.6, 6.6, 5.3), circle(6.6, 6.6, 3.4)],
                               [[(9.6, 11.0), (11.0, 9.6), (15.2, 13.8), (13.8, 15.2)]]],
    "application-x-executable-symbolic": [[P(0.5, 3, 15, 10, 2.6), [(5.4, 5.6), (5.4, 10.4), (9.5, 8)],
                                           P(9.9, 9.3, 2.8, 1.2, 0)]],
    "text-x-generic-symbolic": [[[(3.6, 1), (10.2, 1), (13.2, 4), (11.6, 15), (1.6, 15)],
                                 bar(4.6, 6.2, 5.6, 1.1, 0.2), bar(4.2, 8.6, 4.6, 1.1, 0.2),
                                 bar(3.8, 11, 5.8, 1.1, 0.2)]],
}
SYMBOLIC["drive-harddisk-solid-symbolic"] = SYMBOLIC["drive-harddisk-symbolic"]
SYMBOLIC["system-run-symbolic"] = SYMBOLIC["application-x-executable-symbolic"]
SYMBOLIC["inode-directory-symbolic"] = SYMBOLIC["folder-symbolic"]


def svg_symbolic(parts):
    def shape_d(s):
        if isinstance(s, tuple) and s[0] == "circle":
            _, cx, cy, r = s
            return (f"M{cx - r:.2f} {cy:.2f}a{r:.2f} {r:.2f} 0 1 0 {2 * r:.2f} 0"
                    f"a{r:.2f} {r:.2f} 0 1 0 {-2 * r:.2f} 0z")
        return "M" + "L".join(f"{x:.2f} {y:.2f}" for x, y in s) + "z"
    paths = "".join(f'<path fill="#2e3436" fill-rule="evenodd" d="{"".join(shape_d(s) for s in part)}"/>'
                    for part in parts)
    return f'<svg xmlns="http://www.w3.org/2000/svg" width="16" height="16" viewBox="0 0 16 16">{paths}</svg>\n'


# ------------------------------------------------------------------ theme output
def build(variant):
    P = PALETTES[variant]
    root = OUT / f"Futist-{variant}"
    dirs = []
    sym = root / "symbolic"
    sym.mkdir(parents=True, exist_ok=True)
    for name, parts in SYMBOLIC.items():
        (sym / f"{name}.svg").write_text(svg_symbolic(parts))
    for px in SIZES:
        for ctx, table in (("places", FOLDERS), ("mimetypes", FILES)):
            d = root / f"{px}x{px}" / ctx
            d.mkdir(parents=True, exist_ok=True)
            dirs.append((f"{px}x{px}/{ctx}", px, ctx))
            for name, spec in table.items():
                render(ctx, name, spec, px, P).write_to_png(str(d / f"{name}.png"))
    index = [
        "[Icon Theme]",
        f"Name=Futist {variant}",
        "Comment=Futist folders and file types; everything else from Adwaita",
        "Inherits=Adwaita,hicolor",
        "Directories=" + ",".join(d for d, _, _ in dirs) + ",symbolic",
        "",
        "[symbolic]", "Size=16", "MinSize=8", "MaxSize=512", "Context=Places", "Type=Scalable",
        "",
    ]
    for d, px, ctx in dirs:
        index += [f"[{d}]", f"Size={px}", f"Context={'Places' if ctx == 'places' else 'MimeTypes'}",
                  "Type=Fixed", ""]
    (root / "index.theme").write_text("\n".join(index))
    subprocess.run(["gtk-update-icon-cache", "-f", "-q", str(root)], check=False)
    print("wrote", root)


def sheet(path):
    """Every icon at 96 and 24 px on both backgrounds, for review."""
    names = [("places", n, s) for n, s in FOLDERS.items()] + [("mimetypes", n, s) for n, s in FILES.items()]
    # one of each look is enough for the sheet
    seen, picks = set(), []
    for kind, n, s in names:
        key = (kind, s)
        if key not in seen:
            seen.add(key)
            picks.append((kind, n, s))
    cols, cell = 12, 112
    rows = math.ceil(len(picks) / cols)
    W, H = cols * cell, rows * cell * 2 + 40
    surf = cairo.ImageSurface(cairo.FORMAT_RGB24, W, H)
    cr = cairo.Context(surf)
    for band, variant in enumerate(("Dark", "Light")):
        P = PALETTES[variant]
        y0 = band * (rows * cell + 40)
        cr.set_source_rgba(*rgb(P["bg"]))
        cr.rectangle(0, y0, W, rows * cell + 40)
        cr.fill()
        for i, (kind, n, s) in enumerate(picks):
            x, y = (i % cols) * cell, y0 + 20 + (i // cols) * cell
            cr.set_source_surface(render(kind, n, s, 96, P), x + 4, y)
            cr.paint()
            cr.set_source_surface(render(kind, n, s, 24, P), x + 84, y + 72)
            cr.paint()
    surf.write_to_png(path)
    print("sheet", path)


if __name__ == "__main__":
    for v in PALETTES:
        build(v)
    if "--sheet" in sys.argv:
        sheet(sys.argv[sys.argv.index("--sheet") + 1])

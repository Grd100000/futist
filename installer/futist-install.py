#!/usr/bin/env python3
"""Futist installer back end. The wizard (installer/*.qml) calls it; it also works on its own.

  futist-install.py detect              this machine, as JSON (user, host, GPUs, monitors, distro, conflicts)
  futist-install.py themes              the Futist palettes, with the colours the wizard previews
  futist-install.py check               missing commands -> packages, and the command that installs them
  futist-install.py install CONF.json   back up, copy Futist into $HOME, write ~/.config/futist/futist.toml,
                                       enable the services, render wallpapers. Prints one line per step:
                                       "STEP text", "WARN text", then "DONE backup-dir" or "FAIL text".

Nothing here needs root. Boot splash, Limine and the login screen are separate (see the README).
"""
import datetime
import json
import os
import re
import shutil
import subprocess
import sys

REPO = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
FILES = os.path.join(REPO, "files")
HOME = os.path.expanduser("~")
HOME_TOKEN = "@HOME@"                 # written in place of the home directory by futist-export

# command -> Arch package. Order = order shown.
REQUIRED = [
    ("hyprctl", "hyprland"), ("uwsm", "uwsm"), ("qs", "quickshell"), ("noctalia", "noctalia"),
    ("python3", "python"), ("ffmpeg", "ffmpeg"), ("cava", "cava"), ("cliphist", "cliphist"),
    ("wl-copy", "wl-clipboard"), ("grim", "grim"), ("magick", "imagemagick"), ("nmcli", "networkmanager"),
    ("notify-send", "libnotify"), ("lspci", "pciutils"), ("xdg-user-dir", "xdg-user-dirs"),
]
PY_MODULES = [("cairo", "python-cairo"), ("gi", "python-gobject"), ("numpy", "python-numpy")]
OPTIONAL = [("swash", "swash", "screenshot editor (CachyOS repo); without it screenshots are saved and copied"),
            ("nvidia-smi", "nvidia-utils", "GPU / VRAM readouts on NVIDIA cards"),
            ("powerprofilesctl", "power-profiles-daemon", "power profile switch in CONTROL")]

# what the installer replaces; everything already there is backed up first
TARGETS = [".config/hypr", ".config/quickshell/futist-bar", ".config/noctalia/config.toml",
           ".config/noctalia/desktop-widgets.toml", ".config/uwsm/env"]
SERVICES_ALWAYS = ["futist-bar.service", "futist-clipboard.service", "futist-bt-agent.service"]


def sh(cmd, timeout=5):
    try:
        return subprocess.run(cmd, capture_output=True, text=True, timeout=timeout).stdout.strip()
    except (OSError, subprocess.SubprocessError):
        return ""


def have(cmd):
    return shutil.which(cmd) is not None


# ------------------------------------------------------------------ detect

def monitors():
    if os.environ.get("HYPRLAND_INSTANCE_SIGNATURE") and have("hyprctl"):
        try:
            return [{"name": m["name"], "mode": "%dx%d@%d" % (m["width"], m["height"], round(m["refreshRate"]))}
                    for m in json.loads(sh(["hyprctl", "-j", "monitors"]))]
        except (ValueError, KeyError):
            pass
    out = []
    for d in sorted(os.listdir("/sys/class/drm")) if os.path.isdir("/sys/class/drm") else []:
        try:
            if open("/sys/class/drm/%s/status" % d).read().strip() == "connected":
                modes = open("/sys/class/drm/%s/modes" % d).read().split()
                out.append({"name": d.split("-", 1)[1], "mode": modes[0] if modes else ""})
        except OSError:
            pass
    return out


def gpus():
    res = []
    for l in sh(["lspci", "-D"]).splitlines():
        if re.search(r"VGA compatible|3D controller|Display controller", l):
            m = re.search(r"\[([^\]]+)\]\s*(\(rev|$)", l)
            res.append({"pci": l.split()[0], "name": (m.group(1) if m else l.split(": ", 1)[-1])[:40],
                        "nvidia": "NVIDIA" in l})
    return res


def distro():
    info = {}
    try:
        for l in open("/etc/os-release"):
            k, _, v = l.strip().partition("=")
            info[k] = v.strip('"')
    except OSError:
        pass
    return info.get("PRETTY_NAME", "Linux"), have("pacman")


def detect():
    name, arch = distro()
    g = gpus()
    conflicts = [t for t in TARGETS if os.path.exists(os.path.join(HOME, t))]
    existing = None                    # an earlier Futist install: the wizard starts from its settings
    toml = os.path.join(HOME, ".config/futist/futist.toml")
    if os.path.isfile(toml):
        try:
            import tomllib
            with open(toml, "rb") as f:
                existing = tomllib.load(f)
        except (ImportError, ValueError, OSError):
            existing = None
    try:                               # installed apps for the app dropdowns, from the copy being installed
        sys.path.insert(0, os.path.join(FILES, ".config/noctalia/futist"))
        import futistconf
        apps = futistconf.installed_apps()
    except Exception:                  # noqa: BLE001  never block the wizard on this
        apps = {}
    return {
        "existing": existing, "apps": apps,
        "user": os.environ.get("USER", ""), "host": (sh(["hostname"]) or os.uname().nodename).upper(),
        "gpus": g, "nvidia": any(x["nvidia"] for x in g) and have("nvidia-smi"), "monitors": monitors(),
        "distro": name, "arch": arch, "hyprland": bool(os.environ.get("HYPRLAND_INSTANCE_SIGNATURE")),
        "conflicts": conflicts, "repo": REPO,
    }


def themes():
    d = os.path.join(FILES, ".config/noctalia/palettes")
    out = []
    for f in sorted(os.listdir(d)) if os.path.isdir(d) else []:
        if not f.endswith(".json"):
            continue
        try:
            p = json.load(open(os.path.join(d, f)))
        except ValueError:
            continue
        out.append({"name": f[:-5], "dark": p.get("dark", {}), "light": p.get("light", {})})
    return out


# ------------------------------------------------------------------ check

def check():
    missing = [{"cmd": c, "pkg": p} for c, p in REQUIRED if not have(c)]
    for mod, pkg in PY_MODULES:
        if subprocess.run(["python3", "-c", "import " + mod], capture_output=True).returncode:
            missing.append({"cmd": "python: " + mod, "pkg": pkg})
    if subprocess.run(["python3", "-c", "import gi; gi.require_version('Gtk4LayerShell', '1.0')"],
                      capture_output=True).returncode:
        missing.append({"cmd": "gtk4-layer-shell", "pkg": "gtk4-layer-shell"})
    if "IBM Plex Mono" not in sh(["fc-list", ":family"]):
        missing.append({"cmd": "font: IBM Plex", "pkg": "ttf-ibm-plex"})
    optional = [{"cmd": c, "pkg": p, "why": w, "ok": have(c)} for c, p, w in OPTIONAL]
    pkgs = sorted({m["pkg"] for m in missing})
    _, arch = distro()
    return {"missing": missing, "optional": optional,
            "command": ("sudo pacman -S --needed " + " ".join(pkgs)) if pkgs and arch else "",
            "arch": arch}


# ------------------------------------------------------------------ install

def say(kind, text):
    print("%s %s" % (kind, text), flush=True)


def copy_tree(backup):
    n = 0
    for root, dirs, files in os.walk(FILES):
        rel_root = os.path.relpath(root, FILES)
        for f in files:
            src = os.path.join(root, f)
            rel = os.path.normpath(os.path.join(rel_root, f))
            dst = os.path.join(HOME, rel)
            data = open(src, "rb").read()
            if HOME_TOKEN.encode() in data:
                data = data.replace(HOME_TOKEN.encode(), HOME.encode())
            if os.path.lexists(dst):
                same = (not os.path.islink(dst)) and os.path.isfile(dst) and open(dst, "rb").read() == data
                if same:
                    continue
                b = os.path.join(backup, rel)
                os.makedirs(os.path.dirname(b), exist_ok=True)
                shutil.move(dst, b)
            os.makedirs(os.path.dirname(dst), exist_ok=True)
            with open(dst, "wb") as out:
                out.write(data)
            shutil.copymode(src, dst)
            n += 1
    return n


def backup_targets(backup):
    """Files of an old setup in the places Futist takes over (hypr/, futist-bar/) that Futist doesn't ship
    would mix with Futist's: move them aside too."""
    moved = 0
    for t in (".config/hypr", ".config/quickshell/futist-bar"):
        d = os.path.join(HOME, t)
        if not os.path.isdir(d):
            continue
        for root, _, files in os.walk(d):
            for f in files:
                p = os.path.join(root, f)
                rel = os.path.relpath(p, HOME)
                if not os.path.exists(os.path.join(FILES, rel)) and not f.startswith("futist-"):
                    b = os.path.join(backup, rel)
                    os.makedirs(os.path.dirname(b), exist_ok=True)
                    shutil.move(p, b)
                    moved += 1
    return moved


def install(conf_path):
    with open(conf_path) as f:
        want = json.load(f)
    stamp = datetime.datetime.now().strftime("%Y%m%d-%H%M%S")
    backup = os.path.join(HOME, ".local/share/futist/backup-" + stamp)

    say("STEP", "Moving aside old files in the folders Futist takes over")
    backup_targets(backup)
    say("STEP", "Copying Futist into your home folder")
    n = copy_tree(backup)
    kept = sum(len(x[2]) for x in os.walk(backup)) if os.path.isdir(backup) else 0
    say("STEP", "%d files written, %d old files backed up" % (n, kept))

    say("STEP", "Writing your settings (~/.config/futist/futist.toml)")
    sys.path.insert(0, os.path.join(HOME, ".config/noctalia/futist"))
    import futistconf
    conf = futistconf.load()
    for sec, keys in want.items():
        if sec in conf:
            for k, v in keys.items():
                if k in conf[sec]:
                    conf[sec][k] = v
    futistconf.save(conf)

    say("STEP", "Preparing the colours and wallpapers")
    futist = os.path.join(HOME, ".config/noctalia/futist")
    theme = want.get("theme") or "Futist"
    state = os.path.join(HOME, ".local/state/futist")
    os.makedirs(state, exist_ok=True)
    if os.environ.get("HYPRLAND_INSTANCE_SIGNATURE") and sh(["noctalia", "msg", "theme-mode-get"]):
        subprocess.run([os.path.join(HOME, ".local/bin/futist-theme"), "set", theme], capture_output=True)
    else:                                                       # Noctalia not running: first login applies it
        with open(os.path.join(state, "pending-theme"), "w") as f:
            f.write(theme)
    steps = [["python3", os.path.join(futist, "make-wallpapers.py")]]
    if os.path.exists(os.path.join(state, "scheme.json")):
        steps.insert(0, ["python3", os.path.join(futist, "colors/resolve.py")])
    for cmd in steps:
        r = subprocess.run(cmd, capture_output=True, text=True)
        if r.returncode:
            say("WARN", "%s failed: %s" % (os.path.basename(cmd[1]), (r.stderr.strip().splitlines() or ["?"])[-1]))

    say("STEP", "Turning on the Futist services")
    live = bool(os.environ.get("HYPRLAND_INSTANCE_SIGNATURE"))
    if not os.environ.get("FUTIST_NO_SYSTEMD"):                  # set by tests that use a scratch $HOME
        subprocess.run(["systemctl", "--user", "daemon-reload"], capture_output=True)
        for unit in SERVICES_ALWAYS:
            subprocess.run(["systemctl", "--user", "enable"] + (["--now"] if live else []) + [unit], capture_output=True)
    r = subprocess.run([os.path.join(HOME, ".local/bin/futist-conf"), "apply"], capture_output=True, text=True)
    say("STEP", r.stdout.strip() or "settings applied")
    if r.returncode:
        say("WARN", r.stderr.strip())

    if live and not os.environ.get("FUTIST_NO_SYSTEMD"):
        subprocess.run(["hyprctl", "reload"], capture_output=True)
    say("DONE", backup if os.path.isdir(backup) else "")


def main(argv):
    if not argv or argv[0] in ("-h", "--help"):
        print(__doc__.strip())
        return 0
    if argv[0] == "detect":
        print(json.dumps(detect()))
    elif argv[0] == "themes":
        print(json.dumps(themes()))
    elif argv[0] == "check":
        print(json.dumps(check()))
    elif argv[0] == "install" and len(argv) > 1:
        try:
            install(argv[1])
        except Exception as e:  # noqa: BLE001  (the wizard shows it)
            say("FAIL", "%s: %s" % (type(e).__name__, e))
            return 1
    else:
        print(__doc__.strip(), file=sys.stderr)
        return 2
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))

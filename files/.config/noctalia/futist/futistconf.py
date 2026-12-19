"""Futist settings: one file, ~/.config/futist/futist.toml, read by every part of Futist.

Python renderers import this module; the bar reads the same file (FutistConf.qml); shell scripts and
Hyprland go through `futist-conf` (~/.local/bin). Missing keys fall back to DEFAULTS, so an old or
partial file still works. The file is found from this module's location (…/.config/noctalia/futist ->
…/.config/futist/futist.toml), so it also resolves under sudo (boot splash, Limine).

    import futistconf; c = futistconf.load(); c["identity"]["host"]
    futistconf.label("identity.host")      # upper-cased display string
"""
import json
import os
import re
import subprocess
import tomllib
from pathlib import Path

HOME = Path(__file__).resolve().parents[3]                     # …/.config/noctalia/futist/futistconf.py -> ~
PATH = HOME / ".config" / "futist" / "futist.toml"

# Section order and key order here is the order the file is written in.
DEFAULTS = {
    "identity": {
        "name": "",            # shown as NAME @ HOST in the control center, session menu and lock screen
        "host": "",            # machine label on the wallpaper, portrait, lock, boot splash; "" = hostname
    },
    "hardware": {
        "gpu": "auto",         # nvidia | none | auto — NVIDIA readouts (bar GPU/VRAM, PROCS, keyboard meter)
        "gpu_label": "",       # wallpaper footer; "" = detected
        "cpu_label": "",       # wallpaper footer; "" = detected
        "desktop_gpu": "",     # PCI address (e.g. 0000:0d:00.0) of a GPU Hyprland should render on; "" = default
        "keyboard": "none",    # k8pro (Keychron K8 Pro lighting) | none
    },
    "apps": {
        "terminal": "kitty",
        "files": "nautilus",
        "browser": "firefox",
        "editor": "gnome-text-editor --new-window",
        "calculator": "gnome-calculator",
    },
    "features": {
        "portrait": True,      # live character panel on the desktop (needs clips in futist/portrait)
        "agents": False,       # AGENTS cell in the bar (Claude Code / Antigravity hooks)
        "gamemode": True,      # pause effects while a fullscreen game runs
        "comfy_watch": False,  # ComfyUI job watcher
    },
}

SERVICES = {   # feature -> systemd user unit it starts
    ("features", "portrait"): "futist-portrait.service",
    ("features", "gamemode"): "futist-gamemode.service",
    ("features", "comfy_watch"): "futist-comfy-watch.service",
}


def _merge(base, over):
    out = {}
    for sec, keys in base.items():
        got = over.get(sec, {}) if isinstance(over.get(sec), dict) else {}
        out[sec] = {k: got.get(k, v) for k, v in keys.items()}
    return out


def load():
    try:
        with open(PATH, "rb") as f:
            data = tomllib.load(f)
    except (OSError, tomllib.TOMLDecodeError):
        data = {}
    return _merge(DEFAULTS, data)


def _val(v):
    if isinstance(v, bool):
        return "true" if v else "false"
    if isinstance(v, (int, float)):
        return repr(v)
    return json.dumps(str(v), ensure_ascii=False)               # TOML basic strings use JSON escapes


def save(conf):
    lines = ["# Futist settings. Edit here or in Futist's SETTINGS panel; `futist-conf apply` after editing by hand.", ""]
    for sec, keys in DEFAULTS.items():
        lines.append("[%s]" % sec)
        for k in keys:
            lines.append("%s = %s" % (k, _val(conf.get(sec, {}).get(k, keys[k]))))
        lines.append("")
    PATH.parent.mkdir(parents=True, exist_ok=True)
    tmp = PATH.with_suffix(".tmp")
    tmp.write_text("\n".join(lines))
    os.replace(tmp, PATH)


def get(dotted, conf=None):
    sec, _, key = dotted.partition(".")
    return (conf or load())[sec][key]


def coerce(dotted, text):
    """Parse a value given on the command line to the default's type."""
    sec, _, key = dotted.partition(".")
    if sec not in DEFAULTS or key not in DEFAULTS[sec]:
        raise KeyError(dotted)
    d = DEFAULTS[sec][key]
    if isinstance(d, bool):
        if text.lower() in ("1", "true", "yes", "on"):
            return True
        if text.lower() in ("0", "false", "no", "off"):
            return False
        raise ValueError("%s wants true/false" % dotted)
    return text


# ---- detection (used for "" / auto values and by the installer)

def _sh(cmd):
    try:
        return subprocess.run(cmd, capture_output=True, text=True, timeout=3).stdout.strip()
    except (OSError, subprocess.SubprocessError):
        return ""


def has_nvidia():
    return bool(_sh(["sh", "-c", "command -v nvidia-smi >/dev/null && nvidia-smi -L"]))


def detect_gpu_label():
    n = _sh(["sh", "-c", "nvidia-smi --query-gpu=name --format=csv,noheader 2>/dev/null | head -1"])
    if n:
        return n.replace("NVIDIA ", "").replace("GeForce ", "").upper()
    for l in _sh(["lspci"]).splitlines():
        if re.search(r"VGA|3D|Display", l):
            m = re.search(r"\[([^\]]+)\]\s*(\(rev|$)", l)
            return (m.group(1) if m else l.split(": ", 1)[-1]).upper()[:24]
    return "GPU"


def detect_cpu_label():
    for l in _sh(["lscpu"]).splitlines():
        if l.startswith("Model name:"):
            s = l.split(":", 1)[1].strip()
            s = re.sub(r"\(R\)|\(TM\)|\b\d+-Core Processor\b|\bProcessor\b|\bCPU\b|@.*$|\bwith .*$", "", s)
            s = s.replace("AMD ", "").replace("Intel ", "").replace("Core ", "")
            return re.sub(r"\s+", " ", s).strip().upper()[:24]
    return "CPU"


def detect_host():
    return (_sh(["hostname"]) or os.uname().nodename or "FUTIST").upper()


def detect_distro():
    try:
        for l in open("/etc/os-release"):
            if l.startswith("NAME="):
                return l.split("=", 1)[1].strip().strip('"').split()[0].upper()
    except OSError:
        pass
    return "LINUX"


def gpu_is_nvidia(conf=None):
    g = get("hardware.gpu", conf)
    return has_nvidia() if g == "auto" else g == "nvidia"


def label(dotted, conf=None):
    """Display string, upper-case, with detection for empty values."""
    conf = conf or load()
    v = get(dotted, conf)
    if not v:
        v = {"identity.host": detect_host, "hardware.gpu_label": detect_gpu_label,
             "hardware.cpu_label": detect_cpu_label}.get(dotted, lambda: "")()
    return str(v).upper()


def resolved(conf=None):
    """The settings with detection filled in: what the bar and the settings panel show."""
    conf = conf or load()
    out = json.loads(json.dumps(conf))
    out["identity"]["host"] = label("identity.host", conf)
    out["identity"]["name"] = (conf["identity"]["name"] or os.environ.get("USER", "")).upper()
    out["hardware"]["nvidia"] = gpu_is_nvidia(conf)
    out["raw"] = conf                                           # as stored ("" = detected), for the editor
    out["detect"] = {"host": detect_host(), "gpu_label": detect_gpu_label(), "cpu_label": detect_cpu_label(),
                     "nvidia": has_nvidia(), "gpus": detect_gpus(), "apps": installed_apps()}
    return out


# apps.* role -> freedesktop category in the apps' .desktop files
APP_CATEGORIES = {"terminal": "TerminalEmulator", "files": "FileManager", "browser": "WebBrowser",
                  "editor": "TextEditor", "calculator": "Calculator"}


def _exec_cmd(exe):
    """A .desktop Exec line as a command: field codes dropped, an absolute path shortened to its name
    when that name is on $PATH."""
    import shlex
    import shutil
    try:
        parts = [a for a in shlex.split(exe) if not re.fullmatch(r"%[a-zA-Z]", a)]
    except ValueError:
        return ""
    if not parts:
        return ""
    if os.path.isabs(parts[0]):
        short = os.path.basename(parts[0])
        if shutil.which(short):
            parts[0] = short
    return shlex.join(parts)


def installed_apps():
    """{role: [{name, cmd}]} from the installed .desktop files, for the app dropdowns."""
    home = os.path.expanduser("~")
    dirs = [os.environ.get("XDG_DATA_HOME") or os.path.join(home, ".local/share")]
    dirs += (os.environ.get("XDG_DATA_DIRS") or "/usr/local/share:/usr/share").split(":")
    dirs += [os.path.join(home, ".local/share/flatpak/exports/share"), "/var/lib/flatpak/exports/share"]
    seen, out = set(), {r: [] for r in APP_CATEGORIES}
    for d in dirs:
        ad = os.path.join(d, "applications")
        if not os.path.isdir(ad):
            continue
        for fn in sorted(os.listdir(ad)):
            if not fn.endswith(".desktop") or fn in seen:
                continue
            seen.add(fn)                                       # earlier dirs override later ones
            entry, section = {}, ""
            try:
                with open(os.path.join(ad, fn), encoding="utf-8", errors="replace") as f:
                    for line in f:
                        line = line.strip()
                        if line.startswith("["):
                            section = line
                        elif section == "[Desktop Entry]" and "=" in line:
                            k, v = line.split("=", 1)
                            entry.setdefault(k.strip(), v.strip())
            except OSError:
                continue
            if (entry.get("NoDisplay") == "true" or entry.get("Hidden") == "true" or entry.get("Terminal") == "true"
                    or entry.get("Type", "Application") != "Application"):   # terminal apps need a window to run in
                continue
            cats = entry.get("Categories", "").split(";")
            cmd = _exec_cmd(entry.get("Exec", ""))
            if not cmd:
                continue
            for role, cat in APP_CATEGORIES.items():
                if cat in cats and not any(a["cmd"] == cmd for a in out[role]):
                    out[role].append({"name": entry.get("Name", fn[:-8]), "cmd": cmd})
    for role in out:
        out[role].sort(key=lambda a: a["name"].lower())
    return out


def detect_gpus():
    """[{pci, name}] for every display controller, for hardware.desktop_gpu."""
    out = []
    for l in _sh(["lspci", "-D"]).splitlines():
        if re.search(r"VGA compatible|3D controller|Display controller", l):
            pci = l.split()[0]
            m = re.search(r"\[([^\]]+)\]\s*(\(rev|$)", l)
            out.append({"pci": pci, "name": (m.group(1) if m else l.split(": ", 1)[-1])[:40]})
    return out

"""Futist AI signals: one small shared state file for Claude, Antigravity and ComfyUI.

State lives in $XDG_RUNTIME_DIR/futist-signals.json; writers take a lock and replace
it atomically. Readers (keyboard lighting, Futist bar) just re-read it when it changes.

  agents  {"claude": {session: {...}}, "agy": {session: {...}}}
          each session: state working|waiting|done|error, started, updated, label, msg
  comfy   {state, progress 0..1 or null, step "12/30", queue, started, updated, label}
  events  last 20 {src, kind done|error|waiting, t, label}
  summary per source: what the lights and bar should show (written on every update)
"""
import fcntl
import json
import os
import subprocess
import time

RUN = os.environ.get("XDG_RUNTIME_DIR", "/run/user/%d" % os.getuid())
STATE = os.path.join(RUN, "futist-signals.json")
LOCK = STATE + ".lock"
FRESH = 180          # done/error stays lit this long (s)
STALE = 30 * 60      # a "working" session with no news for this long is treated as gone
NAMES = {"claude": "Claude", "agy": "Antigravity", "comfy": "ComfyUI"}


def load():
    try:
        with open(STATE) as f:
            return json.load(f)
    except Exception:
        return {}


def summarize(d, now=None):
    now = now or time.time()
    out = {}
    for src in ("claude", "agy"):
        sess = d.get("agents", {}).get(src, {})
        work = wait = 0
        last = None
        for s in sess.values():
            st, upd = s.get("state"), s.get("updated", 0)
            if st == "working" and now - upd < STALE:
                work += 1
            elif st == "waiting" and now - upd < STALE:
                wait += 1
            elif st in ("done", "error") and now - upd < FRESH:
                if not last or upd > last["updated"]:
                    last = s
        if wait:
            out[src] = {"state": "waiting", "count": wait, "working": work}
        elif work:
            out[src] = {"state": "working", "count": work}
        elif last:
            out[src] = {"state": last["state"], "since": last["updated"], "label": last.get("label", "")}
        else:
            out[src] = {"state": "idle"}
    c = d.get("comfy", {})
    st = c.get("state", "idle")
    if st in ("done", "error") and now - c.get("updated", 0) > FRESH:
        st = "idle"
    out["comfy"] = {"state": st, "progress": c.get("progress"), "step": c.get("step", ""),
                    "queue": c.get("queue", 0), "since": c.get("updated", 0), "label": c.get("label", "")}
    return out


def update(fn):
    """Run fn(state_dict) under the lock and save the result. Returns fn's return value."""
    with open(LOCK, "a") as lk:
        fcntl.flock(lk, fcntl.LOCK_EX)
        d = load()
        r = fn(d)
        now = time.time()
        # forget sessions nobody has heard of for 6 h
        for src in ("claude", "agy"):
            sess = d.setdefault("agents", {}).setdefault(src, {})
            for k in [k for k, s in sess.items() if now - s.get("updated", 0) > 6 * 3600]:
                del sess[k]
        d["events"] = d.get("events", [])[-20:]
        d["summary"] = summarize(d, now)
        d["t"] = now
        tmp = STATE + ".tmp"
        with open(tmp, "w") as f:
            json.dump(d, f)
        os.replace(tmp, STATE)
        return r


def add_event(d, src, kind, label=""):
    d.setdefault("events", []).append({"src": src, "kind": kind, "t": time.time(), "label": label})


def fmt_dur(s):
    s = int(s)
    if s < 60:
        return "%ds" % s
    if s < 3600:
        return "%dm%02ds" % (s // 60, s % 60)
    return "%dh%02dm" % (s // 3600, s % 3600 // 60)


def active_window_pid():
    try:
        return json.loads(subprocess.run(["hyprctl", "-j", "activewindow"], capture_output=True,
                                         text=True, timeout=1).stdout or "{}").get("pid")
    except Exception:
        return None


def looking_at_me():
    """True when the focused window is (an ancestor of) this process, e.g. the terminal running claude."""
    target = active_window_pid()
    if not target:
        return False
    pid = os.getpid()
    for _ in range(40):
        if pid == target:
            return True
        try:
            with open("/proc/%d/stat" % pid) as f:
                pid = int(f.read().rsplit(")", 1)[1].split()[1])
        except Exception:
            return False
        if pid <= 1:
            return False
    return False


def notify(title, body, icon=None, urgency="normal"):
    cmd = ["notify-send", "-a", "Futist", "-u", urgency, "-h", "string:x-canonical-private-synchronous:futist-" + title]
    if icon:
        cmd += ["-i", icon]
    try:
        subprocess.Popen(cmd + [title, body], stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL,
                         start_new_session=True)
    except Exception:
        pass

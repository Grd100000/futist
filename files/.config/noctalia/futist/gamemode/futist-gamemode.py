#!/usr/bin/env python3
"""Futist game mode.

On automatically while a game window is open (class steam_app_* / gamescope, or a window
that says its content is a game); SUPER+SHIFT+G (futist-gamemode toggle -> SIGUSR1) forces
it on or off by hand until the next game opens or closes.

While on:
  - notifications: Do Not Disturb (your previous setting comes back afterwards)
  - idle: caffeine, so the screensaver and screen-off wait
  - keyboard: game layout (WASD and friends lit, music bars and ripples off)
    via the flag file $XDG_RUNTIME_DIR/futist-game, read by futist-keys
"""
import json
import os
import re
import signal
import socket
import subprocess
import sys
import threading
import time

RUN = os.environ.get("XDG_RUNTIME_DIR", "/run/user/%d" % os.getuid())
FLAG = os.path.join(RUN, "futist-game")
GAME_CLASS = re.compile(r"^(steam_app.*|gamescope)$")


def log(*a):
    print(*a, file=sys.stderr, flush=True)


def msg(*args):
    try:
        return subprocess.run(["noctalia", "msg", *args], capture_output=True, text=True, timeout=3).stdout.strip()
    except Exception as e:
        log("noctalia:", e)
        return ""


def futist_notify(*args):
    """Futist's notification service lives in the Futist bar (Quickshell)."""
    try:
        return subprocess.run(["qs", "-c", "futist-bar", "ipc", "call", "notify", *args],
                              capture_output=True, text=True, timeout=3).stdout.strip()
    except Exception:
        return ""


class GameMode:
    def __init__(self):
        self.on = False
        self.manual = None          # None = automatic, True/False = forced by hand
        self.auto = False
        self.prev_dnd = None
        self.lock = threading.Lock()

    def game_running(self):
        try:
            cl = json.loads(subprocess.run(["hyprctl", "-j", "clients"], capture_output=True,
                                           text=True, timeout=2).stdout or "[]")
        except Exception:
            return False
        for c in cl:
            if GAME_CLASS.match(c.get("class") or "") or c.get("contentType") == "game":
                return True
        return False

    def evaluate(self):
        with self.lock:
            auto = self.game_running()
            if auto != self.auto:
                self.auto = auto
                self.manual = None          # a game opening or closing takes over again
            want = self.manual if self.manual is not None else auto
            if want != self.on:
                self.enter() if want else self.leave()

    def toggle(self):
        with self.lock:
            self.manual = not self.on
            want = self.manual
            if want != self.on:
                self.enter() if want else self.leave()

    def enter(self):
        self.on = True
        open(FLAG, "w").write(str(time.time()))
        self.prev_dnd = futist_notify("dndStatus")
        subprocess.run(["notify-send", "-a", "Futist", "-t", "4000", "Game mode",
                        "on: Do Not Disturb, no screensaver, game keyboard"], timeout=3)
        time.sleep(0.3)
        futist_notify("setDnd", "true")
        msg("caffeine-enable")
        log("game mode on")

    def leave(self):
        self.on = False
        try:
            os.remove(FLAG)
        except FileNotFoundError:
            pass
        msg("caffeine-disable")
        prev = (self.prev_dnd or "").lower()
        futist_notify("setDnd", "true" if prev in ("on", "true", "enabled", "1") else "false")
        log("game mode off")


def main():
    gm = GameMode()
    if os.path.exists(FLAG):
        os.remove(FLAG)
    signal.signal(signal.SIGUSR1, lambda *_: threading.Thread(target=gm.toggle, daemon=True).start())
    signal.signal(signal.SIGTERM, lambda *_: (gm.leave() if gm.on else None, sys.exit(0)))
    path = os.path.join(RUN, "hypr", os.environ.get("HYPRLAND_INSTANCE_SIGNATURE", ""), ".socket2.sock")
    watch = ("openwindow", "closewindow", "movewindow", "windowtitle")
    while True:
        gm.evaluate()
        try:
            s = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
            s.connect(path)
            for line in s.makefile("r"):
                if line.startswith(watch):
                    gm.evaluate()
        except Exception as e:
            log("socket2:", e)
        time.sleep(3)


if __name__ == "__main__":
    main()

#!/usr/bin/env python3
"""Watch ComfyUI (127.0.0.1:8188) for the Futist desktop.

Listens to ComfyUI's websocket (progress_state is broadcast to every client) and polls
/queue, then writes progress and finished/failed renders into the Futist signal state.
A finished render sends a notification with a thumbnail of its first output.
Only reads from ComfyUI; never submits or cancels anything.
"""
import base64
import json
import os
import socket
import struct
import subprocess
import sys
import threading
import time
import urllib.parse
import urllib.request

sys.path.insert(0, os.path.dirname(os.path.realpath(__file__)))
import futist_signals as S  # noqa: E402

HOST, PORT = "127.0.0.1", 8188
BASE = "http://%s:%d" % (HOST, PORT)
CACHE = os.path.expanduser("~/.cache/futist-signals")
os.makedirs(CACHE, exist_ok=True)


def log(*a):
    print(*a, file=sys.stderr, flush=True)


def get(path, timeout=3):
    with urllib.request.urlopen(BASE + path, timeout=timeout) as r:
        return json.loads(r.read())


class Watch:
    def __init__(self):
        self.lock = threading.Lock()
        self.running = {}        # prompt_id -> {"started", "nodes": n, "label"}
        self.queue = 0
        self.progress = None
        self.step = ""
        self.last_write = 0

    # ------------------------------------------------------------ state
    def write(self, force=False):
        now = time.time()
        if not force and now - self.last_write < 0.5:
            return
        self.last_write = now
        with self.lock:
            run = dict(self.running)
            prog, step, queue = self.progress, self.step, self.queue

        def apply(d):
            c = d.get("comfy", {})
            if run:
                first = min(run.values(), key=lambda r: r["started"])
                d["comfy"] = {"state": "working", "progress": prog, "step": step, "queue": queue,
                              "started": first["started"], "updated": now, "label": first["label"]}
            elif c.get("state") == "working":
                d["comfy"] = dict(c, state="idle", progress=None, step="", queue=queue, updated=now)
        S.update(apply)

    def finish(self, pid, info):
        try:
            h = get("/history/" + urllib.parse.quote(pid)).get(pid, {})
        except Exception as e:
            log("history:", e)
            h = {}
        st = h.get("status", {})
        ok = st.get("status_str", "success") == "success" and st.get("completed", True)
        err = ""
        for m in st.get("messages", []):
            if m and m[0] in ("execution_error", "execution_interrupted"):
                ok = False
                err = m[1].get("exception_message", "") or ("interrupted" if "interrupt" in m[0] else "")
        outs = []
        for node in h.get("outputs", {}).values():
            for lst in node.values():
                if isinstance(lst, list):
                    outs += [o for o in lst if isinstance(o, dict) and o.get("filename")]
        took = time.time() - info["started"]
        kind = "done" if ok else "error"
        now = time.time()

        def apply(d):
            d["comfy"] = {"state": kind, "progress": None, "step": "", "queue": self.queue,
                          "started": info["started"], "updated": now, "label": info["label"],
                          "outputs": len(outs)}
            S.add_event(d, "comfy", kind, info["label"])
        S.update(apply)
        if ok:
            thumb = self.thumbnail(pid, outs)
            S.notify("ComfyUI · done", "%s — %d output%s after %s" % (
                info["label"], len(outs), "" if len(outs) == 1 else "s", S.fmt_dur(took)), icon=thumb)
        else:
            S.notify("ComfyUI · failed", "%s — %s" % (info["label"], (err or "error").strip()[:160]),
                     urgency="critical")

    def thumbnail(self, pid, outs):
        outs = sorted(outs, key=lambda o: o.get("type") != "output")
        for o in outs:
            q = urllib.parse.urlencode({"filename": o["filename"], "subfolder": o.get("subfolder", ""),
                                        "type": o.get("type", "output")})
            url = BASE + "/view?" + q
            dst = os.path.join(CACHE, "comfy-last.png")
            ext = o["filename"].rsplit(".", 1)[-1].lower()
            try:
                if ext in ("png", "jpg", "jpeg", "webp"):
                    cmd = ["ffmpeg", "-v", "error", "-y", "-i", url, "-vf", "scale=256:-2", "-frames:v", "1", dst]
                elif ext in ("mp4", "webm", "mov", "gif", "mkv"):
                    cmd = ["ffmpeg", "-v", "error", "-y", "-ss", "0.5", "-i", url, "-vf", "scale=256:-2",
                           "-frames:v", "1", dst]
                else:
                    continue
                subprocess.run(cmd, timeout=20, check=True)
                return dst
            except Exception as e:
                log("thumbnail:", e)
        return None

    # ------------------------------------------------------------ polling
    def poll(self):
        """/queue every 2 s: learn new prompts, notice finished ones."""
        while True:
            try:
                q = get("/queue")
                now = time.time()
                ids = {}
                for item in q.get("queue_running", []):
                    pid, graph = item[1], item[2]
                    label = "render"
                    for n in graph.values():
                        p = n.get("inputs", {}).get("filename_prefix")
                        if isinstance(p, str) and p:
                            label = p.rsplit("/", 1)[-1]
                            break
                    ids[pid] = {"nodes": len(graph), "label": label}
                with self.lock:
                    self.queue = len(q.get("queue_pending", []))
                    gone = {p: i for p, i in self.running.items() if p not in ids}
                    for p in gone:
                        del self.running[p]
                    for p, i in ids.items():
                        if p not in self.running:
                            self.running[p] = dict(i, started=now)
                    if not self.running:
                        self.progress, self.step = None, ""
                for p, i in gone.items():
                    self.finish(p, i)
                self.write(force=bool(gone))
                time.sleep(2)
            except Exception:
                with self.lock:
                    self.running.clear()
                self.write(force=True)
                time.sleep(10)

    # ------------------------------------------------------------ websocket (progress)
    def ws(self):
        while True:
            try:
                s = socket.create_connection((HOST, PORT), timeout=5)
                key = base64.b64encode(os.urandom(16)).decode()
                s.sendall(("GET /ws?clientId=futist-watch HTTP/1.1\r\nHost: %s:%d\r\nUpgrade: websocket\r\n"
                           "Connection: Upgrade\r\nSec-WebSocket-Key: %s\r\nSec-WebSocket-Version: 13\r\n\r\n"
                           % (HOST, PORT, key)).encode())
                s.settimeout(None)
                f = s.makefile("rb")
                line = f.readline()
                if b"101" not in line:
                    raise IOError("no websocket upgrade")
                while f.readline() not in (b"\r\n", b""):
                    pass
                while True:
                    h = f.read(2)
                    if len(h) < 2:
                        raise IOError("closed")
                    op, n = h[0] & 15, h[1] & 127
                    if n == 126:
                        n = struct.unpack(">H", f.read(2))[0]
                    elif n == 127:
                        n = struct.unpack(">Q", f.read(8))[0]
                    data = f.read(n)
                    if op == 8:
                        raise IOError("closed")
                    if op == 1:
                        self.message(json.loads(data))
            except Exception:
                time.sleep(10)

    def message(self, m):
        if m.get("type") != "progress_state":
            return
        d = m.get("data", {})
        nodes = d.get("nodes", {}).values()
        with self.lock:
            info = self.running.get(d.get("prompt_id"))
            total = (info or {}).get("nodes") or len(nodes) or 1
            done = sum(1 for n in nodes if n.get("state") == "finished")
            step = None
            for n in nodes:
                if n.get("state") == "running" and (n.get("max") or 0) > 1:
                    step = n
            if step:
                self.progress = step["value"] / step["max"]
                self.step = "%d/%d" % (step["value"], step["max"])
            else:
                self.progress = min(1.0, done / total)
                self.step = "node %d/%d" % (done, total)
        self.write()


def main():
    w = Watch()
    threading.Thread(target=w.ws, daemon=True).start()
    w.poll()


if __name__ == "__main__":
    main()

#!/usr/bin/env python3
"""Futist Bluetooth pairing agent.

BlueZ asks one "default agent" to confirm pairings, show PINs and authorize devices (a game
controller plugged in by cable, a phone pairing with a passkey). Noctalia registers its own agent and
opens its own Bluetooth panel for that; this one takes over as the default so the questions show on
Futist's BLUETOOTH page instead.

  request  -> $XDG_RUNTIME_DIR/futist-bt-request.json, then `qs -c futist-bar ipc call bluetooth ask`
  answer   <- one line in the FIFO $XDG_RUNTIME_DIR/futist-bt-answer:  "<id> yes" | "<id> no" | "<id> pin <digits>"

Noctalia asks to be the default agent again when it starts, so this re-asks every 20 s.
"""
import itertools
import json
import os
import stat
import subprocess

import gi

gi.require_version("Gio", "2.0")
from gi.repository import Gio, GLib  # noqa: E402

RUN = os.environ.get("XDG_RUNTIME_DIR", f"/run/user/{os.getuid()}")
REQ = os.path.join(RUN, "futist-bt-request.json")
FIFO = os.path.join(RUN, "futist-bt-answer")
PATH = "/dev/futist/BtAgent"
CAPABILITY = "KeyboardDisplay"

XML = """
<node><interface name="org.bluez.Agent1">
  <method name="Release"/>
  <method name="RequestPinCode"><arg type="o" direction="in"/><arg type="s" direction="out"/></method>
  <method name="DisplayPinCode"><arg type="o" direction="in"/><arg type="s" direction="in"/></method>
  <method name="RequestPasskey"><arg type="o" direction="in"/><arg type="u" direction="out"/></method>
  <method name="DisplayPasskey"><arg type="o" direction="in"/><arg type="u" direction="in"/><arg type="q" direction="in"/></method>
  <method name="RequestConfirmation"><arg type="o" direction="in"/><arg type="u" direction="in"/></method>
  <method name="RequestAuthorization"><arg type="o" direction="in"/></method>
  <method name="AuthorizeService"><arg type="o" direction="in"/><arg type="s" direction="in"/></method>
  <method name="Cancel"/>
</interface></node>
"""

bus = Gio.bus_get_sync(Gio.BusType.SYSTEM)
ids = itertools.count(1)
pending = {}          # id -> (invocation, kind)
registered = False


def log(*a):
    print(*a, flush=True)


def device_info(path):
    try:
        v = bus.call_sync("org.bluez", path, "org.freedesktop.DBus.Properties", "GetAll",
                          GLib.Variant("(s)", ("org.bluez.Device1",)), GLib.VariantType("(a{sv})"),
                          Gio.DBusCallFlags.NONE, 2000, None).unpack()[0]
        return v.get("Alias") or v.get("Name") or v.get("Address", "?"), v.get("Address", ""), v.get("Icon", "")
    except GLib.Error:
        return "?", "", ""


def ask_bar(action):
    subprocess.Popen(["qs", "-c", "futist-bar", "ipc", "call", "bluetooth", action],
                     stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)


def publish(req):
    tmp = REQ + ".tmp"
    with open(tmp, "w") as f:
        json.dump(req, f)
    os.replace(tmp, REQ)
    ask_bar("ask")


def clear(rid=None):
    try:
        with open(REQ) as f:
            cur = json.load(f)
    except (OSError, ValueError):
        cur = None
    if cur and (rid is None or cur.get("id") == rid):
        try:
            os.remove(REQ)
        except OSError:
            pass
        ask_bar("cancel")


def on_call(conn, sender, path, iface, method, params, inv):
    args = params.unpack()
    if method in ("Release",):
        inv.return_value(None)
        return
    if method == "Cancel":
        for rid, (i, _) in list(pending.items()):
            i.return_dbus_error("org.bluez.Error.Canceled", "canceled")
            pending.pop(rid)
        clear()
        inv.return_value(None)
        return
    name, addr, icon = device_info(args[0])
    rid = next(ids)
    req = {"id": rid, "kind": method, "device": args[0], "name": name, "address": addr, "icon": icon}
    if method in ("DisplayPinCode", "DisplayPasskey"):
        req["code"] = args[1] if method == "DisplayPinCode" else "%06d" % args[1]
        publish(req)
        inv.return_value(None)       # nothing to answer: the bar just shows the code
        return
    if method == "RequestConfirmation":
        req["code"] = "%06d" % args[1]
    if method == "AuthorizeService":
        req["uuid"] = args[1]
    pending[rid] = (inv, method)
    publish(req)
    log("asked", method, name, addr)
    GLib.timeout_add_seconds(60, lambda: expire(rid))


def expire(rid):
    if rid in pending:
        inv, _ = pending.pop(rid)
        inv.return_dbus_error("org.bluez.Error.Canceled", "no answer")
        clear(rid)
    return False


def answer(line):
    parts = line.split()
    if len(parts) < 2 or not parts[0].isdigit():
        return
    rid = int(parts[0])
    if rid not in pending:
        return
    inv, kind = pending.pop(rid)
    clear(rid)
    if parts[1] in ("no", "reject"):
        inv.return_dbus_error("org.bluez.Error.Rejected", "rejected")
    elif kind == "RequestPinCode":
        inv.return_value(GLib.Variant("(s)", (parts[2] if len(parts) > 2 else "0000",)))
    elif kind == "RequestPasskey":
        inv.return_value(GLib.Variant("(u)", (int(parts[2]) if len(parts) > 2 and parts[2].isdigit() else 0,)))
    else:
        inv.return_value(None)
    log("answered", kind, parts[1])


def on_fifo(fd, cond):
    try:
        data = os.read(fd, 4096).decode(errors="replace")
    except BlockingIOError:
        return True
    for line in data.splitlines():
        answer(line.strip())
    return True


def manager(method, *args):
    sig = "(os)" if method == "RegisterAgent" else "(o)"
    bus.call_sync("org.bluez", "/org/bluez", "org.bluez.AgentManager1", method,
                  GLib.Variant(sig, args), None, Gio.DBusCallFlags.NONE, 3000, None)


def register():
    global registered
    try:
        if not registered:
            manager("RegisterAgent", PATH, CAPABILITY)
            registered = True
            log("registered")
        manager("RequestDefaultAgent", PATH)
    except GLib.Error as e:
        if "AlreadyExists" in e.message:
            registered = True
        else:
            log("register failed:", e.message)
            registered = False
    return True


def bluez_gone(*_):
    global registered
    registered = False


node = Gio.DBusNodeInfo.new_for_xml(XML)
bus.register_object(PATH, node.interfaces[0], on_call, None, None)
Gio.bus_watch_name_on_connection(bus, "org.bluez", Gio.BusNameWatcherFlags.NONE,
                                 lambda *a: register(), bluez_gone)
GLib.timeout_add_seconds(20, register)

if os.path.exists(FIFO) and not stat.S_ISFIFO(os.stat(FIFO).st_mode):
    os.remove(FIFO)
if not os.path.exists(FIFO):
    os.mkfifo(FIFO, 0o600)
fd = os.open(FIFO, os.O_RDWR | os.O_NONBLOCK)
GLib.io_add_watch(fd, GLib.IO_IN, on_fifo)
clear()
GLib.MainLoop().run()

pragma Singleton
import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import QtQuick

// Futist idle: logind's IdleHint after 30 s without input, screensaver after 10 min, monitor off after 30 min.
// Nothing here ever sleeps the PC, so apps' "keep computer awake" requests (Claude, Antigravity and other
// Electron apps hold a Wayland idle inhibitor for that) are deliberately ignored. Still honoured:
//   caffeine      Noctalia's logind idle block named "Caffeine"
//   game mode     $XDG_RUNTIME_DIR/futist-game
//   fullscreen    a fullscreen window that asks to stay awake (films, games)
//   video         "Playing video" holds apps register on the ScreenSaver D-Bus service (Noctalia's log)
// A hold restarts the countdown, like Noctalia did. Replaces Noctalia's screensaver / screen-off behaviors.
// Debug: qs -c futist-bar ipc call idle status
Singleton {
    id: root
    property int saverAfter: 600
    property int offAfter: 1800
    readonly property int base: 30            // the input monitor fires after this many idle seconds
    property int away: 0                      // seconds without input, not counting held time
    property string hold: ""                  // why the countdown is paused, "" = not held
    property bool saverOn: false
    property bool screenOff: false
    property bool idleHint: false            // away and not held; logind's IdleHint follows it

    function log(m) { console.info("[futist-idle] " + m) }

    // Tell logind too (loginctl show-session -p IdleHint), for programs that work while nobody is here.
    // One call at a time, so on and off can't arrive in the wrong order; repeated until logind has it.
    // Sent at start as well: a bar that restarted while away would otherwise leave the hint on.
    onIdleHintChanged: sendHint()
    Component.onCompleted: sendHint()
    function sendHint() {
        if (hintProc.running) return
        hintProc.sending = idleHint
        hintProc.running = true
    }
    Process {
        id: hintProc
        property bool sending: false
        property bool failed: false
        command: ["gdbus", "call", "--system", "--timeout", "5", "--dest", "org.freedesktop.login1",
                  "--object-path", "/org/freedesktop/login1/session/auto",
                  "--method", "org.freedesktop.login1.Session.SetIdleHint", sending ? "true" : "false"]
        onExited: code => {
            if (code !== 0 && !failed) root.log("logind did not take the idle hint (gdbus exit " + code + "), retrying")
            failed = code !== 0
            if (failed) hintRetry.restart()
            else if (sending !== root.idleHint) root.sendHint()
        }
    }
    Timer { id: hintRetry; interval: 5000; onTriggered: root.sendHint() }

    IdleMonitor {
        id: mon
        timeout: root.base
        respectInhibitors: false
        onIsIdleChanged: {
            if (isIdle) { root.away = root.base; holdProc.running = true }
            else root.wake()
        }
    }
    function wake() {
        if (screenOff) { Quickshell.execDetached(["hyprctl", "dispatch", 'hl.dsp.dpms({ action = "enable" })']); log("input: monitor on") }
        if (saverOn) { Quickshell.execDetached([Quickshell.env("HOME") + "/.local/bin/futist-screensaver", "stop"]); log("input: screensaver stop") }
        idleHint = false
        away = 0; saverOn = false; screenOff = false; hold = ""
    }

    // while away: every 5 s check for holds, then count
    Timer {
        interval: 5000; repeat: true
        running: mon.isIdle
        onTriggered: holdProc.running = true
    }
    Process {
        id: holdProc
        command: ["sh", "-c",
            "r=''; " +
            "systemd-inhibit --list --no-pager 2>/dev/null | grep -q 'idle *Caffeine' && r=\"$r caffeine\"; " +
            "[ -e \"$XDG_RUNTIME_DIR/futist-game\" ] && r=\"$r game\"; " +
            "hyprctl clients -j 2>/dev/null | python3 -c 'import json,sys; " +
                "sys.exit(0 if any(c.get(\"fullscreen\") and c.get(\"inhibitingIdle\") for c in json.load(sys.stdin)) else 1)' && r=\"$r fullscreen\"; " +
            // Video locks: replay Noctalia's log. A restart drops every lock, and an app that quits without
            // uninhibiting logs "cleared N inhibit(s)" with no locks= count, so the last locks= line alone goes stale.
            "n=$(tail -c 300000 \"$HOME/.cache/noctalia/noctalia.log\" 2>/dev/null | awk '" +
                "/\\[app\\] (shutdown|noctalia v)/ { n = 0 } " +
                "/screensaver (un)?inhibit from/ && match($0, /locks=[0-9]+/) { n = substr($0, RSTART + 6, RLENGTH - 6) + 0 } " +
                "/cleared [0-9]+ inhibit/ && match($0, /cleared [0-9]+/) { n -= substr($0, RSTART + 8, RLENGTH - 8); if (n < 0) n = 0 } " +
                "/screensaver inhibit released/ { n = 0 } " +
                "END { print n + 0 }'); " +
            "[ \"${n:-0}\" -gt 0 ] && r=\"$r video\"; " +
            "echo \"$r\""]
        stdout: StdioCollector {
            onStreamFinished: {
                if (!mon.isIdle) return
                const h = text.trim()
                if (h !== root.hold) root.log(h ? "held: " + h : "hold released, countdown restarts")
                if (h || root.hold) { root.idleHint = false; root.hold = h; root.away = root.base; return }
                root.idleHint = true
                root.away += 5
                if (!root.saverOn && root.away >= root.saverAfter) {
                    root.saverOn = true
                    root.log("away " + root.away + "s: screensaver")
                    Quickshell.execDetached([Quickshell.env("HOME") + "/.local/bin/futist-screensaver", "start"])
                }
                if (!root.screenOff && root.away >= root.offAfter) {
                    root.screenOff = true
                    root.log("away " + root.away + "s: monitor off")
                    Quickshell.execDetached(["hyprctl", "dispatch", 'hl.dsp.dpms({ action = "disable" })'])
                }
            }
        }
    }

    function status() {
        return "idle=" + mon.isIdle + " away=" + away + "s hold=" + (hold || "none") +
               " hint=" + idleHint + " saver=" + saverOn + " off=" + screenOff +
               " (saver at " + saverAfter + "s, off at " + offAfter + "s)"
    }
}

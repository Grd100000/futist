pragma Singleton
import Quickshell
import Quickshell.Io
import Quickshell.Services.Mpris
import Quickshell.Bluetooth
import Quickshell.Hyprland
import Quickshell.Services.Pipewire
import QtQuick

// Watches the system switches and the playing track, and tells the OSD when one changes
// (in place of Noctalia's own caffeine / wifi / bluetooth / night light / DND / power / media /
// lock-key / keyboard-layout / privacy OSDs,
// which are turned off in ~/.config/noctalia/config.toml [osd.kinds]).
//   toggled(label, value, options, lit): e.g. ("AWAKE", "ON", ["OFF", "ON"], -1); option `lit` is lit,
//                                     or with -1 the option the value starts with
//   track(title, sub, art):         the playing player moved to a new track
Singleton {
    id: root

    signal toggled(string label, string value, var options, int lit)
    signal track(string title, string sub, string art)

    // ---- polled switches (Noctalia / logind / power-profiles-daemon don't push changes to us)
    property var last: ({})               // key -> last value; the first reading only sets the baseline
    function report(k, v, game) {
        const before = last[k]
        last[k] = v
        if (before === undefined || before === v) return
        if (k === "caffeine") {
            if (game) return                  // game mode toggles caffeine itself and says so in a notification
            toggled("AWAKE", v === "on" ? "ON" : "OFF", ["OFF", "ON"], -1)
        } else if (k === "wifi") {
            toggled("WI-FI", v === "on" ? "ON" : "OFF", ["OFF", "ON"], -1)
        } else if (k === "night") {
            toggled("NIGHT LIGHT", v === "true" ? "ON" : "OFF", ["OFF", "ON"], -1)
        } else if (k === "profile") {
            const names = { "power-saver": "SAVER", "balanced": "BALANCED", "performance": "PERFORMANCE" }
            toggled("POWER PROFILE", names[v] || v.toUpperCase(), ["SAVER", "BAL", "PERF"], -1)
        }
    }
    Process {
        id: poll
        command: ["sh", "-c",
            "echo wifi $(noctalia msg wifi-status); echo night $(noctalia msg config-get nightlight.force); " +
            "echo profile $(powerprofilesctl get 2>/dev/null); " +
            "[ -e \"$XDG_RUNTIME_DIR/futist-game\" ] && echo game on || echo game off; " +
            "systemd-inhibit --list --no-pager 2>/dev/null | grep -q 'idle *Caffeine' && echo caffeine on || echo caffeine off"]
        property var seen: ({})
        stdout: SplitParser {
            onRead: line => {
                const i = line.indexOf(" "), k = line.slice(0, i), v = line.slice(i + 1).trim()
                if (!v) return
                poll.seen[k] = v
                if (k === "caffeine") {
                    const game = root.last.game !== undefined && root.last.game !== poll.seen.game
                    root.last.game = poll.seen.game
                    root.report(k, v, game)
                } else if (k !== "game") {
                    root.report(k, v, false)
                }
            }
        }
    }
    Timer { interval: 1500; repeat: true; running: true; triggeredOnStart: true; onTriggered: poll.running = true }

    // ---- privacy: who is recording the mic, the screen or the camera (Noctalia's privacy OSD is off)
    // mic    = audio capture streams, minus sink-monitor captures (visualizers: cava, Noctalia Spectrum)
    // screen = an xdg-desktop-portal-hyprland source exists (only while something is sharing); the
    //          app is the video stream reading from it
    // camera = processes holding /dev/video* open (apps use V4L2 directly), plus Pipewire video streams
    //          while nothing is screen sharing
    PwObjectTracker { objects: Pipewire.nodes.values }
    readonly property var quietApps: ["cava", "noctalia", "quickshell", "qs", "pipewire", "wireplumber"]
    function appName(n) {
        const p = n.properties || {}
        return p["application.name"] || p["application.process.binary"] || n.description || n.name || "?"
    }
    property var camProcs: []
    Process {
        id: camScan
        command: ["sh", "-c", "ls /dev/video* >/dev/null 2>&1 || exit 0; " +
            "for f in $(find /proc/[0-9]*/fd -maxdepth 1 -lname '/dev/video*' 2>/dev/null); do " +
            "p=${f#/proc/}; cat /proc/${p%%/*}/comm; done | sort -u"]
        stdout: StdioCollector { onStreamFinished: root.camProcs = text.split("\n").filter(c => c && !root.quietApps.includes(c)) }
    }
    function privacy() {
        const mic = [], vid = []
        let sharing = false
        for (const n of Pipewire.nodes.values) {
            const p = n.properties || {}
            if ((n.name || "").startsWith("xdph")) sharing = true
            if (!n.isStream) continue
            const who = appName(n)
            if (quietApps.includes(who.toLowerCase())) continue
            if (n.type === PwNodeType.AudioInStream && p["stream.capture.sink"] !== "true") mic.push(who)
            else if (p["media.class"] === "Stream/Input/Video") vid.push(who)
        }
        const uniq = a => a.filter((x, i) => a.indexOf(x) === i)
        privacyReport("mic", "MICROPHONE", uniq(mic))
        privacyReport("screen", "SCREEN SHARE", sharing ? uniq(vid.length ? vid : ["SCREEN"]) : [])
        privacyReport("camera", "CAMERA", uniq(root.camProcs.concat(sharing ? [] : vid)))
    }
    property var privLast: ({})
    property bool privReady: false
    function privacyReport(k, label, apps) {
        const before = privLast[k] || []
        privLast[k] = apps
        if (!privReady) return                                 // baseline
        const started = apps.filter(a => !before.includes(a))
        if (started.length) toggled(label, started[0].toUpperCase().slice(0, 18), ["OFF", "LIVE"], 1)
        else if (before.length && !apps.length) toggled(label, "OFF", ["OFF", "LIVE"], 0)
    }
    Timer { interval: 1500; repeat: true; running: true; onTriggered: { camScan.running = true; root.privacy() } }
    Timer { interval: 4000; running: true; onTriggered: root.privReady = true }   // Pipewire properties arrive late

    // ---- pushed switches
    Connections {
        target: Bluetooth.defaultAdapter
        function onEnabledChanged() {
            const on = Bluetooth.defaultAdapter.enabled
            root.toggled("BLUETOOTH", on ? "ON" : "OFF", ["OFF", "ON"], -1)
        }
    }
    Connections {
        target: Notifs
        function onDndChanged() { root.toggled("DO NOT DISTURB", Notifs.dnd ? "ON" : "OFF", ["OFF", "ON"], -1) }
    }

    // ---- lock keys and keyboard layout (main keyboard in `hyprctl devices`). Caps/Num Lock have no Hyprland
    // event: binds.lua passes the keys through (non_consuming) and calls `ipc call keys locks`; layout
    // changes come as Hyprland's `activelayout` event.
    property var kb: ({})
    function readKb(t) {
        let k
        try { k = JSON.parse(t).keyboards.find(x => x.main) } catch (e) { return }
        if (!k) return
        const prev = kb
        kb = { caps: k.capsLock, num: k.numLock, keymap: k.active_keymap, idx: k.active_layout_index,
               codes: k.layout.split(",").map(s => s.trim().toUpperCase()) }
        if (prev.caps === undefined) return            // first reading: baseline only
        if (prev.caps !== kb.caps) toggled("CAPS LOCK", kb.caps ? "ON" : "OFF", ["OFF", "ON"], -1)
        if (prev.num !== kb.num) toggled("NUM LOCK", kb.num ? "ON" : "OFF", ["OFF", "ON"], -1)
        if (prev.keymap !== kb.keymap) toggled("KEYBOARD LAYOUT", kb.keymap.toUpperCase(), kb.codes, kb.idx)
    }
    Process {
        id: kbq
        command: ["hyprctl", "devices", "-j"]
        stdout: StdioCollector { onStreamFinished: root.readKb(text) }
    }
    Timer { id: kbSoon; interval: 120; onTriggered: kbq.running = true }   // let Hyprland apply the key first
    Component.onCompleted: kbq.running = true
    IpcHandler {
        target: "keys"
        function locks(): void { kbSoon.restart() }
    }
    Connections {
        target: Hyprland
        function onRawEvent(ev) { if (ev.name === "activelayout") kbSoon.restart() }
    }

    // ---- track changes of the playing player (same choice as the control center's NOW PLAYING)
    readonly property var player: {
        const ps = Mpris.players.values.filter(p => p.trackTitle)
        return ps.find(p => p.isPlaying) || null
    }
    readonly property string trackKey: player ? player.trackTitle + "\u0001" + player.trackArtist : ""
    property string shownKey: ""
    property bool trackReady: false
    Timer { interval: 3000; running: true; onTriggered: { root.shownKey = root.trackKey; root.trackReady = true } }
    onTrackKeyChanged: if (trackReady) settle.restart()
    Timer {                                   // title, artist and art arrive one by one; wait for them
        id: settle
        interval: 400
        onTriggered: {
            const p = root.player
            if (!p || !root.trackKey || root.trackKey === root.shownKey) return
            root.shownKey = root.trackKey
            root.track(p.trackTitle, [p.trackArtist, p.identity].filter(s => s).join(" · "), p.trackArtUrl || "")
        }
    }
}

pragma Singleton
import Quickshell
import Quickshell.Io
import QtQuick

// Futist palette: the active Noctalia colour scheme, resolved by noctalia/futist/colors/resolve.py into
// ~/.local/state/futist/palette.json (both modes). Follows Noctalia's scheme and light/dark mode live.
Singleton {
    id: root

    property string mode: "dark"
    property var pal: ({})
    readonly property var c: (pal[mode] || {})

    readonly property color bg: c.surface || "#0e1014"
    readonly property color face: c.surface_container || "#15181d"
    readonly property color line: c.outline_variant || "#2c323c"
    readonly property color ink: c.on_surface || "#dde1e8"
    readonly property color ink2: c.on_surface_variant || "#8a93a3"
    readonly property color accent: c.primary || "#7088ff"
    readonly property color onAccent: c.on_primary || "#0a0f24"
    readonly property color hover: c.hover || "#1f242c"
    readonly property color error: c.error || "#e06a62"
    readonly property color select: c.select || "#26304a"   // selected fill
    readonly property color raised: c.raised || "#25272b"   // resting button block

    // ---- motion (one set of values for every Futist panel)
    // easing.type: Easing.BezierSpline; easing.bezierCurve: Theme.easeOut
    readonly property var easeOut: [0.23, 1, 0.32, 1, 1, 1]       // enter / exit
    readonly property var easeInOut: [0.77, 0, 0.175, 1, 1, 1]    // things moving on screen
    readonly property int fast: 120      // press feedback, colour changes
    readonly property int quick: 160     // exits, small reveals
    readonly property int base: 220      // panel / card entrances
    readonly property int panel: 260     // big on-screen moves (page slides, height changes)
    readonly property int stagger: 40    // between items entering one after another
    readonly property color warm: c.warm || "#d6b46a"
    readonly property string cond: "IBM Plex Sans Condensed"
    readonly property string mono: "IBM Plex Mono"
    readonly property string sans: "IBM Plex Sans"
    readonly property int height: 44

    function refresh() { modeProc.running = true }
    // the OSD under the bar shows a theme switch (futist-theme > ipc theme flash)
    signal flash(string name, string pos)

    FileView {
        path: Quickshell.env("HOME") + "/.local/state/futist/palette.json"
        watchChanges: true
        onFileChanged: reload()
        onLoaded: {
            try {
                const p = JSON.parse(text())
                root.pal = p
                if (p.mode === "light" || p.mode === "dark") root.mode = p.mode
            } catch (e) {}   // half-written file: keep the last palette
        }
    }

    Process {
        id: modeProc
        command: ["noctalia", "msg", "theme-mode-get"]
        stdout: StdioCollector {
            onStreamFinished: {
                const m = text.trim()
                if (m === "light" || m === "dark") root.mode = m
            }
        }
    }

    // on-theme.sh pings us over IPC on every switch; this poll is only a fallback
    Timer { interval: 15000; running: true; repeat: true; triggeredOnStart: true; onTriggered: root.refresh() }
}

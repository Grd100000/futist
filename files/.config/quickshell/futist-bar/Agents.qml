pragma Singleton
import Quickshell
import Quickshell.Io
import QtQuick

// AI agent status from ~/.config/noctalia/futist/signals (futist-signal / comfy-watch):
// Claude, Antigravity and ComfyUI as idle / working / waiting / done / error.
Singleton {
    id: root

    property var summary: ({})
    readonly property var claude: summary.claude || ({ state: "idle" })
    readonly property var agy: summary.agy || ({ state: "idle" })
    readonly property var comfy: summary.comfy || ({ state: "idle" })

    readonly property color claudeColor: "#e8825a"
    readonly property color agyColor: "#2fc4b2"
    readonly property color comfyColor: "#a970ff"
    readonly property color waitColor: "#f0a020"
    readonly property color doneColor: "#4cc38a"

    function colorFor(src, s) {
        if (s.state === "waiting") return waitColor
        if (s.state === "done") return doneColor
        if (s.state === "error") return Theme.error
        if (s.state === "working") return src === "claude" ? claudeColor : (src === "agy" ? agyColor : comfyColor)
        return Theme.line
    }

    function clear() { Quickshell.execDetached([Quickshell.env("HOME") + "/.local/bin/futist-signal", "clear"]) }

    FileView {
        id: file
        path: (Quickshell.env("XDG_RUNTIME_DIR") || "/run/user/1000") + "/futist-signals.json"
        watchChanges: true
        printErrors: false
        onFileChanged: reload()
        onLoaded: {
            try { root.summary = JSON.parse(text()).summary || ({}) } catch (e) {}
        }
    }
    // the writer replaces the file atomically, which can drop the watch: re-read regularly too
    Timer { interval: 1000; running: true; repeat: true; onTriggered: file.reload() }
}

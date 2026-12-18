pragma Singleton
import Quickshell
import Quickshell.Io
import QtQuick

// Futist settings (~/.config/futist/futist.toml), with detection filled in by `futist-conf json`.
// Re-read whenever the file changes, so the SETTINGS panel and hand edits show up live.
Singleton {
    id: root
    readonly property string home: Quickshell.env("HOME")
    readonly property string path: home + "/.config/futist/futist.toml"
    readonly property string cli: home + "/.local/bin/futist-conf"

    property bool loaded: false
    property var conf: ({ identity: {}, hardware: {}, apps: {}, features: {} })

    // shorthands used around the shell
    readonly property string name: conf.identity.name || ""
    readonly property string host: conf.identity.host || ""
    readonly property string who: (name ? name + " @ " : "") + host
    readonly property bool nvidia: conf.hardware.nvidia === true
    readonly property bool agents: conf.features.agents === true

    function set(key, value) {           // write one value, then apply it (services, Hyprland, renders)
        Quickshell.execDetached(["sh", "-c", '"$0" set "$1" "$2" && "$0" apply', cli, key, String(value)])
    }

    Process {
        id: reader
        command: [root.cli, "json"]
        stdout: StdioCollector {
            onStreamFinished: {
                try { root.conf = JSON.parse(text); root.loaded = true } catch (e) { console.warn("futist-conf:", e) }
            }
        }
    }
    // futist-conf replaces the file atomically, which can drop the watch: also re-read it every 3 s
    // (a plain file read) and only run futist-conf when the text changed
    property string lastText: ""
    FileView {
        id: file
        path: root.path
        watchChanges: true
        printErrors: false
        onFileChanged: reload()
        onLoaded: { if (text() !== root.lastText) { root.lastText = text(); reader.running = true } }
    }
    Timer { interval: 3000; running: true; repeat: true; onTriggered: file.reload() }
    Component.onCompleted: reader.running = true
}

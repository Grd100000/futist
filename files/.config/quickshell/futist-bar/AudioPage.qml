import Quickshell
import Quickshell.Services.Pipewire
import QtQuick

// Control center page: pick the output and input device, and set per-app volumes.
Column {
    id: page
    property bool active: false
    property int w: 470
    width: w
    spacing: 6

    // node.type flags work before a node is tracked (node.properties only fill in once tracked)
    function hidden(n) { return /easyeffects|ee_s[io]e/i.test(n.name || "") }
    readonly property var all: Pipewire.nodes.values
    readonly property var sinks: all.filter(n => n.type === PwNodeType.AudioSink && !hidden(n))
    readonly property var sources: all.filter(n => n.type === PwNodeType.AudioSource && !hidden(n))
    readonly property var apps: all.filter(n => n.type === PwNodeType.AudioOutStream)
    PwObjectTracker { objects: page.sinks.concat(page.sources).concat(page.apps) }

    function label(n) { return n.nickname || n.description || n.name || "?" }
    function appName(n) {
        const p = n.properties || {}
        return p["application.name"] || n.description || n.name || "?"
    }
    // what the stream is playing (tab / track title) when the app says so
    function appDetail(n) {
        const p = n.properties || {}, a = appName(n), m = p["media.name"] || ""
        return m && m !== a && !/^(playback|audio stream|output)$/i.test(m) ? a + "  ·  " + m : a
    }

    component Head: Item {
        property string text: ""
        width: page.w; height: 30
        Row {
            x: 24; spacing: 8; anchors.bottom: parent.bottom; anchors.bottomMargin: 6
            Slant { width: 10; height: 10; lean: 3; fill: Theme.warm; anchors.verticalCenter: parent.verticalCenter }
            Text { text: parent.parent.text; color: Theme.ink2; font { family: Theme.mono; pixelSize: 10; bold: true; letterSpacing: 2.2 } }
        }
    }
    component Pick: HudRow {
        id: pk
        required property var modelData
        property bool isDefault: false
        signal pick()
        x: 10; width: page.w - 20
        title: page.label(modelData)
        sub: modelData.description && modelData.description !== title ? modelData.description : ""
        tag: isDefault ? "ACTIVE" : ""
        tag2: modelData.audio ? Math.round(modelData.audio.volume * 100) + "%" + (modelData.audio.muted ? " MUTE" : "") : ""
        current: isDefault
        Item {
            width: 32; height: 32
            Slant { anchors.centerIn: parent; width: 22; height: 22; lean: 6
                    fill: pk.isDefault ? Theme.accent : "transparent"; stroke: pk.isDefault ? "transparent" : Theme.line; strokeWidth: 1 }
        }
        onClicked: pick()
    }

    Head { text: "OUTPUT" }
    Repeater {
        model: ScriptModel { values: page.sinks }
        Pick { isDefault: Pipewire.defaultAudioSink === modelData; onPick: Pipewire.preferredDefaultAudioSink = modelData }
    }
    Head { text: "INPUT" }
    Repeater {
        model: ScriptModel { values: page.sources }
        Pick { isDefault: Pipewire.defaultAudioSource === modelData; onPick: Pipewire.preferredDefaultAudioSource = modelData }
    }
    Text { visible: page.sources.length === 0; x: 24; text: "NO INPUTS"; color: Theme.ink2; font { family: Theme.mono; pixelSize: 11; letterSpacing: 3 } }

    Head { text: "APPS  //  " + page.apps.length }
    Repeater {
        model: ScriptModel { values: page.apps }
        Level {
            required property var modelData
            x: 24; width: page.w - 48
            node: modelData
            label: page.appName(modelData).replace(/[^A-Za-z0-9]/g, "").slice(0, 4).toUpperCase() || "APP"
            detail: page.appDetail(modelData)
            cellsN: 16
        }
    }
    Text { visible: page.apps.length === 0; x: 24; text: "NOTHING PLAYING"; color: Theme.ink2; font { family: Theme.mono; pixelSize: 11; letterSpacing: 3 } }
}

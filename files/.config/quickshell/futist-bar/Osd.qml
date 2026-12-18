import Quickshell
import Quickshell.Wayland
import Quickshell.Services.Pipewire
import QtQuick

// Futist on-screen display under the bar: volume, microphone, theme switches, system switches (AWAKE,
// WI-FI, BLUETOOTH, NIGHT LIGHT, DND, POWER PROFILE, CAPS / NUM LOCK, KEYBOARD LAYOUT; from Toggles) and the track that starts playing.
// Replaces Noctalia's OSDs for those (turned off in ~/.config/noctalia/config.toml [osd.kinds]).
PanelWindow {
    id: osd

    required property var modelData
    screen: modelData

    anchors.top: true
    margins.top: 10
    exclusiveZone: 0
    implicitWidth: 380
    implicitHeight: 62
    color: "transparent"
    WlrLayershell.namespace: "futist-osd"
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.keyboardFocus: WlrKeyboardFocus.None
    mask: Region {}                       // click-through
    visible: shown || fade.running

    readonly property var sink: Pipewire.defaultAudioSink
    readonly property var source: Pipewire.defaultAudioSource
    PwObjectTracker { objects: [osd.sink, osd.source] }

    property bool shown: false
    property bool ready: false            // ignore the values reported at start-up
    property string kind: "VOLUME"
    property real level: 0
    property bool muted: false
    property string themeName: ""
    property string themePos: ""
    property string stateLabel: ""        // STATE card: a switch and its new value
    property string stateValue: ""
    property var stateOptions: []
    property int stateLit: -1             // index of the lit option; -1 = the one the value starts with
    property string trackTitle: ""        // TRACK card: what just started playing
    property string trackSub: ""
    property string trackArt: ""

    function show(k) {
        if (!ready) return
        kind = k
        if (k === "THEME" || k === "TRACK") {
            muted = false
        } else if (k === "STATE") {
            muted = stateValue === "OFF"
        } else if (k === "VOLUME") {
            level = sink && sink.audio ? sink.audio.volume : 0
            muted = sink && sink.audio ? sink.audio.muted : false
        } else {
            level = source && source.audio ? source.audio.volume : 0
            muted = source && source.audio ? source.audio.muted : false
        }
        shown = true
        hide.interval = k === "TRACK" ? 3200 : 1400
        hide.restart()
    }

    Timer { interval: 2500; running: true; onTriggered: osd.ready = true }
    Timer { id: hide; interval: 1400; onTriggered: osd.shown = false }

    Connections {
        target: Theme
        function onFlash(name, pos) { osd.themeName = name; osd.themePos = pos; osd.show("THEME") }
    }
    Connections {
        target: Toggles
        function onToggled(label, value, options, lit) {
            osd.stateLabel = label; osd.stateValue = value; osd.stateOptions = options; osd.stateLit = lit
            osd.show("STATE")
        }
        function onTrack(title, sub, art) {
            osd.trackTitle = title; osd.trackSub = sub; osd.trackArt = art; osd.show("TRACK")
        }
    }
    Connections {
        target: osd.sink ? osd.sink.audio : null
        function onVolumeChanged() { osd.show("VOLUME") }
        function onMutedChanged() { osd.show("VOLUME") }
    }
    Connections {
        target: osd.source ? osd.source.audio : null
        function onMutedChanged() { osd.show("MIC") }
    }

    Rectangle {
        id: card
        anchors.fill: parent
        color: Theme.face
        border.width: 1
        border.color: Theme.line
        opacity: osd.shown ? 1 : 0
        Behavior on opacity { NumberAnimation { id: fade; duration: Theme.quick; easing.type: Easing.BezierSpline; easing.bezierCurve: Theme.easeOut } }

        Rectangle { width: 6; height: parent.height; color: osd.muted ? Theme.ink2 : Theme.accent }

        Column {
            visible: osd.kind !== "TRACK"
            x: 22
            anchors.verticalCenter: parent.verticalCenter
            spacing: 3
            Text {
                text: osd.kind === "THEME" ? "THEME" + (osd.themePos ? " · " + osd.themePos : "")
                    : osd.kind === "STATE" ? osd.stateLabel
                    : osd.kind === "MIC" ? "MICROPHONE" : "VOLUME · " + (osd.sink ? (osd.sink.description || osd.sink.name || "").toUpperCase().slice(0, 22) : "")
                color: Theme.ink2
                font { family: Theme.mono; pixelSize: 9; letterSpacing: 1.3 }
            }
            Text {
                text: osd.kind === "THEME" ? osd.themeName.replace(/^Futist-?/, "").toUpperCase() || "FUTIST"
                    : osd.kind === "STATE" ? osd.stateValue
                    : osd.kind === "MIC" ? (osd.muted ? "MUTED" : "LIVE")
                                         : (osd.muted ? "MUTE" : Math.round(osd.level * 100) + "%")
                color: osd.muted ? Theme.ink2 : Theme.ink
                font { family: Theme.mono; pixelSize: 20; bold: true }
            }
        }

        // 20 square cells, 5 % each; lit up to the current level
        Row {
            visible: osd.kind === "VOLUME"
            anchors.right: parent.right
            anchors.rightMargin: 18
            anchors.verticalCenter: parent.verticalCenter
            anchors.verticalCenterOffset: 6
            spacing: 3
            Repeater {
                model: 20
                Rectangle {
                    required property int index
                    readonly property bool on: !osd.muted && osd.level * 20 > index + 0.01
                    width: 8; height: 8
                    color: on ? Theme.accent : "transparent"
                    border.width: on ? 0 : 1
                    border.color: Theme.line
                }
            }
        }
        // theme switch: the card meter from the THEMES panel, in the live colours (they arrive a moment later)
        Row {
            visible: osd.kind === "THEME"
            anchors.right: parent.right
            anchors.rightMargin: 18
            anchors.verticalCenter: parent.verticalCenter
            anchors.verticalCenterOffset: 6
            spacing: 3
            Repeater {
                model: 14
                Slant {
                    required property int index
                    width: 9; height: 8; lean: 2
                    fill: index < 9 ? Theme.accent : (index < 11 ? Theme.warm : Theme.line)
                    Behavior on fill { ColorAnimation { duration: Theme.base } }
                }
            }
        }
        // switch: one slanted cell per option, the current one lit
        Row {
            visible: osd.kind === "STATE"
            anchors.right: parent.right
            anchors.rightMargin: 18
            anchors.verticalCenter: parent.verticalCenter
            spacing: 4
            Repeater {
                model: osd.stateOptions
                Item {
                    id: opt
                    required property string modelData
                    required property int index
                    readonly property bool cur: osd.stateLit >= 0 ? index === osd.stateLit
                                                                  : osd.stateValue.startsWith(modelData)   // "BAL" lights for BALANCED
                    width: Math.max(36, lbl.implicitWidth + 16); height: 20
                    Slant { anchors.fill: parent; lean: 5; fill: opt.cur ? (osd.muted ? Theme.ink2 : Theme.accent) : "transparent"
                            stroke: opt.cur ? "transparent" : Theme.line; strokeWidth: 1 }
                    Text { id: lbl; anchors.centerIn: parent; text: opt.modelData
                           color: opt.cur ? Theme.onAccent : Theme.ink2
                           font { family: Theme.mono; pixelSize: 9; bold: opt.cur; letterSpacing: 1 } }
                }
            }
        }

        // track: cover, NOW PLAYING · player, title, artist
        Item {
            visible: osd.kind === "TRACK"
            anchors.fill: parent
            Rectangle {
                id: artBox
                x: 18; anchors.verticalCenter: parent.verticalCenter
                width: 44; height: 44; color: Theme.bg; border.width: 1; border.color: Theme.line
                Image { anchors.fill: parent; anchors.margins: 1; source: osd.trackArt; fillMode: Image.PreserveAspectCrop
                        asynchronous: true; sourceSize.width: 88; sourceSize.height: 88 }
                Text { anchors.centerIn: parent; visible: !osd.trackArt; text: "♪"; color: Theme.ink2
                       font { family: Theme.mono; pixelSize: 20 } }
            }
            Column {
                anchors { left: artBox.right; leftMargin: 12; right: parent.right; rightMargin: 18; verticalCenter: parent.verticalCenter }
                spacing: 2
                Text { text: "NOW PLAYING"; color: Theme.accent
                       font { family: Theme.mono; pixelSize: 9; bold: true; letterSpacing: 1.3 } }
                Text { width: parent.width; text: osd.trackTitle; elide: Text.ElideRight; color: Theme.ink
                       font { family: Theme.mono; pixelSize: 15; bold: true } }
                Text { width: parent.width; text: osd.trackSub.toUpperCase(); elide: Text.ElideRight; color: Theme.ink2
                       font { family: Theme.mono; pixelSize: 9; letterSpacing: 1.2 } }
            }
        }

        Rectangle {
            visible: osd.kind === "VOLUME" && !osd.muted && osd.level > 1.0
            anchors.right: parent.right; anchors.rightMargin: 18
            anchors.top: parent.top; anchors.topMargin: 12
            width: over.implicitWidth + 8; height: 14
            color: Theme.warm
            Text { id: over; anchors.centerIn: parent; text: "BOOST"; color: Theme.onAccent
                   font { family: Theme.mono; pixelSize: 9; bold: true; letterSpacing: 1 } }
        }
    }
}

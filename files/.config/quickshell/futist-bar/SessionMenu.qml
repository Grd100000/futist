import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import QtQuick

// Futist session menu: full-screen overlay, six slanted tiles slide up one after another.
// Arrows / hotkeys pick, Enter runs. Lock and sleep run at once; logout, reboot, firmware and
// shutdown arm a 3-second countdown (Enter again = now, Esc = cancel).
// Open/close: qs -c futist-bar ipc call session toggle   (SUPER+ALT+C, bar power button)
PanelWindow {
    id: win
    screen: Panels.screen
    anchors { top: true; bottom: true; left: true; right: true }
    exclusiveZone: -1
    color: "transparent"
    WlrLayershell.namespace: "futist-session"
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.keyboardFocus: shown ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None
    visible: shown || fade.running

    readonly property bool shown: Panels.open === "session"
    property var lockScreen                 // Lock.qml (set in shell.qml)
    readonly property var actions: [
        { id: "lock",        label: "LOCK",     key: "L", hint: "SEAL SESSION",     arm: false },
        { id: "lock-and-suspend", label: "SLEEP", key: "S", hint: "LOCK + SUSPEND", arm: false },
        { id: "logout",      label: "LOGOUT",   key: "O", hint: "END HYPRLAND",     arm: true },
        { id: "reboot",      label: "REBOOT",   key: "R", hint: "COLD RESTART",     arm: true },
        { id: "reboot-uefi", label: "FIRMWARE", key: "F", hint: "REBOOT TO UEFI",   arm: true },
        { id: "shutdown",    label: "SHUTDOWN", key: "P", hint: "POWER OFF",        arm: true, danger: true }
    ]
    property int sel: 0
    property int armed: -1
    property int count: 3
    property string uptime: ""

    function run(i) {
        Panels.close()
        const id = actions[i].id
        if (id === "lock") lockScreen.lock()                       // Futist lock (Lock.qml, id in shell.qml)
        else if (id === "lock-and-suspend") lockScreen.lockAndSuspend()
        else Quickshell.execDetached(["noctalia", "msg", "session", id])
    }
    function activate(i) {
        if (armed === i) { countdown.stop(); run(i); return }
        sel = i
        if (!actions[i].arm) { run(i); return }
        armed = i; count = 3; countdown.restart(); glitch.burst(4)
    }
    function cancel() { if (armed >= 0) { armed = -1; countdown.stop() } else Panels.close() }
    Timer {
        id: countdown
        interval: 1000; repeat: true
        onTriggered: { win.count--; if (win.count <= 0) { stop(); const i = win.armed; win.armed = -1; win.run(i) } else glitch.burst(2) }
    }
    onShownChanged: {
        if (shown) {
            armed = -1; sel = 0; countdown.stop()
            keys.forceActiveFocus(); glitch.burst(8)
            up.running = true
        } else countdown.stop()
    }
    // uptime for the header
    Process {
        id: up
        command: ["sh", "-c", "uptime -p | sed 's/^up //'"]
        stdout: StdioCollector { onStreamFinished: win.uptime = text.trim().toUpperCase() }
    }

    Rectangle {
        id: scrim
        anchors.fill: parent
        color: "#000000"
        opacity: win.shown ? 0.86 : 0
        Behavior on opacity { NumberAnimation { id: fade; duration: win.shown ? Theme.base : Theme.quick; easing.type: Easing.BezierSpline; easing.bezierCurve: Theme.easeOut } }
        MouseArea { anchors.fill: parent; onClicked: win.cancel() }
    }
    // scanlines
    Column {
        anchors.fill: parent; opacity: win.shown ? 0.12 : 0; clip: true
        Repeater { model: Math.ceil(win.height / 4); Rectangle { width: win.width; height: 1; color: "#000000" } }
        spacing: 3
    }

    Item {
        id: keys
        focus: true
        Keys.onPressed: ev => {
            const k = ev.key
            if (k === Qt.Key_Escape) win.cancel()
            else if (k === Qt.Key_Left || k === Qt.Key_Backtab || k === Qt.Key_H) { win.armed = -1; countdown.stop(); win.sel = (win.sel + win.actions.length - 1) % win.actions.length }
            else if (k === Qt.Key_Right || k === Qt.Key_Tab || k === Qt.Key_J) { win.armed = -1; countdown.stop(); win.sel = (win.sel + 1) % win.actions.length }
            else if (k === Qt.Key_Return || k === Qt.Key_Enter || k === Qt.Key_Space) win.activate(win.sel)
            else {
                const i = win.actions.findIndex(a => a.key === ev.text.toUpperCase())
                if (i >= 0) win.activate(i); else return
            }
            ev.accepted = true
        }
    }

    Item {
        id: stage
        anchors.centerIn: parent
        width: row.width; height: 470
        transform: Translate { x: glitch.jolt }

        // title strip
        Item {
            id: head
            width: parent.width; height: 86
            property real enter: win.shown ? 1 : 0
            Behavior on enter { NumberAnimation { duration: win.shown ? Theme.panel : Theme.quick; easing.type: Easing.BezierSpline; easing.bezierCurve: Theme.easeOut } }
            opacity: enter
            transform: Translate { x: (1 - head.enter) * -140 }
            Slant { width: 560; height: 86; lean: 22; fill: Theme.accent }
            Item {
                x: 36; y: 4
                width: st.implicitWidth; height: st.implicitHeight
                Text { x: -5; text: st.text; font: st.font; color: "#ff4060"; opacity: glitch.steps > 0 ? 0.8 : 0 }
                Text { x: 5; text: st.text; font: st.font; color: "#38f0ff"; opacity: glitch.steps > 0 ? 0.8 : 0 }
                Text { id: st; text: "SESSION"; color: Theme.bg; font { family: Theme.cond; pixelSize: 64; bold: true; italic: true } }
            }
            Column {
                x: 330; anchors.verticalCenter: parent.verticalCenter; spacing: 4
                Text { text: FutistConf.who; color: Theme.bg; font { family: Theme.mono; pixelSize: 12; bold: true; letterSpacing: 3 } }
                Text { text: "UP " + win.uptime; color: Theme.bg; opacity: 0.75; font { family: Theme.mono; pixelSize: 10; letterSpacing: 2 } }
            }
        }

        Row {
            id: row
            y: 120
            spacing: 14
            Repeater {
                model: win.actions
                Item {
                    id: tile
                    required property var modelData
                    required property int index
                    readonly property bool cur: win.sel === index
                    readonly property bool isArmed: win.armed === index
                    readonly property color hot: modelData.danger ? Theme.error : Theme.accent
                    width: 190; height: 300
                    property real enter: 0
                    opacity: enter
                    transform: Translate { y: (1 - tile.enter) * 120 }
                    Connections {
                        target: win
                        function onShownChanged() { if (win.shown) { tile.enter = 0; ent.restart() } else { ent.stop(); leave.restart() } }
                    }
                    NumberAnimation { id: leave; target: tile; property: "enter"; to: 0; duration: Theme.quick; easing.type: Easing.BezierSpline; easing.bezierCurve: Theme.easeOut }
                    scale: tileMa.pressed ? 0.96 : 1
                    Behavior on scale { NumberAnimation { duration: Theme.fast; easing.type: Easing.BezierSpline; easing.bezierCurve: Theme.easeOut } }
                    SequentialAnimation {
                        id: ent
                        PauseAnimation { duration: 60 + tile.index * Theme.stagger }
                        // rare screen: the tiles may keep a small overshoot
                        NumberAnimation { target: tile; property: "enter"; to: 1; duration: Theme.panel; easing.type: Easing.OutBack; easing.overshoot: 1.0 }
                    }

                    Slant {
                        anchors.fill: parent; lean: 40
                        fill: tile.isArmed ? tile.hot : (tile.cur ? Theme.face : Theme.bg)
                        stroke: tile.cur ? tile.hot : Theme.line; strokeWidth: tile.cur ? 2 : 1
                    }
                    // charging fill while armed
                    Item {
                        visible: tile.isArmed
                        width: parent.width; height: parent.height * (1 - (win.count - 1) / 3)
                        anchors.bottom: parent.bottom; clip: true
                        Behavior on height { NumberAnimation { duration: 900 } }
                        Slant { width: tile.width; height: tile.height; y: -(tile.height - parent.height); lean: 40; fill: Theme.ink; opacity: 0.18 }
                    }
                    Text {
                        x: 52; y: 22
                        text: "0" + (tile.index + 1)
                        color: tile.isArmed ? Theme.onAccent : (tile.cur ? tile.hot : Theme.ink2)
                        font { family: Theme.cond; pixelSize: 28; bold: true; italic: true }
                    }
                    Text {
                        anchors.horizontalCenter: parent.horizontalCenter; y: 112
                        text: tile.isArmed ? win.count : tile.modelData.label
                        color: tile.isArmed ? Theme.onAccent : (tile.cur ? Theme.ink : Theme.ink2)
                        font { family: Theme.cond; pixelSize: tile.isArmed ? 86 : 32; bold: true; italic: true }
                    }
                    Text {
                        x: 18; y: 236
                        text: tile.isArmed ? "ENTER = NOW · ESC = ABORT" : tile.modelData.hint
                        color: tile.isArmed ? Theme.onAccent : Theme.ink2
                        font { family: Theme.mono; pixelSize: 9; bold: true; letterSpacing: 1.2 }
                    }
                    Item {
                        x: 18; y: 258; width: 24; height: 20
                        Rectangle { anchors.fill: parent; color: "transparent"; border.width: 1; border.color: tile.isArmed ? Theme.onAccent : (tile.cur ? tile.hot : Theme.line) }
                        Text { anchors.centerIn: parent; text: tile.modelData.key; color: tile.isArmed ? Theme.onAccent : (tile.cur ? tile.hot : Theme.ink2)
                               font { family: Theme.mono; pixelSize: 11; bold: true } }
                    }
                    MouseArea {
                        id: tileMa
                        anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                        onEntered: if (win.armed < 0) win.sel = tile.index
                        onClicked: win.activate(tile.index)
                    }
                }
            }
        }
        Text {
            y: 440
            text: "←→ SELECT    ⏎ EXECUTE    L S O R F P    ESC CLOSE"
            color: Theme.ink2; opacity: win.shown ? 0.8 : 0
            font { family: Theme.mono; pixelSize: 11; letterSpacing: 2 }
        }
    }
    Glitch { id: glitch }
}

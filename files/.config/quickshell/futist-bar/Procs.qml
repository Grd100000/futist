import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import QtQuick

// PROCS: running processes ranked by one resource. Opens from the bar's CPU, RAM, GPU and VRAM cells
// (Panels.toggle("procs", "cpu"|"ram"|"gpu"|"vram")), under the cell that was clicked.
// Data: ~/.local/bin/futist-procs (a line every 1.5 s, only while this panel is open).
// Tab / the tabs switch resource, G groups processes by program (Firefox's tabs under firefox),
// click or Enter opens a row's actions (END = SIGTERM, KILL = SIGKILL; your own processes only).
PanelWindow {
    id: win
    screen: Panels.screen
    anchors { top: true; bottom: true; left: true; right: true }
    exclusiveZone: -1
    color: "transparent"
    WlrLayershell.namespace: "futist-procs"
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.keyboardFocus: shown ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None
    visible: shown || closeAnim.running

    readonly property bool shown: Panels.open === "procs"
    readonly property var kinds: FutistConf.nvidia ? ["cpu", "ram", "gpu", "vram"] : ["cpu", "ram"]   // GPU tabs need NVIDIA
    readonly property var kindLabel: ({ cpu: "CPU", ram: "RAM", gpu: "GPU", vram: "VRAM" })
    readonly property string kind: kinds.includes(Panels.page) ? Panels.page : "cpu"
    readonly property int panelW: 700
    readonly property int rowH: 42
    readonly property int maxRows: 14

    property bool grouped: true
    property var sample: null                 // last line from futist-procs
    property string openKey: ""               // row whose actions are showing
    property string selKey: ""                // keyboard selection, follows the process when rows move
    property int sel: 0

    // ---------------------------------------------------------------- data
    Process {
        id: sampler
        running: win.shown
        command: [Quickshell.env("HOME") + "/.local/bin/futist-procs"]
        stdout: SplitParser { onRead: line => { try { win.sample = JSON.parse(line) } catch (e) {} } }
    }
    function metric(p) {
        return kind === "cpu" ? p.cpu : kind === "ram" ? p.rss : kind === "gpu" ? p.gpu : p.vram
    }
    readonly property var rows: {
        if (!sample) return []
        let list = sample.procs.map(p => ({ key: "p" + p.pid, name: p.name, sub: "PID " + p.pid, pids: [p.pid],
                                            n: 1, mine: p.mine, user: p.user, v: metric(p), cmd: p.cmd }))
        if (grouped) {
            const g = {}
            for (const p of sample.procs) {
                const k = p.app + "|" + p.user
                const e = g[k] || (g[k] = { key: "g" + k, name: p.app, pids: [], n: 0, mine: p.mine, user: p.user, v: 0, cmd: p.cmd })
                e.pids.push(p.pid); e.n++; e.v += metric(p)
            }
            list = Object.values(g).map(e => Object.assign(e, { sub: e.n > 1 ? "×" + e.n + " PROCESSES" : "PID " + e.pids[0] }))
        }
        return list.filter(r => r.v > 0).sort((a, b) => b.v - a.v).slice(0, maxRows)
    }
    readonly property real topV: rows.length ? rows[0].v : 1
    readonly property real total: {
        if (!sample) return 0
        let t = 0
        for (const p of sample.procs) t += metric(p)
        return t
    }
    function fmt(v) {
        if (kind === "cpu" || kind === "gpu") return v.toFixed(v < 10 ? 1 : 0) + "%"
        const mib = kind === "ram" ? v / 1024 : v
        return mib >= 1024 ? (mib / 1024).toFixed(2) + " GB" : Math.round(mib) + " MB"
    }
    onRowsChanged: {
        const i = rows.findIndex(r => r.key === selKey)
        sel = i >= 0 ? i : Math.min(sel, Math.max(0, rows.length - 1))
        if (openKey && !rows.some(r => r.key === openKey)) openKey = ""
    }
    function select(i) { sel = Math.max(0, Math.min(rows.length - 1, i)); selKey = rows[sel] ? rows[sel].key : "" }
    function setKind(k) { Panels.page = k; openKey = ""; select(0) }
    function sendSignal(r, sig) {
        if (!r.mine) return
        Quickshell.execDetached(["kill", "-" + sig].concat(r.pids.map(String)))
        openKey = ""
    }

    onShownChanged: {
        if (shown) {
            sample = null; openKey = ""; sel = 0; selKey = ""
            keys.forceActiveFocus()
            closeAnim.stop()
            if (!panel.visibleNow) { panel.slideY = -16; panel.opacity = 0 }
            openAnim.restart()
            headGlitch.burst(3)
        } else {
            openAnim.stop()
            closeAnim.restart()
        }
    }

    // scrim: click outside closes
    Rectangle {
        anchors.fill: parent
        color: "#000000"
        opacity: win.shown ? 0.25 : 0
        Behavior on opacity { NumberAnimation { duration: Theme.quick } }
        MouseArea { anchors.fill: parent; onClicked: Panels.close() }
    }

    // ---------------------------------------------------------------- panel
    Item {
        id: panel
        width: win.panelW
        height: head.height + tabs.height + listBox.height + foot.height + 6
        y: Theme.height + 10
        x: Math.max(12, Math.min(Panels.anchorX - 40, win.width - width - 12))
        property real slideY: -16
        readonly property bool visibleNow: openAnim.running || closeAnim.running || opacity > 0
        opacity: 0
        transform: Translate { y: panel.slideY }
        ParallelAnimation {
            id: openAnim
            NumberAnimation { target: panel; property: "slideY"; to: 0; duration: Theme.base; easing.type: Easing.BezierSpline; easing.bezierCurve: Theme.easeOut }
            NumberAnimation { target: panel; property: "opacity"; to: 1; duration: Theme.quick; easing.type: Easing.BezierSpline; easing.bezierCurve: Theme.easeOut }
        }
        ParallelAnimation {
            id: closeAnim
            NumberAnimation { target: panel; property: "slideY"; to: -8; duration: Theme.fast; easing.type: Easing.BezierSpline; easing.bezierCurve: Theme.easeOut }
            NumberAnimation { target: panel; property: "opacity"; to: 0; duration: Theme.fast; easing.type: Easing.BezierSpline; easing.bezierCurve: Theme.easeOut }
        }
        MouseArea { anchors.fill: parent }   // clicks inside don't reach the scrim

        Item {
            id: keys
            focus: true
            Keys.onPressed: ev => {
                const k = ev.key
                if (k === Qt.Key_Escape) { if (win.openKey) win.openKey = ""; else Panels.close() }
                else if (k === Qt.Key_Tab || k === Qt.Key_Backtab) {
                    const d = (k === Qt.Key_Backtab || (ev.modifiers & Qt.ShiftModifier)) ? -1 : 1
                    win.setKind(win.kinds[(win.kinds.indexOf(win.kind) + d + win.kinds.length) % win.kinds.length])
                }
                else if (k === Qt.Key_Down) win.select(win.sel + 1)
                else if (k === Qt.Key_Up) win.select(win.sel - 1)
                else if (k === Qt.Key_G) { win.grouped = !win.grouped; win.openKey = "" }
                else if (k === Qt.Key_Return || k === Qt.Key_Enter) {
                    const r = win.rows[win.sel]; if (r) win.openKey = win.openKey === r.key ? "" : r.key
                }
                else if (k >= Qt.Key_1 && k < Qt.Key_1 + win.kinds.length) win.setKind(win.kinds[k - Qt.Key_1])
                else return
                ev.accepted = true
            }
        }

        // body
        Rectangle {
            anchors { left: parent.left; right: parent.right; top: head.bottom; bottom: parent.bottom }
            anchors.topMargin: -2
            color: Theme.bg; border.width: 1; border.color: Theme.line
        }
        Column {
            anchors { left: parent.left; right: parent.right; top: head.bottom; bottom: parent.bottom }
            clip: true; opacity: 0.18; spacing: 2
            Repeater { model: Math.ceil(panel.height / 3); Rectangle { width: panel.width; height: 1; color: "#000000" } }
        }

        // header
        Item {
            id: head
            width: parent.width; height: 70
            CornerSlant { span: parent.width; height: parent.height; lean: 18; fill: Theme.accent }
            Slant { x: parent.width - 132; y: 9; width: 100; height: parent.height - 18; lean: 14; fill: Theme.bg }
            Item {
                x: 16 + headGlitch.jolt * 0.6; anchors.verticalCenter: parent.verticalCenter
                width: title.implicitWidth; height: title.implicitHeight
                Text { x: -4; text: title.text; font: title.font; color: "#ff4060"; opacity: headGlitch.steps > 0 ? 0.8 : 0 }
                Text { x: 4; text: title.text; font: title.font; color: "#38f0ff"; opacity: headGlitch.steps > 0 ? 0.8 : 0 }
                Text { id: title; text: "PROCS"; color: Theme.bg
                       font { family: Theme.cond; pixelSize: 48; bold: true; italic: true; letterSpacing: 1 } }
            }
            Text { x: 200; y: 16; text: "FUTIST // TASK.MON"; color: Theme.bg
                   font { family: Theme.mono; pixelSize: 11; bold: true; letterSpacing: 3 } }
            Text {
                x: 200; y: 36
                text: win.sample ? win.sample.tasks + " TASKS  ·  " + win.sample.ncpu + " THREADS" : "SAMPLING…"
                color: Theme.bg; opacity: 0.75
                font { family: Theme.mono; pixelSize: 10; letterSpacing: 2 }
            }
            Text {
                anchors { right: parent.right; rightMargin: 58; verticalCenter: parent.verticalCenter }
                text: win.kindLabel[win.kind]
                color: Theme.accent
                font { family: Theme.cond; pixelSize: 26; bold: true; italic: true }
            }
            Glitch { id: headGlitch }
        }

        // resource tabs + group switch
        Item {
            id: tabs
            anchors.top: head.bottom
            width: parent.width; height: 52
            Row {
                x: 20; anchors.verticalCenter: parent.verticalCenter
                spacing: 6
                Repeater {
                    model: win.kinds
                    Item {
                        id: tab
                        required property string modelData
                        required property int index
                        readonly property bool cur: win.kind === modelData
                        width: 82; height: 26
                        Slant { anchors.fill: parent; lean: 7
                                fill: tab.cur ? Theme.accent : (tma.containsMouse ? Theme.hover : "transparent")
                                stroke: tab.cur ? "transparent" : Theme.line; strokeWidth: 1
                                Behavior on fill { ColorAnimation { duration: Theme.fast } } }
                        Text { anchors.centerIn: parent; text: win.kindLabel[tab.modelData]
                               color: tab.cur ? Theme.onAccent : Theme.ink2
                               font { family: Theme.mono; pixelSize: 11; bold: true; letterSpacing: 1.6 } }
                        Text { x: 10; anchors.verticalCenter: parent.verticalCenter; text: tab.index + 1; visible: !tab.cur
                               color: Theme.ink2; opacity: 0.5; font { family: Theme.mono; pixelSize: 8 } }
                        MouseArea { id: tma; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                                    onClicked: win.setKind(tab.modelData) }
                    }
                }
            }
            Row {
                anchors { right: parent.right; rightMargin: 20; verticalCenter: parent.verticalCenter }
                spacing: 14
                Text {
                    anchors.verticalCenter: parent.verticalCenter
                    text: "TOTAL  " + win.fmt(win.total)
                    color: Theme.ink2
                    font { family: Theme.mono; pixelSize: 10; bold: true; letterSpacing: 1.4 }
                }
                HudButton { label: win.grouped ? "BY APP" : "BY PROCESS"; accent: win.grouped
                            onClicked: { win.grouped = !win.grouped; win.openKey = "" } }
            }
            Rectangle { anchors.bottom: parent.bottom; x: 20; width: parent.width - 40; height: 1; color: Theme.line }
        }

        // rows
        Item {
            id: listBox
            anchors.top: tabs.bottom
            width: parent.width
            height: Math.max(rowsCol.height, win.rowH) + 16       // follows the rows (an open row is 40 px taller)

            Text {
                visible: win.rows.length === 0
                x: 24; y: 22
                text: !win.sample ? "SAMPLING…" : (win.kind === "gpu" || win.kind === "vram") ? "NOTHING ON THE NVIDIA GPU RIGHT NOW" : "IDLE"
                color: Theme.ink2
                font { family: Theme.mono; pixelSize: 11; letterSpacing: 3 }
            }

            Column {
                id: rowsCol
                y: 8
                width: parent.width
                Repeater {
                    model: win.rows
                    Item {
                        id: row
                        required property var modelData
                        required property int index
                        readonly property bool open: win.openKey === modelData.key
                        readonly property bool selected: win.sel === index
                        width: listBox.width; height: win.rowH + (open ? 40 : 0)
                        clip: true

                        Slant {
                            x: 12; width: parent.width - 24; height: win.rowH - 4; y: 2; lean: 10
                            fill: row.selected ? Theme.select : (rma.containsMouse ? Theme.hover : "transparent")
                        }
                        // rank
                        Text {
                            x: 30; y: (win.rowH - height) / 2
                            text: (row.index < 9 ? "0" : "") + (row.index + 1)
                            color: row.index === 0 ? Theme.accent : Theme.ink2
                            font { family: Theme.cond; pixelSize: 20; bold: true; italic: true }
                        }
                        Column {
                            x: 70; y: (win.rowH - height) / 2
                            width: 250
                            spacing: 1
                            Text { width: parent.width; elide: Text.ElideRight; text: row.modelData.name
                                   color: Theme.ink; font { family: Theme.mono; pixelSize: 13; bold: true } }
                            Text { text: row.modelData.sub + (row.modelData.mine ? "" : "  ·  " + row.modelData.user.toUpperCase())
                                   color: Theme.ink2; font { family: Theme.mono; pixelSize: 9; letterSpacing: 1.2 } }
                        }
                        // share bar: against the biggest row
                        Item {
                            x: 340; y: (win.rowH - 8) / 2
                            width: win.panelW - 340 - 130; height: 8
                            Rectangle { anchors.fill: parent; color: "transparent"; border.width: 1; border.color: Theme.line }
                            Rectangle {
                                x: 2; y: 2; height: parent.height - 4
                                width: Math.max(2, (parent.width - 4) * Math.min(1, row.modelData.v / win.topV))
                                color: row.index === 0 ? Theme.accent : Theme.ink2
                                Behavior on width { NumberAnimation { duration: Theme.base; easing.type: Easing.BezierSpline; easing.bezierCurve: Theme.easeOut } }
                            }
                        }
                        Text {
                            anchors { right: parent.right; rightMargin: 34 }
                            y: (win.rowH - height) / 2
                            text: win.fmt(row.modelData.v)
                            color: row.index === 0 ? Theme.accent : Theme.ink
                            font { family: Theme.mono; pixelSize: 14; bold: true }
                        }
                        MouseArea {
                            id: rma
                            width: parent.width; height: win.rowH
                            hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                            onClicked: { win.select(row.index); win.openKey = row.open ? "" : row.modelData.key }
                        }
                        // actions
                        Row {
                            visible: row.open
                            x: 70; y: win.rowH + 4
                            spacing: 8
                            HudButton { label: "END"; enabled: row.modelData.mine; onClicked: win.sendSignal(row.modelData, "TERM") }
                            HudButton { label: "KILL"; danger: true; enabled: row.modelData.mine; onClicked: win.sendSignal(row.modelData, "KILL") }
                            Text {
                                anchors.verticalCenter: parent.verticalCenter
                                width: win.panelW - 70 - 190
                                elide: Text.ElideRight
                                text: row.modelData.mine ? (row.modelData.n > 1 ? "ALL " + row.modelData.n + " PROCESSES  ·  " : "") + row.modelData.cmd
                                                         : "OWNED BY " + row.modelData.user.toUpperCase() + "  ·  NOT YOURS TO END"
                                color: Theme.ink2
                                font { family: Theme.mono; pixelSize: 9; letterSpacing: 0.6 }
                            }
                        }
                    }
                }
            }
        }

        // footer
        Item {
            id: foot
            anchors.top: listBox.bottom
            width: parent.width; height: 40
            Rectangle { x: 20; width: parent.width - 40; height: 1; color: Theme.line }
            Text {
                x: 24; anchors.verticalCenter: parent.verticalCenter
                text: "↑↓ SELECT   ⏎ ACTIONS   TAB / 1-4 RESOURCE   G GROUP   ESC CLOSE"
                color: Theme.ink2
                font { family: Theme.mono; pixelSize: 9; letterSpacing: 1.4 }
            }
            Rectangle {   // live tick: blinks with each sample
                id: tick
                anchors { right: parent.right; rightMargin: 24; verticalCenter: parent.verticalCenter }
                width: 8; height: 8; color: Theme.accent
                opacity: 0.25
                Connections { target: win; function onSampleChanged() { if (win.sample) pulse.restart() } }
                SequentialAnimation {
                    id: pulse
                    NumberAnimation { target: tick; property: "opacity"; to: 1; duration: 60 }
                    NumberAnimation { target: tick; property: "opacity"; to: 0.25; duration: 600; easing.type: Easing.OutQuad }
                }
            }
        }
    }
}

import Quickshell
import Quickshell.Wayland
import Quickshell.Hyprland
import Quickshell.Widgets
import Quickshell.Services.SystemTray
import Quickshell.Services.Pipewire
import Quickshell.Bluetooth
import QtQuick
import QtQuick.Layouts

// Futist "instrument ledger" top bar: labelled two-line readouts like the wallpaper footer.
PanelWindow {
    id: bar

    required property var modelData
    screen: modelData

    anchors { top: true; left: true; right: true }
    implicitHeight: Theme.height
    color: Theme.bg
    WlrLayershell.namespace: "futist-bar"
    WlrLayershell.layer: WlrLayer.Top

    function noct(args) { Quickshell.execDetached(["noctalia", "msg"].concat(args)) }
    function hypr(lua) { Quickshell.execDetached(["hyprctl", "dispatch", lua]) }
    // readout formats: "03%", "10.9 / 31 GB"; temperature label colour: amber from 80 °C, red from 90 °C
    function pct(f) { return (f * 100).toFixed(0).padStart(2, "0") + "%" }
    function gb(used, total) { return used.toFixed(1) + " / " + total.toFixed(0) + " GB" }
    function tempColor(t) { return t >= 90 ? Theme.error : t >= 80 ? Theme.warm : Theme.ink2 }

    // ---- data
    readonly property var sink: Pipewire.defaultAudioSink
    PwObjectTracker { objects: [bar.sink] }

    readonly property var adapter: Bluetooth.defaultAdapter
    readonly property var btConnected: Bluetooth.devices.values.filter(d => d.connected)

    SystemClock { id: clock; precision: SystemClock.Minutes }

    function isoWeek(d) {
        const t = new Date(Date.UTC(d.getFullYear(), d.getMonth(), d.getDate()))
        const day = t.getUTCDay() || 7
        t.setUTCDate(t.getUTCDate() + 4 - day)
        const y0 = new Date(Date.UTC(t.getUTCFullYear(), 0, 1))
        return Math.ceil(((t - y0) / 86400000 + 1) / 7)
    }

    // Workspaces 1-4 always, plus any other open ones (named ones like "gaming" by name)
    readonly property var workspaces: {
        const list = [1, 2, 3, 4].map(i => ({ key: "" + i, label: (i < 10 ? "0" : "") + i, sel: "" + i, id: i }))
        for (const w of Hyprland.workspaces.values) {
            if (w.name.startsWith("special")) continue
            if (w.id >= 1 && w.id <= 4) continue
            const named = w.id < 1
            list.push({ key: w.name, id: w.id,
                        label: named ? w.name.slice(0, 4).toUpperCase() : (w.id < 10 ? "0" : "") + w.id,
                        sel: named ? '"name:' + w.name + '"' : "" + w.id })
        }
        return list.sort((a, b) => (a.id < 1 ? 1000 : a.id) - (b.id < 1 ? 1000 : b.id))
    }
    function wsObj(id) { return Hyprland.workspaces.values.find(w => w.id === id) }

    // bottom hairline
    Rectangle { anchors { left: parent.left; right: parent.right; bottom: parent.bottom } height: 1; color: Theme.line }

    RowLayout {
        anchors.fill: parent
        spacing: 0

        // ---- launcher block
        Rectangle {
            Layout.preferredWidth: Theme.height
            Layout.fillHeight: true
            Layout.bottomMargin: 1
            color: launcherArea.containsMouse ? Qt.lighter(Theme.accent, 1.12) : Theme.accent
            Glyph { anchors.centerIn: parent; kind: "launcher"; color: Theme.onAccent }
            MouseArea {
                id: launcherArea
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: Panels.toggle("launcher")
            }
        }

        // ---- workspaces
        Item {
            Layout.fillHeight: true
            implicitWidth: wsCol.implicitWidth + 30
            Column {
                id: wsCol
                x: 16
                anchors.verticalCenter: parent.verticalCenter
                anchors.verticalCenterOffset: 1
                spacing: 3
                Text {
                    text: "WORKSPACE"
                    color: Theme.ink2
                    font { family: Theme.mono; pixelSize: 9; letterSpacing: 1.3 }
                }
                Row {
                    spacing: 5
                    Repeater {
                        model: bar.workspaces
                        Rectangle {
                            required property var modelData
                            readonly property var ws: bar.wsObj(modelData.id)
                            readonly property bool active: Hyprland.focusedWorkspace !== null
                                                            && Hyprland.focusedWorkspace.id === modelData.id
                            readonly property bool occupied: ws !== undefined && ws.toplevels.values.length > 0
                            width: Math.max(26, wsLabel.implicitWidth + 10)
                            height: 16
                            color: active ? Theme.accent : (wsArea.containsMouse ? Theme.hover : "transparent")
                            border.width: active ? 0 : 1
                            border.color: Theme.line
                            Text {
                                id: wsLabel
                                anchors.centerIn: parent
                                text: modelData.label
                                color: active ? Theme.onAccent : (occupied ? Theme.ink : Theme.ink2)
                                font { family: Theme.mono; pixelSize: 11; bold: active || occupied }
                            }
                            MouseArea {
                                id: wsArea
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: bar.hypr("hl.dsp.focus({ workspace = " + modelData.sel + " })")
                            }
                        }
                    }
                }
            }
            MouseArea {
                anchors.fill: parent
                acceptedButtons: Qt.NoButton
                onWheel: w => bar.hypr("hl.dsp.focus({ workspace = \"" + (w.angleDelta.y > 0 ? "m-1" : "m+1") + "\" })")
            }
            Rectangle { anchors.right: parent.right; y: 9; width: 1; height: parent.height - 18; color: Theme.line }
        }

        // ---- active window
        Seg {
            Layout.fillWidth: true
            Layout.fillHeight: true
            rule: false
            fade: true
            minWidth: 120
            label: "WINDOW"
            readonly property var fw: Hyprland.focusedWorkspace
            readonly property bool empty: fw === null || fw.toplevels.values.length === 0
            value: {
                if (empty) return "DESKTOP"
                const t = ToplevelManager.activeToplevel
                const s = t ? t.title : ""
                return s
            }
            valueColor: empty ? Theme.ink2 : Theme.ink
        }

        // ---- AI agents: Claude / Antigravity / ComfyUI (click clears finished ones)
        Seg {
            id: agents
            visible: FutistConf.agents          // features.agents in futist.toml
            label: "AGENTS"
            value: ""
            minWidth: 150
            clickable: true
            onClicked: m => Agents.clear()
            property real pulse: 1
            SequentialAnimation on pulse {
                loops: Animation.Infinite
                NumberAnimation { to: 0.35; duration: 700; easing.type: Easing.InOutSine }
                NumberAnimation { to: 1; duration: 700; easing.type: Easing.InOutSine }
            }
            Repeater {
                model: [ { src: "claude", tag: "CL" }, { src: "agy", tag: "AG" }, { src: "comfy", tag: "CF" } ]
                Row {
                    required property var modelData
                    readonly property var s: Agents[modelData.src]
                    readonly property bool live: s.state === "working" || s.state === "waiting"
                    spacing: 4
                    anchors.verticalCenter: parent.verticalCenter
                    Rectangle {
                        width: 9; height: 9
                        anchors.verticalCenter: parent.verticalCenter
                        color: s.state === "idle" ? "transparent" : Agents.colorFor(modelData.src, s)
                        border.width: s.state === "idle" ? 1 : 0
                        border.color: Theme.line
                        opacity: live ? agents.pulse : 1
                    }
                    Text {
                        text: {
                            if (modelData.src === "comfy" && s.state === "working" && s.progress !== null && s.progress !== undefined)
                                return Math.round(s.progress * 100) + "%"
                            if ((s.count || 0) > 1) return modelData.tag + s.count
                            return modelData.tag
                        }
                        color: s.state === "idle" ? Theme.ink2 : Theme.ink
                        font { family: Theme.mono; pixelSize: 11; bold: s.state !== "idle" }
                    }
                }
            }
        }

        // ---- readouts: two pairs, processor then its memory. Load cells carry the temperature in the
        // label (amber when hot, red when very hot) and a sparkline; memory cells show used / total + a bar.
        Seg {
            label: "CPU · " + Stats.cpuTemp.toFixed(0) + "°C"
            clickable: true
            onClicked: m => { Panels.anchorX = mapToItem(null, 0, 0).x; Panels.toggle("procs", "cpu") }   // PROCS ranked by this
            labelColor: bar.tempColor(Stats.cpuTemp)
            value: bar.pct(Stats.cpu)
            minWidth: 106
            Spark { values: Stats.cpuHistory; anchors.verticalCenter: parent.verticalCenter }
        }
        Seg {
            label: "RAM"
            clickable: true
            onClicked: m => { Panels.anchorX = mapToItem(null, 0, 0).x; Panels.toggle("procs", "ram") }   // PROCS ranked by this
            value: bar.gb(Stats.memUsedGiB, Stats.memTotalGiB)
            minWidth: 160
            Meter {
                anchors.verticalCenter: parent.verticalCenter
                fraction: Stats.memTotalGiB > 0 ? Stats.memUsedGiB / Stats.memTotalGiB : 0
                fill: fraction > 0.9 ? Theme.error : Theme.accent
            }
        }
        Seg {
            visible: FutistConf.nvidia          // GPU / VRAM readouts need an NVIDIA card (hardware.gpu)
            label: "GPU · " + Stats.gpuTemp.toFixed(0) + "°C"
            clickable: true
            onClicked: m => { Panels.anchorX = mapToItem(null, 0, 0).x; Panels.toggle("procs", "gpu") }   // PROCS ranked by this
            labelColor: bar.tempColor(Stats.gpuTemp)
            value: bar.pct(Stats.gpu)
            minWidth: 106
            Spark { values: Stats.gpuHistory; anchors.verticalCenter: parent.verticalCenter }
        }
        Seg {
            visible: FutistConf.nvidia
            label: "VRAM"
            clickable: true
            onClicked: m => { Panels.anchorX = mapToItem(null, 0, 0).x; Panels.toggle("procs", "vram") }   // PROCS ranked by this
            value: bar.gb(Stats.vramUsedMiB / 1024, Stats.vramTotalMiB / 1024)
            minWidth: 160
            Meter {
                anchors.verticalCenter: parent.verticalCenter
                fraction: Stats.vramTotalMiB > 0 ? Stats.vramUsedMiB / Stats.vramTotalMiB : 0
                fill: fraction > 0.9 ? Theme.error : Theme.accent
            }
        }
        Seg {
            label: "NETWORK" + (Stats.networkType ? " · " + Stats.networkType : "")
            value: Stats.network
            valueColor: Stats.network === "OFFLINE" ? Theme.error : Theme.ink
            clickable: true
            onClicked: m => Panels.toggle("control", "network")
        }
        Seg {
            label: "BLUETOOTH"
            value: {
                if (!bar.adapter) return "N/A"
                if (!bar.adapter.enabled) return "OFF"
                if (bar.btConnected.length > 0) {
                    const n = bar.btConnected[0].name
                    return (n.length > 14 ? n.slice(0, 13) + "…" : n) + (bar.btConnected.length > 1 ? " +" + (bar.btConnected.length - 1) : "")
                }
                return "ON"
            }
            valueColor: bar.adapter && bar.adapter.enabled ? Theme.ink : Theme.ink2
            clickable: true
            // left: Futist Bluetooth page, right: switch the adapter on/off
            onClicked: m => {
                if (m.button === Qt.RightButton && bar.adapter) bar.adapter.enabled = !bar.adapter.enabled
                else Panels.toggle("control", "bluetooth")
            }
            Glyph {
                kind: "bluetooth"
                width: 14; height: 14
                anchors.verticalCenter: parent.verticalCenter
                color: bar.btConnected.length > 0 ? Theme.accent : Theme.ink2
            }
        }
        Seg {
            readonly property var audio: bar.sink ? bar.sink.audio : null
            label: "VOLUME"
            value: !audio ? "--" : (audio.muted ? "MUTE" : Math.round(audio.volume * 100) + "%")
            valueColor: audio && audio.muted ? Theme.ink2 : Theme.ink
            minWidth: 112
            clickable: true
            // left: Futist audio page, right: mute, wheel: ±5 %
            onClicked: m => {
                if (m.button === Qt.RightButton && audio) audio.muted = !audio.muted
                else Panels.toggle("control", "audio")
            }
            onScrolled: w => { if (audio) audio.volume = Math.max(0, Math.min(1.5, audio.volume + (w.angleDelta.y > 0 ? 0.05 : -0.05))) }
            Meter {
                anchors.verticalCenter: parent.verticalCenter
                width: 36
                fraction: bar.sink && bar.sink.audio ? bar.sink.audio.volume : 0
                fill: Theme.accent
            }
        }

        // ---- tray (app icons: Claude, EasyEffects, Steam, ...)
        Item {
            Layout.fillHeight: true
            implicitWidth: trayRow.implicitWidth + 28
            visible: SystemTray.items.values.length > 0
            Row {
                id: trayRow
                x: 14
                anchors.verticalCenter: parent.verticalCenter
                spacing: 10
                Repeater {
                    model: SystemTray.items
                    Item {
                        id: trayItem
                        required property SystemTrayItem modelData
                        width: 18; height: 18
                        IconImage {
                            anchors.fill: parent
                            source: trayItem.modelData.icon
                            asynchronous: true
                        }
                        MouseArea {
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.PointingHandCursor
                            acceptedButtons: Qt.LeftButton | Qt.RightButton | Qt.MiddleButton
                            onClicked: m => {
                                const it = trayItem.modelData
                                if (m.button === Qt.MiddleButton) it.secondaryActivate()
                                else if (m.button === Qt.RightButton || it.onlyMenu) {
                                    if (it.hasMenu) {
                                        const p = trayItem.mapToItem(null, 0, trayItem.height)
                                        it.display(bar, p.x, Theme.height)
                                    }
                                } else it.activate()
                            }
                            onWheel: w => trayItem.modelData.scroll(w.angleDelta.y / 120, false)
                        }
                    }
                }
            }
            Rectangle { anchors.right: parent.right; y: 9; width: 1; height: parent.height - 18; color: Theme.line }
        }

        // ---- signals (notifications): left = SIGNALS page, right = Do Not Disturb
        //      bell + unread count; flashes when something arrives, crossed out while silent
        Item {
            id: sig
            Layout.fillHeight: true
            implicitWidth: sigRow.implicitWidth + 28
            property real flash: 0
            Connections {
                target: Notifs
                function onArrived() { if (!Notifs.dnd) sigFlash.restart() }
            }
            SequentialAnimation {
                id: sigFlash
                NumberAnimation { target: sig; property: "flash"; from: 0; to: 1; duration: Theme.fast; easing.type: Easing.BezierSpline; easing.bezierCurve: Theme.easeOut }
                NumberAnimation { target: sig; property: "flash"; to: 0.25; duration: Theme.fast; easing.type: Easing.BezierSpline; easing.bezierCurve: Theme.easeOut }
                NumberAnimation { target: sig; property: "flash"; to: 1; duration: Theme.fast; easing.type: Easing.BezierSpline; easing.bezierCurve: Theme.easeOut }
                NumberAnimation { target: sig; property: "flash"; to: 0; duration: Theme.base; easing.type: Easing.BezierSpline; easing.bezierCurve: Theme.easeOut }
            }
            Rectangle { anchors.fill: parent; anchors.bottomMargin: 1; color: Theme.hover
                        visible: sigArea.containsMouse || (Panels.open === "control" && Panels.page === "notifications") }
            Rectangle { anchors.fill: parent; anchors.bottomMargin: 1; color: Theme.accent; opacity: sig.flash * 0.55 }
            Row {
                id: sigRow
                x: 14
                anchors.verticalCenter: parent.verticalCenter
                spacing: 7
                Glyph {
                    anchors.verticalCenter: parent.verticalCenter
                    kind: Notifs.dnd ? "bell-off" : "bell"
                    color: Notifs.unread > 0 && !Notifs.dnd ? Theme.accent : (sigArea.containsMouse ? Theme.ink : Theme.ink2)
                }
                Item {
                    visible: Notifs.unread > 0
                    anchors.verticalCenter: parent.verticalCenter
                    width: Math.max(22, badgeTxt.implicitWidth + 14); height: 16
                    Slant { anchors.fill: parent; lean: 5; fill: Notifs.dnd ? Theme.face : Theme.accent
                            stroke: Notifs.dnd ? Theme.line : "transparent"; strokeWidth: 1 }
                    Text { id: badgeTxt; anchors.centerIn: parent
                           text: Notifs.unread > 99 ? "99+" : Notifs.unread
                           color: Notifs.dnd ? Theme.ink2 : Theme.onAccent
                           font { family: Theme.mono; pixelSize: 9; bold: true } }
                }
            }
            Rectangle { anchors.right: parent.right; y: 9; width: 1; height: parent.height - 18; color: Theme.line }
            MouseArea {
                id: sigArea
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                acceptedButtons: Qt.LeftButton | Qt.RightButton
                onClicked: m => m.button === Qt.RightButton ? Notifs.setDnd(!Notifs.dnd) : Panels.toggle("control", "notifications")
            }
        }

        // ---- date + time (left: control centre, right: notifications)
        Item {
            Layout.fillHeight: true
            implicitWidth: timeCol.implicitWidth + 30
            Rectangle { anchors.fill: parent; anchors.bottomMargin: 1; color: Theme.hover; visible: timeArea.containsMouse }
            Column {
                id: timeCol
                x: 15
                anchors.verticalCenter: parent.verticalCenter
                anchors.verticalCenterOffset: 1
                spacing: 0
                Text {
                    text: Qt.locale().toString(clock.date, "ddd dd.MM.yy").toUpperCase() + "  ·  W" + bar.isoWeek(clock.date)
                    color: Theme.ink2
                    font { family: Theme.mono; pixelSize: 9; letterSpacing: 1.3 }
                }
                Text {
                    text: Qt.formatDateTime(clock.date, "hh:mm")
                    color: Theme.ink
                    font { family: Theme.mono; pixelSize: 18; bold: true }
                }
            }
            MouseArea {
                id: timeArea
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                acceptedButtons: Qt.LeftButton | Qt.RightButton
                // left: Futist control center, right: notification history
                onClicked: m => Panels.toggle("control", m.button === Qt.RightButton ? "notifications" : "")
            }
        }

        // ---- power / session menu
        Rectangle {
            Layout.preferredWidth: Theme.height
            Layout.fillHeight: true
            Layout.bottomMargin: 1
            color: powerArea.containsMouse ? Theme.hover : "transparent"
            Rectangle { anchors.left: parent.left; y: 0; width: 1; height: parent.height; color: Theme.line }
            Glyph {
                anchors.centerIn: parent
                kind: "power"
                color: powerArea.containsMouse ? Theme.error : Theme.ink
            }
            MouseArea {
                id: powerArea
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: Panels.toggle("session")
            }
        }
    }
}

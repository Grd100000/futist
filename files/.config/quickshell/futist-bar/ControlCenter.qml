import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import Quickshell.Services.Pipewire
import Quickshell.Services.Mpris
import Quickshell.Bluetooth
import QtQuick

// Futist control center: a HUD column that slides in from the right under the bar.
//   now playing, volume / mic, toggle tiles, system gauges, agent lights, power row.
// Tiles: left click toggles, right click opens Noctalia's detail page (Wi-Fi list, Bluetooth pairing, …).
// Power buttons need a short press-and-hold. Open/close: qs -c futist-bar ipc call control toggle (SUPER+X)
PanelWindow {
    id: win
    screen: Panels.screen
    anchors { top: true; bottom: true; left: true; right: true }
    exclusiveZone: -1
    color: "transparent"
    WlrLayershell.namespace: "futist-control"
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.keyboardFocus: shown ? WlrKeyboardFocus.OnDemand : WlrKeyboardFocus.None
    visible: shown || closeAnim.running

    readonly property bool shown: Panels.open === "control"
    readonly property int panelW: 470
    readonly property color warm: Theme.warm

    function noct(args) { Quickshell.execDetached(["noctalia", "msg"].concat(args)) }
    // detail pages: network, bluetooth and audio are ours; anything else opens Noctalia's page
    readonly property string page: Panels.page
    property string shownPage: "network"          // stays set while sliding back to the main page
    readonly property var titles: ({ "network": "NETWORK", "bluetooth": "BLUETOOTH", "audio": "AUDIO", "notifications": "SIGNALS" })
    onPageChanged: {
        if (page) shownPage = page
        if (shown) headGlitch.burst(4)
    }
    function detail(p) {
        if (titles[p]) Panels.page = p
        else { Panels.close(); noct(["panel-open", "control-center", p]) }
    }

    // ---------------------------------------------------------------- live state
    readonly property var sink: Pipewire.defaultAudioSink
    readonly property var source: Pipewire.defaultAudioSource
    PwObjectTracker { objects: [win.sink, win.source] }
    readonly property var adapter: Bluetooth.defaultAdapter
    readonly property var player: {
        // only players that report a track (browsers/Electron apps often expose an empty one)
        const ps = Mpris.players.values.filter(p => p.trackTitle)
        return ps.find(p => p.isPlaying) || ps[0] || null
    }

    property bool wifi: false
    property bool night: false
    property bool game: false
    property bool caffeine: false
    property string profile: "balanced"
    property string uptime: ""
    readonly property string runDir: Quickshell.env("XDG_RUNTIME_DIR") || "/run/user/1000"

    Process {
        id: poll
        command: ["sh", "-c",
            "echo wifi $(noctalia msg wifi-status); " +
            "echo night $(noctalia msg config-get nightlight.force); echo profile $(powerprofilesctl get 2>/dev/null); " +
            "[ -e \"$XDG_RUNTIME_DIR/futist-game\" ] && echo game on || echo game off; " +
            // caffeine = Noctalia's logind idle block labelled "Caffeine" (also catches game mode)
            "systemd-inhibit --list --no-pager 2>/dev/null | grep -q 'idle *Caffeine' && echo caffeine on || echo caffeine off; " +
            "echo uptime $(uptime -p | sed 's/^up //; s/ hours\\?/h/; s/ minutes\\?/m/; s/,//g')"]
        stdout: SplitParser {
            onRead: line => {
                const i = line.indexOf(" "), k = line.slice(0, i), v = line.slice(i + 1).trim()
                if (k === "wifi") win.wifi = v === "on"
                else if (k === "night") win.night = v === "true"
                else if (k === "profile") win.profile = v || "balanced"
                else if (k === "game") win.game = v === "on"
                else if (k === "caffeine") win.caffeine = v === "on"
                else if (k === "uptime") win.uptime = v.toUpperCase()
            }
        }
    }
    Timer { interval: 2500; repeat: true; running: win.shown; triggeredOnStart: true; onTriggered: poll.running = true }
    function repoll() { pollSoon.restart() }
    Timer { id: pollSoon; interval: 500; onTriggered: poll.running = true }
    // the media position is not pushed by MPRIS, ask for it while visible
    Timer { interval: 1000; repeat: true; running: win.shown && win.player; onTriggered: win.player.positionChanged() }

    onShownChanged: {
        if (shown) {
            closeAnim.stop()
            if (!panel.visibleNow) { panel.slideX = win.panelW + 80; panel.opacity = 0 }
            openAnim.restart()
            glitch.burst(4); headGlitch.burst(4)
            body.forceActiveFocus()
        } else {
            openAnim.stop()
            closeAnim.restart()
        }
    }

    // ---------------------------------------------------------------- scrim
    Rectangle {
        anchors.fill: parent
        color: "#000000"
        opacity: win.shown ? 0.30 : 0
        Behavior on opacity { NumberAnimation { duration: win.shown ? Theme.base : Theme.quick; easing.type: Easing.BezierSpline; easing.bezierCurve: Theme.easeOut } }
        MouseArea { anchors.fill: parent; onClicked: Panels.close() }
    }

    // ---------------------------------------------------------------- panel
    Item {
        id: panel
        width: win.panelW
        height: 74 + (win.page ? pages.contentH : col.implicitHeight)
        Behavior on height { NumberAnimation { duration: Theme.panel; easing.type: Easing.BezierSpline; easing.bezierCurve: Theme.easeInOut } }
        y: Theme.height + 14
        anchors.right: parent.right
        anchors.rightMargin: 14
        // slide via a transform so the window size never depends on the panel position
        // open: slides in from the right edge; close: short slide back + fade (both strong ease-out)
        property real slideX: win.panelW + 80
        readonly property bool visibleNow: openAnim.running || closeAnim.running || opacity > 0
        transform: Translate { x: panel.slideX }
        opacity: 0
        ParallelAnimation {
            id: openAnim
            NumberAnimation { target: panel; property: "slideX"; to: 0; duration: Theme.panel; easing.type: Easing.BezierSpline; easing.bezierCurve: Theme.easeOut }
            NumberAnimation { target: panel; property: "opacity"; to: 1; duration: Theme.quick; easing.type: Easing.BezierSpline; easing.bezierCurve: Theme.easeOut }
        }
        ParallelAnimation {
            id: closeAnim
            NumberAnimation { target: panel; property: "slideX"; to: 48; duration: Theme.quick; easing.type: Easing.BezierSpline; easing.bezierCurve: Theme.easeOut }
            NumberAnimation { target: panel; property: "opacity"; to: 0; duration: Theme.quick; easing.type: Easing.BezierSpline; easing.bezierCurve: Theme.easeOut }
        }
        MouseArea { anchors.fill: parent }

        Rectangle {
            anchors.fill: parent
            anchors.topMargin: 60
            color: Theme.bg
            border.width: 1; border.color: Theme.line
        }

        FocusScope {
            id: body
            anchors.fill: parent
            Keys.onEscapePressed: { if (win.page) Panels.page = ""; else Panels.close() }

        // ---- header (title follows the page)
        Item {
            width: parent.width; height: 74
            CornerSlant { span: parent.width; height: 74; lean: 18; fill: Theme.accent }   // hooks over the corner
            Item {
                x: 12 + headGlitch.jolt * 0.6; y: 6
                width: ttl.implicitWidth; height: ttl.implicitHeight
                Text { x: -4; text: ttl.text; font: ttl.font; color: "#ff4060"; opacity: headGlitch.steps > 0 ? 0.8 : 0 }
                Text { x: 4; text: ttl.text; font: ttl.font; color: "#38f0ff"; opacity: headGlitch.steps > 0 ? 0.8 : 0 }
                Text { id: ttl; text: win.titles[win.page] || "CONTROL"; color: Theme.bg
                       font { family: Theme.cond; pixelSize: 50; bold: true; italic: true } }
            }
            Column {                              // hidden on sub-pages: BACK takes its place
                visible: !win.page
                anchors { right: parent.right; rightMargin: 34; verticalCenter: parent.verticalCenter }
                spacing: 3
                Text { anchors.right: parent.right; text: FutistConf.who; color: Theme.bg
                       font { family: Theme.mono; pixelSize: 11; bold: true; letterSpacing: 2.5 } }
                Text { anchors.right: parent.right; text: "UP " + win.uptime; color: Theme.bg; opacity: 0.75
                       font { family: Theme.mono; pixelSize: 10; letterSpacing: 2 } }
                Text {                            // opens the SETTINGS panel (Settings.qml)
                    anchors.right: parent.right
                    text: "SETTINGS ▸"; color: Theme.bg
                    opacity: setMa.containsMouse ? 1 : 0.75
                    font { family: Theme.mono; pixelSize: 10; bold: true; letterSpacing: 2; underline: setMa.containsMouse }
                    MouseArea { id: setMa; anchors.fill: parent; anchors.margins: -4; hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor; onClicked: Panels.show("settings") }
                }
            }
            // back to the main page
        Item {
            visible: !!win.page
            anchors { right: parent.right; rightMargin: 30; verticalCenter: parent.verticalCenter }
            width: 92; height: 34
            Slant { anchors.fill: parent; lean: 9; fill: backMa.containsMouse ? Theme.ink : Theme.bg }
            Text { anchors.centerIn: parent; text: "◂ BACK"; color: backMa.containsMouse ? Theme.bg : Theme.accent
                   font { family: Theme.mono; pixelSize: 12; bold: true; letterSpacing: 1.5 } }
            MouseArea { id: backMa; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: Panels.page = "" }
        }
        Glitch { id: headGlitch }
        }


            // main column and detail pages side by side; the active one slides into view
            Item {
                id: viewport
                y: 74
                width: parent.width
                height: panel.height - 74
                clip: true

            Column {
                id: col
                width: parent.width
                spacing: 0
                x: win.page ? -win.panelW - 40 : 0
                opacity: win.page ? 0 : 1
                Behavior on x { NumberAnimation { duration: Theme.panel; easing.type: Easing.BezierSpline; easing.bezierCurve: Theme.easeInOut } }
                Behavior on opacity { NumberAnimation { duration: Theme.quick; easing.type: Easing.BezierSpline; easing.bezierCurve: Theme.easeOut } }

                // ---- now playing
                Section {
                    title: "NOW PLAYING"; idx: 0; visible: !!win.player
                    Item {
                        width: parent.width; height: 96
                        Rectangle {
                            id: art
                            width: 96; height: 96; color: Theme.face; border.width: 1; border.color: Theme.line
                            Image {
                                anchors.fill: parent; anchors.margins: 1
                                source: win.player ? (win.player.trackArtUrl || "") : ""
                                fillMode: Image.PreserveAspectCrop; asynchronous: true
                            }
                        }
                        Column {
                            x: 112; width: parent.width - 112; spacing: 3
                            Text { width: parent.width; elide: Text.ElideRight
                                   text: win.player ? (win.player.trackTitle || "—") : ""
                                   color: Theme.ink; font { family: Theme.mono; pixelSize: 15; bold: true } }
                            Text { width: parent.width; elide: Text.ElideRight
                                   text: win.player ? ((win.player.trackArtist || "") + (win.player.identity ? "  ·  " + win.player.identity : "")) : ""
                                   color: Theme.ink2; font { family: Theme.mono; pixelSize: 11 } }
                            Item { width: 1; height: 8 }
                            // segmented progress
                            Row {
                                spacing: 2
                                Repeater {
                                    model: 30
                                    Slant {
                                        required property int index
                                        readonly property real frac: win.player && win.player.length > 0 ? win.player.position / win.player.length : 0
                                        width: 9; height: 10; lean: 3
                                        fill: frac * 30 > index ? Theme.accent : Theme.line
                                    }
                                }
                            }
                            Item { width: 1; height: 6 }
                            Row {
                                spacing: 8
                                HudButton { label: "PREV"; onClicked: win.player.previous() }
                                HudButton { label: win.player && win.player.isPlaying ? "PAUSE" : "PLAY"; accent: true; onClicked: win.player.togglePlaying() }
                                HudButton { label: "NEXT"; onClicked: win.player.next() }
                            }
                        }
                    }
                }

                // ---- levels
                Section {
                    title: "LEVELS"; idx: 1
                    Level {
                        label: "OUT"; node: win.sink
                        detail: win.sink ? (win.sink.description || win.sink.name || "") : ""
                        onRightClicked: win.detail("audio")
                    }
                    Item { width: 1; height: 10 }
                    Level {
                        label: "MIC"; node: win.source
                        detail: win.source ? (win.source.description || win.source.name || "") : ""
                        onRightClicked: win.detail("audio")
                    }
                }

                // ---- toggles
                Section {
                    title: "SYSTEMS"; idx: 2
                    Grid {
                        columns: 4; spacing: 8
                        Tile { label: "WI-FI"; on: win.wifi
                               onToggle: { win.noct(["wifi-toggle"]); win.repoll() } onMore: win.detail("network") }
                        Tile { label: "BLUETOOTH"; on: !!win.adapter && win.adapter.enabled
                               onToggle: if (win.adapter) win.adapter.enabled = !win.adapter.enabled
                               onMore: win.detail("bluetooth") }
                        Tile { label: "SILENT"; on: Notifs.dnd; stateText: on ? "ON" : (Notifs.unread ? Notifs.unread + " NEW" : "OFF")
                               onToggle: Notifs.setDnd(!Notifs.dnd); onMore: win.detail("notifications") }
                        Tile { label: "AWAKE"; on: win.caffeine
                               onToggle: {
                                   win.noct([win.caffeine ? "caffeine-disable" : "caffeine-enable"])
                                   win.caffeine = !win.caffeine
                                   win.repoll()
                               } }
                        Tile { label: "NIGHT"; on: win.night
                               onToggle: { win.noct(["nightlight-force-toggle"]); win.repoll() } }
                        Tile { label: "GAME"; on: win.game
                               onToggle: { Quickshell.execDetached([Quickshell.env("HOME") + "/.local/bin/futist-gamemode", "toggle"]); win.repoll() } }
                        Tile { label: "THEME"; stateText: Theme.mode === "dark" ? "DARK" : "LIGHT"; on: Theme.mode === "dark"
                               onToggle: win.noct(["theme-mode-toggle"]) }
                        Tile { label: "POWER"
                               stateText: win.profile === "performance" ? "MAX" : (win.profile === "power-saver" ? "SAVER" : "AUTO")
                               on: win.profile === "performance"; warmOn: win.profile === "power-saver"
                               onToggle: {
                                   const next = { "balanced": "performance", "performance": "power-saver", "power-saver": "balanced" }[win.profile] || "balanced"
                                   Quickshell.execDetached(["powerprofilesctl", "set", next]); win.profile = next
                               } }
                    }
                }

                // ---- system gauges
                Section {
                    title: "TELEMETRY"; idx: 3
                    Gauge { label: "CPU"; frac: Stats.cpu; value: Math.round(Stats.cpu * 100) + "%  " + Math.round(Stats.cpuTemp) + "°" }
                    Gauge { label: "GPU"; frac: Stats.gpu; value: Math.round(Stats.gpu * 100) + "%  " + Math.round(Stats.gpuTemp) + "°" }
                    Gauge { label: "VRAM"; frac: Stats.vramTotalMiB > 0 ? Stats.vramUsedMiB / Stats.vramTotalMiB : 0
                            value: (Stats.vramUsedMiB / 1024).toFixed(1) + " / " + (Stats.vramTotalMiB / 1024).toFixed(0) + "G" }
                    Gauge { label: "RAM"; frac: Stats.memTotalGiB > 0 ? Stats.memUsedGiB / Stats.memTotalGiB : 0
                            value: Stats.memUsedGiB.toFixed(1) + " / " + Stats.memTotalGiB.toFixed(0) + "G" }
                }

                // ---- agents
                Section {
                    title: "AGENTS"; idx: 4
                    Row {
                        spacing: 8
                        Repeater {
                            model: [{ k: "claude", n: "CLAUDE" }, { k: "agy", n: "ANTIGRAVITY" }, { k: "comfy", n: "COMFYUI" }]
                            Item {
                                required property var modelData
                                readonly property var st: Agents[modelData.k]
                                width: (win.panelW - 48 - 16) / 3; height: 44
                                Rectangle { anchors.fill: parent; color: Theme.face; border.width: 1; border.color: Theme.line }
                                Rectangle { width: 5; height: parent.height; color: Agents.colorFor(modelData.k, st) }
                                Column {
                                    x: 14; anchors.verticalCenter: parent.verticalCenter; spacing: 2
                                    Text { text: modelData.n; color: Theme.ink2; font { family: Theme.mono; pixelSize: 9; letterSpacing: 1.4 } }
                                    Text { text: (st.state || "idle").toUpperCase() + (modelData.k === "comfy" && st.progress !== undefined && st.state === "working" ? " " + Math.round(st.progress * 100) + "%" : "")
                                           color: st.state === "idle" ? Theme.ink2 : Theme.ink
                                           font { family: Theme.mono; pixelSize: 12; bold: true } }
                                }
                            }
                        }
                    }
                }

                // ---- power
                Section {
                    title: "SESSION  //  HOLD TO CONFIRM"; idx: 5
                    Row {
                        spacing: 8
                        PowerButton { label: "LOCK"; hold: 0; onFire: { Panels.close(); win.noct(["session", "lock"]) } }
                        PowerButton { label: "SLEEP"; onFire: { Panels.close(); win.noct(["session", "lock-and-suspend"]) } }
                        PowerButton { label: "LOGOUT"; onFire: win.noct(["session", "logout"]) }
                        PowerButton { label: "REBOOT"; onFire: win.noct(["session", "reboot"]) }
                        PowerButton { label: "OFF"; danger: true; onFire: win.noct(["session", "shutdown"]) }
                    }
                }
                Item { width: 1; height: 16 }
            }

            Item {
                id: pages
                width: parent.width
                x: win.page ? 0 : win.panelW + 40
                opacity: win.page ? 1 : 0
                Behavior on x { NumberAnimation { duration: Theme.panel; easing.type: Easing.BezierSpline; easing.bezierCurve: Theme.easeInOut } }
                Behavior on opacity { NumberAnimation { duration: Theme.quick; easing.type: Easing.BezierSpline; easing.bezierCurve: Theme.easeOut } }
                readonly property real contentH: ({ "network": netPage, "bluetooth": btPage, "audio": audioPage, "notifications": notifPage })[win.shownPage]?.implicitHeight ?? 0
                NetPage { id: netPage; visible: win.shownPage === "network"; active: win.shown && win.page === "network"; w: win.panelW; topPadding: 14; bottomPadding: 18 }
                BtPage { id: btPage; visible: win.shownPage === "bluetooth"; active: win.shown && win.page === "bluetooth"; w: win.panelW; topPadding: 14; bottomPadding: 18 }
                NotifPage { id: notifPage; visible: win.shownPage === "notifications"; active: win.shown && win.page === "notifications"; w: win.panelW; topPadding: 14; bottomPadding: 18 }
                AudioPage { id: audioPage; visible: win.shownPage === "audio"; active: win.shown && win.page === "audio"; w: win.panelW; topPadding: 6; bottomPadding: 18 }
            }
            }
        }
        Glitch { id: glitch; shake: false }
    }

    // ================================================================ building blocks
    // a titled block that slides in after the panel, one after another
    component Section: Column {
        id: sec
        property string title: ""
        property int idx: 0
        default property alias content: inner.data
        width: win.panelW
        topPadding: 16
        property real enter: 0
        opacity: enter
        transform: Translate { x: (1 - sec.enter) * 40 }
        Connections {
            target: win
            function onShownChanged() { if (win.shown) { sec.enter = 0; secAnim.restart() } }
        }
        SequentialAnimation {
            id: secAnim
            PauseAnimation { duration: 60 + sec.idx * Theme.stagger }
            NumberAnimation { target: sec; property: "enter"; to: 1; duration: Theme.base; easing.type: Easing.BezierSpline; easing.bezierCurve: Theme.easeOut }
        }
        Row {
            x: 24; spacing: 8; bottomPadding: 9
            Slant { width: 10; height: 10; lean: 3; fill: win.warm; anchors.verticalCenter: parent.verticalCenter }
            Text { text: sec.title; color: Theme.ink2; font { family: Theme.mono; pixelSize: 10; bold: true; letterSpacing: 2.2 } }
        }
        Column { id: inner; x: 24; width: win.panelW - 48; spacing: 6 }
    }


    // labelled bar gauge
    component Gauge: Item {
        id: gg
        property string label: ""
        property string value: ""
        property real frac: 0
        width: win.panelW - 48; height: 22
        Text { width: 46; anchors.verticalCenter: parent.verticalCenter; text: gg.label; color: Theme.ink2
               font { family: Theme.mono; pixelSize: 10; bold: true; letterSpacing: 1.3 } }
        Rectangle {
            id: track
            x: 50; anchors.verticalCenter: parent.verticalCenter
            width: parent.width - 50 - 118; height: 8; color: Theme.face; border.width: 1; border.color: Theme.line
            Rectangle {
                height: parent.height; color: gg.frac > 0.85 ? Theme.error : (gg.frac > 0.6 ? win.warm : Theme.accent)
                width: parent.width * Math.max(0, Math.min(1, gg.frac))
                Behavior on width { NumberAnimation { duration: 400; easing.type: Easing.BezierSpline; easing.bezierCurve: Theme.easeOut } }
            }
            Repeater { model: 9; Rectangle { x: track.width * (index + 1) / 10; width: 1; height: track.height; color: Theme.bg; opacity: 0.8 } }
        }
        Text { anchors.right: parent.right; anchors.verticalCenter: parent.verticalCenter; text: gg.value; color: Theme.ink
               font { family: Theme.mono; pixelSize: 11; bold: true } }
    }

    // press and hold to fire (hold: ms, 0 = plain click)
    component PowerButton: Item {
        id: pb
        property string label: ""
        property bool danger: false
        property int hold: 650
        property real charge: 0
        signal fire()
        width: (win.panelW - 48 - 32) / 5; height: 40
        Slant { anchors.fill: parent; lean: 9; fill: pm.containsMouse ? Theme.hover : Theme.face; stroke: pb.danger ? Theme.error : Theme.line; strokeWidth: 1 }
        Item {
            width: parent.width * pb.charge; height: parent.height; clip: true
            Slant { width: pb.width; height: pb.height; lean: 9; fill: pb.danger ? Theme.error : Theme.accent }
        }
        Text { anchors.centerIn: parent; text: pb.label; color: pb.charge > 0.5 ? Theme.onAccent : (pb.danger ? Theme.error : Theme.ink)
               font { family: Theme.mono; pixelSize: 10; bold: true; letterSpacing: 1.4 } }
        // charging is deliberate (linear, the hold time); letting go drains back fast
        scale: pm.pressed ? 0.96 : 1
        Behavior on scale { NumberAnimation { duration: Theme.fast; easing.type: Easing.BezierSpline; easing.bezierCurve: Theme.easeOut } }
        NumberAnimation on charge { id: fill; running: false; to: 1; duration: pb.hold
                                    onFinished: { if (pb.charge >= 1) { pb.fire(); pb.charge = 0 } } }
        NumberAnimation { id: drainBack; target: pb; property: "charge"; to: 0; duration: Theme.quick
                          easing.type: Easing.BezierSpline; easing.bezierCurve: Theme.easeOut }
        MouseArea {
            id: pm; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
            onPressed: { if (pb.hold <= 0) pb.fire(); else { drainBack.stop(); fill.restart() } }
            onReleased: { fill.stop(); if (pb.charge < 1) drainBack.restart() }
            onCanceled: { fill.stop(); drainBack.restart() }
        }
    }
}

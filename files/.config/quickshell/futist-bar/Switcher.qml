import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import Quickshell.Hyprland
import Quickshell.Widgets
import QtQuick

// Futist window switcher (replaces Noctalia's). Hold SUPER, tap Tab to step through windows (most
// recently used first, live previews), release SUPER to switch. SHIFT+Tab / Left steps back, Enter or
// a click switches, Esc cancels. A quick SUPER+Tab flips to the previous window without drawing the
// panel (it only appears after `showDelay`).
// binds.lua: SUPER+Tab -> qs -c futist-bar ipc call switcher next, SUPER+SHIFT+Tab -> … prev
PanelWindow {
    id: win
    screen: Panels.screen
    anchors { top: true; bottom: true; left: true; right: true }
    exclusiveZone: -1
    color: "transparent"
    WlrLayershell.namespace: "futist-switcher"
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.keyboardFocus: shown ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None
    visible: shown || closeAnim.running

    readonly property bool shown: Panels.open === "switcher"
    readonly property int cardW: 300
    readonly property int thumbH: 168
    readonly property int maxCards: 5
    readonly property int showDelay: 110

    // ---------------------------------------------------------------- windows (most recent first)
    property var wins: []
    property int sel: 0
    property int pendingStep: 1               // step asked for before the window list arrived
    property bool loaded: false
    property bool drawn: false                // panel past its show delay

    function norm(a) { return ("" + a).replace(/^0x/, "") }
    Process {
        id: clients
        command: ["hyprctl", "clients", "-j"]
        stdout: StdioCollector {
            onStreamFinished: {
                let cs = []
                try { cs = JSON.parse(text) } catch (e) {}
                cs = cs.filter(c => c.mapped && !c.hidden && c.workspace && c.workspace.id > 0)   // no special workspaces
                cs.sort((a, b) => a.focusHistoryID - b.focusHistoryID)
                win.wins = cs.map(c => ({
                    address: c.address, cls: c.class || c.initialClass || "?", title: c.title || "",
                    ws: c.workspace.name, floating: c.floating, fullscreen: c.fullscreen > 0,
                    toplevel: Hyprland.toplevels.values.find(t => win.norm(t.address) === win.norm(c.address)) || null
                }))
                win.loaded = true
                win.sel = win.wins.length ? ((win.pendingStep % win.wins.length) + win.wins.length) % win.wins.length : 0
            }
        }
    }

    function step(d) {
        if (!shown) {
            pendingStep = d; loaded = false; drawn = false; wins = []
            Panels.show("switcher")
            clients.running = true
            return
        }
        if (!loaded) { pendingStep += d; return }
        if (wins.length) sel = ((sel + d) % wins.length + wins.length) % wins.length
    }
    // switching: vanish at once (the window you land on is the feedback), give the keyboard back, then
    // focus, so Hyprland doesn't hop back to the old window when the layer lets go of the keyboard
    property bool jumping: false
    property string target: ""
    function commit() {
        if (!shown) return
        const w = wins[sel]
        target = w ? w.address : ""
        jumping = true
        Panels.close()
        if (target) focusLater.restart()
    }
    Timer {
        id: focusLater
        interval: 40
        onTriggered: Quickshell.execDetached(["hyprctl", "dispatch", 'hl.dsp.focus({ window = "address:' + win.target + '" })'])
    }
    function cancel() { Panels.close() }
    // released SUPER before the list arrived: switch as soon as it does
    property bool commitWhenLoaded: false
    onLoadedChanged: if (loaded && commitWhenLoaded) { commitWhenLoaded = false; commit() }

    function iconFor(cls) {
        const e = DesktopEntries.byId(cls) || DesktopEntries.heuristicLookup(cls)
        const n = e && e.icon ? e.icon : cls.toLowerCase()
        return n.startsWith("/") ? "file://" + n : Quickshell.iconPath(n, "application-x-executable")
    }
    function appName(cls) {
        const e = DesktopEntries.byId(cls) || DesktopEntries.heuristicLookup(cls)
        return (e && e.name ? e.name : cls.split(".").pop()).toUpperCase()
    }

    onShownChanged: {
        if (shown) {
            commitWhenLoaded = false
            keys.forceActiveFocus()
            closeAnim.stop()
            panel.opacity = 0; panel.lift = 14
            delay.restart()
        } else {
            delay.stop()
            openAnim.stop()
            if (drawn && !jumping) closeAnim.restart()     // cancel: short fade; switch: gone at once
            else panel.opacity = 0
            drawn = false
            jumping = false
        }
    }
    Timer {
        id: delay
        interval: win.showDelay
        onTriggered: { win.drawn = true; openAnim.restart(); headGlitch.burst(2) }
    }

    // keyboard: the layer has exclusive focus while open, so SUPER's release lands here
    Item {
        id: keys
        focus: true
        Keys.onPressed: ev => {
            const back = ev.modifiers & Qt.ShiftModifier
            if (ev.key === Qt.Key_Escape) win.cancel()
            else if (ev.key === Qt.Key_Backtab || ev.key === Qt.Key_Left || ev.key === Qt.Key_Up) win.step(-1)
            else if (ev.key === Qt.Key_Tab || ev.key === Qt.Key_Right || ev.key === Qt.Key_Down) win.step(back ? -1 : 1)
            else if (ev.key === Qt.Key_Return || ev.key === Qt.Key_Enter || ev.key === Qt.Key_Space) win.commit()
            else return
            ev.accepted = true
        }
        Keys.onReleased: ev => {
            if (ev.key === Qt.Key_Meta || ev.key === Qt.Key_Super_L || ev.key === Qt.Key_Super_R) {
                if (win.loaded) win.commit(); else win.commitWhenLoaded = true
                ev.accepted = true
            }
        }
    }

    // ---------------------------------------------------------------- scrim
    Rectangle {
        anchors.fill: parent
        color: "#000000"
        opacity: win.drawn ? 0.35 : 0
        Behavior on opacity { NumberAnimation { duration: Theme.quick; easing.type: Easing.BezierSpline; easing.bezierCurve: Theme.easeOut } }
        MouseArea { anchors.fill: parent; onClicked: win.cancel() }
    }

    // ---------------------------------------------------------------- panel
    Item {
        id: panel
        readonly property int shownCards: Math.max(1, Math.min(win.maxCards, win.wins.length))
        readonly property int cardsW: shownCards * (win.cardW + 14) - 14
        width: Math.max(660, cardsW + 48)
        height: head.height + 20 + strip.height + foot.height
        anchors.centerIn: parent
        anchors.verticalCenterOffset: -20
        property real lift: 14
        opacity: 0
        transform: Translate { y: panel.lift }
        ParallelAnimation {
            id: openAnim
            NumberAnimation { target: panel; property: "opacity"; to: 1; duration: Theme.quick; easing.type: Easing.BezierSpline; easing.bezierCurve: Theme.easeOut }
            NumberAnimation { target: panel; property: "lift"; to: 0; duration: Theme.base; easing.type: Easing.BezierSpline; easing.bezierCurve: Theme.easeOut }
        }
        ParallelAnimation {
            id: closeAnim
            NumberAnimation { target: panel; property: "opacity"; to: 0; duration: Theme.fast; easing.type: Easing.BezierSpline; easing.bezierCurve: Theme.easeOut }
            NumberAnimation { target: panel; property: "lift"; to: 8; duration: Theme.fast; easing.type: Easing.BezierSpline; easing.bezierCurve: Theme.easeOut }
        }
        MouseArea { anchors.fill: parent }    // clicks between cards don't fall through to the scrim

        Rectangle {
            anchors { left: parent.left; right: parent.right; top: head.bottom; bottom: parent.bottom }
            anchors.topMargin: -2
            color: Theme.bg
            border.width: 1; border.color: Theme.line
        }
        Column {                               // scanlines over the body
            anchors { left: parent.left; right: parent.right; top: head.bottom; bottom: parent.bottom }
            clip: true; opacity: 0.18
            Repeater { model: Math.ceil(panel.height / 3); Rectangle { width: panel.width; height: 1; color: "#000000" } }
        }

        // header: accent corner block with SWITCH knocked out, count on the right
        Item {
            id: head
            width: parent.width; height: 64
            CornerSlant { span: parent.width; height: parent.height; lean: 16; fill: Theme.accent }
            Item {
                x: 14 + headGlitch.jolt * 0.6; anchors.verticalCenter: parent.verticalCenter
                width: title.implicitWidth; height: title.implicitHeight
                Text { x: -4; text: title.text; font: title.font; color: "#ff4060"; opacity: headGlitch.steps > 0 ? 0.8 : 0 }
                Text { x: 4; text: title.text; font: title.font; color: "#38f0ff"; opacity: headGlitch.steps > 0 ? 0.8 : 0 }
                Text {
                    id: title
                    text: "SWITCH"
                    color: Theme.bg
                    font { family: Theme.cond; pixelSize: 44; bold: true; italic: true; letterSpacing: 1 }
                }
            }
            Column {
                anchors { right: parent.right; rightMargin: 30; verticalCenter: parent.verticalCenter }
                spacing: 3
                Text { anchors.right: parent.right; text: "FUTIST // TASK LINK"; color: Theme.bg
                       font { family: Theme.mono; pixelSize: 11; bold: true; letterSpacing: 2.5 } }
                Text { anchors.right: parent.right; color: Theme.bg; opacity: 0.75
                       text: win.wins.length + (win.wins.length === 1 ? " WINDOW" : " WINDOWS") + "  ·  "
                             + String(win.sel + 1).padStart(2, "0") + "/" + String(win.wins.length).padStart(2, "0")
                       font { family: Theme.mono; pixelSize: 10; letterSpacing: 2 } }
            }
            Glitch { id: headGlitch }
        }

        // cards
        ListView {
            id: strip
            anchors.top: head.bottom
            anchors.topMargin: 20
            x: (panel.width - width) / 2
            width: panel.cardsW
            height: win.thumbH + 86
            orientation: ListView.Horizontal
            spacing: 14
            clip: true
            interactive: false
            model: win.wins
            currentIndex: win.sel
            highlightFollowsCurrentItem: false
            onCurrentIndexChanged: positionViewAtIndex(currentIndex, ListView.Contain)
            delegate: Item {
                id: card
                required property var modelData
                required property int index
                readonly property bool cur: index === win.sel
                width: win.cardW; height: strip.height

                // preview frame
                Rectangle {
                    id: frame
                    y: card.cur ? 4 : 10
                    Behavior on y { NumberAnimation { duration: Theme.fast; easing.type: Easing.BezierSpline; easing.bezierCurve: Theme.easeOut } }
                    width: parent.width; height: win.thumbH
                    color: Theme.face
                    border.width: card.cur ? 2 : 1
                    border.color: card.cur ? Theme.accent : Theme.line
                    ScreencopyView {
                        id: shot
                        anchors.fill: parent; anchors.margins: card.cur ? 2 : 1
                        captureSource: win.drawn && card.modelData.toplevel ? card.modelData.toplevel.wayland : null
                        live: win.drawn
                        constraintSize: Qt.size(width, height)
                        opacity: card.cur ? 1 : 0.62
                        Behavior on opacity { NumberAnimation { duration: Theme.fast } }
                    }
                    // no picture (other workspace not rendered yet, or no handle): big icon instead
                    IconImage {
                        visible: !shot.hasContent
                        anchors.centerIn: parent
                        implicitSize: 56
                        source: win.iconFor(card.modelData.cls)
                        asynchronous: true
                        opacity: card.cur ? 1 : 0.6
                    }
                    // index tab, top-left
                    Slant {
                        x: -1; y: -1
                        width: 44; height: 20; lean: 6
                        fill: card.cur ? Theme.accent : Theme.bg
                        stroke: card.cur ? "transparent" : Theme.line; strokeWidth: 1
                        Text { anchors.centerIn: parent; anchors.horizontalCenterOffset: -2
                               text: String(card.index + 1).padStart(2, "0")
                               color: card.cur ? Theme.onAccent : Theme.ink2
                               font { family: Theme.cond; pixelSize: 14; bold: true; italic: true } }
                    }
                    // workspace tag, top-right
                    Rectangle {
                        anchors { right: parent.right; top: parent.top; margins: 6 }
                        width: wsText.implicitWidth + 12; height: 16
                        color: Theme.bg; opacity: 0.9
                        border.width: 1; border.color: Theme.line
                        Text { id: wsText; anchors.centerIn: parent
                               text: "WS " + card.modelData.ws + (card.modelData.floating ? " · FLT" : "") + (card.modelData.fullscreen ? " · FS" : "")
                               color: Theme.ink2
                               font { family: Theme.mono; pixelSize: 9; bold: true; letterSpacing: 1.2 } }
                    }
                }
                // caption
                Row {
                    id: capRow
                    anchors.top: frame.bottom; anchors.topMargin: 12
                    width: parent.width
                    spacing: 9
                    IconImage {
                        implicitSize: 22
                        source: win.iconFor(card.modelData.cls)
                        asynchronous: true
                        anchors.verticalCenter: parent.verticalCenter
                    }
                    Column {
                        width: parent.width - 31
                        spacing: 1
                        Text { width: parent.width; elide: Text.ElideRight
                               text: win.appName(card.modelData.cls)
                               color: card.cur ? Theme.accent : Theme.ink
                               font { family: Theme.mono; pixelSize: 11; bold: true; letterSpacing: 1.4 } }
                        Text { width: parent.width; elide: Text.ElideRight
                               text: card.modelData.title
                               color: Theme.ink2
                               font { family: Theme.mono; pixelSize: 10 } }
                    }
                }
                // accent underline on the current card
                Slant {
                    anchors.top: capRow.bottom; anchors.topMargin: 8
                    visible: width > 6
                    width: card.cur ? 90 : 0; height: 4; lean: 2
                    fill: Theme.accent
                    Behavior on width { NumberAnimation { duration: Theme.fast; easing.type: Easing.BezierSpline; easing.bezierCurve: Theme.easeOut } }
                }
                MouseArea {
                    anchors.fill: parent
                    cursorShape: Qt.PointingHandCursor     // no hover-select: the panel opens under the pointer
                    onClicked: { win.sel = card.index; win.commit() }
                }
            }
            Text {
                visible: win.loaded && win.wins.length === 0
                anchors.centerIn: parent
                text: "NO WINDOWS"
                color: Theme.ink2
                font { family: Theme.mono; pixelSize: 12; letterSpacing: 3 }
            }
        }

        // footer
        Item {
            id: foot
            anchors.top: strip.bottom
            width: parent.width; height: 40
            Rectangle { x: 20; width: parent.width - 40; height: 1; color: Theme.line }
            Text {
                x: 26; anchors.verticalCenter: parent.verticalCenter
                text: "TAB NEXT   ⇧TAB BACK   RELEASE SUPER / ⏎ FOCUS   ESC CANCEL"
                color: Theme.ink2
                font { family: Theme.mono; pixelSize: 10; letterSpacing: 1.6 }
            }
            Slant {
                anchors { right: parent.right; rightMargin: 24; verticalCenter: parent.verticalCenter }
                width: 90; height: 8; lean: 3
                fill: Theme.warm
            }
        }
    }
}

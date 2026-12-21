import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import QtQuick

// Futist THEMES: browse every palette as a card drawn in its own colours, apply one, and mark the
// ones you want on rotation ("selected"). SUPER+ALT+T / +SHIFT cycles through the selected themes.
//   arrows move   Enter applies   Space selects / unselects   Tab: ALL / SELECTED   type to filter
// Open/close: qs -c futist-bar ipc call themes toggle   (SUPER+CTRL+T). Data: ~/.local/bin/futist-theme
PanelWindow {
    id: win
    screen: Panels.screen
    anchors { top: true; bottom: true; left: true; right: true }
    exclusiveZone: -1
    color: "transparent"
    WlrLayershell.namespace: "futist-themes"
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.keyboardFocus: shown ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None
    visible: shown || closeAnim.running

    readonly property bool shown: Panels.open === "themes"
    readonly property int cols: 3
    readonly property int cardW: 300
    readonly property int cardH: 124
    readonly property int gap: 14
    readonly property int maxRows: 4
    readonly property int panelW: cols * (cardW + gap) + 46

    // ---------------------------------------------------------------- data (futist-theme list)
    property var all: []
    property var picked: []          // selected theme names, in cycling order
    property string active: ""
    property bool onlyPicked: false
    property string query: ""
    property int sel: 0

    readonly property var shownThemes: {
        const q = query.trim().toLowerCase()
        let out = all
        if (onlyPicked) out = picked.map(n => all.find(t => t.name === n)).filter(t => !!t)
        if (q) out = out.filter(t => t.name.toLowerCase().includes(q) || t.note.toLowerCase().includes(q))
        return out
    }
    onShownThemesChanged: {
        sel = Math.max(0, Math.min(sel, shownThemes.length - 1))
        // GridView loses rows when cards are inserted among existing ones (SELECTED -> ALL, clearing the filter):
        // wrong positions and a contentHeight too short to scroll to the end. So rebuild it when the set of cards
        // changes; when only their data changes (a theme was applied), update in place.
        const same = cards.values.length === shownThemes.length && shownThemes.every((t, i) => t.name === cards.values[i].name)
        if (same) { cards.values = shownThemes; return }
        grid.model = null
        cards.values = shownThemes
        grid.model = cards
        grid.currentIndex = Qt.binding(() => win.sel)
        grid.positionViewAtIndex(sel, GridView.Contain)
    }
    ScriptModel { id: cards; objectProp: "name" }
    onQueryChanged: sel = 0
    onOnlyPickedChanged: sel = 0

    Process {
        id: lister
        command: ["futist-theme", "list"]
        stdout: StdioCollector {
            onStreamFinished: {
                try {
                    const d = JSON.parse(text)
                    win.all = d.themes
                    win.picked = d.selected
                    win.active = d.current
                } catch (e) {}
            }
        }
    }
    function reload() { lister.running = false; lister.running = true }
    // a theme switch from anywhere (keys, Noctalia's settings) shows up here too: Theme re-reads
    // palette.json when the scheme changes, so follow its palette object
    Connections { target: Theme; function onPalChanged() { if (win.shown) win.reload() } }

    function apply(i) {
        const t = shownThemes[i]
        if (!t) return
        active = t.name                     // mark it at once; the colours follow in a moment
        Quickshell.execDetached(["futist-theme", "set", t.name])
        headGlitch.burst(4)
    }
    function togglePick(i) {
        const t = shownThemes[i]
        if (!t) return
        picked = picked.includes(t.name) ? picked.filter(n => n !== t.name) : picked.concat([t.name])
        Quickshell.execDetached(["futist-theme", "toggle", t.name])
    }
    function move(d) { sel = Math.max(0, Math.min(shownThemes.length - 1, sel + d)) }

    onShownChanged: {
        if (shown) {
            query = ""; input.text = ""; onlyPicked = false
            reload()
            input.forceActiveFocus()
            staggering = true; staggerEnd.restart()
            closeAnim.stop()
            if (!panel.visibleNow) { panel.slideX = -(win.panelW + 70); panel.opacity = 0 }
            openAnim.restart()
            headGlitch.burst(3)
        } else {
            openAnim.stop()
            closeAnim.restart()
        }
    }
    // put the cursor on the active theme once the list has arrived
    onAllChanged: if (shown && staggering) { const i = shownThemes.findIndex(t => t.name === active); if (i >= 0) sel = i }
    property bool staggering: false
    Timer { id: staggerEnd; interval: 450; onTriggered: win.staggering = false }

    // ---------------------------------------------------------------- scrim
    Rectangle {
        anchors.fill: parent
        color: "#000000"
        opacity: win.shown ? 0.45 : 0
        Behavior on opacity { NumberAnimation { duration: win.shown ? Theme.base : Theme.quick; easing.type: Easing.BezierSpline; easing.bezierCurve: Theme.easeOut } }
        MouseArea { anchors.fill: parent; onClicked: Panels.close() }
    }

    // ---------------------------------------------------------------- panel
    Item {
        id: panel
        width: win.panelW
        height: head.height + searchRow.height + grid.height + foot.height + 18
        y: Theme.height + 36
        x: 70
        property real slideX: -(win.panelW + 70)
        readonly property bool visibleNow: openAnim.running || closeAnim.running || opacity > 0
        opacity: 0
        transform: Translate { x: panel.slideX }
        ParallelAnimation {
            id: openAnim
            NumberAnimation { target: panel; property: "slideX"; to: 0; duration: Theme.panel; easing.type: Easing.BezierSpline; easing.bezierCurve: Theme.easeOut }
            NumberAnimation { target: panel; property: "opacity"; to: 1; duration: Theme.quick; easing.type: Easing.BezierSpline; easing.bezierCurve: Theme.easeOut }
        }
        ParallelAnimation {
            id: closeAnim
            NumberAnimation { target: panel; property: "slideX"; to: -48; duration: Theme.quick; easing.type: Easing.BezierSpline; easing.bezierCurve: Theme.easeOut }
            NumberAnimation { target: panel; property: "opacity"; to: 0; duration: Theme.quick; easing.type: Easing.BezierSpline; easing.bezierCurve: Theme.easeOut }
        }
        MouseArea { anchors.fill: parent }

        Rectangle {
            anchors { left: parent.left; right: parent.right; top: head.bottom; bottom: parent.bottom }
            anchors.topMargin: -2
            color: Theme.bg
            border.width: 1
            border.color: Theme.line
        }
        Column {
            anchors { left: parent.left; right: parent.right; top: head.bottom; bottom: parent.bottom }
            clip: true; opacity: 0.18
            Repeater { model: Math.ceil(panel.height / 3); Rectangle { width: panel.width; height: 1; color: "#000000"; y: index * 3 } }
        }

        // header
        Item {
            id: head
            width: parent.width; height: 78
            CornerSlant { span: parent.width; height: parent.height; lean: 18; fill: Theme.accent }
            Slant { x: parent.width - 118; y: 10; width: 84; height: parent.height - 20; lean: 14; fill: Theme.bg }
            Item {
                x: 16 + headGlitch.jolt * 0.6; anchors.verticalCenter: parent.verticalCenter
                width: title.implicitWidth; height: title.implicitHeight
                Text { x: -4; text: title.text; font: title.font; color: "#ff4060"; opacity: headGlitch.steps > 0 ? 0.8 : 0 }
                Text { x: 4; text: title.text; font: title.font; color: "#38f0ff"; opacity: headGlitch.steps > 0 ? 0.8 : 0 }
                Text {
                    id: title
                    text: "THEMES"
                    color: Theme.bg
                    font { family: Theme.cond; pixelSize: 54; bold: true; italic: true; letterSpacing: 1 }
                }
            }
            Text {
                x: 300; y: 18
                text: "FUTIST // PALETTE BANK"
                color: Theme.bg
                font { family: Theme.mono; pixelSize: 11; bold: true; letterSpacing: 3 }
            }
            Text {
                x: 300; y: 40
                text: win.all.length + " SCHEMES  ·  " + win.picked.length + " SELECTED  ·  "
                      + (win.active ? win.active.toUpperCase() : "EXTERNAL SCHEME") + " LIVE"
                color: Theme.bg; opacity: 0.75
                font { family: Theme.mono; pixelSize: 10; letterSpacing: 2 }
            }
            Text {
                anchors { right: parent.right; rightMargin: 52; verticalCenter: parent.verticalCenter }
                text: "04"
                color: Theme.accent
                font { family: Theme.cond; pixelSize: 30; bold: true; italic: true }
            }
            Glitch { id: headGlitch }
        }

        // filter line: search + ALL / SELECTED
        Item {
            id: searchRow
            anchors.top: head.bottom
            width: parent.width; height: 60
            Text {
                x: 26; anchors.verticalCenter: parent.verticalCenter
                text: ">"
                color: Theme.accent
                font { family: Theme.mono; pixelSize: 22; bold: true }
            }
            TextInput {
                id: input
                x: 54; anchors.verticalCenter: parent.verticalCenter
                width: parent.width - 54 - 260
                color: Theme.ink
                font { family: Theme.mono; pixelSize: 18 }
                selectionColor: Theme.accent
                cursorDelegate: Rectangle { width: 10; color: Theme.accent; visible: blink.on }
                onTextChanged: win.query = text
                Keys.onPressed: ev => {
                    const k = ev.key
                    if (k === Qt.Key_Escape) { Panels.close() }
                    else if (k === Qt.Key_Right && input.cursorPosition >= input.text.length) win.move(1)
                    else if (k === Qt.Key_Left && input.cursorPosition >= input.text.length) win.move(-1)
                    else if (k === Qt.Key_Down) win.move(win.cols)
                    else if (k === Qt.Key_Up) win.move(-win.cols)
                    else if (k === Qt.Key_PageDown) win.move(win.cols * win.maxRows)
                    else if (k === Qt.Key_PageUp) win.move(-win.cols * win.maxRows)
                    else if (k === Qt.Key_Return || k === Qt.Key_Enter) win.apply(win.sel)
                    else if (k === Qt.Key_Space) win.togglePick(win.sel)
                    else if (k === Qt.Key_Tab || k === Qt.Key_Backtab) win.onlyPicked = !win.onlyPicked
                    else return
                    ev.accepted = true
                }
                Text {
                    visible: !input.text
                    text: "filter by name or colour   (ember, navy, pink…)"
                    color: Theme.ink2; opacity: 0.6
                    font { family: Theme.mono; pixelSize: 15 }
                    anchors.verticalCenter: parent.verticalCenter
                    x: 14
                }
            }
            QtObject { id: blink; property bool on: true }
            Timer { interval: 530; running: win.shown; repeat: true; onTriggered: blink.on = !blink.on }
            Row {
                anchors { right: parent.right; rightMargin: 24; verticalCenter: parent.verticalCenter }
                spacing: 8
                HudButton { label: "ALL  " + win.all.length; accent: !win.onlyPicked; onClicked: win.onlyPicked = false }
                HudButton { label: "SELECTED  " + win.picked.length; accent: win.onlyPicked; onClicked: win.onlyPicked = true }
            }
            Rectangle { anchors.bottom: parent.bottom; x: 20; width: parent.width - 40; height: 1; color: Theme.line }
        }

        // cards
        GridView {
            id: grid
            anchors.top: searchRow.bottom
            anchors.topMargin: 16
            x: 24
            width: win.cols * (win.cardW + win.gap)
            height: Math.max(1, Math.min(win.maxRows, Math.ceil(count / win.cols))) * (win.cardH + win.gap)
            cellWidth: win.cardW + win.gap
            cellHeight: win.cardH + win.gap
            clip: true
            boundsBehavior: Flickable.StopAtBounds
            model: cards
            currentIndex: win.sel
            highlightFollowsCurrentItem: false
            onCurrentIndexChanged: positionViewAtIndex(currentIndex, GridView.Contain)

            delegate: Item {
                id: card
                required property var modelData
                required property int index
                readonly property var t: modelData[Theme.mode] || modelData.dark
                readonly property bool cur: index === win.sel
                readonly property bool live: modelData.name === win.active
                readonly property int pick: win.picked.indexOf(modelData.name)
                width: win.cardW; height: win.cardH

                property real enter: 0
                opacity: enter
                transform: Translate { x: (1 - card.enter) * (win.staggering ? -50 : -10) }
                function reveal() { enter = 0; anim.restart() }
                Component.onCompleted: reveal()
                Connections { target: win; function onShownChanged() { if (win.shown) card.reveal() } }
                SequentialAnimation {
                    id: anim
                    PauseAnimation { duration: win.staggering ? Math.min(card.index, 11) * Theme.stagger * 0.5 : 0 }
                    NumberAnimation { target: card; property: "enter"; to: 1; duration: win.staggering ? Theme.base : Theme.fast
                                      easing.type: Easing.BezierSpline; easing.bezierCurve: Theme.easeOut }
                }

                // the card, in the theme's own colours (current light/dark mode)
                Rectangle {
                    x: 10; y: 10; width: parent.width - 10; height: parent.height - 10
                    color: card.t.surface
                    border.width: 1; border.color: card.t.outline_variant
                }
                CornerSlant {
                    x: 10 - lean; y: 10
                    span: Math.min(card.width - 70, nameTxt.implicitWidth + 34); height: 24; lean: 10
                    fill: card.t.primary
                }
                Text {
                    id: nameTxt
                    x: 18; y: 15
                    text: card.modelData.name.replace(/^Futist-?/, "").toUpperCase() || "FUTIST"
                    color: card.t.on_primary
                    font { family: Theme.mono; pixelSize: 11; bold: true; letterSpacing: 1.8 }
                }
                Text {
                    x: 22; y: 44; width: parent.width - 40
                    text: card.modelData.note
                    elide: Text.ElideRight
                    color: card.t.on_surface_variant
                    font { family: Theme.mono; pixelSize: 11 }
                }
                // swatches: container, secondary, tertiary, accent, marker, error
                Row {
                    x: 22; y: 72; spacing: 5
                    Repeater {
                        model: ["surface_container", "secondary", "tertiary", "primary", "warm", "error"]
                        Slant {
                            required property string modelData
                            width: modelData === "primary" ? 46 : 24; height: 14; lean: 4
                            fill: card.t[modelData] || "transparent"
                            stroke: modelData === "surface_container" ? card.t.outline_variant : "transparent"; strokeWidth: 1
                        }
                    }
                }
                // a little meter in the theme: accent, then the marker colour at the hot end
                Row {
                    x: 22; y: 98; spacing: 3
                    Repeater {
                        model: 14
                        Slant {
                            required property int index
                            width: 9; height: 8; lean: 2
                            fill: index < 9 ? card.t.primary : (index < 11 ? card.t.warm : card.t.surface_container)
                        }
                    }
                }
                Text {
                    anchors { right: parent.right; rightMargin: 12; bottom: parent.bottom; bottomMargin: 8 }
                    text: card.modelData.name.replace(/^Futist-?/, "") === "" ? "ORIGINAL" : Theme.mode.toUpperCase()
                    color: card.t.on_surface_variant; opacity: 0.8
                    font { family: Theme.mono; pixelSize: 9; letterSpacing: 1.5 }
                }

                // ---- state marks, in the live theme's colours
                // selected: amber tag with its place in the rotation
                Item {
                    visible: card.pick >= 0
                    anchors { right: parent.right; rightMargin: 10; top: parent.top; topMargin: 18 }
                    width: pickTxt.implicitWidth + 22; height: 20
                    Slant { anchors.fill: parent; lean: 6; fill: Theme.warm }
                    Text { id: pickTxt; anchors.centerIn: parent; text: "★ " + (card.pick + 1)
                           color: "#14120a"; font { family: Theme.mono; pixelSize: 10; bold: true; letterSpacing: 1 } }
                }
                // live: the theme you are looking at right now
                Item {
                    visible: card.live
                    anchors { right: parent.right; rightMargin: card.pick >= 0 ? 58 + pickTxt.implicitWidth : 10; top: parent.top; topMargin: 18 }
                    width: liveTxt.implicitWidth + 22; height: 20
                    Slant { anchors.fill: parent; lean: 6; fill: card.t.surface; stroke: card.t.on_surface; strokeWidth: 1 }
                    Text { id: liveTxt; anchors.centerIn: parent; text: "LIVE"; color: card.t.on_surface
                           font { family: Theme.mono; pixelSize: 10; bold: true; letterSpacing: 1.5 } }
                }
                // keyboard cursor: frame in the live ink + the accent bar on the left, like list rows
                Rectangle {
                    visible: card.cur
                    x: 6; y: 6; width: parent.width - 2; height: parent.height - 2
                    color: "transparent"; border.width: 2; border.color: Theme.ink
                }
                Slant { visible: card.cur; x: -2; y: 40; width: 8; height: 44; lean: 3; fill: Theme.accent }

                MouseArea {
                    anchors.fill: parent
                    hoverEnabled: true
                    acceptedButtons: Qt.LeftButton | Qt.RightButton
                    cursorShape: Qt.PointingHandCursor
                    onEntered: win.sel = card.index
                    onClicked: ev => ev.button === Qt.RightButton ? win.togglePick(card.index) : win.apply(card.index)
                }
            }
            Text {
                visible: grid.count === 0
                anchors.centerIn: parent
                text: win.onlyPicked && !win.query ? "NOTHING SELECTED  //  SPACE ON A THEME TO ADD IT" : "NO SIGNAL"
                color: Theme.ink2
                font { family: Theme.mono; pixelSize: 12; letterSpacing: 3 }
            }
        }

        // footer
        Item {
            id: foot
            anchors.top: grid.bottom
            anchors.topMargin: 2
            width: parent.width; height: 40
            Rectangle { x: 20; width: parent.width - 40; height: 1; color: Theme.line }
            Text {
                x: 26; anchors.verticalCenter: parent.verticalCenter
                text: "←↑↓→ MOVE   ⏎ APPLY   SPACE SELECT   TAB ALL/SELECTED   ESC CLOSE   ·   SUPER+ALT+T CYCLES SELECTED"
                color: Theme.ink2
                font { family: Theme.mono; pixelSize: 10; letterSpacing: 1.4 }
            }
            Slant {
                anchors { right: parent.right; rightMargin: 24; verticalCenter: parent.verticalCenter }
                width: 90; height: 8; lean: 3
                fill: Theme.warm
            }
        }
    }
}

import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import QtQuick

// Futist region screenshot (replaces Noctalia's selector). Print -> qs -c futist-bar ipc call shot region.
// The screen is frozen first (grim, before anything is drawn), so menus and tooltips stay in the shot.
// Drag a box, or click to take the window under the cursor; Enter takes the whole screen, Esc or a
// right click cancels. The crop goes to the same place Noctalia sent it: swash (annotate, then copy/save).
PanelWindow {
    id: win
    screen: target
    anchors { top: true; bottom: true; left: true; right: true }
    exclusiveZone: -1
    color: "transparent"
    WlrLayershell.namespace: "futist-shot"
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.keyboardFocus: shown ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None
    visible: shown

    property var target: Panels.focusedScreen()   // looked up again on every shot
    property bool shown: false
    property bool busy: false                 // between the key press and the frozen frame arriving
    readonly property string frame: Quickshell.env("XDG_RUNTIME_DIR") + "/futist-shot.png"
    property string frameUrl: ""
    property var wins: []                     // windows on the visible workspace: { x, y, w, h, title }

    // selection
    property real ax: 0; property real ay: 0  // drag anchor
    property real mx: -1; property real my: -1
    property bool dragging: false
    readonly property rect drag: Qt.rect(Math.min(ax, mx), Math.min(ay, my), Math.abs(mx - ax), Math.abs(my - ay))
    readonly property var hoverWin: {
        if (dragging || mx < 0) return null
        for (const w of wins) if (mx >= w.x && mx < w.x + w.w && my >= w.y && my < w.y + w.h) return w
        return null
    }
    readonly property rect sel: dragging ? drag
                              : hoverWin ? Qt.rect(hoverWin.x, hoverWin.y, hoverWin.w, hoverWin.h)
                              : Qt.rect(0, 0, 0, 0)

    function start() {
        if (shown || busy) return
        busy = true
        target = Panels.focusedScreen()
        freeze.running = true
        clients.running = true
    }
    function fail(why) {
        console.warn("[futist-shot] " + why)
        cancel()
        Quickshell.execDetached(["notify-send", "-a", "Futist", "Screenshot failed", why])
    }
    function cancel() { shown = false; busy = false; dragging = false; mx = -1 }
    function take(r) {
        const W = root.width, H = root.height                // clamp: windows can hang off the screen
        const x = Math.max(0, Math.round(r.x)), y = Math.max(0, Math.round(r.y))
        const w = Math.min(W, Math.round(r.x + r.width)) - x, h = Math.min(H, Math.round(r.y + r.height)) - y
        cancel()
        if (w < 4 || h < 4) return
        Quickshell.execDetached(["sh", "-c",
            // swash (CachyOS) opens the crop for annotating; without it the crop is saved and copied
            'if command -v swash >/dev/null; then magick "$1" -crop "$2" +repage png:- | swash --stdin --name "swash-$(date +%Y-%m-%d_%H:%M:%S).png"; ' +
            'else d="$(xdg-user-dir PICTURES 2>/dev/null || echo "$HOME/Pictures")/Screenshots"; mkdir -p "$d"; o="$d/futist-$(date +%Y-%m-%d_%H-%M-%S).png"; ' +
            'magick "$1" -crop "$2" +repage "$o" && wl-copy --type image/png < "$o" && notify-send -i "$o" "Screenshot" "Saved and copied"; fi; rm -f "$1"',
            "sh", frame, w + "x" + h + "+" + x + "+" + y])
    }

    Process {
        id: freeze
        command: ["grim", "-o", win.target ? win.target.name : "", win.frame]
        onExited: code => {
            if (code !== 0) { win.fail("grim could not capture " + (win.target ? win.target.name : "the screen")); return }
            win.frameUrl = "file://" + win.frame + "?" + Date.now()
        }
    }
    Process {
        id: clients
        command: ["sh", "-c", "hyprctl -j monitors; echo; hyprctl -j clients"]
        stdout: StdioCollector {
            onStreamFinished: {
                try {
                    const parts = text.split(/\n(?=\[)/)
                    const mon = JSON.parse(parts[0]).find(m => m.focused) || {}
                    const ws = [mon.activeWorkspace ? mon.activeWorkspace.id : -1, mon.specialWorkspace ? mon.specialWorkspace.id : 0]
                    win.wins = JSON.parse(parts[1])
                        .filter(c => c.mapped && !c.hidden && ws.includes(c.workspace.id))
                        .sort((a, b) => (b.floating - a.floating) || (a.focusHistoryID - b.focusHistoryID))
                        .map(c => ({ x: c.at[0] - (mon.x || 0), y: c.at[1] - (mon.y || 0), w: c.size[0], h: c.size[1],
                                     title: (c.class || c.title || "").toUpperCase() }))
                } catch (e) { win.wins = [] }
            }
        }
    }

    Item {
        id: root
        anchors.fill: parent
        focus: win.shown
        Keys.onPressed: ev => {
            if (ev.key === Qt.Key_Escape) win.cancel()
            else if (ev.key === Qt.Key_Return || ev.key === Qt.Key_Enter) win.take(Qt.rect(0, 0, root.width, root.height))
            ev.accepted = true
        }

        // the frozen frame; shown only once it has loaded, so the overlay never flashes empty
        Image {
            id: still
            anchors.fill: parent
            source: win.frameUrl
            cache: false
            asynchronous: false
            smooth: false
            onStatusChanged: {
                if (!win.busy) return
                if (status === Image.Ready) { win.busy = false; win.shown = true; root.forceActiveFocus() }
                else if (status === Image.Error) win.fail("the captured frame did not load")
            }
        }

        // dim everything outside the selection (four bands, so the inside stays untouched)
        readonly property color dim: Qt.rgba(0, 0, 0, 0.5)
        readonly property rect r: win.sel.width > 0 ? win.sel : Qt.rect(0, 0, 0, 0)
        Rectangle { color: root.dim; x: 0; y: 0; width: parent.width; height: root.r.width > 0 ? root.r.y : parent.height }
        Rectangle { visible: root.r.width > 0; color: root.dim; x: 0; y: root.r.y + root.r.height; width: parent.width; height: parent.height - y }
        Rectangle { visible: root.r.width > 0; color: root.dim; x: 0; y: root.r.y; width: root.r.x; height: root.r.height }
        Rectangle { visible: root.r.width > 0; color: root.dim; x: root.r.x + root.r.width; y: root.r.y; width: parent.width - x; height: root.r.height }

        // HUD frame around the selection
        Item {
            id: box
            visible: root.r.width > 0
            x: root.r.x; y: root.r.y; width: root.r.width; height: root.r.height
            Rectangle { anchors.fill: parent; color: "transparent"; border.width: 1; border.color: win.dragging ? Theme.accent : Theme.ink2 }
            // corner brackets
            Repeater {
                model: 4
                Item {
                    required property int index
                    readonly property bool atRight: index % 2 === 1
                    readonly property bool atBottom: index > 1
                    x: atRight ? box.width - 18 : -3; y: atBottom ? box.height - 18 : -3
                    width: 21; height: 21
                    Rectangle { x: 0; y: parent.atBottom ? 18 : 0; width: 21; height: 3; color: Theme.accent }
                    Rectangle { x: parent.atRight ? 18 : 0; y: 0; width: 3; height: 21; color: Theme.accent }
                }
            }
            // size tag, under the box (above it when there is no room)
            Item {
                readonly property bool below: box.y + box.height + 30 < root.height
                x: Math.min(0, root.width - box.x - width)
                y: below ? box.height + 8 : -height - 8
                width: tagRow.implicitWidth + 28; height: 22
                Slant { anchors.fill: parent; lean: 7; fill: Theme.accent }
                Row {
                    id: tagRow
                    anchors.centerIn: parent
                    spacing: 10
                    Text { text: Math.round(root.r.width) + " × " + Math.round(root.r.height); color: Theme.onAccent
                           font { family: Theme.mono; pixelSize: 11; bold: true; letterSpacing: 1 } }
                    Text { visible: !win.dragging && !!win.hoverWin; text: win.hoverWin ? win.hoverWin.title : ""; color: Theme.onAccent
                           anchors.verticalCenter: parent.verticalCenter
                           font { family: Theme.mono; pixelSize: 9; letterSpacing: 1.3 } }
                }
            }
        }

        // crosshair + coordinates while aiming (not dragging)
        Rectangle { visible: !win.dragging && win.mx >= 0; x: 0; y: win.my; width: parent.width; height: 1; color: Theme.accent; opacity: 0.35 }
        Rectangle { visible: !win.dragging && win.mx >= 0; x: win.mx; y: 0; width: 1; height: parent.height; color: Theme.accent; opacity: 0.35 }
        Text {
            visible: win.mx >= 0
            x: Math.min(win.mx + 12, root.width - width - 6); y: Math.min(win.my + 10, root.height - height - 6)
            text: Math.round(win.mx) + "," + Math.round(win.my)
            color: Theme.ink
            style: Text.Outline; styleColor: Theme.bg
            font { family: Theme.mono; pixelSize: 10; letterSpacing: 1 }
        }

        // header strip: what this is and the keys
        Item {
            anchors.horizontalCenter: parent.horizontalCenter
            y: 18
            width: head.implicitWidth + 56; height: 30
            Slant { anchors.fill: parent; lean: 10; fill: Theme.bg; stroke: Theme.line; strokeWidth: 1 }
            Row {
                id: head
                anchors.centerIn: parent
                spacing: 14
                Text { text: "CAPTURE // REGION"; color: Theme.accent; font { family: Theme.mono; pixelSize: 11; bold: true; letterSpacing: 1.5 } }
                Text { text: "DRAG  BOX    CLICK  WINDOW    ⏎  SCREEN    ESC  CANCEL"; color: Theme.ink2
                       anchors.verticalCenter: parent.verticalCenter
                       font { family: Theme.mono; pixelSize: 9; letterSpacing: 1.2 } }
            }
        }

        MouseArea {
            anchors.fill: parent
            hoverEnabled: true
            acceptedButtons: Qt.LeftButton | Qt.RightButton
            cursorShape: Qt.CrossCursor
            onPositionChanged: m => { win.mx = m.x; win.my = m.y; if (pressed && !win.dragging && (Math.abs(m.x - win.ax) > 4 || Math.abs(m.y - win.ay) > 4)) win.dragging = true }
            onPressed: m => {
                if (m.button === Qt.RightButton) { win.cancel(); return }
                win.ax = m.x; win.ay = m.y; win.mx = m.x; win.my = m.y
            }
            onReleased: m => {
                if (m.button !== Qt.LeftButton) return
                if (win.dragging) win.take(win.drag)
                else if (win.hoverWin) win.take(Qt.rect(win.hoverWin.x, win.hoverWin.y, win.hoverWin.w, win.hoverWin.h))
            }
        }
    }
}

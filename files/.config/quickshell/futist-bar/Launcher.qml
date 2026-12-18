import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import Quickshell.Widgets
import QtQuick

// Futist launcher: a slanted HUD panel that slams in from the left with a glitch burst.
//   type to search apps (sorted by how often you start them)
//   =2*(3+4)   calculator, Enter copies the result
//   >command   run a shell command
//   /emo smile emoji (Noctalia's emoji list), Enter copies it; most used first   (SUPER+.)
//   /clip text clipboard history (cliphist), Enter copies the entry back, Shift+Del removes it   (SUPER+V)
//   /…         any other "/" prefix hands over to Noctalia's launcher providers
// Open/close: qs -c futist-bar ipc call launcher toggle   (SUPER+Space)
PanelWindow {
    id: win
    screen: Panels.screen
    anchors { top: true; bottom: true; left: true; right: true }
    exclusiveZone: -1
    color: "transparent"
    WlrLayershell.namespace: "futist-launcher"
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.keyboardFocus: shown ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None
    visible: shown || closeAnim.running

    readonly property bool shown: Panels.open === "launcher"
    readonly property int panelW: 780
    readonly property int rowH: 58
    readonly property int maxRows: 9

    // ---------------------------------------------------------------- usage counts
    property var usage: ({})
    readonly property string usagePath: Quickshell.env("HOME") + "/.local/state/futist-launcher/usage.json"
    FileView {
        id: usageFile
        path: win.usagePath
        printErrors: false
        onLoaded: { try { win.usage = JSON.parse(text()) } catch (e) {} }
        onLoadFailed: win.needSeed = true
    }
    property bool needSeed: false
    // first run: start from Noctalia's launch counts
    FileView {
        id: seed
        path: win.needSeed ? Quickshell.env("HOME") + "/.local/state/noctalia/usage_counts.json" : ""
        printErrors: false
        onLoaded: {
            try {
                const apps = JSON.parse(text()).Applications || {}
                const u = {}
                for (const k in apps) {
                    const id = k.split("/").pop().replace(/\.desktop$/, "")
                    u[id] = (u[id] || 0) + apps[k]
                }
                win.usage = u
            } catch (e) {}
        }
    }
    function bump(id) {
        const u = Object.assign({}, usage)
        u[id] = (u[id] || 0) + 1
        usage = u
        Quickshell.execDetached(["sh", "-c", 'mkdir -p "$(dirname "$1")" && printf %s "$2" > "$1"',
                                 "sh", usagePath, JSON.stringify(u)])
    }

    // ---------------------------------------------------------------- search
    property string query: ""
    property int sel: 0
    readonly property string mode: query.startsWith("=") ? "calc"
                                 : query.startsWith(">") ? "run"
                                 : query.startsWith("/emo") ? "emoji"
                                 : query.startsWith("/clip") ? "clip"
                                 : query.startsWith("/") ? "provider" : "apps"

    // ---------------------------------------------------------------- emoji + clipboard data
    property var emojis: []
    FileView {
        path: "/usr/share/noctalia/assets/emoji.json"
        printErrors: false
        onLoaded: { try { win.emojis = JSON.parse(text()) } catch (e) {} }
    }
    property var clips: []                  // [{ id, text, line }] newest first, from `cliphist list`
    property bool clipMissing: false
    Process {
        id: clipList
        command: ["sh", "-c", "command -v cliphist >/dev/null || { echo '!missing'; exit 0; }; cliphist list | head -n 300"]
        stdout: StdioCollector {
            onStreamFinished: {
                win.clipMissing = text.startsWith("!missing")
                win.clips = win.clipMissing ? [] : text.split("\n").filter(l => l.includes("\t")).map(l => {
                    const i = l.indexOf("\t")
                    return { id: l.slice(0, i), text: l.slice(i + 1), line: l }
                })
            }
        }
    }
    onModeChanged: if (mode === "clip") clipList.running = true
    function dropClip(r) {
        Quickshell.execDetached(["sh", "-c", 'printf "%s" "$1" | cliphist delete', "sh", r.line])
        clips = clips.filter(c => c.id !== r.id)
    }

    function score(e, q) {
        const n = (e.name || "").toLowerCase()
        if (!q) return 1
        let s = 0
        if (n.startsWith(q)) s = 100
        else if (n.split(/[\s\-_.]+/).some(w => w.startsWith(q))) s = 80
        else if (n.includes(q)) s = 60
        else {
            const ini = n.split(/[\s\-_.]+/).map(w => w[0]).join("")
            if (q.length > 1 && ini.startsWith(q)) s = 55
            else {
                const extra = [(e.genericName || ""), (e.comment || ""), (e.keywords || []).join(" "),
                               (e.categories || []).join(" ")].join(" ").toLowerCase()
                if (extra.includes(q)) s = 30
            }
        }
        return s
    }
    readonly property var results: {
        const q = query.trim().toLowerCase()
        if (mode === "calc") {
            const expr = query.slice(1).replace(/\^/g, "**").replace(/,/g, ".")
            let val = ""
            if (/^[0-9+\-*/().%\s*]+$/.test(expr) && expr.trim()) {
                try { const v = Function('"use strict"; return (' + expr + ")")(); if (isFinite(v)) val = "" + Math.round(v * 1e10) / 1e10 } catch (e) {}
            }
            return [{ key: "calc:" + val, kind: "calc", name: val === "" ? "…" : "= " + val, sub: query.slice(1).trim() || "type an expression", value: val, tag: "CALC" }]
        }
        if (mode === "run")
            return [{ key: "run:" + query, kind: "run", name: query.slice(1).trim() || "…", sub: "run in a shell", tag: "RUN" }]
        if (mode === "emoji") {
            const q = query.slice(4).trim().toLowerCase()
            const out = []
            for (let i = 0; i < emojis.length; i++) {
                const e = emojis[i], n = e.name || ""
                let s = 0
                if (!q) s = 1
                else if (n.startsWith(q)) s = 100
                else if (n.split(" ").some(w => w.startsWith(q))) s = 80
                else if ((e.keywords || []).some(k => k.startsWith(q))) s = 60
                else if (n.includes(q)) s = 40
                if (s <= 0) continue
                const u = usage["emo:" + e.emoji] || 0
                out.push({ key: "emo:" + e.emoji, kind: "emoji", glyph: e.emoji, name: n.replace(/^./, c => c.toUpperCase()),
                           sub: (e.keywords || []).join("  ·  "), tag: (e.category || "emoji").toUpperCase().slice(0, 10),
                           uses: u, rank: s + Math.log(1 + u) * (q ? 6 : 30), i: i })
            }
            out.sort((a, b) => b.rank - a.rank || a.i - b.i)
            return out.slice(0, 60)
        }
        if (mode === "clip") {
            if (clipMissing)
                return [{ key: "clip:missing", kind: "note", name: "cliphist is not installed",
                          sub: "sudo pacman -S cliphist  ·  systemctl --user enable --now futist-clipboard", tag: "SETUP" }]
            const q = query.slice(5).trim().toLowerCase()
            return clips.filter(c => !q || c.text.toLowerCase().includes(q)).slice(0, 80).map(c => {
                const img = c.text.match(/^\[\[ binary data (.+?) \]\]$/)
                return { key: "clip:" + c.id, kind: "clip", id: c.id, line: c.line, image: !!img,
                         name: img ? "Image" : c.text.replace(/\s+/g, " ").trim(),
                         sub: img ? img[1].toUpperCase() : "#" + c.id, tag: img ? "IMAGE" : "TEXT" }
            })
        }
        if (mode === "provider")
            return [{ key: "prov:" + query, kind: "provider", name: query, sub: "open in Noctalia's launcher (emoji, clipboard, …)", tag: "NOCT" }]
        const out = []
        for (const e of DesktopEntries.applications.values) {
            if (e.noDisplay) continue
            const s = score(e, q)
            if (s <= 0) continue
            const u = usage[e.id] || 0
            out.push({ key: "app:" + e.id, kind: "app", entry: e, name: e.name, sub: e.genericName || e.comment || "",
                       tag: ((e.categories || []).find(c => !["GTK", "Qt", "KDE", "GNOME", "Application"].includes(c)) || "APP").toUpperCase().slice(0, 10),
                       uses: u, rank: s + Math.log(1 + u) * (q ? 6 : 30) })
        }
        out.sort((a, b) => b.rank - a.rank || a.name.localeCompare(b.name))
        return out.slice(0, 60)
    }
    onQueryChanged: sel = 0
    function setQuery(t) { input.text = t; input.cursorPosition = t.length }

    function activate(i) {
        const r = results[i]
        if (!r) return
        if (r.kind === "app") {
            bump(r.entry.id)
            Quickshell.execDetached(["uwsm", "app", "--", r.entry.id + ".desktop"])
        } else if (r.kind === "calc") {
            if (r.value === "") return
            Quickshell.execDetached(["wl-copy", r.value])
        } else if (r.kind === "run") {
            if (!r.name || r.name === "…") return
            Quickshell.execDetached(["uwsm", "app", "--", "sh", "-c", r.name])
        } else if (r.kind === "emoji") {
            bump("emo:" + r.glyph)
            Quickshell.execDetached(["wl-copy", r.glyph])
        } else if (r.kind === "clip") {
            Quickshell.execDetached(["sh", "-c", 'printf "%s" "$1" | cliphist decode | wl-copy', "sh", r.line])
        } else if (r.kind === "note") {
            return
        } else if (r.kind === "provider") {
            Quickshell.execDetached(["noctalia", "msg", "panel-open", "launcher", query])
        }
        Panels.close()
    }

    onShownChanged: {
        if (shown) {
            query = ""; sel = 0
            input.text = ""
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
    // rows slide in one after another only right after the panel opens; while typing they just appear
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
        height: head.height + searchRow.height + list.height + foot.height + 6
        y: Theme.height + 36
        // open: slides in from the left edge; close: short slide back + fade (both strong ease-out)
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
        MouseArea { anchors.fill: parent }   // swallow clicks so the scrim doesn't close us

        // body
        Rectangle {
            anchors { left: parent.left; right: parent.right; top: head.bottom; bottom: parent.bottom }
            anchors.topMargin: -2
            color: Theme.bg
            border.width: 1
            border.color: Theme.line
        }
        // scanlines over the body
        Column {
            anchors { left: parent.left; right: parent.right; top: head.bottom; bottom: parent.bottom }
            clip: true; opacity: 0.18
            Repeater { model: Math.ceil(panel.height / 3); Rectangle { width: panel.width; height: 1; color: "#000000"; y: index * 3 } }
        }

        // header: slanted accent strip with the title knocked out of it
        Item {
            id: head
            width: parent.width; height: 78
            CornerSlant { span: parent.width; height: parent.height; lean: 18; fill: Theme.accent }   // hooks over the corner
            // dark notch carrying the panel number
            Slant { x: parent.width - 118; y: 10; width: 84; height: parent.height - 20; lean: 14; fill: Theme.bg }
            Item {
                x: 16 + headGlitch.jolt * 0.6; anchors.verticalCenter: parent.verticalCenter
                width: title.implicitWidth; height: title.implicitHeight
                Text { x: -4; text: title.text; font: title.font; color: "#ff4060"; opacity: headGlitch.steps > 0 ? 0.8 : 0 }
                Text { x: 4; text: title.text; font: title.font; color: "#38f0ff"; opacity: headGlitch.steps > 0 ? 0.8 : 0 }
                Text {
                    id: title
                    text: win.mode === "emoji" ? "EMOJI" : win.mode === "clip" ? "CLIPS" : "LAUNCH"
                    color: Theme.bg
                    font { family: Theme.cond; pixelSize: 54; bold: true; italic: true; letterSpacing: 1 }
                }
            }
            Text {
                x: 290; y: 18
                text: "FUTIST // SYS.LINK"
                color: Theme.bg
                font { family: Theme.mono; pixelSize: 11; bold: true; letterSpacing: 3 }
            }
            Text {
                x: 290; y: 40
                text: win.mode === "emoji" ? win.emojis.length + " GLYPHS INDEXED"
                    : win.mode === "clip" ? (win.clipMissing ? "HISTORY OFFLINE" : win.clips.length + " CLIPS STORED")
                    : DesktopEntries.applications.values.filter(e => !e.noDisplay).length + " MODULES INDEXED"
                color: Theme.bg; opacity: 0.75
                font { family: Theme.mono; pixelSize: 10; letterSpacing: 2 }
            }
            Text {
                anchors { right: parent.right; rightMargin: 52; verticalCenter: parent.verticalCenter }
                text: "01"
                color: Theme.accent
                font { family: Theme.cond; pixelSize: 30; bold: true; italic: true }
            }
            Glitch { id: headGlitch }
        }

        // search line
        Item {
            id: searchRow
            anchors.top: head.bottom
            width: parent.width; height: 64
            Text {
                id: prompt
                x: 26; anchors.verticalCenter: parent.verticalCenter
                text: ">"
                color: Theme.accent
                font { family: Theme.mono; pixelSize: 22; bold: true }
            }
            TextInput {
                id: input
                x: 54; anchors.verticalCenter: parent.verticalCenter
                width: parent.width - 54 - 130
                color: Theme.ink
                font { family: Theme.mono; pixelSize: 20 }
                selectionColor: Theme.accent
                cursorDelegate: Rectangle { width: 11; color: Theme.accent; visible: blink.on }
                onTextChanged: win.query = text
                Keys.onPressed: ev => {
                    if (ev.key === Qt.Key_Escape) { Panels.close(); ev.accepted = true }
                    else if (ev.key === Qt.Key_Down || (ev.key === Qt.Key_Tab && !(ev.modifiers & Qt.ShiftModifier))) {
                        win.sel = Math.min(win.results.length - 1, win.sel + 1); ev.accepted = true }
                    else if (ev.key === Qt.Key_Up || ev.key === Qt.Key_Backtab) { win.sel = Math.max(0, win.sel - 1); ev.accepted = true }
                    else if (ev.key === Qt.Key_PageDown) { win.sel = Math.min(win.results.length - 1, win.sel + win.maxRows); ev.accepted = true }
                    else if (ev.key === Qt.Key_PageUp) { win.sel = Math.max(0, win.sel - win.maxRows); ev.accepted = true }
                    else if (ev.key === Qt.Key_Return || ev.key === Qt.Key_Enter) { win.activate(win.sel); ev.accepted = true }
                    else if (ev.key === Qt.Key_Delete && (ev.modifiers & Qt.ShiftModifier) && win.mode === "clip" && win.results[win.sel]) {
                        win.dropClip(win.results[win.sel]); ev.accepted = true }
                }
                Text {
                    visible: !input.text
                    text: "search modules   = calc   > run   /emo   /clip"
                    color: Theme.ink2; opacity: 0.6
                    font { family: Theme.mono; pixelSize: 16 }
                    anchors.verticalCenter: parent.verticalCenter
                    x: 16
                }
            }
            QtObject { id: blink; property bool on: true }
            Timer { interval: 530; running: win.shown; repeat: true; onTriggered: blink.on = !blink.on }
            // mode tag
            Rectangle {
                anchors { right: parent.right; rightMargin: 24; verticalCenter: parent.verticalCenter }
                width: modeText.implicitWidth + 18; height: 22
                color: win.mode === "apps" ? "transparent" : Theme.accent
                border.width: 1; border.color: win.mode === "apps" ? Theme.line : Theme.accent
                Text {
                    id: modeText
                    anchors.centerIn: parent
                    text: win.mode === "apps" ? win.results.length + " HITS" : win.mode.toUpperCase()
                    color: win.mode === "apps" ? Theme.ink2 : Theme.onAccent
                    font { family: Theme.mono; pixelSize: 10; bold: true; letterSpacing: 1.5 }
                }
            }
            Rectangle { anchors.bottom: parent.bottom; x: 20; width: parent.width - 40; height: 1; color: Theme.line }
        }

        // results
        ListView {
            id: list
            anchors.top: searchRow.bottom
            anchors.topMargin: 6
            x: 10
            width: parent.width - 20
            height: Math.max(1, Math.min(win.maxRows, count)) * win.rowH
            clip: true
            // ScriptModel keeps rows that are still in the results instead of rebuilding the list per keystroke
            model: ScriptModel { values: win.results; objectProp: "key" }
            currentIndex: win.sel
            highlightMoveDuration: 0          // keyboard navigation: the highlight follows instantly
            highlightResizeDuration: 0
            boundsBehavior: Flickable.StopAtBounds
            highlight: Item {
                Rectangle { anchors.fill: parent; color: Theme.hover }
                Slant { width: 10; height: 50; lean: 4; fill: Theme.accent; anchors.verticalCenter: parent.verticalCenter }
            }
            delegate: Item {
                id: row
                required property var modelData
                required property int index
                readonly property bool cur: index === win.sel
                width: list.width; height: win.rowH
                // staggered entry: rows slide in from the left one after another
                property real enter: 0
                opacity: enter
                transform: Translate { x: (1 - row.enter) * (win.staggering ? -60 : -12) }
                function reveal() { enter = 0; anim.restart() }
                Component.onCompleted: reveal()
                Connections { target: win; function onShownChanged() { if (win.shown) row.reveal() } }
                SequentialAnimation {
                    id: anim
                    PauseAnimation { duration: win.staggering ? Math.min(row.index, 8) * Theme.stagger * 0.6 : 0 }
                    NumberAnimation { target: row; property: "enter"; to: 1; duration: win.staggering ? Theme.base : Theme.fast
                                      easing.type: Easing.BezierSpline; easing.bezierCurve: Theme.easeOut }
                }

                Item {
                    id: iconBox
                    x: 28; anchors.verticalCenter: parent.verticalCenter
                    width: 34; height: 34
                    IconImage {
                        anchors.fill: parent
                        visible: row.modelData.kind === "app"
                        source: row.modelData.kind !== "app" ? ""
                                : (row.modelData.entry.icon || "").startsWith("/") ? "file://" + row.modelData.entry.icon
                                : Quickshell.iconPath(row.modelData.entry.icon, "application-x-executable")
                        asynchronous: true
                    }
                    Text {
                        anchors.centerIn: parent
                        visible: row.modelData.kind !== "app"
                        readonly property bool emo: row.modelData.kind === "emoji"
                        text: emo ? row.modelData.glyph
                            : row.modelData.kind === "clip" ? (row.modelData.image ? "▣" : "¶")
                            : row.modelData.kind === "note" ? "!"
                            : row.modelData.kind === "calc" ? "=" : (row.modelData.kind === "run" ? ">" : "/")
                        color: Theme.accent
                        font { family: emo ? "Noto Color Emoji" : Theme.mono; pixelSize: emo ? 26 : 24; bold: !emo }
                    }
                }
                Column {
                    x: 76; anchors.verticalCenter: parent.verticalCenter
                    width: parent.width - 76 - 170
                    spacing: 2
                    Text {
                        width: parent.width; elide: Text.ElideRight
                        text: row.modelData.name
                        color: row.cur ? Theme.accent : Theme.ink
                        font { family: Theme.mono; pixelSize: 15; bold: true }
                    }
                    Text {
                        width: parent.width; elide: Text.ElideRight
                        text: row.modelData.sub
                        color: Theme.ink2
                        font { family: Theme.mono; pixelSize: 11 }
                    }
                }
                Text {
                    anchors { right: parent.right; rightMargin: 22; top: parent.top; topMargin: 13 }
                    text: row.modelData.tag
                    color: row.cur ? Theme.accent : Theme.ink2
                    font { family: Theme.mono; pixelSize: 9; bold: true; letterSpacing: 1.6 }
                }
                Text {
                    anchors { right: parent.right; rightMargin: 22; bottom: parent.bottom; bottomMargin: 13 }
                    visible: (row.modelData.uses || 0) > 0
                    text: "x" + (row.modelData.uses || 0)
                    color: Theme.ink2; opacity: 0.7
                    font { family: Theme.mono; pixelSize: 10 }
                }
                Rectangle { anchors.bottom: parent.bottom; x: 76; width: parent.width - 96; height: 1; color: Theme.line; opacity: 0.5 }
                MouseArea {
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onEntered: win.sel = row.index
                    onClicked: win.activate(row.index)
                }
            }
            Text {
                visible: list.count === 0
                anchors.centerIn: parent
                text: "NO SIGNAL"
                color: Theme.ink2
                font { family: Theme.mono; pixelSize: 12; letterSpacing: 3 }
            }
        }

        // footer
        Item {
            id: foot
            anchors.top: list.bottom
            width: parent.width; height: 40
            Rectangle { x: 20; width: parent.width - 40; height: 1; color: Theme.line }
            Text {
                x: 26; anchors.verticalCenter: parent.verticalCenter
                text: win.mode === "clip" ? "↑↓ SELECT   ⏎ COPY   ⇧DEL REMOVE   ESC CLOSE"
                    : win.mode === "emoji" || win.mode === "calc" ? "↑↓ SELECT   ⏎ COPY   ESC CLOSE"
                    : "↑↓ SELECT   ⏎ LAUNCH   ESC CLOSE"
                color: Theme.ink2
                font { family: Theme.mono; pixelSize: 10; letterSpacing: 1.6 }
            }
            Slant {
                anchors { right: parent.right; rightMargin: 24; verticalCenter: parent.verticalCenter }
                width: 120; height: 8; lean: 3
                fill: Theme.warm
            }
        }

    }
}

import Quickshell
import Quickshell.Wayland
import QtQuick

// SETTINGS: edits ~/.config/futist/futist.toml (FutistConf) and applies each change at once
// (`futist-conf set … && futist-conf apply`: Hyprland apps, services, wallpaper/lock re-render).
// Opens with `qs -c futist-bar ipc call settings toggle`, the control center's SETTINGS link,
// or "Futist Settings" in the launcher.
PanelWindow {
    id: win
    screen: Panels.screen
    anchors { top: true; bottom: true; left: true; right: true }
    exclusiveZone: -1
    color: "transparent"
    WlrLayershell.namespace: "futist-settings"
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.keyboardFocus: shown ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None
    visible: shown || closeAnim.running

    readonly property bool shown: Panels.open === "settings"
    readonly property int panelW: 780
    readonly property int rowH: 60
    readonly property var tabs: ["you", "hardware", "apps", "features"]
    readonly property var tabLabel: ({ you: "YOU", hardware: "HARDWARE", apps: "APPS", features: "FEATURES" })
    readonly property string tab: tabs.includes(Panels.page) ? Panels.page : "you"
    readonly property var det: FutistConf.conf.detect || ({ gpus: [] })
    property string status: ""              // footer: SAVING… / SAVED

    function raw(key) {
        const p = key.split("."), r = FutistConf.conf.raw
        return r && r[p[0]] ? r[p[0]][p[1]] : ""
    }
    function put(key, value) {
        if (raw(key) === value) return
        status = "SAVING…"
        FutistConf.set(key, value)
    }
    Connections { target: FutistConf; function onConfChanged() { if (win.status) { win.status = "SAVED  ·  APPLIED"; statusTimer.restart() } } }
    Timer { id: statusTimer; interval: 2500; onTriggered: win.status = "" }

    // what each tab shows; type: text | choice | toggle | action | app
    readonly property var fields: ({
        you: [
            { key: "identity.name", label: "NAME", type: "text", ph: (Quickshell.env("USER") || "").toUpperCase(),
              hint: "SHOWN AS NAME @ MACHINE IN CONTROL, SESSION AND LOCK" },
            { key: "identity.host", label: "MACHINE", type: "text", ph: det.host || "",
              hint: "ON THE WALLPAPER, PORTRAIT, LOCK SCREEN AND BOOT SPLASH" },
            { key: "themes", label: "COLOUR SCHEME", type: "action", action: "OPEN THEMES",
              hint: "THE FUTIST PALETTES, LIGHT AND DARK" }
        ],
        hardware: [
            { key: "hardware.gpu", label: "NVIDIA READOUTS", type: "choice",
              options: [["auto", "AUTO"], ["nvidia", "ON"], ["none", "OFF"]],
              hint: "BAR GPU / VRAM, PROCS TABS  ·  " + (det.nvidia ? "NVIDIA CARD FOUND" : "NO NVIDIA CARD FOUND") },
            { key: "hardware.desktop_gpu", label: "DESKTOP GPU", type: "choice",
              options: [["", "DEFAULT"]].concat((det.gpus || []).map(g => [g.pci, g.name.toUpperCase()])),
              hint: "DRAW ON THIS GPU WHEN A MONITOR IS PLUGGED INTO IT  ·  NEXT LOGIN" },
            { key: "hardware.gpu_label", label: "GPU NAME", type: "text", ph: det.gpu_label || "", hint: "WALLPAPER FOOTER  ·  EMPTY = DETECTED" },
            { key: "hardware.cpu_label", label: "CPU NAME", type: "text", ph: det.cpu_label || "", hint: "WALLPAPER FOOTER  ·  EMPTY = DETECTED" },
            { key: "hardware.keyboard", label: "KEYBOARD LIGHTING", type: "choice",
              options: [["none", "NONE"], ["k8pro", "KEYCHRON K8 PRO"]], hint: "PER-KEY LIGHT THAT FOLLOWS THE THEME AND THE MUSIC" }
        ],
        apps: [
            { key: "apps.terminal", label: "TERMINAL", type: "app", ph: "kitty", hint: "SUPER + ENTER  ·  INSTALLED APPS, OR OTHER…" },
            { key: "apps.files", label: "FILE MANAGER", type: "app", ph: "nautilus", hint: "SUPER + E  ·  INSTALLED APPS, OR OTHER…" },
            { key: "apps.browser", label: "BROWSER", type: "app", ph: "firefox", hint: "SUPER + W  ·  INSTALLED APPS, OR OTHER…" },
            { key: "apps.editor", label: "TEXT EDITOR", type: "app", ph: "gnome-text-editor", hint: "SUPER + T  ·  INSTALLED APPS, OR OTHER…" },
            { key: "apps.calculator", label: "CALCULATOR", type: "app", ph: "gnome-calculator", hint: "SUPER + C  ·  INSTALLED APPS, OR OTHER…" }
        ],
        features: [
            { key: "features.portrait", label: "PORTRAIT PANEL", type: "toggle", hint: "LIVE CHARACTER ON THE DESKTOP, REACTS TO MUSIC" },
            { key: "features.gamemode", label: "GAME MODE", type: "toggle", hint: "PAUSES EFFECTS WHILE A FULLSCREEN GAME RUNS" },
            { key: "features.agents", label: "AGENTS CELL", type: "toggle", hint: "CLAUDE CODE / ANTIGRAVITY STATUS IN THE BAR" },
            { key: "features.comfy_watch", label: "COMFYUI WATCH", type: "toggle", hint: "COMFYUI JOB PROGRESS IN THE AGENTS CELL" }
        ]
    })

    onShownChanged: {
        if (shown) {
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
    function setTab(t) { Panels.page = t; keys.forceActiveFocus() }

    Rectangle {
        anchors.fill: parent
        color: "#000000"
        opacity: win.shown ? 0.35 : 0
        Behavior on opacity { NumberAnimation { duration: Theme.quick } }
        MouseArea { anchors.fill: parent; onClicked: Panels.close() }
    }

    Item {
        id: panel
        width: win.panelW
        height: head.height + tabBar.height + body.height + foot.height + 6
        x: (win.width - width) / 2
        y: Math.max(Theme.height + 10, (win.height - 620) / 2)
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
        MouseArea { anchors.fill: parent; onClicked: keys.forceActiveFocus() }   // clicking empty space leaves a field

        Item {
            id: keys
            focus: true
            Keys.onPressed: ev => {
                const k = ev.key
                if (k === Qt.Key_Escape) Panels.close()
                else if (k === Qt.Key_Tab || k === Qt.Key_Backtab) {
                    const d = (k === Qt.Key_Backtab || (ev.modifiers & Qt.ShiftModifier)) ? -1 : 1
                    win.setTab(win.tabs[(win.tabs.indexOf(win.tab) + d + win.tabs.length) % win.tabs.length])
                }
                else if (k >= Qt.Key_1 && k < Qt.Key_1 + win.tabs.length) win.setTab(win.tabs[k - Qt.Key_1])
                else return
                ev.accepted = true
            }
        }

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
                Text { id: title; text: "SETTINGS"; color: Theme.bg
                       font { family: Theme.cond; pixelSize: 48; bold: true; italic: true; letterSpacing: 1 } }
            }
            Text { x: 270; y: 16; text: "FUTIST // CONFIG"; color: Theme.bg
                   font { family: Theme.mono; pixelSize: 11; bold: true; letterSpacing: 3 } }
            Text { x: 270; y: 36; text: "~/.config/futist/futist.toml"; color: Theme.bg; opacity: 0.75
                   font { family: Theme.mono; pixelSize: 10; letterSpacing: 1 } }
            Text {
                anchors { right: parent.right; rightMargin: 58; verticalCenter: parent.verticalCenter }
                text: String(win.tabs.indexOf(win.tab) + 1).padStart(2, "0")
                color: Theme.accent
                font { family: Theme.cond; pixelSize: 30; bold: true; italic: true }
            }
            Glitch { id: headGlitch }
        }

        // tabs
        Item {
            id: tabBar
            anchors.top: head.bottom
            width: parent.width; height: 52
            Row {
                x: 20; anchors.verticalCenter: parent.verticalCenter
                spacing: 6
                Repeater {
                    model: win.tabs
                    Item {
                        id: tb
                        required property string modelData
                        required property int index
                        readonly property bool cur: win.tab === modelData
                        width: lbl.implicitWidth + 44; height: 26
                        Slant { anchors.fill: parent; lean: 7
                                fill: tb.cur ? Theme.accent : (tma.containsMouse ? Theme.hover : "transparent")
                                stroke: tb.cur ? "transparent" : Theme.line; strokeWidth: 1
                                Behavior on fill { ColorAnimation { duration: Theme.fast } } }
                        Text { id: lbl; anchors.centerIn: parent; anchors.horizontalCenterOffset: 4; text: win.tabLabel[tb.modelData]
                               color: tb.cur ? Theme.onAccent : Theme.ink2
                               font { family: Theme.mono; pixelSize: 11; bold: true; letterSpacing: 1.6 } }
                        Text { x: 10; anchors.verticalCenter: parent.verticalCenter; text: tb.index + 1; visible: !tb.cur
                               color: Theme.ink2; opacity: 0.5; font { family: Theme.mono; pixelSize: 8 } }
                        MouseArea { id: tma; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                                    onClicked: win.setTab(tb.modelData) }
                    }
                }
            }
            Rectangle { anchors.bottom: parent.bottom; x: 20; width: parent.width - 40; height: 1; color: Theme.line }
        }

        // rows
        Column {
            id: body
            anchors.top: tabBar.bottom
            width: parent.width
            topPadding: 8; bottomPadding: 8
            Repeater {
                model: win.fields[win.tab]
                Item {
                    id: row
                    required property var modelData
                    required property int index
                    readonly property var f: modelData
                    width: body.width; height: win.rowH

                    Slant { x: 12; width: parent.width - 24; height: win.rowH - 6; y: 3; lean: 10
                            fill: rowHover.hovered ? Theme.hover : "transparent" }
                    HoverHandler { id: rowHover }
                    Column {
                        x: 30; anchors.verticalCenter: parent.verticalCenter
                        width: 330; spacing: 3
                        Text { text: row.f.label; color: Theme.ink; font { family: Theme.mono; pixelSize: 12; bold: true; letterSpacing: 1.4 } }
                        Text { width: parent.width; wrapMode: Text.WordWrap; text: row.f.hint; color: Theme.ink2
                               font { family: Theme.mono; pixelSize: 9; letterSpacing: 1 } }
                    }

                    // text field: saves on Enter or when it loses focus
                    Item {
                        visible: row.f.type === "text"
                        x: 380; width: win.panelW - 380 - 30; height: 30
                        anchors.verticalCenter: parent.verticalCenter
                        Slant { anchors.fill: parent; lean: 8; fill: input.activeFocus ? Theme.face : "transparent"
                                stroke: input.activeFocus ? Theme.accent : Theme.line; strokeWidth: 1 }
                        TextInput {
                            id: input
                            x: 16; width: parent.width - 32; anchors.verticalCenter: parent.verticalCenter
                            clip: true
                            text: row.f.type === "text" ? String(win.raw(row.f.key) || "") : ""
                            color: Theme.ink; selectionColor: Theme.accent; selectedTextColor: Theme.onAccent
                            font { family: Theme.mono; pixelSize: 12 }
                            onEditingFinished: win.put(row.f.key, text.trim())
                            Keys.onEscapePressed: { text = String(win.raw(row.f.key) || ""); keys.forceActiveFocus() }
                            Keys.onTabPressed: ev => { keys.forceActiveFocus(); ev.accepted = false }
                        }
                        Text {
                            visible: !input.text && !input.activeFocus
                            x: 16; anchors.verticalCenter: parent.verticalCenter
                            text: row.f.ph ? row.f.ph + "  (DETECTED)" : ""
                            color: Theme.ink2; opacity: 0.7
                            font { family: Theme.mono; pixelSize: 12 }
                        }
                    }

                    // app: installed apps of that kind (from their .desktop files), or OTHER… to type a command
                    AppPicker {
                        visible: row.f.type === "app"
                        x: 380; width: win.panelW - 380 - 30
                        anchors.verticalCenter: parent.verticalCenter
                        options: row.f.type === "app" ? (win.det.apps || {})[row.f.key.split(".")[1]] || [] : []
                        value: row.f.type === "app" ? String(win.raw(row.f.key) || "") : ""
                        placeholder: row.f.ph || ""
                        onPicked: cmd => win.put(row.f.key, cmd)
                    }

                    // choice: one slanted button per option
                    Flow {
                        visible: row.f.type === "choice"
                        x: 380; width: win.panelW - 380 - 30
                        anchors.verticalCenter: parent.verticalCenter
                        spacing: 6
                        Repeater {
                            model: row.f.type === "choice" ? row.f.options : []
                            HudButton {
                                required property var modelData
                                label: modelData[1]
                                accent: String(win.raw(row.f.key)) === modelData[0]
                                onClicked: win.put(row.f.key, modelData[0])
                            }
                        }
                    }

                    HudButton {
                        visible: row.f.type === "toggle"
                        x: 380; anchors.verticalCenter: parent.verticalCenter
                        width: 90
                        readonly property bool on: win.raw(row.f.key) === true
                        label: on ? "ON" : "OFF"
                        accent: on
                        onClicked: win.put(row.f.key, !on)
                    }

                    HudButton {
                        visible: row.f.type === "action"
                        x: 380; anchors.verticalCenter: parent.verticalCenter
                        label: row.f.action || ""
                        onClicked: if (row.f.key === "themes") Panels.show("themes")
                    }
                }
            }
        }

        // footer
        Item {
            id: foot
            anchors.top: body.bottom
            width: parent.width; height: 40
            Rectangle { x: 20; width: parent.width - 40; height: 1; color: Theme.line }
            Text {
                x: 24; anchors.verticalCenter: parent.verticalCenter
                text: "CLICK TO EDIT   ⏎ SAVES   TAB / 1-4 SECTION   ESC CLOSE"
                color: Theme.ink2
                font { family: Theme.mono; pixelSize: 9; letterSpacing: 1.4 }
            }
            Text {
                anchors { right: parent.right; rightMargin: 24; verticalCenter: parent.verticalCenter }
                text: win.status
                color: Theme.accent
                font { family: Theme.mono; pixelSize: 9; bold: true; letterSpacing: 1.6 }
            }
        }
    }
}

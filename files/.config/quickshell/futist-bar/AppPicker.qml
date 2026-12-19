import Quickshell
import QtQuick
import QtQuick.Window

// Pick an installed app (from its .desktop file) or OTHER… to type any command.
// options: [{name, cmd}] (futistconf.installed_apps); value: the stored command; picked(cmd) on change.
// Used by the SETTINGS panel and the setup wizard (futist-export copies it into installer/).
Item {
    id: dd
    property var options: []
    property string value: ""
    property string placeholder: ""
    signal picked(string cmd)

    property bool otherMode: false
    function base(c) {
        const t = String(c || "").trim().split(/\s+/)
        return t[0] === "flatpak" || t[0] === "env" ? t.join(" ") : (t[0] || "").split("/").pop()
    }
    // the stored command matches an option by program name, so extra flags (--new-window) survive
    readonly property int match: {
        const v = dd.value.trim()
        if (!v) return -1
        for (let i = 0; i < options.length; i++)
            if (options[i].cmd === v || base(options[i].cmd) === base(v)) return i
        return -1
    }
    readonly property bool showField: otherMode || (value.trim() !== "" && match < 0)
    implicitHeight: 30

    Item {
        id: btn
        width: dd.showField ? Math.min(200, dd.width * 0.45) : dd.width; height: 30
        Behavior on width { NumberAnimation { duration: Theme.quick; easing.type: Easing.BezierSpline; easing.bezierCurve: Theme.easeOut } }
        Slant { anchors.fill: parent; lean: 8
                fill: ma.containsMouse || pop.visible ? Theme.hover : "transparent"
                stroke: pop.visible ? Theme.accent : Theme.line; strokeWidth: 1 }
        Text {
            x: 16; width: parent.width - 44; anchors.verticalCenter: parent.verticalCenter; elide: Text.ElideRight
            text: dd.showField ? "OTHER"
                : dd.match >= 0 ? dd.options[dd.match].name.toUpperCase()
                : (dd.placeholder ? dd.placeholder.toUpperCase() + "  (DEFAULT)" : "CHOOSE")
            color: dd.match >= 0 || dd.showField ? Theme.ink : Theme.ink2
            font { family: Theme.mono; pixelSize: 12; bold: true }
        }
        Text { anchors.right: parent.right; anchors.rightMargin: 16; anchors.verticalCenter: parent.verticalCenter
               text: pop.visible ? "▴" : "▾"; color: Theme.ink2; font { family: Theme.mono; pixelSize: 12 } }
        MouseArea { id: ma; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                    onClicked: pop.visible = !pop.visible }
    }

    // OTHER: any command
    Item {
        visible: dd.showField
        x: btn.width + 8; width: dd.width - btn.width - 8; height: 30
        Slant { anchors.fill: parent; lean: 8; fill: field.activeFocus ? Theme.face : "transparent"
                stroke: field.activeFocus ? Theme.accent : Theme.line; strokeWidth: 1 }
        TextInput {
            id: field
            x: 16; width: parent.width - 32; anchors.verticalCenter: parent.verticalCenter; clip: true
            text: dd.match < 0 ? dd.value : ""
            onActiveFocusChanged: if (!activeFocus && !text.trim()) dd.otherMode = false   // left empty: back to the list
            color: Theme.ink; selectionColor: Theme.accent; selectedTextColor: Theme.onAccent
            font { family: Theme.mono; pixelSize: 12 }
            onEditingFinished: { const t = text.trim(); if (t && t !== dd.value) dd.picked(t) }
            Keys.onEscapePressed: { text = dd.match < 0 ? dd.value : ""; dd.otherMode = false; focus = false }
        }
        Text { visible: !field.text && !field.activeFocus; x: 16; anchors.verticalCenter: parent.verticalCenter
               text: "TYPE A COMMAND"; color: Theme.ink2; opacity: 0.7; font { family: Theme.mono; pixelSize: 12 } }
    }

    // a click anywhere else in the window closes the list (the popup grab does this too, where it works)
    MouseArea {
        parent: dd.Window.contentItem
        anchors.fill: parent; z: 10000
        visible: pop.visible
        onClicked: pop.visible = false
    }

    PopupWindow {
        id: pop
        anchor.item: btn
        anchor.rect.y: btn.height + 4
        implicitWidth: Math.max(btn.width, 280)
        implicitHeight: list.implicitHeight + 8
        grabFocus: true
        color: "transparent"
        visible: false
        Rectangle { anchors.fill: parent; color: Theme.face; border.color: Theme.line; border.width: 1 }
        Column {
            id: list
            y: 4; width: parent.width
            Repeater {
                model: dd.options.concat([{ name: "OTHER…", cmd: "", other: true }])
                Item {
                    id: opt
                    required property var modelData
                    required property int index
                    readonly property bool sel: modelData.other ? dd.showField : dd.match === index
                    width: list.width; height: 30
                    HoverHandler { id: oh }
                    Slant { x: 6; y: 3; width: parent.width - 12; height: 24; lean: 6
                            fill: opt.sel ? Theme.accent : (oh.hovered ? Theme.hover : "transparent") }
                    Text { x: 20; anchors.verticalCenter: parent.verticalCenter; text: opt.modelData.name.toUpperCase()
                           color: opt.sel ? Theme.onAccent : Theme.ink; font { family: Theme.mono; pixelSize: 11; bold: true; letterSpacing: 1 } }
                    Text { anchors.right: parent.right; anchors.rightMargin: 20; anchors.verticalCenter: parent.verticalCenter
                           width: parent.width * 0.45; horizontalAlignment: Text.AlignRight; elide: Text.ElideLeft
                           text: opt.modelData.cmd; color: opt.sel ? Theme.onAccent : Theme.ink2; font { family: Theme.mono; pixelSize: 10 } }
                    MouseArea {
                        anchors.fill: parent; cursorShape: Qt.PointingHandCursor
                        onClicked: {
                            pop.visible = false
                            if (opt.modelData.other) { dd.otherMode = true; field.forceActiveFocus() }
                            else { dd.otherMode = false; if (dd.match !== opt.index) dd.picked(opt.modelData.cmd) }
                        }
                    }
                }
            }
        }
    }
}

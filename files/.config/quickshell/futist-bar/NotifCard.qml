import Quickshell
import Quickshell.Widgets
import Quickshell.Services.Notifications
import QtQuick

// One notification, drawn as a HUD card. Used by the popups and the history page.
//   popup: true  -> timer bar, auto-hide, hover pauses
Item {
    id: c
    property string key: ""
    property bool popup: false
    property int w: 400
    // keep the last known record so a card that is sliding out after removal still shows its text
    readonly property var found: Notifs.record(key)
    property var lastRec: ({})
    onFoundChanged: if (found) lastRec = found
    readonly property var rec: found || lastRec
    readonly property var n: Notifs.live[key] || null
    readonly property bool critical: rec.urgency === NotificationUrgency.Critical
    readonly property color hot: critical ? Theme.error : Theme.accent
    readonly property string img: (n && n.image) ? n.image : (rec.image || "")
    readonly property var acts: (rec.actions || []).filter(a => a.id !== "default" && a.text)
    readonly property bool hasDefault: (rec.actions || []).some(a => a.id === "default")
    readonly property int life: critical ? 0 : (rec.timeout > 0 ? rec.timeout : (rec.urgency === NotificationUrgency.Low ? 4000 : 7000))
    property real remain: 1
    property bool expanded: false
    signal gone()

    width: w
    height: body.y + body.height + (acts.length && c.n ? 34 : 0) + 14

    // ---- entry: slide in from the right (popups add a short glitch); exit: slide on out + fade
    property real enter: 0
    property real out: 0
    readonly property bool leaving: popup && !!Notifs.leaving[key]
    opacity: enter * (1 - out)
    transform: Translate { x: (1 - c.enter) * (c.popup ? 80 : 16) + c.out * 60 + glitch.jolt }
    Component.onCompleted: { if (found) lastRec = found; enterAnim.start(); if (popup) glitch.burst(3) }
    onLeavingChanged: if (leaving) exitAnim.start()
    NumberAnimation { id: enterAnim; target: c; property: "enter"; to: 1; duration: c.popup ? Theme.base : Theme.quick; easing.type: Easing.BezierSpline; easing.bezierCurve: Theme.easeOut }
    NumberAnimation { id: exitAnim; target: c; property: "out"; to: 1; duration: Theme.quick; easing.type: Easing.BezierSpline; easing.bezierCurve: Theme.easeOut }

    // ---- timer
    NumberAnimation on remain {
        id: drain
        running: c.popup && c.life > 0
        paused: running && (hover.containsMouse || c.leaving)
        from: 1; to: 0; duration: c.life
        onFinished: Notifs.hidePopup(c.key)
    }

    Rectangle { anchors.fill: parent; anchors.topMargin: 10; color: Theme.bg; border.width: 1; border.color: c.critical ? Theme.error : Theme.line }
    // header strip: app + time, hooked over the card's corner (cards need 10 px of room on their left)
    CornerSlant {
        id: strip
        span: Math.min(c.width - 50, appTxt.implicitWidth + 60); height: 24; lean: 10
        fill: c.hot
    }
    Text {
        id: appTxt
        x: 8; y: 5
        text: (c.rec.app || "").toUpperCase() + (c.critical ? "  //  ALERT" : "")
        color: Theme.onAccent
        font { family: Theme.mono; pixelSize: 10; bold: true; letterSpacing: 1.8 }
    }
    Text {
        anchors { right: parent.right; rightMargin: 34 }
        y: 16
        text: Notifs.ago(c.rec.time || 0)
        color: Theme.ink2
        font { family: Theme.mono; pixelSize: 9; letterSpacing: 1.5 }
    }
    // close
    Item {
        anchors { right: parent.right; rightMargin: 8 }
        y: 12; width: 20; height: 20
        Text { anchors.centerIn: parent; text: "×"; color: xMa.containsMouse ? Theme.error : Theme.ink2; font { family: Theme.mono; pixelSize: 11; bold: true } }
        MouseArea { id: xMa; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                    onClicked: c.popup ? Notifs.hidePopup(c.key) : Notifs.drop(c.key, true) }
    }

    // lead: image, else app icon, else a slanted initial
    Item {
        id: lead
        x: 16; y: 36; width: 44; height: 44
        Image {
            id: pic
            anchors.fill: parent
            visible: !!c.img && status === Image.Ready
            source: c.img.startsWith("/") ? "file://" + c.img : c.img
            fillMode: Image.PreserveAspectCrop
            asynchronous: true
            sourceSize: Qt.size(88, 88)
        }
        IconImage {
            id: ico
            anchors.fill: parent; anchors.margins: 4
            visible: !pic.visible && !!c.rec.icon
            source: !c.rec.icon ? "" : c.rec.icon.startsWith("/") ? "file://" + c.rec.icon
                    : c.rec.icon.startsWith("file:") ? c.rec.icon : Quickshell.iconPath(c.rec.icon, true)
            asynchronous: true
        }
        Slant {
            visible: !pic.visible && (!ico.visible || ico.status !== Image.Ready)
            anchors.fill: parent; lean: 10; fill: Theme.face; stroke: Theme.line; strokeWidth: 1
            Text { anchors.centerIn: parent; text: (c.rec.app || "?").charAt(0).toUpperCase(); color: c.hot
                   font { family: Theme.cond; pixelSize: 22; bold: true; italic: true } }
        }
    }
    Column {
        id: body
        x: 74; y: 34; width: c.width - 74 - 16
        spacing: 3
        Text {
            width: parent.width; elide: Text.ElideRight
            text: c.rec.summary || ""
            textFormat: Text.PlainText
            color: Theme.ink; font { family: Theme.mono; pixelSize: 13; bold: true }
        }
        Text {
            width: parent.width
            visible: !!c.rec.body
            text: (c.rec.body || "").replace(/\n/g, "<br>")
            textFormat: Text.StyledText
            wrapMode: Text.Wrap
            maximumLineCount: c.expanded ? 12 : 3
            elide: Text.ElideRight
            color: Theme.ink2; linkColor: Theme.accent
            font { family: Theme.mono; pixelSize: 11 }
            onLinkActivated: l => Quickshell.execDetached(["xdg-open", l])
        }
    }
    // actions (only while the sending app still listens)
    Row {
        visible: c.acts.length > 0 && !!c.n
        x: 74; y: body.y + body.height + 8
        spacing: 8
        Repeater {
            model: c.acts.slice(0, 3)
            HudButton {
                required property var modelData
                required property int index
                label: modelData.text.toUpperCase()
                accent: index === 0
                danger: c.critical && index === 0
                onClicked: Notifs.invoke(c.key, modelData.id)
            }
        }
    }
    // timer bar
    Rectangle {
        visible: c.popup && c.life > 0
        anchors.bottom: parent.bottom; x: 1
        height: 2; width: (c.width - 2) * c.remain
        color: c.hot
    }
    // click: default action, else expand the body; right click dismisses
    MouseArea {
        id: hover
        anchors.fill: parent
        z: -1
        hoverEnabled: true
        acceptedButtons: Qt.LeftButton | Qt.RightButton
        cursorShape: c.hasDefault ? Qt.PointingHandCursor : Qt.ArrowCursor
        onClicked: m => {
            if (m.button === Qt.RightButton) { c.popup ? Notifs.hidePopup(c.key) : Notifs.drop(c.key, true); return }
            if (c.hasDefault && c.n) Notifs.invoke(c.key, "default")
            else c.expanded = !c.expanded
        }
    }
    Glitch { id: glitch }
}

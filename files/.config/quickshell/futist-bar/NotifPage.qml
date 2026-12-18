import Quickshell
import QtQuick

// Control center page: Do Not Disturb, notification history (newest first), clear all.
// Click a card for its default action (or to expand it), ✕ / right click removes it.
Column {
    id: page
    property bool active: false
    property int w: 470
    width: w
    spacing: 8
    onActiveChanged: if (active) Notifs.markSeen()
    Connections { target: Notifs; function onArrived() { if (page.active) Notifs.markSeen() } }

    Item {
        width: page.w - 48; x: 24; height: 58
        Tile {
            width: 120; height: 58
            label: "SILENT"; on: Notifs.dnd
            onToggle: Notifs.setDnd(!Notifs.dnd)
        }
        Column {
            x: 136; anchors.verticalCenter: parent.verticalCenter; spacing: 3
            Text { text: Notifs.history.length + " STORED"
                   color: Theme.ink; font { family: Theme.mono; pixelSize: 14; bold: true } }
            Text { text: Notifs.dnd ? "POPUPS HELD  ·  ALERTS STILL SHOW" : "POPUPS LIVE"
                   color: Theme.ink2; font { family: Theme.mono; pixelSize: 10; letterSpacing: 1.2 } }
        }
        HudButton {
            anchors { right: parent.right; verticalCenter: parent.verticalCenter }
            label: "CLEAR ALL"; danger: true
            enabled: Notifs.history.length > 0
            onClicked: Notifs.clearAll()
        }
    }
    Item {
        width: page.w; height: 22
        Row {
            x: 24; spacing: 8; anchors.verticalCenter: parent.verticalCenter
            Slant { width: 10; height: 10; lean: 3; fill: Theme.warm; anchors.verticalCenter: parent.verticalCenter }
            Text { text: "LOG"; color: Theme.ink2; font { family: Theme.mono; pixelSize: 10; bold: true; letterSpacing: 2.2 } }
        }
    }
    Flickable {
        x: 4; width: page.w - 18          // 10 px extra on the left for the cards' header strips
        height: Math.min(contentHeight, 600)
        contentHeight: list.height
        clip: true
        boundsBehavior: Flickable.StopAtBounds
        Column {
            id: list
            x: 10
            width: parent.width - 10
            spacing: 10
            Repeater {
                model: ScriptModel { values: page.active || page.visible ? Notifs.history.map(r => r.key) : [] }
                NotifCard {
                    required property string modelData
                    key: modelData
                    w: list.width
                }
            }
        }
    }
    Text {
        visible: Notifs.history.length === 0
        x: 24; text: "NO TRAFFIC"
        color: Theme.ink2; font { family: Theme.mono; pixelSize: 11; letterSpacing: 3 }
    }
}

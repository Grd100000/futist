import Quickshell
import Quickshell.Bluetooth
import QtQuick

// Control center page: Bluetooth radio, paired devices, and devices found while the page is open.
Column {
    id: page
    property bool active: false
    property int w: 470
    width: w
    spacing: 8

    readonly property var adapter: Bluetooth.defaultAdapter
    readonly property var devices: {
        if (!adapter) return []
        return adapter.devices.values
            .filter(d => d.paired || d.connected || (d.name && d.name !== d.address && d.name.replace(/[-:]/g, "") !== d.address.replace(/:/g, "")))
            .sort((a, b) => (b.connected - a.connected) || (b.paired - a.paired) || a.name.localeCompare(b.name))
    }
    property string openAddr: ""
    Binding { target: page.adapter; property: "discovering"; value: page.active && page.adapter && page.adapter.enabled; when: page.adapter !== null }
    onActiveChanged: if (active) openAddr = ""

    function kind(icon) {
        const k = (icon || "").replace(/^audio-/, "").replace(/^input-/, "")
        return ({ "headset": "HEADSET", "headphones": "HEADPHONES", "card": "AUDIO", "speakers": "SPEAKER", "keyboard": "KEYBOARD",
                  "mouse": "MOUSE", "gaming": "GAMEPAD", "phone": "PHONE", "computer": "COMPUTER", "tablet": "TABLET" })[k] || "DEVICE"
    }

    Item {
        width: page.w - 48; x: 24; height: 58
        Tile {
            width: 120; height: 58
            label: "BLUETOOTH"; on: !!page.adapter && page.adapter.enabled
            onToggle: if (page.adapter) page.adapter.enabled = !page.adapter.enabled
        }
        Column {
            x: 136; anchors.verticalCenter: parent.verticalCenter; spacing: 3
            Text { text: page.adapter ? page.adapter.name.toUpperCase() : "NO ADAPTER"
                   color: Theme.ink; font { family: Theme.mono; pixelSize: 14; bold: true } }
            Text {
                text: page.adapter ? [page.devices.filter(d => d.connected).length + " LINKED",
                                      page.adapter.discovering ? "SCANNING" : ""].filter(x => x).join("  ·  ") : ""
                color: Theme.ink2; font { family: Theme.mono; pixelSize: 10; letterSpacing: 1.2 }
            }
        }
    }

    // pairing question from futist-bt-agent (a controller plugged in by cable, a passkey to compare…)
    Item {
        visible: BtAgent.asking
        width: page.w; height: visible ? askCol.implicitHeight + 24 : 0
        Slant { x: 16; y: 4; width: page.w - 32; height: parent.height - 8; lean: 10
                fill: Theme.face; stroke: Theme.accent; strokeWidth: 1 }
        Column {
            id: askCol
            x: 36; y: 14; width: page.w - 72; spacing: 8
            Text { text: "PAIRING  //  " + (BtAgent.req.name || "").toUpperCase(); color: Theme.accent
                   font { family: Theme.mono; pixelSize: 11; bold: true; letterSpacing: 2 } }
            Text { width: parent.width; wrapMode: Text.WordWrap; text: BtAgent.question; color: Theme.ink
                   font { family: Theme.mono; pixelSize: 11; letterSpacing: 1.2 } }
            Text { visible: !!BtAgent.req.code; text: BtAgent.req.code || ""; color: Theme.ink
                   font { family: Theme.mono; pixelSize: 26; bold: true; letterSpacing: 6 } }
            Item {
                visible: BtAgent.needsPin; width: 200; height: visible ? 30 : 0
                Slant { anchors.fill: parent; lean: 8; fill: "transparent"; stroke: pin.activeFocus ? Theme.accent : Theme.line; strokeWidth: 1 }
                TextInput { id: pin; x: 14; width: parent.width - 28; anchors.verticalCenter: parent.verticalCenter
                            color: Theme.ink; font { family: Theme.mono; pixelSize: 13 }
                            onAccepted: BtAgent.answer("yes", text) }
            }
            Row {
                spacing: 8
                HudButton { visible: BtAgent.needsAnswer; label: BtAgent.needsPin ? "PAIR" : "ALLOW"; accent: true
                            onClicked: BtAgent.answer("yes", pin.text) }
                HudButton { visible: BtAgent.needsAnswer; label: "REJECT"; danger: true; onClicked: BtAgent.answer("no") }
                HudButton { visible: !BtAgent.needsAnswer; label: "DONE"; onClicked: BtAgent.clear() }
            }
        }
    }

    Item {
        width: page.w; height: 26
        Row {
            x: 24; spacing: 8; anchors.verticalCenter: parent.verticalCenter
            Slant { width: 10; height: 10; lean: 3; fill: Theme.warm; anchors.verticalCenter: parent.verticalCenter }
            Text { text: "DEVICES  //  " + page.devices.length; color: Theme.ink2
                   font { family: Theme.mono; pixelSize: 10; bold: true; letterSpacing: 2.2 } }
        }
    }
    Flickable {
        x: 10; width: page.w - 20
        height: Math.min(contentHeight, 430)
        contentHeight: list.height
        clip: true
        boundsBehavior: Flickable.StopAtBounds
        Column {
            id: list
            width: parent.width
            Repeater {
                model: ScriptModel { values: page.adapter && page.adapter.enabled ? page.devices : [] }
                HudRow {
                    id: row
                    required property var modelData
                    readonly property var d: modelData
                    property bool wantConnect: false
                    title: d.name
                    sub: d.connected ? "CONNECTED" : (d.paired ? "PAIRED" : "NEW  ·  " + d.address)
                    tag: page.kind(d.icon)
                    tag2: d.batteryAvailable ? "BAT " + Math.round(d.battery * 100) + "%" : ""
                    current: d.connected
                    busy: d.pairing || d.state === BluetoothDeviceState.Connecting || d.state === BluetoothDeviceState.Disconnecting
                    expanded: page.openAddr === d.address
                    Item {
                        width: 32; height: 32
                        Slant { anchors.centerIn: parent; width: 24; height: 24; lean: 6
                                fill: row.d.connected ? Theme.accent : "transparent"; stroke: row.d.connected ? "transparent" : Theme.line; strokeWidth: 1 }
                        Text { anchors.centerIn: parent; text: row.tag.charAt(0); color: row.d.connected ? Theme.onAccent : Theme.ink2
                               font { family: Theme.mono; pixelSize: 11; bold: true } }
                    }
                    // known devices open a tray (connect / disconnect, forget); new ones pair and connect
                    onClicked: {
                        if (d.connected || d.paired) page.openAddr = expanded ? "" : d.address
                        else { wantConnect = true; d.trusted = true; d.pair() }
                    }
                    // finish a fresh pairing by connecting
                    Connections {
                        target: row.d
                        function onPairedChanged() { if (row.d.paired && row.wantConnect) { row.wantConnect = false; row.d.connect() } }
                    }
                    tray: Row {
                        spacing: 8
                        HudButton { label: row.d.connected ? "DISCONNECT" : "CONNECT"
                                    onClicked: { if (row.d.connected) row.d.disconnect(); else { row.d.connect(); page.openAddr = "" } } }
                        HudButton { label: "FORGET"; danger: true; onClicked: { row.d.forget(); page.openAddr = "" } }
                    }
                }
            }
        }
    }
    Text {
        visible: !page.adapter || !page.adapter.enabled || page.devices.length === 0
        x: 24; text: !page.adapter ? "NO ADAPTER" : (!page.adapter.enabled ? "RADIO OFF" : "SEARCHING…")
        color: Theme.ink2; font { family: Theme.mono; pixelSize: 11; letterSpacing: 3 }
    }
}

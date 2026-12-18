import Quickshell
import Quickshell.Io
import Quickshell.Networking
import QtQuick

// Control center page: Wi-Fi radio, current link, nearby networks.
// Click a network: known/open ones connect, secured ones ask for the password inline.
Column {
    id: page
    property bool active: false
    property int w: 470
    width: w
    spacing: 8

    readonly property var devs: Networking.devices.values
    readonly property var wifiDev: devs.find(d => d.type === DeviceType.Wifi) || null
    readonly property var wiredDev: devs.find(d => d.type === DeviceType.Wired) || null
    readonly property var sorted: {
        if (!wifiDev) return []
        const seen = {}
        return wifiDev.networks.values.filter(n => n.name && !seen[n.name] && (seen[n.name] = true))
            .sort((a, b) => (b.connected - a.connected) || (b.known - a.known) || (b.signalStrength - a.signalStrength))
    }
    property string openName: ""
    // what the list shows: the sorted list, except that while a row is open (typing a password)
    // the order is frozen so rows don't shuffle under the cursor; new networks go to the end
    property var nets: []
    function refreshOrder() {
        if (!openName) { nets = sorted; return }
        const keep = nets.filter(n => sorted.includes(n))
        nets = keep.concat(sorted.filter(n => !keep.includes(n)))
    }
    onSortedChanged: refreshOrder()
    onOpenNameChanged: refreshOrder()
    Component.onCompleted: refreshOrder()
    property string ip: ""

    // keep scanning only while the page is on screen
    Binding { target: page.wifiDev; property: "scannerEnabled"; value: page.active; when: page.wifiDev !== null }

    Process {
        id: ipProc
        command: ["sh", "-c", "ip -4 -o route get 1.1.1.1 2>/dev/null | sed -n 's/.* src \\([0-9.]*\\).*/\\1/p'"]
        stdout: StdioCollector { onStreamFinished: page.ip = text.trim() }
    }
    onActiveChanged: if (active) { openName = ""; ipProc.running = true }

    function secured(n) { return n.security !== WifiSecurityType.Open && n.security !== WifiSecurityType.Owe }
    function secName(n) {
        const s = n.security
        return s === WifiSecurityType.Open ? "OPEN" : s === WifiSecurityType.Owe ? "OWE"
             : s === WifiSecurityType.Sae ? "WPA3" : (s === WifiSecurityType.Wpa2Eap || s === WifiSecurityType.WpaEap) ? "ENTERPRISE"
             : s === WifiSecurityType.Wpa3SuiteB192 ? "WPA3-E" : "WPA2"
    }

    // ---- radio + status
    Item {
        width: page.w - 48; x: 24; height: 58
        Tile {
            id: radio
            width: 120; height: 58
            label: "WI-FI"; on: Networking.wifiEnabled
            stateText: !Networking.wifiHardwareEnabled ? "BLOCKED" : (on ? "ON" : "OFF")
            onToggle: Networking.wifiEnabled = !Networking.wifiEnabled
        }
        Column {
            x: 136; anchors.verticalCenter: parent.verticalCenter; spacing: 3
            readonly property var cur: page.nets.find(n => n.connected)
            Text { text: parent.cur ? parent.cur.name : (page.wiredDev && page.wiredDev.connected ? "WIRED LINK" : "NO LINK")
                   color: parent.cur ? Theme.ink : Theme.ink2; font { family: Theme.mono; pixelSize: 14; bold: true } }
            Text {
                text: [page.ip ? "IP " + page.ip : "",
                       ["?", "OFFLINE", "PORTAL", "LIMITED", "ONLINE"][Networking.connectivity] || "",
                       page.wifiDev && page.wifiDev.scannerEnabled ? "SCANNING" : ""].filter(x => x).join("  ·  ")
                color: Theme.ink2; font { family: Theme.mono; pixelSize: 10; letterSpacing: 1.2 }
            }
        }
    }

    // ---- list
    Item {
        width: page.w; height: 26
        Row {
            x: 24; spacing: 8; anchors.verticalCenter: parent.verticalCenter
            Slant { width: 10; height: 10; lean: 3; fill: Theme.warm; anchors.verticalCenter: parent.verticalCenter }
            Text { text: "NEARBY  //  " + page.nets.length; color: Theme.ink2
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
                // ScriptModel keeps each row alive across scan updates (a password being typed survives)
                model: ScriptModel { values: Networking.wifiEnabled ? page.nets : [] }
                HudRow {
                    id: row
                    required property var modelData
                    readonly property var n: modelData
                    property string err: ""
                    title: n.name
                    sub: err ? err : (n.connected ? "CONNECTED" : (n.known ? "SAVED" : ""))
                    tag: page.secName(n)
                    tag2: Math.round(n.signalStrength * 100) + "%"
                    current: n.connected
                    busy: n.stateChanging
                    expanded: page.openName === n.name
                    Bars { strength: row.n.signalStrength; on: row.n.connected ? Theme.accent : Theme.ink2; y: 3 }
                    onClicked: {
                        err = ""
                        if (n.connected || (page.secured(n) && !n.known)) page.openName = expanded ? "" : n.name
                        else { page.openName = n.known ? n.name : ""; n.connect() }
                    }
                    Connections {
                        target: row.n
                        function onConnectionFailed(reason) {
                            row.err = ({ 1: "WRONG PASSWORD", 4: "AUTH TIMED OUT", 5: "NETWORK LOST" })[reason] || "LINK FAILED"
                            if (page.secured(row.n)) page.openName = row.n.name
                        }
                    }
                    tray: Column {
                        width: parent ? parent.width : 300
                        spacing: 8
                        // password entry for a secured network we don't know yet
                        Item {
                            visible: !row.n.connected && page.secured(row.n)
                            width: parent.width; height: 30
                            Rectangle { width: parent.width - 90; height: 30; color: Theme.bg; border.width: 1; border.color: pw.activeFocus ? Theme.accent : Theme.line }
                            TextInput {
                                id: pw
                                x: 10; width: parent.width - 110; anchors.verticalCenter: parent.verticalCenter
                                echoMode: TextInput.Password; passwordCharacter: "▮"
                                color: Theme.ink; font { family: Theme.mono; pixelSize: 13 }
                                clip: true
                                Text { visible: !pw.text; text: "PASSPHRASE"; color: Theme.ink2; opacity: 0.6
                                       font { family: Theme.mono; pixelSize: 11; letterSpacing: 2 } }
                                onAccepted: link.clicked()
                                Keys.onEscapePressed: page.openName = ""
                            }
                            HudButton { id: link; anchors.right: parent.right; y: 3; label: "LINK"; accent: true
                                        enabled: pw.text.length >= 8 || row.n.known
                                        onClicked: { row.err = ""; if (pw.text) row.n.connectWithPsk(pw.text); else row.n.connect(); pw.text = "" } }
                            Connections { target: row; function onExpandedChanged() { if (row.expanded && pw.visible) pw.forceActiveFocus() } }
                        }
                        Row {
                            spacing: 8
                            HudButton { visible: row.n.connected; label: "DISCONNECT"; onClicked: row.n.disconnect() }
                            HudButton { visible: row.n.known; label: "FORGET"; danger: true; onClicked: { row.n.forget(); page.openName = "" } }
                        }
                    }
                }
            }
        }
    }
    Text {
        visible: !Networking.wifiEnabled || page.nets.length === 0
        x: 24; text: !Networking.wifiEnabled ? "RADIO OFF" : "SEARCHING…"
        color: Theme.ink2; font { family: Theme.mono; pixelSize: 11; letterSpacing: 3 }
    }
    Row {
        x: 24; spacing: 8; topPadding: 4
        HudButton { label: "ADVANCED"; onClicked: { Panels.close(); Quickshell.execDetached(["noctalia", "msg", "panel-open", "control-center", "network"]) } }
    }
}

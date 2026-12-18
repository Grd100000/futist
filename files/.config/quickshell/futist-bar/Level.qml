import QtQuick

// 20-cell slanted level meter for a Pipewire node.
// Click / drag to set, wheel ±5 %, the left tag mutes. Right click emits rightClicked().
Item {
    id: lv
    property string label: ""
    property string detail: ""
    property var node: null
    property int cellsN: 20
    signal rightClicked()
    readonly property real vol: node && node.audio ? node.audio.volume : 0
    readonly property bool muted: node && node.audio ? node.audio.muted : true
    width: parent ? parent.width : 400
    height: 40
    Item {
        width: 62; height: 40
        Slant { anchors.fill: parent; lean: 9; fill: lv.muted ? Theme.face : Theme.accent; stroke: Theme.line; strokeWidth: lv.muted ? 1 : 0 }
        Text { anchors.centerIn: parent; width: 52; horizontalAlignment: Text.AlignHCenter; elide: Text.ElideRight
               text: lv.muted ? "MUTE" : lv.label; color: lv.muted ? Theme.ink2 : Theme.onAccent
               font { family: Theme.mono; pixelSize: 11; bold: true; letterSpacing: 1 } }
        MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor
                    onClicked: if (lv.node && lv.node.audio) lv.node.audio.muted = !lv.node.audio.muted }
    }
    Text { x: 76; y: 0; width: parent.width - 76 - 50; elide: Text.ElideRight
           text: lv.detail.toUpperCase(); color: Theme.ink2; font { family: Theme.mono; pixelSize: 9; letterSpacing: 1.2 } }
    Text { anchors.right: parent.right; y: 0; text: Math.round(lv.vol * 100) + "%"; color: lv.muted ? Theme.ink2 : Theme.ink
           font { family: Theme.mono; pixelSize: 11; bold: true } }
    Row {
        id: cells
        x: 76; y: 17; spacing: 3
        Repeater {
            model: lv.cellsN
            Slant {
                required property int index
                readonly property bool lit: !lv.muted && lv.vol * lv.cellsN > index + 0.01
                width: (lv.width - 76 - 3 * lv.cellsN) / lv.cellsN; height: 20; lean: 5
                fill: lit ? (index >= lv.cellsN * 0.9 ? Theme.warm : Theme.accent) : Theme.face
                stroke: lit ? "transparent" : Theme.line; strokeWidth: 1
            }
        }
    }
    MouseArea {
        anchors.fill: cells
        acceptedButtons: Qt.LeftButton | Qt.RightButton
        cursorShape: Qt.PointingHandCursor
        function set(mx) { if (lv.node && lv.node.audio) lv.node.audio.volume = Math.max(0, Math.min(1, mx / cells.width)) }
        onPressed: m => { if (m.button === Qt.RightButton) lv.rightClicked(); else set(m.x) }
        onPositionChanged: m => { if (pressed && m.buttons & Qt.LeftButton) set(m.x) }
        onWheel: w => { if (lv.node && lv.node.audio) lv.node.audio.volume = Math.max(0, Math.min(1, lv.vol + (w.angleDelta.y > 0 ? 0.05 : -0.05))) }
    }
}

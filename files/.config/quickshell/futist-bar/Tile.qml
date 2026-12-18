import QtQuick

// Slanted toggle tile: left click emits toggle(), right click emits more().
Item {
    id: tl
    property string label: ""
    property bool on: false
    property bool warmOn: false
    property string stateText: on ? "ON" : (warmOn ? "LOW" : "OFF")
    signal toggle()
    signal more()
    width: 98; height: 58
    readonly property color fillC: on ? Theme.accent : (warmOn ? Theme.warm : (ma.containsMouse ? Theme.hover : Theme.face))
    scale: ma.pressed ? 0.96 : 1
    Behavior on scale { NumberAnimation { duration: Theme.fast; easing.type: Easing.BezierSpline; easing.bezierCurve: Theme.easeOut } }
    Slant {
        anchors.fill: parent; lean: 12; fill: tl.fillC; stroke: (tl.on || tl.warmOn) ? "transparent" : Theme.line; strokeWidth: 1
        Behavior on fill { ColorAnimation { duration: Theme.fast; easing.type: Easing.BezierSpline; easing.bezierCurve: Theme.easeOut } }
    }
    Text { x: 18; y: 12; text: tl.label; color: (tl.on || tl.warmOn) ? Theme.onAccent : Theme.ink
           font { family: Theme.mono; pixelSize: 10; bold: true; letterSpacing: 1.2 }
           Behavior on color { ColorAnimation { duration: Theme.fast } } }
    Text { x: 12; y: 33; text: tl.stateText; color: (tl.on || tl.warmOn) ? Theme.onAccent : Theme.ink2
           font { family: Theme.cond; pixelSize: 16; bold: true; italic: true }
           Behavior on color { ColorAnimation { duration: Theme.fast } } }
    MouseArea {
        id: ma; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
        acceptedButtons: Qt.LeftButton | Qt.RightButton
        onClicked: m => m.button === Qt.RightButton ? tl.more() : tl.toggle()
    }
}

import QtQuick

// Small slanted text button.
Item {
    id: hb
    property string label: ""
    property bool accent: false
    property bool danger: false
    property bool enabled: true
    signal clicked()
    width: Math.max(64, t.implicitWidth + 26); height: 24
    opacity: enabled ? 1 : 0.4
    scale: ma.pressed && enabled ? 0.96 : 1
    Behavior on scale { NumberAnimation { duration: Theme.fast; easing.type: Easing.BezierSpline; easing.bezierCurve: Theme.easeOut } }
    Slant {
        anchors.fill: parent; lean: 6
        fill: hb.accent ? (hb.danger ? Theme.error : Theme.accent) : (ma.containsMouse ? Theme.hover : "transparent")
        stroke: hb.accent ? "transparent" : (hb.danger ? Theme.error : Theme.line); strokeWidth: 1
    }
    Text {
        id: t; anchors.centerIn: parent; text: hb.label
        color: hb.accent ? Theme.onAccent : (hb.danger ? Theme.error : Theme.ink)
        font { family: Theme.mono; pixelSize: 10; bold: true; letterSpacing: 1.5 }
    }
    MouseArea {
        id: ma; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
        onClicked: if (hb.enabled) hb.clicked()
    }
}

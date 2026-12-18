import QtQuick

// One ledger cell: small spaced label above a bold value, hairline rule on the right.
// Anything placed inside a Seg is added after the value (sparklines, bars, icons).
Item {
    id: seg

    property string label: ""
    property string value: ""
    property color valueColor: Theme.ink
    property color labelColor: Theme.ink2
    property bool clickable: false
    property bool rule: true
    property int minWidth: 0
    property bool fade: false          // long values: clip and fade out at the right edge
    default property alias extra: valueRow.data
    signal clicked(var mouse)
    signal scrolled(var wheel)

    implicitWidth: fade ? minWidth : Math.max(minWidth, col.implicitWidth + 28)
    clip: fade
    implicitHeight: Theme.height

    Rectangle {
        anchors.fill: parent
        anchors.bottomMargin: 1
        color: Theme.hover
        visible: seg.clickable && area.containsMouse
    }

    Column {
        id: col
        x: 14
        anchors.verticalCenter: parent.verticalCenter
        anchors.verticalCenterOffset: 1
        spacing: 3

        Text {
            text: seg.label
            color: seg.labelColor
            font { family: Theme.mono; pixelSize: 9; letterSpacing: 1.3 }
        }
        Row {
            id: valueRow
            spacing: 6
            Text {
                text: seg.value
                color: seg.valueColor
                font { family: Theme.mono; pixelSize: 13; bold: true }
            }
        }
    }

    // fade the overflowing value into the bar background
    Rectangle {
        visible: seg.fade && col.implicitWidth + 28 > seg.width
        anchors { right: parent.right; top: parent.top; bottom: parent.bottom; bottomMargin: 1 }
        width: 64
        gradient: Gradient {
            orientation: Gradient.Horizontal
            GradientStop { position: 0.0; color: "transparent" }
            GradientStop { position: 0.85; color: Theme.bg }
        }
    }

    Rectangle {
        visible: seg.rule
        anchors.right: parent.right
        y: 9
        width: 1
        height: parent.height - 18
        color: Theme.line
    }

    MouseArea {
        id: area
        anchors.fill: parent
        enabled: seg.clickable
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        acceptedButtons: Qt.LeftButton | Qt.RightButton | Qt.MiddleButton
        onClicked: mouse => seg.clicked(mouse)
        onWheel: wheel => seg.scrolled(wheel)
    }
}

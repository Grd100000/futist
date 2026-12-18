import QtQuick

// One entry in a page list: lead glyph area, title, subtitle, right-hand tags, and an
// expandable tray (put buttons / inputs in `tray`). Accent bar when `current`.
Item {
    id: r
    property string title: ""
    property string sub: ""
    property string tag: ""
    property string tag2: ""
    property bool current: false
    property bool expanded: false
    property bool busy: false
    default property alias lead: leadBox.data
    property alias tray: trayBox.data
    signal clicked()
    width: parent ? parent.width : 400
    height: 50 + (expanded ? trayBox.childrenRect.height + 12 : 0)
    clip: true
    Behavior on height { NumberAnimation { duration: Theme.quick; easing.type: Easing.BezierSpline; easing.bezierCurve: Theme.easeInOut } }

    Rectangle { anchors.fill: parent; color: ma.containsMouse || r.expanded ? Theme.hover : "transparent" }
    Slant { visible: r.current; width: 10; height: 50; lean: 4; fill: Theme.accent }
    Item { id: leadBox; x: 20; y: 9; width: 32; height: 32 }
    Column {
        x: 64; y: r.sub ? 8 : 16; width: parent.width - 64 - 110; spacing: 2
        Text { width: parent.width; elide: Text.ElideRight; text: r.title
               color: r.current ? Theme.accent : Theme.ink; font { family: Theme.mono; pixelSize: 13; bold: true } }
        Text { visible: !!r.sub; width: parent.width; elide: Text.ElideRight; text: r.sub
               color: Theme.ink2; font { family: Theme.mono; pixelSize: 10 } }
    }
    Column {
        anchors { right: parent.right; rightMargin: 14 }
        y: 10; spacing: 4
        Text { anchors.right: parent.right; text: r.busy ? "LINKING" + ".".repeat(dots.n) : r.tag
               color: r.busy ? Theme.warm : (r.current ? Theme.accent : Theme.ink2)
               font { family: Theme.mono; pixelSize: 9; bold: true; letterSpacing: 1.5 } }
        Text { anchors.right: parent.right; text: r.tag2; color: Theme.ink2; opacity: 0.8
               font { family: Theme.mono; pixelSize: 9; letterSpacing: 1.2 } }
    }
    QtObject { id: dots; property int n: 0 }
    Timer { running: r.busy; interval: 300; repeat: true; onTriggered: dots.n = (dots.n + 1) % 4 }
    Rectangle { y: 49; x: 64; width: parent.width - 78; height: 1; color: Theme.line; opacity: 0.5 }
    MouseArea { id: ma; width: parent.width; height: 50; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: r.clicked() }
    Item { id: trayBox; x: 64; y: 56; width: parent.width - 78; height: childrenRect.height }
}

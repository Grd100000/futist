import QtQuick

// Thin horizontal fill bar (VRAM, volume)
Item {
    property real fraction: 0
    property color fill: Theme.accent
    implicitWidth: 46
    implicitHeight: 15
    Rectangle { y: 6; width: parent.width; height: 4; color: Theme.line }
    Rectangle { y: 6; width: parent.width * Math.max(0, Math.min(1, fraction)); height: 4; color: parent.fill }
}

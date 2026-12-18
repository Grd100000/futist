import QtQuick

// Signal strength as four rising slanted bars (strength 0..1).
Row {
    id: b
    property real strength: 0
    property color on: Theme.accent
    spacing: 2
    Repeater {
        model: 4
        Slant {
            required property int index
            anchors.bottom: parent.bottom
            width: 6; height: 8 + index * 6; lean: 3
            fill: b.strength * 4 > index + 0.25 ? b.on : Theme.line
        }
    }
    height: 26
}

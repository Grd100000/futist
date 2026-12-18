import QtQuick

// Mini bar sparkline of the last samples (0..1)
Row {
    property var values: []
    spacing: 2
    height: 14
    Repeater {
        model: 12
        Rectangle {
            required property int index
            readonly property real v: {
                const vals = parent.values, i = index - (12 - vals.length)
                return i >= 0 ? vals[i] : 0
            }
            width: 3
            height: Math.max(1, Math.round(v * 13))
            anchors.bottom: parent.bottom
            color: Theme.accent
            opacity: 0.45 + 0.55 * (index / 11)
        }
    }
}

pragma Singleton
import Quickshell
import QtQuick

// The installer's palette: same tokens as futist-bar's Theme.qml, but set by the wizard from the
// theme being previewed (Futist isn't installed yet, so there is no resolved palette to read).
Singleton {
    id: root
    property var c: ({})
    readonly property color bg: c.surface || "#0e1014"
    readonly property color face: c.surface_container || "#15181d"
    readonly property color line: c.outline_variant || "#2c323c"
    readonly property color ink: c.on_surface || "#dde1e8"
    readonly property color ink2: c.on_surface_variant || "#8a93a3"
    readonly property color accent: c.primary || "#7088ff"
    readonly property color onAccent: c.on_primary || "#0a0f24"
    readonly property color hover: c.hover || Qt.lighter(bg, 1.6)
    readonly property color error: c.error || "#e06a62"
    readonly property color select: c.select || Qt.lighter(bg, 2.0)
    readonly property color warm: "#d6b46a"
    readonly property var easeOut: [0.23, 1, 0.32, 1, 1, 1]
    readonly property int fast: 120
    readonly property int quick: 160
    readonly property int base: 220
    readonly property string cond: "IBM Plex Sans Condensed"
    readonly property string mono: "IBM Plex Mono"
    readonly property string sans: "IBM Plex Sans"
}

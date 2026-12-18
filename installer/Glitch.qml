import QtQuick

// Short glitch burst over its parent: flickering noise bars and a sideways jolt.
// Call burst() (e.g. when a panel opens); `jolt` is the current x offset to apply to content.
Item {
    id: g
    anchors.fill: parent
    z: 50
    property real jolt: 0
    property bool shake: true        // false: noise bars only, content stays put
    property int steps: 0
    property var palette: [Theme.ink, Theme.accent, "#38f0ff", "#ff4060", Theme.bg]
    function burst(n) { steps = n || 6; tick.restart(); g.reroll() }
    function reroll() {
        for (let i = 0; i < bars.count; i++) {
            const b = bars.itemAt(i)
            b.visible = steps > 0 && Math.random() < 0.7
            b.y = Math.random() * g.height
            b.height = 2 + Math.random() * 12
            b.x = Math.random() * g.width * 0.7
            b.width = 30 + Math.random() * g.width * 0.5
            b.color = g.palette[Math.floor(Math.random() * g.palette.length)]
            b.opacity = 0.35 + Math.random() * 0.55
        }
        jolt = steps > 0 && shake ? (Math.random() - 0.5) * 26 : 0
    }
    Timer {
        id: tick
        interval: 38; repeat: true
        onTriggered: { g.steps--; g.reroll(); if (g.steps <= 0) stop() }
    }
    Repeater {
        id: bars
        model: 7
        Rectangle { visible: false }
    }
}

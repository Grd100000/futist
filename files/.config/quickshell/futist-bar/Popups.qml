import Quickshell
import Quickshell.Wayland
import Quickshell.Hyprland
import QtQuick

// Notification toasts, stacked top-right under the bar on the focused monitor.
// Only the cards take input; the rest of the window lets clicks through.
// Hidden while an Futist panel is open (they're in the history page anyway).
PanelWindow {
    id: win
    screen: Quickshell.screens.find(s => Hyprland.focusedMonitor && s.name === Hyprland.focusedMonitor.name) || Quickshell.screens[0]
    anchors { top: true; right: true }
    margins { top: 10; right: 14 }
    implicitWidth: 420
    // fixed height: resizing the surface on every new card made the stack jump; the mask keeps
    // the empty part click-through
    implicitHeight: 960
    exclusiveZone: 0
    color: "transparent"
    WlrLayershell.namespace: "futist-notify"
    WlrLayershell.layer: WlrLayer.Overlay
    visible: Notifs.popups.length > 0 && Panels.open === ""
    mask: Region { item: stack }

    Column {
        id: stack
        x: 10
        spacing: 10
        move: Transition { NumberAnimation { properties: "y"; duration: Theme.base; easing.type: Easing.BezierSpline; easing.bezierCurve: Theme.easeInOut } }
        Repeater {
            // ScriptModel: cards already on screen stay put (no replayed entrance, timers keep running)
            model: ScriptModel { values: Notifs.popups }
            NotifCard {
                required property string modelData
                key: modelData
                popup: true
                w: 400
            }
        }
    }
}

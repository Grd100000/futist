pragma Singleton
import Quickshell
import Quickshell.Hyprland
import QtQuick

// Which Futist panel is open, on which screen (the focused monitor when it opened),
// and which control-center page is showing ("" = main, "network", "bluetooth", "audio").
Singleton {
    id: root
    property string open: ""          // "", "launcher", "control", "session", "themes", "switcher", "procs", "settings"
    property var screen: Quickshell.screens[0]
    property string page: ""
    property real anchorX: 0          // x of the bar cell that opened a panel (PROCS opens under it)

    function focusedScreen() {
        const m = Hyprland.focusedMonitor
        return Quickshell.screens.find(s => m && s.name === m.name) || Quickshell.screens[0]
    }
    // The output is dropped and re-created when the monitor sleeps, wakes or changes input. show() breaks the
    // binding above, so replace a dead screen here (Polkit and others read it without going through show()).
    Connections {
        target: Quickshell
        function onScreensChanged() {
            if (!Quickshell.screens.includes(root.screen)) root.screen = root.focusedScreen()
        }
    }
    // toggle(which[, page]): closes when that exact panel/page is already showing, else shows it
    function toggle(which, pg) {
        pg = pg || ""
        if (open === which && page === pg) { open = ""; return }
        show(which, pg)
    }
    function show(which, pg) {
        if (open !== which) screen = focusedScreen()
        page = pg || ""
        open = which
    }
    function close() { open = "" }
}

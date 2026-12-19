//@ pragma UseQApplication
import Quickshell
import Quickshell.Wayland
import QtQuick

// Futist login screen, run by greetd as the greeter user inside a bare Hyprland
// (futist-greeter-session -> Hyprland -c greeter-hyprland.lua -> qs -p this file).
// Test it anywhere: FUTIST_GREETER_TEST=1 FUTIST_GREETER_ASSETS=<dir> qs -p shell.qml  (password "futist")
// (FUTIST_GREETER_PANEL=1 as well: the real full-screen panels instead of a test window)
ShellRoot {
    readonly property bool windowed: Login.test && Quickshell.env("FUTIST_GREETER_PANEL") !== "1"
    // the real thing: one layer-shell surface per screen, keyboard on the first
    Variants {
        model: windowed ? [] : Quickshell.screens
        PanelWindow {
            required property var modelData
            screen: modelData
            anchors { top: true; bottom: true; left: true; right: true }
            exclusionMode: ExclusionMode.Ignore
            WlrLayershell.layer: WlrLayer.Overlay
            WlrLayershell.namespace: "futist-greeter"
            WlrLayershell.keyboardFocus: modelData === Quickshell.screens[0] ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None
            color: "black"
            Face { anchors.fill: parent; primary: modelData === Quickshell.screens[0] }
        }
    }
    // test mode: a plain window (works on X11 too)
    FloatingWindow {
        visible: windowed
        implicitWidth: 1280; implicitHeight: 720
        title: "futist-greeter test"
        color: "black"
        Item {
            id: page
            anchors.fill: parent
            Face { anchors.fill: parent }
        }
        Timer {
            running: windowed && !!Quickshell.env("FUTIST_GREETER_SHOT"); interval: 3000
            onTriggered: page.grabToImage(r => { r.saveToFile(Quickshell.env("FUTIST_GREETER_SHOT")); if (!Quickshell.env("FUTIST_GREETER_STAY")) Qt.quit() })
        }
    }
}

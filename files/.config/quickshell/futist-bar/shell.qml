//@ pragma UseQApplication
// Futist top bar (Quickshell). Run: qs -c futist-bar   (service: futist-bar.service)
// Futist also draws its own launcher (Launcher.qml) and control center (ControlCenter.qml);
// and window switcher (Switcher.qml); Noctalia keeps the lock screen and the deep settings pages.
import Quickshell
import Quickshell.Io
import QtQuick

ShellRoot {
    Variants {
        model: Quickshell.screens
        Bar {}
    }
    Variants {
        model: Quickshell.screens
        Osd {}
    }

    Launcher { id: launcher }
    ControlCenter {}
    SessionMenu { lockScreen: lockScreen }
    ThemePicker {}
    Switcher { id: switcher }
    Shot { id: shot }
    Polkit { }
    Procs { }
    Settings { }
    // Futist settings panel: qs -c futist-bar ipc call settings toggle (or open "<you|hardware|apps|features>")
    IpcHandler {
        target: "settings"
        function toggle(): void { Panels.toggle("settings") }
        function open(page: string): void { Panels.show("settings", page) }
        function close(): void { Panels.close() }
    }
    Lock { id: lockScreen }
    IpcHandler { target: "lock"; function lock(): void { lockScreen.lock() } function sleep(): void { lockScreen.lockAndSuspend() } }
    IpcHandler { target: "shot"; function region(): void { shot.start() } }
    Popups {}

    // SUPER+Space / SUPER+X: qs -c futist-bar ipc call launcher toggle | control toggle
    IpcHandler {
        target: "launcher"
        function toggle(): void { Panels.toggle("launcher") }
        // open with text already typed, e.g. ipc call launcher search "=2*21"
        function search(text: string): void { Panels.show("launcher"); launcher.setQuery(text) }
        function open(): void { Panels.show("launcher") }
        function close(): void { Panels.close() }
    }
    // page: network | bluetooth | audio
    IpcHandler {
        target: "control"
        function toggle(): void { Panels.toggle("control") }
        function open(): void { Panels.show("control") }
        function page(name: string): void { Panels.toggle("control", name) }
        function close(): void { Panels.close() }
    }
    // Bluetooth pairing questions from futist-bt-agent: show them on the BLUETOOTH page
    IpcHandler {
        target: "bluetooth"
        function ask(): void { BtAgent.reload(); Panels.show("control", "bluetooth") }
        function cancel(): void { BtAgent.clear() }
    }
    // notifications: game mode and scripts use these
    IpcHandler {
        target: "notify"
        function toggle(): void { Panels.toggle("control", "notifications") }
        function dndStatus(): string { return Notifs.dnd ? "true" : "false" }
        function setDnd(on: bool): void { Notifs.setDnd(on) }
        function dndToggle(): void { Notifs.setDnd(!Notifs.dnd) }
        function clear(): void { Notifs.clearAll() }
        function dropApp(app: string): void { for (const r of Notifs.history.filter(r => r.app === app)) Notifs.drop(r.key, true) }
        function unread(): int { return Notifs.unread }
        function popups(): int { return Notifs.popups.length }
    }
    // idle: screensaver / monitor off (Idle.qml); touching it here starts it with the shell
    readonly property bool idleRunning: Idle.saverAfter > 0
    // idle: screensaver / monitor off (Idle.qml)
    IpcHandler {
        target: "idle"
        function status(): string { return Idle.status() }
    }
    IpcHandler {
        target: "session"
        function toggle(): void { Panels.toggle("session") }
        function open(): void { Panels.show("session") }
        function close(): void { Panels.close() }
    }

    // SUPER+Tab / SUPER+SHIFT+Tab (binds.lua): window switcher
    IpcHandler {
        target: "switcher"
        function next(): void { switcher.step(1) }
        function prev(): void { switcher.step(-1) }
        function close(): void { switcher.cancel() }
    }

    // on-theme.sh: qs -c futist-bar ipc call theme refresh
    // futist-theme (SUPER+ALT+T): ipc call theme flash <name> <place, e.g. 2/5>
    IpcHandler {
        target: "theme"
        function refresh(): void { Theme.refresh() }
        function flash(name: string, pos: string): void { Theme.flash(name, pos) }
    }
    // THEMES panel (SUPER+CTRL+T)
    IpcHandler {
        target: "themes"
        function toggle(): void { Panels.toggle("themes") }
        function open(): void { Panels.show("themes") }
        function close(): void { Panels.close() }
    }
}

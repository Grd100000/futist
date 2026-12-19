import Quickshell
import Quickshell.Io
import QtQuick

// Futist setup wizard. Run by ../install.sh (qs -p installer/shell.qml). Every step talks to
// futist-install.py next to this file: detect, check, themes, install.
ShellRoot {
    id: root
    readonly property string here: Qt.resolvedUrl(".").toString().replace("file://", "").replace(/\/?$/, "/")
    readonly property string backend: here + "futist-install.py"

    FloatingWindow {
        id: win
        title: "Futist setup"
        color: Theme.bg
        implicitWidth: 920; implicitHeight: 660

        // ------------------------------------------------------------ state
        readonly property var steps: ["welcome", "check", "you", "hardware", "apps", "look", "review", "install", "done"]
        readonly property var stepLabel: ({ welcome: "HELLO", check: "PACKAGES", you: "YOU", hardware: "HARDWARE",
                                            apps: "APPS", look: "LOOK", review: "REVIEW", install: "INSTALL", done: "DONE" })
        property int step: Number(Quickshell.env("FUTIST_WIZARD_STEP") || 0)     // env: tests start mid-way
        Timer {                            // tests: FUTIST_WIZARD_SHOT=file.png saves the window and quits
            running: !!Quickshell.env("FUTIST_WIZARD_SHOT"); interval: 4000
            onTriggered: page.grabToImage(r => { r.saveToFile(Quickshell.env("FUTIST_WIZARD_SHOT")); Qt.quit() })
        }
        readonly property string cur: steps[step]

        property var det: null           // futist-install.py detect
        property var chk: null           // futist-install.py check
        property var themes: []
        property string theme: "Futist-Sakura"
        property var log: []
        property string result: ""       // "", "done", "fail"
        property string backup: ""

        // what gets written to ~/.config/futist/futist.toml
        property var conf: ({
            identity: { name: "", host: "" },
            hardware: { gpu: "auto", desktop_gpu: "" },
            apps: { terminal: "kitty", files: "nautilus", browser: "firefox",
                    editor: "gnome-text-editor --new-window", calculator: "gnome-calculator" },
            features: { portrait: false, gamemode: true, agents: false }
        })
        function setConf(sec, key, v) { const c = JSON.parse(JSON.stringify(conf)); c[sec][key] = v; conf = c }

        function previewTheme(name) {
            theme = name
            const t = themes.find(x => x.name === name)
            if (t) Theme.c = t.dark
        }
        function next() {
            if (step < steps.length - 1) step++
            glitch.burst(2)
        }
        function back() { if (step > 0 && cur !== "install" && cur !== "done") step-- }
        readonly property bool canNext: {
            if (cur === "check") return chk !== null && chk.missing.length === 0
            if (cur === "review" || cur === "install" || cur === "done") return false
            return det !== null
        }

        // ------------------------------------------------------------ back end
        Process {
            id: detectProc
            running: true
            command: ["python3", root.backend, "detect"]
            stdout: StdioCollector { onStreamFinished: {
                try {
                    win.det = JSON.parse(text)
                    const ex = win.det.existing
                    if (ex) {                  // already installed: keep every current setting as the default
                        const c = JSON.parse(JSON.stringify(win.conf))
                        for (const sec in c)
                            for (const k in c[sec])
                                if (ex[sec] && ex[sec][k] !== undefined) c[sec][k] = ex[sec][k]
                        win.conf = c
                    } else {
                        win.setConf("identity", "name", win.det.user.charAt(0).toUpperCase() + win.det.user.slice(1))
                        win.setConf("identity", "host", win.det.host)
                        // a default that isn't installed gives way to the first installed app of that kind
                        const base = c => String(c).trim().split(/\s+/)[0].split("/").pop()
                        for (const role in win.conf.apps) {
                            const opts = (win.det.apps || {})[role] || []
                            if (opts.length && !opts.some(o => base(o.cmd) === base(win.conf.apps[role])))
                                win.setConf("apps", role, opts[0].cmd)
                        }
                    }
                } catch (e) { console.warn(e) }
            } }
        }
        Process {
            id: checkProc
            running: true
            command: ["python3", root.backend, "check"]
            stdout: StdioCollector { onStreamFinished: { try { win.chk = JSON.parse(text) } catch (e) {} } }
        }
        Process {
            id: themeProc
            running: true
            command: ["python3", root.backend, "themes"]
            stdout: StdioCollector { onStreamFinished: {
                try { win.themes = JSON.parse(text); win.previewTheme(win.theme) } catch (e) {}
            } }
        }
        Process {
            id: installProc
            command: ["sh", "-c", 'f="$(mktemp)"; printf "%s" "$1" > "$f"; python3 "$0" install "$f"; r=$?; rm -f "$f"; exit $r',
                      root.backend, JSON.stringify(Object.assign({ theme: win.theme }, win.conf))]
            stdout: SplitParser { onRead: line => {
                const kind = line.split(" ")[0], msg = line.slice(kind.length + 1)
                if (kind === "DONE") { win.backup = msg; win.result = "done"; win.step = win.steps.indexOf("done") }
                else if (kind === "FAIL") { win.result = "fail"; win.log = win.log.concat([{ kind: kind, msg: msg }]) }
                else win.log = win.log.concat([{ kind: kind, msg: msg }])
            } }
            onExited: code => { if (code !== 0 && win.result !== "done") win.result = "fail" }
        }
        function copy(text) { Quickshell.execDetached(["sh", "-c", 'printf "%s" "$1" | wl-copy', "sh", text]) }

        Item {                             // everything visible (one item, so tests can grab it)
            id: page
            anchors.fill: parent
            Rectangle { anchors.fill: parent; color: Theme.bg }
        // scanlines
        Column {
            anchors.fill: parent; clip: true; opacity: 0.15; spacing: 2
            Repeater { model: Math.ceil(win.height / 3); Rectangle { width: win.width; height: 1; color: "#000000" } }
        }

        // ------------------------------------------------------------ header + step rail
        Item {
            id: head
            width: parent.width; height: 92
            CornerSlant { span: parent.width; height: 78; lean: 22; fill: Theme.accent }
            Item {
                x: 26 + glitch.jolt * 0.6; y: 8
                width: ttl.implicitWidth; height: ttl.implicitHeight
                Text { x: -4; text: ttl.text; font: ttl.font; color: "#ff4060"; opacity: glitch.steps > 0 ? 0.8 : 0 }
                Text { x: 4; text: ttl.text; font: ttl.font; color: "#38f0ff"; opacity: glitch.steps > 0 ? 0.8 : 0 }
                Text { id: ttl; text: "FUTIST"; color: Theme.bg
                       font { family: Theme.cond; pixelSize: 54; bold: true; italic: true; letterSpacing: 2 } }
            }
            Text { x: 210; y: 18; text: "SETUP // " + win.stepLabel[win.cur]; color: Theme.bg
                   font { family: Theme.mono; pixelSize: 12; bold: true; letterSpacing: 3 } }
            Text { x: 210; y: 40; text: win.det ? win.det.distro.toUpperCase() + "  ·  " + win.det.user.toUpperCase() + " @ " + win.det.host : "LOOKING AROUND…"
                   color: Theme.bg; opacity: 0.75; font { family: Theme.mono; pixelSize: 10; letterSpacing: 2 } }
            Text {
                anchors { right: parent.right; rightMargin: 44; top: parent.top; topMargin: 14 }
                text: String(win.step + 1).padStart(2, "0") + " / " + String(win.steps.length).padStart(2, "0")
                color: Theme.bg; font { family: Theme.cond; pixelSize: 30; bold: true; italic: true }
            }
            Row {                                  // progress rail
                x: 26; y: 84; spacing: 4
                Repeater {
                    model: win.steps.length
                    Rectangle { required property int index
                                width: (win.width - 52 - 4 * (win.steps.length - 1)) / win.steps.length; height: 3
                                color: index <= win.step ? Theme.accent : Theme.line
                                Behavior on color { ColorAnimation { duration: Theme.quick } } }
                }
            }
            Glitch { id: glitch }
        }

        // ------------------------------------------------------------ page body
        Item {
            id: body
            anchors { top: head.bottom; left: parent.left; right: parent.right; bottom: foot.top; margins: 26; topMargin: 18 }

            // shared bits
            component H: Text { color: Theme.ink; font { family: Theme.cond; pixelSize: 30; bold: true; italic: true } }
            component P: Text { width: body.width; wrapMode: Text.WordWrap; color: Theme.ink2; lineHeight: 1.25
                                font { family: Theme.sans; pixelSize: 13 } }
            component Label: Text { color: Theme.ink; font { family: Theme.mono; pixelSize: 11; bold: true; letterSpacing: 1.4 } }
            component Field: Item {
                id: fld
                property string value: ""
                property string placeholder: ""
                signal edited(string v)
                width: 360; height: 32
                Slant { anchors.fill: parent; lean: 8; fill: ti.activeFocus ? Theme.face : "transparent"
                        stroke: ti.activeFocus ? Theme.accent : Theme.line; strokeWidth: 1 }
                TextInput {
                    id: ti; x: 16; width: parent.width - 32; anchors.verticalCenter: parent.verticalCenter; clip: true
                    text: fld.value; color: Theme.ink; selectionColor: Theme.accent; selectedTextColor: Theme.onAccent
                    font { family: Theme.mono; pixelSize: 13 }
                    onTextEdited: fld.edited(text)
                }
                Text { visible: !ti.text; x: 16; anchors.verticalCenter: parent.verticalCenter; text: fld.placeholder
                       color: Theme.ink2; opacity: 0.6; font { family: Theme.mono; pixelSize: 13 } }
            }
            component FormRow: Item {
                property string label: ""
                property string hint: ""
                default property alias control: slot.data
                width: body.width; height: 58
                Column { anchors.verticalCenter: parent.verticalCenter; width: 340; spacing: 3
                    Label { text: parent.parent.label }
                    Text { width: parent.width; wrapMode: Text.WordWrap; text: parent.parent.hint; color: Theme.ink2
                           font { family: Theme.mono; pixelSize: 9; letterSpacing: 1 } } }
                Item { id: slot; x: 360; width: parent.width - 360; height: parent.height
                       // children centre themselves
                }
            }

            // 0 welcome
            Column {
                visible: win.cur === "welcome"; width: parent.width; spacing: 16
                H { text: "A desktop that looks like an instrument panel." }
                P { text: "This sets up Futist on top of Hyprland: the top bar and its panels, the Noctalia shell setup, " +
                          "24 colour themes, wallpapers, the lock screen and the Hyprland config. Everything goes into " +
                          "your home folder, nothing needs your password, and any config it replaces is moved to a backup first." }
                P { visible: !!(win.det && win.det.existing); color: Theme.accent
                    text: "Futist is already installed here. Every step starts from your current settings, and " +
                          "files that differ from this copy are backed up before they are replaced. To only change " +
                          "settings, use the SETTINGS panel instead." }
                P { text: "You can change every choice later in Futist's SETTINGS panel (CONTROL → SETTINGS, or search " +
                          "\"Futist Settings\" in the launcher)." }
                Rectangle { width: parent.width; height: 1; color: Theme.line }
                Label { text: "THIS MACHINE" }
                Grid {
                    columns: 2; columnSpacing: 30; rowSpacing: 8
                    Repeater {
                        model: win.det ? [
                            ["SYSTEM", win.det.distro],
                            ["DISPLAYS", win.det.monitors.map(m => m.name + " " + m.mode).join("   ") || "—"],
                            ["GPUS", win.det.gpus.map(g => g.name).join("   ") || "—"],
                            ["HYPRLAND", win.det.hyprland ? "RUNNING NOW" : "NOT RUNNING (FINE: LOG IN TO IT AFTERWARDS)"]
                        ] : []
                        Text { required property var modelData; text: modelData[0] + " " + modelData[1]
                               color: Theme.ink2; font { family: Theme.mono; pixelSize: 11 } }
                    }
                }
            }

            // 1 packages
            Column {
                visible: win.cur === "check"; width: parent.width; spacing: 14
                H { text: !win.chk ? "Checking packages…" : win.chk.missing.length ? "A few packages are missing." : "Everything Futist needs is installed." }
                P { visible: !!win.chk && win.chk.missing.length > 0
                    text: win.chk && win.chk.arch ? "Run this in a terminal (it asks for your password), then press RECHECK."
                                                  : "Install these with your distribution's package manager, then press RECHECK. Names are Arch's; yours may differ slightly." }
                Item {
                    visible: !!win.chk && win.chk.command !== ""
                    width: parent.width; height: 44
                    Rectangle { anchors.fill: parent; color: Theme.face; border.width: 1; border.color: Theme.line }
                    Text { x: 14; width: parent.width - 120; anchors.verticalCenter: parent.verticalCenter; elide: Text.ElideRight
                           text: win.chk ? win.chk.command : ""; color: Theme.accent; font { family: Theme.mono; pixelSize: 12 } }
                    HudButton { anchors { right: parent.right; rightMargin: 12; verticalCenter: parent.verticalCenter }
                                label: "COPY"; onClicked: win.copy(win.chk.command) }
                }
                Flow {
                    width: parent.width; spacing: 8
                    Repeater {
                        model: win.chk ? win.chk.missing : []
                        Text { required property var modelData; text: "✕ " + modelData.cmd + " (" + modelData.pkg + ")"
                               color: Theme.error; font { family: Theme.mono; pixelSize: 11 } }
                    }
                }
                Label { text: "OPTIONAL"; visible: !!win.chk }
                Repeater {
                    model: win.chk ? win.chk.optional : []
                    Text { required property var modelData
                           text: (modelData.ok ? "✓ " : "· ") + modelData.pkg + " — " + modelData.why
                           color: modelData.ok ? Theme.ink : Theme.ink2; font { family: Theme.mono; pixelSize: 11 } }
                }
                HudButton { label: "RECHECK"; onClicked: { win.chk = null; checkProc.running = true } }
            }

            // 2 you
            Column {
                visible: win.cur === "you"; width: parent.width; spacing: 6
                H { text: "Who's at the controls?" }
                P { text: "Shown on the lock screen, the session menu and the control center (NAME @ MACHINE), and the machine name on the wallpaper and portrait frame." }
                Item { width: 1; height: 10 }
                FormRow { label: "NAME"; hint: "ANY NAME OR NICKNAME"
                    Field { anchors.verticalCenter: parent.verticalCenter; value: win.conf.identity.name; placeholder: win.det ? win.det.user : ""
                            onEdited: v => win.setConf("identity", "name", v) } }
                FormRow { label: "MACHINE"; hint: "A LABEL FOR THIS COMPUTER"
                    Field { anchors.verticalCenter: parent.verticalCenter; value: win.conf.identity.host; placeholder: win.det ? win.det.host : ""
                            onEdited: v => win.setConf("identity", "host", v) } }
            }

            // 3 hardware
            Column {
                visible: win.cur === "hardware"; width: parent.width; spacing: 6
                H { text: "Hardware." }
                P { text: win.det && win.det.nvidia ? "An NVIDIA card was found: the bar can show its load, temperature and memory."
                                                    : "No NVIDIA card (or no nvidia-smi) was found, so the GPU readouts stay hidden. AMD and Intel load isn't shown yet." }
                Item { width: 1; height: 10 }
                FormRow { label: "NVIDIA READOUTS"; hint: "BAR GPU / VRAM CELLS, PROCS TABS"
                    Row { anchors.verticalCenter: parent.verticalCenter; spacing: 6
                        Repeater { model: [["auto", "AUTO"], ["nvidia", "ON"], ["none", "OFF"]]
                            HudButton { required property var modelData; label: modelData[1]; accent: win.conf.hardware.gpu === modelData[0]
                                        onClicked: win.setConf("hardware", "gpu", modelData[0]) } } } }
                FormRow {
                    visible: !!win.det && win.det.gpus.length > 1
                    label: "DESKTOP GPU"; hint: "WITH TWO GPUS: DRAW THE DESKTOP ON THIS ONE WHEN A MONITOR IS PLUGGED INTO IT (KEEPS THE OTHER FREE FOR GAMES / AI)"
                    Flow { anchors.verticalCenter: parent.verticalCenter; width: parent.width; spacing: 6
                        Repeater { model: win.det ? [{ pci: "", name: "DEFAULT" }].concat(win.det.gpus) : []
                            HudButton { required property var modelData; label: modelData.name.toUpperCase(); accent: win.conf.hardware.desktop_gpu === modelData.pci
                                        onClicked: win.setConf("hardware", "desktop_gpu", modelData.pci) } } } }
            }

            // 4 apps
            Column {
                visible: win.cur === "apps"; width: parent.width; spacing: 6
                H { text: "Your apps." }
                P { text: "What Futist's keybinds open. Each list shows the apps of that kind installed here; " +
                          "pick OTHER… to type any command." }
                Item { width: 1; height: 10 }
                Repeater {
                    model: [["terminal", "TERMINAL", "SUPER + ENTER"], ["files", "FILE MANAGER", "SUPER + E"],
                            ["browser", "BROWSER", "SUPER + W"], ["editor", "TEXT EDITOR", "SUPER + T"],
                            ["calculator", "CALCULATOR", "SUPER + C"]]
                    FormRow { required property var modelData; label: modelData[1]; hint: modelData[2]
                        AppPicker { anchors.verticalCenter: parent.verticalCenter; width: parent.width - 20
                                    options: (win.det && win.det.apps || {})[modelData[0]] || []
                                    value: win.conf.apps[modelData[0]] || ""
                                    onPicked: cmd => win.setConf("apps", modelData[0], cmd) } }
                }
            }

            // 5 look
            Column {
                visible: win.cur === "look"; width: parent.width; spacing: 12
                H { text: "Pick a colour scheme." }
                P { text: "This window is already wearing it. You can switch any time from the THEMES panel (SUPER+ALT+T cycles your favourites)." }
                Grid {
                    columns: 6; spacing: 8
                    Repeater {
                        model: win.themes
                        Item {
                            id: sw
                            required property var modelData
                            readonly property bool cur: win.theme === modelData.name
                            width: (body.width - 40) / 6; height: 46
                            Slant { anchors.fill: parent; lean: 8; fill: sw.modelData.dark.surface || "#111"
                                    stroke: sw.cur ? sw.modelData.dark.primary : (sma.containsMouse ? Theme.ink2 : Theme.line); strokeWidth: sw.cur ? 2 : 1 }
                            Rectangle { x: 14; y: 10; width: 14; height: 14; color: sw.modelData.dark.primary || "#888" }
                            Rectangle { x: 30; y: 10; width: 14; height: 14; color: sw.modelData.dark.tertiary || "#666" }
                            Text { x: 14; y: 28; text: sw.modelData.name.replace("Futist-", "").toUpperCase() || "FUTIST"
                                   color: sw.modelData.dark.on_surface || "#ddd"; font { family: Theme.mono; pixelSize: 9; bold: true; letterSpacing: 1 } }
                            MouseArea { id: sma; anchors.fill: parent; hoverEnabled: true; cursorShape: Qt.PointingHandCursor
                                        onClicked: win.previewTheme(sw.modelData.name) }
                        }
                    }
                }
                Rectangle { width: parent.width; height: 1; color: Theme.line }
                Repeater {
                    model: [["portrait", "PORTRAIT PANEL", "A LIVE CHARACTER ON THE DESKTOP. NEEDS YOUR OWN LOOP CLIPS (SEE THE README)"],
                            ["gamemode", "GAME MODE", "PAUSES EFFECTS WHILE A FULLSCREEN GAME RUNS"],
                            ["agents", "AGENTS CELL", "CLAUDE CODE / ANTIGRAVITY STATUS IN THE BAR"]]
                    FormRow { required property var modelData; height: 44; label: modelData[1]; hint: modelData[2]
                        HudButton { anchors.verticalCenter: parent.verticalCenter; width: 80
                                    label: win.conf.features[modelData[0]] ? "ON" : "OFF"; accent: win.conf.features[modelData[0]]
                                    onClicked: win.setConf("features", modelData[0], !win.conf.features[modelData[0]]) } }
                }
            }

            // 6 review
            Column {
                visible: win.cur === "review"; width: parent.width; spacing: 10
                H { text: "Ready." }
                Grid {
                    columns: 2; columnSpacing: 24; rowSpacing: 6
                    Repeater {
                        model: [
                            ["YOU", (win.conf.identity.name || "").toUpperCase() + " @ " + (win.conf.identity.host || "").toUpperCase()],
                            ["THEME", win.theme],
                            ["NVIDIA", win.conf.hardware.gpu.toUpperCase()],
                            ["APPS", win.conf.apps.terminal + " · " + win.conf.apps.files + " · " + win.conf.apps.browser],
                            ["FEATURES", Object.keys(win.conf.features).filter(k => win.conf.features[k]).join(", ").toUpperCase() || "—"]
                        ]
                        Text { required property var modelData; text: modelData[0] + " " + modelData[1]
                               color: Theme.ink; font { family: Theme.mono; pixelSize: 12 } }
                    }
                }
                Rectangle { width: parent.width; height: 1; color: Theme.line }
                Label { text: win.det && win.det.conflicts.length ? "THESE WILL BE REPLACED (OLD COPIES GO TO ~/.local/share/futist/backup-…)" : "NOTHING TO REPLACE" }
                Repeater {
                    model: win.det ? win.det.conflicts : []
                    Text { required property var modelData; text: "~/" + modelData; color: Theme.warm; font { family: Theme.mono; pixelSize: 11 } }
                }
                Item { width: 1; height: 6 }
                HudButton { label: "INSTALL FUTIST"; accent: true; width: 160
                            onClicked: { win.log = []; win.result = ""; win.step = win.steps.indexOf("install"); installProc.running = true } }
            }

            // 7 installing
            Column {
                visible: win.cur === "install"; width: parent.width; spacing: 8
                H { text: win.result === "fail" ? "Something went wrong." : "Installing…" }
                Repeater {
                    model: win.log
                    Text { required property var modelData; width: body.width; wrapMode: Text.WordWrap
                           text: (modelData.kind === "STEP" ? "▸ " : modelData.kind === "WARN" ? "! " : "✕ ") + modelData.msg
                           color: modelData.kind === "STEP" ? Theme.ink : modelData.kind === "WARN" ? Theme.warm : Theme.error
                           font { family: Theme.mono; pixelSize: 12 } }
                }
                P { visible: win.result === "fail"; text: "Nothing was deleted: anything replaced so far is in ~/.local/share/futist/. You can run the installer again." }
            }

            // 8 done
            Column {
                visible: win.cur === "done"; width: parent.width; spacing: 12
                H { text: "Futist is installed." }
                P { text: win.det && win.det.hyprland ? "The bar should appear in a few seconds. If parts look off, log out and back in once."
                                                      : "Log out, then pick \"Hyprland (uwsm-managed)\" on the login screen." }
                P { visible: win.backup !== ""; text: "Your previous files are in " + win.backup.replace(win.det ? "/home/" + win.det.user : "", "~") }
                Rectangle { width: parent.width; height: 1; color: Theme.line }
                Label { text: "OPTIONAL EXTRAS (NEED YOUR PASSWORD, RUN THEM YOURSELF)" }
                Repeater {
                    model: [["Limine boot menu in the Futist look", "sudo ~/.config/noctalia/futist/boot/limine/install.sh"],
                            ["Login screen background in the Futist look", "futist-greeter-sync"]]
                    Item {
                        required property var modelData
                        width: body.width; height: 40
                        Text { y: 2; text: modelData[0]; color: Theme.ink2; font { family: Theme.sans; pixelSize: 12 } }
                        Text { y: 20; text: modelData[1]; color: Theme.accent; font { family: Theme.mono; pixelSize: 11 } }
                        HudButton { anchors { right: parent.right; verticalCenter: parent.verticalCenter }
                                   label: "COPY"; onClicked: win.copy(modelData[1]) }
                    }
                }
            }
        }

        // ------------------------------------------------------------ footer
        Item {
            id: foot
            anchors.bottom: parent.bottom
            width: parent.width; height: 58
            Rectangle { x: 26; width: parent.width - 52; height: 1; color: Theme.line }
            HudButton { x: 26; anchors.verticalCenter: parent.verticalCenter; label: "◂ BACK"
                        visible: win.step > 0 && win.cur !== "install" && win.cur !== "done"; onClicked: win.back() }
            Text { anchors.centerIn: parent; text: "NOTHING IS CHANGED UNTIL YOU PRESS INSTALL"; visible: win.step < win.steps.indexOf("install")
                   color: Theme.ink2; font { family: Theme.mono; pixelSize: 9; letterSpacing: 1.6 } }
            HudButton { anchors { right: parent.right; rightMargin: 26; verticalCenter: parent.verticalCenter }
                        visible: win.cur !== "review" && win.cur !== "install"
                        label: win.cur === "done" ? "CLOSE" : "NEXT ▸"; accent: true
                        enabled: win.canNext || win.cur === "done"
                        onClicked: win.cur === "done" ? Qt.quit() : win.next() }
        }
        }
    }
}

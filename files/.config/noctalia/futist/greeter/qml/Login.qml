pragma Singleton
import Quickshell
import Quickshell.Io
import Quickshell.Services.Greetd
import QtQuick

// Futist login: users, sessions and the greetd conversation.
//   users     /etc/passwd, uid 1000-59999 with a real login shell
//   sessions  /usr/share/wayland-sessions/*.desktop
//   last      ~/.local/state/futist-greeter/last.json (the greeter user's home): last user + session
// FUTIST_GREETER_TEST=1: no greetd; the password "futist" logs in (prints the command and quits).
Singleton {
    id: root

    readonly property bool test: Quickshell.env("FUTIST_GREETER_TEST") === "1"
    readonly property string assets: Quickshell.env("FUTIST_GREETER_ASSETS") || "/usr/local/share/futist-greeter/assets"
    readonly property string stateDir: (Quickshell.env("HOME") || "/tmp") + "/.local/state/futist-greeter"

    property var users: []            // [{name, label}]
    property var sessions: []         // [{id, name, exec}]
    property int userIdx: 0
    property int sessionIdx: 0
    readonly property var user: users[userIdx] || ({ name: "", label: "" })
    readonly property var session: sessions[sessionIdx] || ({ id: "", name: "—", exec: "" })
    property var meta: ({})           // assets/meta.json: host, display names, preferred session

    property string buffer: ""
    property string pending: ""
    property bool busy: false
    property bool leaving: false
    property int fails: 0
    property string note: ""
    signal failed()

    function nextUser(d) { if (users.length > 1) { userIdx = (userIdx + (d || 1) + users.length) % users.length; fails = 0; note = "" } }
    function nextSession(d) { if (sessions.length > 1) sessionIdx = (sessionIdx + (d || 1) + sessions.length) % sessions.length }

    function submit() {
        if (busy || leaving || !user.name) return
        busy = true; note = ""
        pending = buffer
        if (test) { fake.restart(); return }
        Greetd.createSession(user.name)
    }
    function command() {
        return session.exec.split(/\s+/).filter(a => a && !/^%[a-zA-Z]$/.test(a))
    }
    function launch() {
        saveLast()
        leaving = true            // Face fades out, then calls finish()
    }
    // marks a clean hand-over for futist-greeter-session (anything else counts as a crash), then launches
    function finish() {
        marker.running = true
    }
    Process {
        id: marker
        command: ["touch", (Quickshell.env("XDG_RUNTIME_DIR") || "/tmp") + "/futist-greeter-launched"]
        onExited: {
            if (root.test) { console.log("FUTIST-GREETER LAUNCH", root.user.name, JSON.stringify(root.command())); Qt.quit(); return }
            Greetd.launch(root.command(), [], true)
        }
    }
    function deny(msg) {
        busy = false; buffer = ""; pending = ""
        fails++
        note = (msg || "ACCESS DENIED").toUpperCase()
        failed()
    }

    // ---- greetd
    Connections {
        target: root.test ? null : Greetd
        function onAuthMessage(message, error, responseRequired, echoResponse) {
            if (responseRequired) { Greetd.respond(root.pending); root.pending = "" }
            else if (message) root.note = message.toUpperCase()
        }
        function onReadyToLaunch() { root.busy = false; root.launch() }
        function onAuthFailure(message) { root.deny(message); Greetd.cancelSession() }
        function onError(error) { root.deny(error) }
    }
    Timer {
        id: fake
        interval: 700
        onTriggered: { if (root.pending === "futist") { root.busy = false; root.launch() } else root.deny("AUTHENTICATION FAILURE") }
    }

    // ---- users
    FileView {
        path: "/etc/passwd"
        onLoaded: {
            const out = []
            for (const l of text().split("\n")) {
                const f = l.split(":")
                if (f.length < 7) continue
                const uid = parseInt(f[2])
                if (uid < 1000 || uid >= 60000 || /(nologin|false)$/.test(f[6])) continue
                out.push({ name: f[0], label: f[0].toUpperCase() })
            }
            root.users = out
            root.pickLast()
        }
    }
    // ---- sessions
    Process {
        running: true
        command: ["sh", "-c", "for f in /usr/share/wayland-sessions/*.desktop; do [ -f \"$f\" ] || continue; " +
                  "n=$(sed -n 's/^Name=//p' \"$f\" | head -1); e=$(sed -n 's/^Exec=//p' \"$f\" | head -1); " +
                  "h=$(sed -n 's/^\\(NoDisplay\\|Hidden\\)=true/x/p' \"$f\" | head -1); " +
                  "[ -n \"$e\" ] && [ -z \"$h\" ] && printf '%s\\t%s\\t%s\\n' \"$(basename \"$f\")\" \"$n\" \"$e\"; done"]
        stdout: StdioCollector { onStreamFinished: {
            root.sessions = text.split("\n").filter(l => l).map(l => { const p = l.split("\t"); return { id: p[0], name: p[1], exec: p[2] } })
            root.pickLast()
        } }
    }
    // ---- meta (written by futist-greeter-sync) and last choice
    FileView {
        path: root.assets + "/meta.json"
        printErrors: false
        onLoaded: { try { root.meta = JSON.parse(text()) } catch (e) {} root.pickLast() }
    }
    FileView {
        id: lastFile
        path: root.stateDir + "/last.json"
        printErrors: false
        property var data: ({})
        onLoaded: { try { data = JSON.parse(text()) } catch (e) { data = {} } root.pickLast() }
    }
    Process { id: saver }
    function saveLast() {
        saver.command = ["sh", "-c", "mkdir -p \"$1\" && printf '%s' \"$2\" > \"$1/last.json\"", "sh",
                         stateDir, JSON.stringify({ user: user.name, session: session.id })]
        saver.running = true
    }
    function pickLast() {
        const names = meta.names || {}
        if (users.some(u => names[u.name] && u.label !== names[u.name]))
            users = users.map(u => ({ name: u.name, label: (names[u.name] || u.name).toUpperCase() }))
        const want = lastFile.data.user || meta.default_user
        const ui = users.findIndex(u => u.name === want)
        if (ui >= 0) userIdx = ui
        const sw = lastFile.data.session || meta.default_session || "hyprland-uwsm.desktop"
        const si = sessions.findIndex(s => s.id === sw)
        if (si >= 0) sessionIdx = si
    }
}

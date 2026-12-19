pragma Singleton
import Quickshell
import Quickshell.Io
import QtQuick

// The pairing question futist-bt-agent is waiting on (empty object when none).
// The agent writes $XDG_RUNTIME_DIR/futist-bt-request.json and calls `ipc call bluetooth ask`;
// answers go back as one line in the FIFO $XDG_RUNTIME_DIR/futist-bt-answer.
Singleton {
    id: root
    readonly property string runDir: Quickshell.env("XDG_RUNTIME_DIR") || "/run/user/1000"
    property var req: ({})
    readonly property bool asking: req.id !== undefined
    // Display* requests only show a code; everything else needs YES / NO (or a PIN)
    readonly property bool needsAnswer: asking && req.kind !== "DisplayPinCode" && req.kind !== "DisplayPasskey"
    readonly property bool needsPin: req.kind === "RequestPinCode" || req.kind === "RequestPasskey"

    readonly property string question: ({
        "RequestConfirmation": "DOES THIS CODE MATCH THE ONE ON THE DEVICE?",
        "RequestAuthorization": "ALLOW THIS DEVICE TO PAIR?",
        "AuthorizeService": "ALLOW THIS DEVICE TO CONNECT?",
        "RequestPinCode": "TYPE THE PIN SHOWN ON THE DEVICE",
        "RequestPasskey": "TYPE THE PASSKEY SHOWN ON THE DEVICE",
        "DisplayPinCode": "TYPE THIS PIN ON THE DEVICE",
        "DisplayPasskey": "TYPE THIS PASSKEY ON THE DEVICE"
    })[req.kind] || ""

    function reload() { file.reload() }
    function clear() { req = ({}) }
    function answer(word, pin) {
        if (!asking) return
        const line = req.id + " " + word + (pin ? " " + pin.replace(/[^0-9A-Za-z]/g, "") : "")
        writer.command = ["sh", "-c", "printf '%s\\n' \"$1\" > \"$2\"", "sh", line, runDir + "/futist-bt-answer"]
        writer.running = true
        clear()
    }

    FileView {
        id: file
        path: root.runDir + "/futist-bt-request.json"
        printErrors: false
        onLoaded: { try { root.req = JSON.parse(text()) } catch (e) { root.req = ({}) } }
        onLoadFailed: root.req = ({})
    }
    Process { id: writer }
}

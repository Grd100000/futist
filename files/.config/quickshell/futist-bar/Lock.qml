import Quickshell
import Quickshell.Io
import Quickshell.Wayland
import Quickshell.Services.Pam
import QtQuick

// Futist lock screen (replaces Noctalia's). The background is the generated lock image
// (~/.config/noctalia/futist/lock/lock-<mode>.png: portrait, FUTIST // LOCKED, session lines); this draws
// the clock in its empty upper area and the password line under STATUS.
//   qs -c futist-bar ipc call lock lock          SUPER+L, session menu LOCK
//   qs -c futist-bar ipc call lock sleep         lock, then suspend once the lock is up (session menu SLEEP)
// Password via PAM service "login". While locked, $XDG_RUNTIME_DIR/futist-locked exists; if the bar
// restarts (crash, reload) it locks again at once. Hyprland's misc.allow_session_lock_restore lets the
// new lock take over from the dead one (misc.lua).
Scope {
    id: root

    property bool locked: false
    property bool suspendWhenSecure: false
    property string buffer: ""                // the typed password, shared by every screen's field
    property bool busy: false                 // PAM is checking
    property int fails: 0
    property string note: ""                  // last PAM error / info
    property bool leaving: false              // unlock animation running
    readonly property string stateFile: Quickshell.env("XDG_RUNTIME_DIR") + "/futist-locked"
    signal failed()

    function lock() {
        if (locked) return
        buffer = ""; fails = 0; note = ""; busy = false; leaving = false
        locked = true
        Quickshell.execDetached(["touch", stateFile])
    }
    function lockAndSuspend() {
        suspendWhenSecure = true
        if (locked && sl.secure) { suspendWhenSecure = false; Quickshell.execDetached(["systemctl", "suspend"]) }
        else lock()
    }
    function submit() {
        if (busy || leaving || buffer === "") return
        busy = true; note = ""
        pending = buffer
        if (!pam.start()) { busy = false; note = "PAM DID NOT START" }
    }
    property string pending: ""
    function finishUnlock() {
        Quickshell.execDetached(["rm", "-f", stateFile])
        locked = false
        leaving = false
    }

    // restarted while locked (crash, reload): lock again straight away
    Process {
        running: true
        command: ["test", "-e", root.stateFile]
        onExited: code => { if (code === 0) root.lock() }
    }

    PamContext {
        id: pam
        config: "login"
        onPamMessage: {
            if (responseRequired) { respond(root.pending); root.pending = "" }
            else if (message) root.note = message.toUpperCase()
        }
        onCompleted: result => {
            root.busy = false
            root.buffer = ""
            if (result === PamResult.Success) { root.leaving = true; root.note = "" }
            else {
                root.fails++
                root.note = pam.messageIsError && pam.message ? pam.message.toUpperCase() : ""
                root.failed()
            }
        }
        onError: err => { root.busy = false; root.buffer = ""; root.note = PamError.toString(err).toUpperCase(); root.failed() }
    }

    WlSessionLock {
        id: sl
        locked: root.locked
        onSecureChanged: if (secure && root.suspendWhenSecure) {
            root.suspendWhenSecure = false
            Quickshell.execDetached(["sh", "-c", "sleep 0.5; systemctl suspend"])
        }

        WlSessionLockSurface {
            id: surf
            color: Theme.bg

            Item {
                id: face
                anchors.fill: parent
                // the lock image is drawn for 1920×1080; scale its layout with the screen
                readonly property real k: Math.min(width / 1920, height / 1080)
                readonly property real ox: (width - 1920 * k) / 2
                readonly property real oy: (height - 1080 * k) / 2
                opacity: root.leaving ? 0 : 1
                Behavior on opacity {
                    NumberAnimation { duration: Theme.panel; easing.type: Easing.BezierSpline; easing.bezierCurve: Theme.easeOut
                                      onRunningChanged: if (!running && root.leaving) root.finishUnlock() }
                }

                Image {
                    anchors.fill: parent
                    source: "file://" + Quickshell.env("HOME") + "/.config/noctalia/futist/lock/lock-" + Theme.mode + ".png"
                    fillMode: Image.PreserveAspectFit
                    asynchronous: false
                    smooth: false
                }

                // everything below is placed in the image's 1920×1080 frame
                Item {
                    id: frame
                    x: face.ox; y: face.oy; width: 1920; height: 1080
                    scale: face.k; transformOrigin: Item.TopLeft

                    SystemClock { id: clock; precision: SystemClock.Seconds }

                    // ---- clock, in the empty block between FUTIST // LOCKED and SESSION
                    Item {
                        x: 973 + glitch.jolt; y: 150
                        width: 877; height: 290
                        Row {
                            id: timeRow
                            y: 0
                            spacing: 18
                            Item {
                                width: hhmm.implicitWidth; height: hhmm.implicitHeight
                                Text { x: -5; text: hhmm.text; font: hhmm.font; color: "#ff4060"; opacity: glitch.steps > 0 ? 0.8 : 0 }
                                Text { x: 5; text: hhmm.text; font: hhmm.font; color: "#38f0ff"; opacity: glitch.steps > 0 ? 0.8 : 0 }
                                Text {
                                    id: hhmm
                                    text: Qt.formatTime(clock.date, "hh:mm")
                                    color: Theme.ink
                                    font { family: Theme.cond; pixelSize: 210; bold: true; italic: true; letterSpacing: -6 }
                                }
                            }
                            Column {
                                anchors.bottom: parent.bottom; anchors.bottomMargin: 46
                                spacing: 8
                                Slant {
                                    width: 74; height: 40; lean: 10; fill: Theme.accent
                                    Text { anchors.centerIn: parent; text: Qt.formatTime(clock.date, "ss"); color: Theme.onAccent
                                           font { family: Theme.mono; pixelSize: 22; bold: true } }
                                }
                                Text { text: "SEC"; color: Theme.ink2; font { family: Theme.mono; pixelSize: 11; bold: true; letterSpacing: 2 } }
                            }
                        }
                        Text {
                            anchors.top: timeRow.bottom; anchors.topMargin: -18
                            text: Qt.locale("en_GB").toString(clock.date, "ddd  dd.MM.yyyy").toUpperCase() + "   ·   W" +
                                  (function (d) { const t = new Date(Date.UTC(d.getFullYear(), d.getMonth(), d.getDate()));
                                                  const n = t.getUTCDay() || 7; t.setUTCDate(t.getUTCDate() + 4 - n);
                                                  return Math.ceil(((t - Date.UTC(t.getUTCFullYear(), 0, 1)) / 864e5 + 1) / 7) })(clock.date)
                            color: Theme.accent
                            font { family: Theme.mono; pixelSize: 17; bold: true; letterSpacing: 2.4 }
                        }
                    }

                    // ---- password line, under STATUS
                    Item {
                        id: auth
                        x: 973 + glitch.jolt + shakeX; y: 640
                        width: 877; height: 170
                        property real shakeX: 0
                        SequentialAnimation {
                            id: shake
                            NumberAnimation { target: auth; property: "shakeX"; to: -14; duration: 40 }
                            NumberAnimation { target: auth; property: "shakeX"; to: 10; duration: 60 }
                            NumberAnimation { target: auth; property: "shakeX"; to: -6; duration: 60 }
                            NumberAnimation { target: auth; property: "shakeX"; to: 0; duration: 60 }
                        }
                        Connections { target: root; function onFailed() { shake.restart(); glitch.burst(5) } }

                        Row {
                            spacing: 14
                            Text { text: "AUTH // KEY"; color: Theme.ink2; font { family: Theme.mono; pixelSize: 13; bold: true; letterSpacing: 1.6 } }
                            Text {
                                text: root.fails > 0 ? "DENIED ×" + root.fails : ""
                                color: Theme.error; font { family: Theme.mono; pixelSize: 13; bold: true; letterSpacing: 1.6 }
                            }
                        }

                        // the field
                        Item {
                            id: field
                            y: 30; width: parent.width; height: 64
                            Rectangle { anchors.fill: parent; color: Theme.face
                                        border.width: 1; border.color: root.fails > 0 && !input.text ? Theme.error : (input.activeFocus ? Theme.accent : Theme.line) }
                            Text { id: prompt; x: 20; anchors.verticalCenter: parent.verticalCenter; text: ">"; color: Theme.accent
                                   font { family: Theme.mono; pixelSize: 26; bold: true } }
                            TextInput {
                                id: input
                                anchors { left: prompt.right; leftMargin: 16; right: enterTag.left; rightMargin: 16; verticalCenter: parent.verticalCenter }
                                echoMode: TextInput.Password
                                passwordCharacter: "■"
                                passwordMaskDelay: 0
                                color: Theme.ink
                                font { family: Theme.mono; pixelSize: 22; letterSpacing: 4 }
                                cursorVisible: false
                                focus: true
                                enabled: !root.busy && !root.leaving
                                clip: true
                                Component.onCompleted: forceActiveFocus()
                                onTextEdited: root.buffer = text
                                Connections { target: root; function onBufferChanged() { if (input.text !== root.buffer) input.text = root.buffer } }
                                Keys.onPressed: ev => {
                                    if (ev.key === Qt.Key_Return || ev.key === Qt.Key_Enter) { root.submit(); ev.accepted = true }
                                    else if (ev.key === Qt.Key_Escape) { root.buffer = ""; ev.accepted = true }
                                }
                                Text {
                                    visible: !input.text
                                    anchors.verticalCenter: parent.verticalCenter
                                    text: root.busy ? "VERIFYING" : "ENTER PASSWORD"
                                    color: Theme.ink2
                                    font { family: Theme.mono; pixelSize: 14; letterSpacing: 2.4 }
                                }
                                Rectangle {
                                    x: input.cursorRectangle.x + (input.text ? 4 : 0)
                                    anchors.verticalCenter: parent.verticalCenter
                                    width: 12; height: 26; color: Theme.accent
                                    visible: input.activeFocus && blink.on && !root.busy
                                }
                            }
                            Slant {
                                id: enterTag
                                anchors { right: parent.right; rightMargin: 12; verticalCenter: parent.verticalCenter }
                                width: 112; height: 38; lean: 10
                                fill: input.text ? Theme.accent : Theme.raised
                                Behavior on fill { ColorAnimation { duration: Theme.fast } }
                                Text { anchors.centerIn: parent; text: "ENTER ⏎"; color: input.text ? Theme.onAccent : Theme.ink2
                                       font { family: Theme.mono; pixelSize: 12; bold: true; letterSpacing: 1.6 } }
                                MouseArea { anchors.fill: parent; onClicked: root.submit() }
                            }
                            // verifying: a sweep along the field's bottom edge
                            Rectangle {
                                id: sweep
                                visible: root.busy
                                y: parent.height - 3; height: 3; width: 160; color: Theme.accent
                                SequentialAnimation on x {
                                    running: root.busy; loops: Animation.Infinite
                                    NumberAnimation { from: 0; to: field.width - 160; duration: 700; easing.type: Easing.InOutQuad }
                                    NumberAnimation { from: field.width - 160; to: 0; duration: 700; easing.type: Easing.InOutQuad }
                                }
                            }
                        }
                        QtObject { id: blink; property bool on: true }
                        Timer { interval: 530; running: root.locked; repeat: true; onTriggered: blink.on = !blink.on }

                        // status under the field: PAM notes, caps lock
                        Row {
                            y: field.y + field.height + 14
                            spacing: 22
                            Text {
                                visible: text !== ""
                                text: root.note
                                color: Theme.error
                                font { family: Theme.mono; pixelSize: 12; bold: true; letterSpacing: 1.4 }
                            }
                            Slant {
                                visible: !!Toggles.kb.caps
                                width: capsT.implicitWidth + 26; height: 22; lean: 6; fill: Theme.warm
                                Text { id: capsT; anchors.centerIn: parent; text: "CAPS LOCK"; color: Theme.bg
                                       font { family: Theme.mono; pixelSize: 11; bold: true; letterSpacing: 1.6 } }
                            }
                            Text {
                                visible: !!Toggles.kb.keymap
                                text: (Toggles.kb.keymap || "").toUpperCase()
                                color: Theme.ink2
                                font { family: Theme.mono; pixelSize: 11; letterSpacing: 1.6 }
                                anchors.verticalCenter: parent.verticalCenter
                            }
                        }
                    }

                    Glitch { id: glitch; shake: true }
                }

                Component.onCompleted: glitch.burst(3)
            }
        }
    }
}

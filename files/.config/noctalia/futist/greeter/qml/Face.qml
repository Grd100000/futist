import Quickshell
import QtQuick

// One screen of the Futist login. The background is assets/login-<mode>.png (make-lock.py --login:
// portrait, FUTIST // LOGIN, the USER and SESSION labels); this draws the clock, the USER and SESSION
// values, the password line and the power buttons on top, in the image's 1920×1080 frame.
// Only the primary screen gets the controls; the others show the background and the clock.
Item {
    id: face
    property bool primary: true
    readonly property real k: Math.min(width / 1920, height / 1080)
    readonly property real ox: (width - 1920 * k) / 2
    readonly property real oy: (height - 1080 * k) / 2

    Rectangle { anchors.fill: parent; color: Theme.bg }

    Item {
        anchors.fill: parent
        opacity: Login.leaving ? 0 : 1
        Behavior on opacity {
            NumberAnimation { duration: Theme.panel; easing.type: Easing.BezierSpline; easing.bezierCurve: Theme.easeOut
                              onRunningChanged: if (!running && Login.leaving && face.primary) Login.finish() }
        }

        Image {
            anchors.fill: parent
            source: "file://" + Login.assets + "/login-" + Theme.mode + ".png"
            fillMode: Image.PreserveAspectFit
            smooth: false
        }

        Item {
            id: frame
            x: face.ox; y: face.oy; width: 1920; height: 1080
            scale: face.k; transformOrigin: Item.TopLeft

            SystemClock { id: clock; precision: SystemClock.Seconds }

            // ---- clock (same as the lock screen)
            Item {
                x: 973 + glitch.jolt; y: 150
                width: 877; height: 290
                Row {
                    id: timeRow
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
                    text: Qt.locale("en_GB").toString(clock.date, "ddd  dd.MM.yyyy").toUpperCase() + "   ·   " + (Login.meta.host || "")
                    color: Theme.accent
                    font { family: Theme.mono; pixelSize: 17; bold: true; letterSpacing: 2.4 }
                }
            }

            // ---- USER and SESSION values: click (or F2 / F3) for the next one
            component Pick: Item {
                id: pick
                property string value: ""
                property int count: 1
                signal step(int d)
                width: 700; height: 30
                Row {
                    spacing: 12
                    anchors.verticalCenter: parent.verticalCenter
                    Text { text: pick.value; color: Theme.ink; font { family: Theme.mono; pixelSize: 17; bold: true; letterSpacing: 0.6 } }
                    Text { visible: pick.count > 1; anchors.verticalCenter: parent.verticalCenter
                           text: "◂ ▸"; color: pickMa.containsMouse ? Theme.accent : Theme.ink2
                           font { family: Theme.mono; pixelSize: 13 } }
                }
                MouseArea { id: pickMa; anchors.fill: parent; hoverEnabled: true; enabled: pick.count > 1
                            cursorShape: Qt.PointingHandCursor; acceptedButtons: Qt.LeftButton | Qt.RightButton
                            onClicked: m => pick.step(m.button === Qt.RightButton ? -1 : 1) }
            }
            Pick {
                visible: face.primary
                x: 1123; y: 497 - 21
                value: Login.user.label + (Login.meta.host ? "  @  " + Login.meta.host : "")
                count: Login.users.length
                onStep: d => Login.nextUser(d)
            }
            Pick {
                visible: face.primary
                x: 1123; y: 531 - 21
                value: Login.session.name.toUpperCase()
                count: Login.sessions.length
                onStep: d => Login.nextSession(d)
            }

            // ---- password line
            Item {
                id: auth
                visible: face.primary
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
                Connections { target: Login; function onFailed() { shake.restart(); glitch.burst(5) } }

                Row {
                    spacing: 14
                    Text { text: "AUTH // KEY"; color: Theme.ink2; font { family: Theme.mono; pixelSize: 13; bold: true; letterSpacing: 1.6 } }
                    Text { text: Login.fails > 0 ? "DENIED ×" + Login.fails : ""
                           color: Theme.error; font { family: Theme.mono; pixelSize: 13; bold: true; letterSpacing: 1.6 } }
                }
                Item {
                    id: field
                    y: 30; width: parent.width; height: 64
                    Rectangle { anchors.fill: parent; color: Theme.face
                                border.width: 1; border.color: Login.fails > 0 && !input.text ? Theme.error : (input.activeFocus ? Theme.accent : Theme.line) }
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
                        focus: face.primary
                        enabled: !Login.busy && !Login.leaving
                        clip: true
                        Component.onCompleted: if (face.primary) forceActiveFocus()
                        onEnabledChanged: if (enabled && face.primary) forceActiveFocus()
                        onTextEdited: Login.buffer = text
                        Connections { target: Login; function onBufferChanged() { if (input.text !== Login.buffer) input.text = Login.buffer } }
                        Keys.onPressed: ev => {
                            if (ev.key === Qt.Key_Return || ev.key === Qt.Key_Enter) { Login.submit(); ev.accepted = true }
                            else if (ev.key === Qt.Key_Escape) { Login.buffer = ""; ev.accepted = true }
                            else if (ev.key === Qt.Key_F2) { Login.nextUser(1); ev.accepted = true }
                            else if (ev.key === Qt.Key_F3) { Login.nextSession(1); ev.accepted = true }
                        }
                        Text {
                            visible: !input.text
                            anchors.verticalCenter: parent.verticalCenter
                            text: Login.busy ? "VERIFYING" : "ENTER PASSWORD"
                            color: Theme.ink2
                            font { family: Theme.mono; pixelSize: 14; letterSpacing: 2.4 }
                        }
                        Rectangle {
                            x: input.cursorRectangle.x + (input.text ? 4 : 0)
                            anchors.verticalCenter: parent.verticalCenter
                            width: 12; height: 26; color: Theme.accent
                            visible: input.activeFocus && blink.on && !Login.busy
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
                        MouseArea { anchors.fill: parent; cursorShape: Qt.PointingHandCursor; onClicked: Login.submit() }
                    }
                    Rectangle {
                        visible: Login.busy
                        y: parent.height - 3; height: 3; width: 160; color: Theme.accent
                        SequentialAnimation on x {
                            running: Login.busy; loops: Animation.Infinite
                            NumberAnimation { from: 0; to: field.width - 160; duration: 700; easing.type: Easing.InOutQuad }
                            NumberAnimation { from: field.width - 160; to: 0; duration: 700; easing.type: Easing.InOutQuad }
                        }
                    }
                }
                QtObject { id: blink; property bool on: true }
                Timer { interval: 530; running: true; repeat: true; onTriggered: blink.on = !blink.on }

                Row {
                    y: field.y + field.height + 14
                    spacing: 22
                    Text { visible: text !== ""; text: Login.note; color: Theme.error
                           font { family: Theme.mono; pixelSize: 12; bold: true; letterSpacing: 1.4 } }
                    Text { text: (Login.users.length > 1 ? "F2  USER   " : "") + (Login.sessions.length > 1 ? "F3  SESSION" : "")
                           color: Theme.ink2; opacity: 0.7; font { family: Theme.mono; pixelSize: 11; letterSpacing: 1.6 } }
                }
            }

            // ---- power: first click arms (3 s), second click runs
            Row {
                visible: face.primary
                x: 1826 - width; y: 985
                spacing: 8
                Repeater {
                    model: [["RESTART", "reboot"], ["POWER OFF", "poweroff"]]
                    HudButton {
                        required property var modelData
                        property bool armed: false
                        label: armed ? "CONFIRM " + modelData[0] : modelData[0]
                        danger: armed
                        onClicked: {
                            if (armed) Quickshell.execDetached(["systemctl", modelData[1]])
                            else { armed = true; disarm.restart() }
                        }
                        Timer { id: disarm; interval: 3000; onTriggered: parent.armed = false }
                    }
                }
            }

            Glitch { id: glitch; shake: true }
        }
    }
    Component.onCompleted: glitch.burst(3)
}

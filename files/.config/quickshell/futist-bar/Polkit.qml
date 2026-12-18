import Quickshell
import Quickshell.Wayland
import Quickshell.Services.Polkit
import QtQuick

// Futist polkit agent: the password prompt for pkexec, systemctl, package installs and the like
// (replaces Noctalia's; Noctalia's agent is off: ~/.config/noctalia/config.toml [shell] polkit_agent).
// Only one agent can hold the session, so if Noctalia's still has it this one stays unregistered
// and logs it. Enter authorizes, Esc cancels; a wrong password shakes the card and says so.
PanelWindow {
    id: win
    screen: Panels.screen
    anchors { top: true; bottom: true; left: true; right: true }
    exclusiveZone: -1
    color: "transparent"
    WlrLayershell.namespace: "futist-polkit"
    WlrLayershell.layer: WlrLayer.Overlay
    WlrLayershell.keyboardFocus: shown ? WlrKeyboardFocus.Exclusive : WlrKeyboardFocus.None
    visible: shown || fadeOut.running

    PolkitAgent {
        id: agent
        onIsRegisteredChanged: console.log("futist polkit agent registered:", isRegistered)
        onAuthenticationRequestStarted: { input.text = ""; win.failedOnce = false; openAnim.restart(); headGlitch.burst(3) }
    }
    readonly property var flow: agent.flow
    readonly property bool shown: agent.isActive && !!flow
    property bool failedOnce: false
    onShownChanged: if (!shown) fadeOut.restart()

    Connections {
        target: win.flow
        function onAuthenticationFailed() { win.failedOnce = true; input.text = ""; shake.restart(); headGlitch.burst(4) }
    }
    function submit() {
        if (!flow || !flow.isResponseRequired) return
        flow.submit(input.text)
        input.text = ""
    }
    function cancel() { if (flow) flow.cancelAuthenticationRequest() }

    // scrim
    Rectangle {
        anchors.fill: parent
        color: "#000000"
        opacity: win.shown ? 0.5 : 0
        Behavior on opacity { NumberAnimation { duration: Theme.quick } }
        MouseArea { anchors.fill: parent }          // swallow clicks; cancelling needs Esc or the button
    }

    Item {
        id: card
        width: 560
        height: body.implicitHeight + 74 + 28
        anchors.centerIn: parent
        anchors.horizontalCenterOffset: headGlitch.jolt + shakeX
        property real shakeX: 0
        opacity: 0

        ParallelAnimation {
            id: openAnim
            NumberAnimation { target: card; property: "opacity"; from: 0; to: 1; duration: Theme.quick; easing.type: Easing.BezierSpline; easing.bezierCurve: Theme.easeOut }
            NumberAnimation { target: card; property: "anchors.verticalCenterOffset"; from: 14; to: 0; duration: Theme.base; easing.type: Easing.BezierSpline; easing.bezierCurve: Theme.easeOut }
        }
        NumberAnimation { id: fadeOut; target: card; property: "opacity"; to: 0; duration: Theme.fast }
        SequentialAnimation {
            id: shake
            NumberAnimation { target: card; property: "shakeX"; to: -10; duration: 40 }
            NumberAnimation { target: card; property: "shakeX"; to: 8; duration: 60 }
            NumberAnimation { target: card; property: "shakeX"; to: -5; duration: 60 }
            NumberAnimation { target: card; property: "shakeX"; to: 0; duration: 60 }
        }

        // body well
        Rectangle { anchors.fill: parent; color: Theme.bg; border.width: 1; border.color: Theme.line }
        Column {
            anchors { fill: parent; topMargin: 74 }
            clip: true; opacity: 0.18; spacing: 2
            Repeater { model: Math.ceil(card.height / 3); Rectangle { width: card.width; height: 1; color: "#000000" } }
        }

        // header: accent corner block, title knocked out, meta lines
        Item {
            id: head
            width: parent.width; height: 74
            CornerSlant { span: parent.width; height: 74; lean: 18; fill: win.failedOnce ? Theme.error : Theme.accent }
            Item {
                x: 14 + headGlitch.jolt * 0.6; y: 8
                width: ttl.implicitWidth; height: ttl.implicitHeight
                Text { x: -4; text: ttl.text; font: ttl.font; color: "#ff4060"; opacity: headGlitch.steps > 0 ? 0.8 : 0 }
                Text { x: 4; text: ttl.text; font: ttl.font; color: "#38f0ff"; opacity: headGlitch.steps > 0 ? 0.8 : 0 }
                Text { id: ttl; text: "AUTH"; color: Theme.bg
                       font { family: Theme.cond; pixelSize: 50; bold: true; italic: true; letterSpacing: -1 } }
            }
            Column {
                x: 170; anchors.verticalCenter: parent.verticalCenter
                spacing: 6
                Text { text: "FUTIST // ELEVATE"; color: Theme.bg; font { family: Theme.mono; pixelSize: 10; bold: true; letterSpacing: 2.5 } }
                Text { text: win.failedOnce ? "ACCESS DENIED // RETRY" : "PRIVILEGE REQUEST"; color: Theme.bg
                       font { family: Theme.mono; pixelSize: 9; letterSpacing: 2 } }
            }
            Slant {
                x: parent.width - 96; y: 14; width: 80; height: 46; lean: 12; fill: Theme.bg
                Text { anchors.centerIn: parent; text: "R0"; color: win.failedOnce ? Theme.error : Theme.accent
                       font { family: Theme.cond; pixelSize: 26; bold: true; italic: true } }
            }
            Glitch { id: headGlitch }
        }

        Column {
            id: body
            x: 24; y: 74 + 20
            width: parent.width - 48
            spacing: 14

            Text {
                width: parent.width
                text: win.flow ? win.flow.message : ""
                wrapMode: Text.Wrap
                color: Theme.ink
                font { family: Theme.sans; pixelSize: 14 }
            }
            // what is asking, and as whom
            Grid {
                columns: 2; columnSpacing: 16; rowSpacing: 5
                Text { text: "ACTION"; color: Theme.ink2; font { family: Theme.mono; pixelSize: 9; letterSpacing: 1.5 } }
                Text { text: win.flow ? win.flow.actionId : ""; color: Theme.ink2; width: body.width - 80; elide: Text.ElideMiddle
                       font { family: Theme.mono; pixelSize: 10 } }
                Text { text: "AS"; color: Theme.ink2; font { family: Theme.mono; pixelSize: 9; letterSpacing: 1.5 } }
                Text { text: (win.flow && win.flow.selectedIdentity && win.flow.selectedIdentity.displayName) || "—"
                       color: Theme.ink; font { family: Theme.mono; pixelSize: 10; bold: true } }
            }

            // password line: accent prompt, masked input, block cursor
            Item {
                width: parent.width; height: 44
                Rectangle { anchors.fill: parent; color: Theme.face; border.width: 1; border.color: input.activeFocus ? Theme.accent : Theme.line }
                Text { id: prompt; x: 14; anchors.verticalCenter: parent.verticalCenter; text: ">"; color: Theme.accent
                       font { family: Theme.mono; pixelSize: 18; bold: true } }
                TextInput {
                    id: input
                    anchors { left: prompt.right; leftMargin: 12; right: parent.right; rightMargin: 14; verticalCenter: parent.verticalCenter }
                    echoMode: win.flow && win.flow.responseVisible ? TextInput.Normal : TextInput.Password
                    passwordCharacter: "■"
                    color: Theme.ink
                    font { family: Theme.mono; pixelSize: 16; letterSpacing: 2 }
                    cursorVisible: false
                    focus: win.shown
                    enabled: !!win.flow && win.flow.isResponseRequired
                    Keys.onPressed: ev => {
                        if (ev.key === Qt.Key_Escape) { win.cancel(); ev.accepted = true }
                        else if (ev.key === Qt.Key_Return || ev.key === Qt.Key_Enter) { win.submit(); ev.accepted = true }
                    }
                    Text {
                        visible: !input.text
                        anchors.verticalCenter: parent.verticalCenter
                        text: ((win.flow && win.flow.inputPrompt) || "Password").replace(/:\s*$/, "").toUpperCase()
                        color: Theme.ink2
                        font { family: Theme.mono; pixelSize: 11; letterSpacing: 2 }
                    }
                    Rectangle {
                        x: input.cursorRectangle.x + (input.text ? 3 : 0); anchors.verticalCenter: parent.verticalCenter
                        width: 9; height: 18; color: Theme.accent
                        visible: input.activeFocus && blink.on
                    }
                }
                QtObject { id: blink; property bool on: true }
                Timer { interval: 530; running: win.shown; repeat: true; onTriggered: blink.on = !blink.on }
            }

            // feedback from PAM (wrong password, fingerprint hints)
            Text {
                visible: text !== ""
                width: parent.width
                wrapMode: Text.Wrap
                text: win.flow && win.flow.supplementaryMessage ? win.flow.supplementaryMessage.toUpperCase()
                    : win.failedOnce ? "AUTHENTICATION FAILED // TRY AGAIN" : ""
                color: (win.flow && win.flow.supplementaryIsError) || win.failedOnce ? Theme.error : Theme.ink2
                font { family: Theme.mono; pixelSize: 10; bold: true; letterSpacing: 1.2 }
            }

            // buttons
            Row {
                anchors.right: parent.right
                spacing: 10
                Repeater {
                    model: [{ t: "CANCEL", k: "ESC", primary: false }, { t: "AUTHORIZE", k: "⏎", primary: true }]
                    Item {
                        id: btn
                        required property var modelData
                        width: 150; height: 34
                        Slant { anchors.fill: parent; lean: 10
                                fill: btn.modelData.primary ? Theme.accent : (ma.containsMouse ? Theme.hover : Theme.raised) }
                        Row {
                            anchors.centerIn: parent; spacing: 10
                            Text { text: btn.modelData.t; color: btn.modelData.primary ? Theme.onAccent : Theme.ink
                                   font { family: Theme.mono; pixelSize: 11; bold: true; letterSpacing: 1.5 } }
                            Text { text: btn.modelData.k; color: btn.modelData.primary ? Theme.onAccent : Theme.ink2; opacity: 0.7
                                   anchors.verticalCenter: parent.verticalCenter
                                   font { family: Theme.mono; pixelSize: 9 } }
                        }
                        MouseArea { id: ma; anchors.fill: parent; hoverEnabled: true
                                    onClicked: btn.modelData.primary ? win.submit() : win.cancel() }
                    }
                }
            }
        }
    }
}

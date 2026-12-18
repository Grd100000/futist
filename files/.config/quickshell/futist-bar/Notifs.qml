pragma Singleton
import Quickshell
import Quickshell.Io
import Quickshell.Services.Notifications
import QtQuick

// Futist notification service (replaces Noctalia's daemon).
//   history: newest first, plain records, kept across restarts in ~/.local/state/futist-notify/state.json
//   popups:  keys of records currently shown as toasts
//   dnd:     Do Not Disturb (critical notifications still pop up)
// A record keeps a link to its live Notification while the sending app still holds it, so
// actions keep working from the history page.
Singleton {
    id: root
    property var history: []
    property var popups: []
    property bool dnd: false
    property real seenUpTo: 0              // time (ms) of the newest record the user has looked at
    readonly property int unread: history.filter(r => r.time > seenUpTo).length
    readonly property int maxHistory: 100
    property var live: ({})               // key -> Notification
    property int serial: 0

    signal arrived(string key)

    NotificationServer {
        id: server
        keepOnReload: true
        persistenceSupported: true
        bodySupported: true
        bodyMarkupSupported: true
        bodyHyperlinksSupported: true
        actionsSupported: true
        imageSupported: true
        onNotification: n => root.add(n)
    }

    function now() { return Date.now() }
    function syncTag(n) {
        const h = n.hints || {}
        return h["x-canonical-private-synchronous"] || h["synchronous"] || h["x-dunst-stack-tag"] || ""
    }
    function iconFor(n) {
        const i = n.appIcon || ""
        if (i.startsWith("/") || i.startsWith("file:")) return i
        return i || n.desktopEntry || ""
    }
    function add(n) {
        n.tracked = true
        const tag = syncTag(n)
        // replace a previous notification with the same id or the same sync tag
        const old = history.find(r => (r.nid === n.id && r.app === n.appName) || (tag && r.tag === tag && r.app === n.appName))
        if (old) drop(old.key, false)
        const key = "n" + (++serial) + "-" + now()
        const img = (n.image || "")
        const rec = {
            key: key, nid: n.id, app: n.appName || "SYSTEM", icon: iconFor(n),
            image: img.startsWith("/") || img.startsWith("file:") ? img : "",
            summary: n.summary || "", body: n.body || "", time: now(),
            urgency: n.urgency, tag: tag, transient: n.transient,
            timeout: n.expireTimeout,
            actions: (n.actions || []).map(a => ({ id: a.identifier, text: a.text }))
        }
        const l = Object.assign({}, live); l[key] = n; live = l
        n.closed.connect(() => root.unlink(key))
        if (!rec.transient) history = [rec].concat(history).slice(0, maxHistory)
        // trim history: let go of senders' objects that fell off the end
        for (const k in live) if (!history.some(r => r.key === k) && k !== key && !popups.includes(k)) unlink(k, true)
        if (!dnd || rec.urgency === NotificationUrgency.Critical) {
            popups = [key].concat(popups).slice(0, 5)
            if (rec.transient) transientRecs[key] = rec
        }
        save()
        arrived(key)
    }
    property var transientRecs: ({})
    function record(key) { return history.find(r => r.key === key) || transientRecs[key] || null }
    function liveOf(key) { return live[key] || null }
    function hasLive(key) { return !!live[key] }
    // the sending app closed it (or we dismissed it)
    function unlink(key, dismiss) {
        const n = live[key]
        if (!n) return
        const l = Object.assign({}, live); delete l[key]; live = l
        if (dismiss) { try { n.dismiss() } catch (e) {} }
        hidePopup(key)
    }
    // hiding a popup: the card plays its exit, then the sweep below removes it from the stack
    property var leaving: ({})            // key -> time the exit started
    function hidePopup(key) {
        if (!popups.includes(key) || leaving[key]) return
        const l = Object.assign({}, leaving); l[key] = Date.now(); leaving = l
        sweep.start()
    }
    function finishHide(key) {
        popups = popups.filter(k => k !== key)
        const l = Object.assign({}, leaving); delete l[key]; leaving = l
        delete transientRecs[key]
    }
    Timer {
        id: sweep
        interval: 60; repeat: true
        onTriggered: {
            const now = Date.now()
            for (const k in root.leaving) if (now - root.leaving[k] > Theme.quick + 60) root.finishHide(k)
            if (!Object.keys(root.leaving).length) stop()
        }
    }
    // remove from history and tell the app
    function drop(key, dismissIt) {
        hidePopup(key)
        unlink(key, dismissIt !== false)
        history = history.filter(r => r.key !== key)
        save()
    }
    function invoke(key, actionId) {
        const n = live[key]
        if (n) {
            const a = (n.actions || []).find(x => x.identifier === actionId)
            if (a) a.invoke()
        }
        if (!n || !(n.resident)) drop(key, true)
        else hidePopup(key)
    }
    function clearAll() {
        for (const r of history) unlink(r.key, true)
        history = []; popups = []
        save()
    }
    function markSeen() { if (history.length) seenUpTo = history[0].time; save() }
    function setDnd(on) {
        dnd = on
        if (on) popups = popups.filter(k => { const r = record(k); return r && r.urgency === NotificationUrgency.Critical })
        save()
    }

    // ---- persistence (text only; images from apps are only kept when they are files)
    FileView {
        id: store
        path: Quickshell.env("HOME") + "/.local/state/futist-notify/state.json"
        atomicWrites: true
        printErrors: false
        onLoaded: {
            try {
                const s = JSON.parse(text())
                root.history = (s.history || []).concat(root.history.filter(r => !(s.history || []).some(o => o.key === r.key)))
                    .sort((a, b) => b.time - a.time).slice(0, root.maxHistory)
                root.dnd = !!s.dnd
                root.seenUpTo = s.seenUpTo || 0
                root.serial = s.serial || 0
            } catch (e) {}
            root.ready = true
        }
        onLoadFailed: root.ready = true
    }
    property bool ready: false
    function save() { if (ready) saveSoon.restart() }
    Timer {
        id: saveSoon
        interval: 400
        onTriggered: {
            Quickshell.execDetached(["mkdir", "-p", Quickshell.env("HOME") + "/.local/state/futist-notify"])
            store.setText(JSON.stringify({ dnd: root.dnd, seenUpTo: root.seenUpTo, serial: root.serial, history: root.history }))
        }
    }

    function ago(t) {
        const s = Math.max(0, Math.round((clock.date.getTime() - t) / 1000))
        if (s < 45) return "NOW"
        if (s < 3600) return Math.round(s / 60) + "M"
        if (s < 86400) return Math.round(s / 3600) + "H"
        return Math.round(s / 86400) + "D"
    }
    SystemClock { id: clock; precision: SystemClock.Minutes }
}

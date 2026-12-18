import QtQuick

// Small line-drawn glyphs so the bar needs no icon font: "power", "launcher", "bluetooth", "bell", "bell-off"
Canvas {
    id: g
    property string kind: "power"
    property color color: Theme.ink
    implicitWidth: 16
    implicitHeight: 16
    onColorChanged: requestPaint()
    onKindChanged: requestPaint()
    onPaint: {
        const c = getContext("2d"), w = width, h = height
        c.reset()
        c.strokeStyle = color; c.fillStyle = color; c.lineWidth = 1.6; c.lineCap = "square"
        if (kind === "power") {
            c.beginPath(); c.arc(w / 2, h / 2 + 1, w / 2 - 2, -Math.PI / 2 + 0.75, Math.PI * 1.5 - 0.75); c.stroke()
            c.beginPath(); c.moveTo(w / 2, 1.5); c.lineTo(w / 2, h / 2); c.stroke()
        } else if (kind === "launcher") {
            const s = 4.5, gap = 3, o = (w - 2 * s - gap) / 2
            for (const dx of [0, s + gap]) for (const dy of [0, s + gap]) c.fillRect(o + dx, o + dy, s, s)
        } else if (kind === "bluetooth") {
            c.lineWidth = 1.4
            c.beginPath()
            c.moveTo(w * 0.28, h * 0.30); c.lineTo(w * 0.72, h * 0.70); c.lineTo(w * 0.5, h * 0.9)
            c.lineTo(w * 0.5, h * 0.1); c.lineTo(w * 0.72, h * 0.30); c.lineTo(w * 0.28, h * 0.70)
            c.stroke()
        } else if (kind === "bell" || kind === "bell-off") {
            c.lineWidth = 1.5
            c.beginPath()
            c.moveTo(w * 0.16, h * 0.76)
            c.lineTo(w * 0.27, h * 0.62); c.lineTo(w * 0.27, h * 0.42)
            c.arc(w * 0.5, h * 0.42, w * 0.23, Math.PI, 0)
            c.lineTo(w * 0.73, h * 0.62); c.lineTo(w * 0.84, h * 0.76)
            c.closePath(); c.stroke()
            c.fillRect(w * 0.42, h * 0.84, w * 0.16, h * 0.1)
            if (kind === "bell-off") { c.beginPath(); c.moveTo(w * 0.1, h * 0.1); c.lineTo(w * 0.9, h * 0.9); c.stroke() }
        }
    }
}

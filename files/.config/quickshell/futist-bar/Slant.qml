import QtQuick
import QtQuick.Shapes

// Parallelogram (HUD panel shape): top edge shifted right by `lean` px.
Shape {
    id: s
    property color fill: Theme.accent
    property color stroke: "transparent"
    property real strokeWidth: 0
    property real lean: height * 0.26
    preferredRendererType: Shape.CurveRenderer
    ShapePath {
        fillColor: s.fill
        strokeColor: s.stroke
        strokeWidth: s.strokeWidth
        joinStyle: ShapePath.MiterJoin
        startX: s.lean; startY: 0
        PathLine { x: s.width; y: 0 }
        PathLine { x: s.width - s.lean; y: s.height }
        PathLine { x: 0; y: s.height }
        PathLine { x: s.lean; y: 0 }
    }
}

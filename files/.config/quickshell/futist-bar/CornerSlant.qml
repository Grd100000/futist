import QtQuick

// A slanted block on a frame's top-left corner: its top edge starts at the frame's left side and
// its bottom corner hooks out over it by `lean` (DESIGN.md, "the corner block"). Place it at the
// frame's origin; `span` is the length of the top edge from there. Needs `lean` px of room on the
// frame's left.
Slant {
    property real span: 100
    x: -lean
    width: span + lean
}

import QtQuick 2.4
import "CutoutGeometry.js" as Geo

// System-wide SM7125 display cutout overlay for Lomiri (matches Android ScreenDecorations).
// Shows the small physical punch-hole ring/pill when idle and expands to the
// larger bleed-blocking ring/pill whenever front camera (cameraId=1) is open.
Item {
    id: cutoutOverlay

    anchors.fill: parent
    z: 150
    visible: true

    property bool frontCameraActive: false

    readonly property real shortSide: Math.min(width, height)
    readonly property real longSide: Math.max(width, height)
    readonly property real sx: shortSide / Geo.panelW
    readonly property real sy: longSide / Geo.panelH
    readonly property var shape: frontCameraActive ? Geo.active : Geo.idle

    function refreshState() {
        try {
            var xhr = new XMLHttpRequest()
            xhr.open("GET", "file:///run/sm7125-cutout/active", false)
            xhr.send()
            var active = (xhr.responseText || "").trim() === "1"
            if (active !== cutoutOverlay.frontCameraActive)
                cutoutOverlay.frontCameraActive = active
        } catch (e) {}
    }

    Component.onCompleted: refreshState()

    Timer {
        interval: 250
        repeat: true
        running: true
        onTriggered: cutoutOverlay.refreshState()
    }

    Rectangle {
        color: "#000000"
        x: Math.round(cutoutOverlay.shape.x * cutoutOverlay.sx)
        y: Math.round(cutoutOverlay.shape.y * cutoutOverlay.sy)
        width: Math.round(cutoutOverlay.shape.w * cutoutOverlay.sx)
        height: Math.round(cutoutOverlay.shape.h * cutoutOverlay.sy)
        radius: Math.round(cutoutOverlay.shape.r * cutoutOverlay.sy)
    }
}

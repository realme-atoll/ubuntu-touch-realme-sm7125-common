import QtQuick 2.4
import Qt.labs.folderlistmodel 2.1
import "CutoutGeometry.js" as Geo

// System-wide SM7125 display cutout overlay for Lomiri (matches Android ScreenDecorations).
// Shows the small physical punch-hole ring/pill when idle and expands to the
// larger bleed-blocking ring/pill whenever front camera (cameraId=1) is open.
Item {
    id: cutoutOverlay

    anchors.fill: parent
    z: 150
    visible: true

    readonly property bool frontCameraActive: frontMarkerModel.count > 0

    readonly property real shortSide: Math.min(width, height)
    readonly property real longSide: Math.max(width, height)
    readonly property real sx: shortSide / Geo.panelW
    readonly property real sy: longSide / Geo.panelH
    readonly property var shape: frontCameraActive ? Geo.active : Geo.idle

    FolderListModel {
        id: frontMarkerModel
        folder: "file:///run/sm7125-cutout"
        nameFilters: ["front-active"]
        showDirs: false
        showFiles: true
        showDotAndDotDot: false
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

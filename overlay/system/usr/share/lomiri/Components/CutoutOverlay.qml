import QtQuick 2.4
import QtQuick.Window 2.2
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

    readonly property real rectW: shape.w * sx
    readonly property real rectH: shape.h * sy
    readonly property real baseCx: (shape.x + shape.w / 2) * sx
    readonly property real baseCy: (shape.y + shape.h / 2) * sy
    readonly property real pxOffX: baseCx - shortSide / 2
    readonly property real pxOffY: baseCy - longSide / 2

    // Match UdfpsOverlay.qml: Shell rotates with orientationAngle, so map the
    // physical panel cutout coordinates back into rotated shell coordinates.
    readonly property int shellAngle: {
        if (cutoutOverlay.parent && cutoutOverlay.parent.orientationAngle !== undefined)
            return ((cutoutOverlay.parent.orientationAngle % 360) + 360) % 360
        switch (Screen.orientation) {
        case Qt.InvertedLandscapeOrientation:
            return 90
        case Qt.InvertedPortraitOrientation:
            return 180
        case Qt.LandscapeOrientation:
            return 270
        default:
            return 0
        }
    }

    readonly property bool sideways: shellAngle === 90 || shellAngle === 270
    readonly property real cx: {
        switch (shellAngle) {
        case 90:  return longSide / 2 + pxOffY
        case 180: return shortSide / 2 - pxOffX
        case 270: return longSide / 2 - pxOffY
        default:  return shortSide / 2 + pxOffX
        }
    }
    readonly property real cy: {
        switch (shellAngle) {
        case 90:  return shortSide / 2 - pxOffX
        case 180: return longSide / 2 - pxOffY
        case 270: return shortSide / 2 + pxOffX
        default:  return longSide / 2 + pxOffY
        }
    }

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
        width: Math.round(cutoutOverlay.sideways ? cutoutOverlay.rectH : cutoutOverlay.rectW)
        height: Math.round(cutoutOverlay.sideways ? cutoutOverlay.rectW : cutoutOverlay.rectH)
        x: Math.round(cutoutOverlay.cx - width / 2)
        y: Math.round(cutoutOverlay.cy - height / 2)
        radius: Math.round(cutoutOverlay.shape.r * Math.min(cutoutOverlay.sx, cutoutOverlay.sy))
    }
}

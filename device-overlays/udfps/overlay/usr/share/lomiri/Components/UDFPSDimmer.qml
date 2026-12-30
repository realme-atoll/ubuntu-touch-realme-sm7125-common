/*
 * Copyright 2025-2026 Volla Systeme GmbH
 *
 * This program is free software; you can redistribute it and/or modify
 * it under the terms of the GNU Lesser General Public License as published by
 * the Free Software Foundation; version 3.
 *
 * This program is distributed in the hope that it will be useful,
 * but WITHOUT ANY WARRANTY; without even the implied warranty of
 * MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
 * GNU Lesser General Public License for more details.
 *
 * You should have received a copy of the GNU Lesser General Public License
 * along with this program.  If not, see <http://www.gnu.org/licenses/>.
 */

import QtQuick 2.4
import QtQuick.Window 2.2
import Lomiri.Components 1.3
import Biometryd 0.0
import Utils 0.1
import Sm7125.Udfps 1.0

/* Optical UDFPS overlay for SM7125 (1080x2400 AMOLED).
 * Sm7125.Udfps (UdfpsHbm) is the single owner of dimlayer_hbm, notify_fppress,
 * and hbm sysfs transitions, matching the Sailfish OS architecture.
 */
Item {
    id: udfps

    DeviceConfig {
        id: deviceConfig
    }

    UdfpsHbm {
        id: udfpsHbm
    }

    // Lomiri 0.5.0 DeviceConfig::sensorLocationX/Y are quint8 and overflow > 255.
    // Derive coordinates from physical panel axes so rotation never swaps them.
    readonly property real shortSide: Math.min(udfps.width, udfps.height)
    readonly property real longSide: Math.max(udfps.width, udfps.height)
    readonly property real baseX: shortSide * (540.0 / 1080.0)
    readonly property real baseY: longSide * (2197.0 / 2400.0)
    readonly property real sensorRadius: longSide * (97.0 / 2400.0)
    readonly property real pxOffX: baseX - shortSide / 2
    readonly property real pxOffY: baseY - longSide / 2

    readonly property int shellAngle: {
        if (udfps.parent && udfps.parent.orientationAngle !== undefined)
            return ((udfps.parent.orientationAngle % 360) + 360) % 360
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

    readonly property real sensorLocationX: {
        switch (shellAngle) {
        case 90:  return longSide / 2 + pxOffY
        case 180: return shortSide / 2 - pxOffX
        case 270: return longSide / 2 - pxOffY
        default:  return shortSide / 2 + pxOffX
        }
    }

    readonly property real sensorLocationY: {
        switch (shellAngle) {
        case 90:  return shortSide / 2 - pxOffX
        case 180: return longSide / 2 - pxOffY
        case 270: return shortSide / 2 + pxOffX
        default:  return longSide / 2 + pxOffY
        }
    }

    function readSysfsInt(path) {
        try {
            var xhr = new XMLHttpRequest();
            xhr.open("GET", "file://" + path, false);
            xhr.send();
            if (xhr.status === 0 || xhr.status === 200) {
                var v = parseInt((xhr.responseText || "").trim(), 10);
                if (!isNaN(v))
                    return v;
            }
        } catch (e) {}
        return -1;
    }

    function blToAlpha(bl) {
        var lut = [
            [0, 255], [100, 239], [190, 235], [300, 223],
            [415, 214], [619, 193], [823, 170], [1027, 147],
            [1231, 128], [1435, 105], [1639, 87], [1748, 69],
            [1843, 64], [1950, 52], [2047, 40], [2560, 32]
        ];
        if (bl <= lut[0][0]) return lut[0][1];
        for (var i = 1; i < lut.length; i++) {
            if (bl <= lut[i][0]) {
                var b0 = lut[i - 1][0], a0 = lut[i - 1][1];
                var b1 = lut[i][0], a1 = lut[i][1];
                return Math.round(a0 + (a1 - a0) * (bl - b0) / (b1 - b0));
            }
        }
        return lut[lut.length - 1][1];
    }

    property var shellStage: null
    property var shellLauncher: null
    property var greeterView: null
    property bool hbmPressed: false
    property real cornerDimAlpha: 0.0

    function findChildByObjectName(item, name) {
        if (!item) return null;
        if (item.objectName === name) return item;
        var kids = item.children;
        if (!kids) return null;
        for (var i = 0; i < kids.length; i++) {
            var found = findChildByObjectName(kids[i], name);
            if (found) return found;
        }
        return null;
    }

    function resolveShellRefs() {
        if (!udfps.parent) return;
        if (!shellStage)
            shellStage = findChildByObjectName(udfps.parent, "stage");
        if (!shellLauncher)
            shellLauncher = findChildByObjectName(udfps.parent, "launcher");
        if (!greeterView)
            greeterView = findChildByObjectName(udfps.parent, "GreeterView");
    }

    function refreshCornerDimAlpha() {
        var a = readSysfsInt("/sys/kernel/oppo_display/dim_alpha");
        if (a <= 0) {
            var bl = readSysfsInt("/sys/class/backlight/panel0-backlight/brightness");
            if (bl > 1)
                a = blToAlpha(bl);
        }
        if (a > 0)
            cornerDimAlpha = Math.min(1.0, a / 255.0);
    }

    function releaseHbm() {
        hbmPressed = false;
        udfpsHbm.setPressed(false);
    }

    // Hide immediately on recent apps, launcher drawer, or lockscreen passcode keypad
    // so pressArea never intercepts bottom-row keypad input during async biometryd teardown.
    readonly property bool inSpreadOrDrawer: (shellStage && (shellStage.spreadShown || shellStage.rightEdgeDragProgress > 0)) ||
                                             (shellLauncher && shellLauncher.drawerShown)
    readonly property bool passwordPromptShown: !!(greeterView && greeterView.passwordPromptShown)
    readonly property bool showOverlay: udfps.visible && !inSpreadOrDrawer && !passwordPromptShown

    onVisibleChanged: {
        if (visible) {
            resolveShellRefs();
            refreshCornerDimAlpha();
        } else {
            releaseHbm();
        }
    }

    onShowOverlayChanged: {
        if (showOverlay) {
            refreshCornerDimAlpha();
        } else {
            releaseHbm();
        }
    }

    Component.onCompleted: {
        resolveShellRefs();
        refreshCornerDimAlpha();
        cutoutCornerMask.requestPaint();
    }

    Component.onDestruction: releaseHbm()

    Timer {
        interval: 400
        repeat: true
        running: udfps.showOverlay && !udfps.hbmPressed
        onTriggered: udfps.refreshCornerDimAlpha()
    }

    Rectangle {
        z: 0
        width: udfps.sensorRadius * 2
        height: width
        radius: width / 2
        color: "#44000000"
        border.color: "#e6ffffff"
        border.width: Math.max(2, Math.round(udfps.sensorRadius * 0.06))
        visible: udfps.showOverlay && !udfps.hbmPressed
        x: udfps.sensorLocationX - udfps.sensorRadius
        y: udfps.sensorLocationY - udfps.sensorRadius
    }

    Image {
        z: 1
        width: udfps.sensorRadius * 2
        height: width
        source: Qt.resolvedUrl("udfps_icon_pressed.png")
        smooth: true
        visible: udfps.showOverlay && udfps.hbmPressed
        x: udfps.sensorLocationX - udfps.sensorRadius
        y: udfps.sensorLocationY - udfps.sensorRadius
    }

    Canvas {
        id: cutoutCornerMask
        z: 2
        width: Math.round(udfps.sensorRadius * 2)
        height: width
        x: Math.round(udfps.sensorLocationX - width / 2)
        y: Math.round(udfps.sensorLocationY - height / 2)
        visible: udfps.showOverlay && udfps.hbmPressed && udfps.cornerDimAlpha > 0
        onWidthChanged: requestPaint()
        Connections {
            target: udfps
            function onCornerDimAlphaChanged() {
                cutoutCornerMask.requestPaint();
            }
        }
        onPaint: {
            var ctx = getContext("2d");
            ctx.reset();
            if (udfps.cornerDimAlpha <= 0)
                return;
            ctx.fillStyle = "rgba(0, 0, 0, " + udfps.cornerDimAlpha.toFixed(3) + ")";
            ctx.fillRect(0, 0, width, height);
            ctx.globalCompositeOperation = "destination-out";
            ctx.beginPath();
            ctx.arc(width / 2, height / 2, Math.max(1, width / 2 - 1.5), 0, Math.PI * 2, false);
            ctx.fill();
        }
    }

    MouseArea {
        id: pressArea
        z: 3
        width: udfps.sensorRadius * 2.0
        height: width
        x: udfps.sensorLocationX - width / 2
        y: udfps.sensorLocationY - height / 2
        enabled: udfps.showOverlay
        visible: udfps.showOverlay
        propagateComposedEvents: true
        onPressed: function(mouse) {
            var dx = mouse.x - width / 2;
            var dy = mouse.y - height / 2;
            if (dx * dx + dy * dy > udfps.sensorRadius * udfps.sensorRadius) {
                mouse.accepted = false;
                return;
            }
            udfps.refreshCornerDimAlpha();
            udfps.hbmPressed = true;
            udfpsHbm.setPressed(true);
        }
        onPositionChanged: function(mouse) {
            var dx = mouse.x - width / 2;
            var dy = mouse.y - height / 2;
            if (dx * dx + dy * dy > udfps.sensorRadius * udfps.sensorRadius) {
                udfps.releaseHbm();
            }
        }
        onReleased: udfps.releaseHbm()
        onCanceled: udfps.releaseHbm()
    }
}

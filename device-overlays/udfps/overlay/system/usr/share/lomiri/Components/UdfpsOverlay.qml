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
import Sm7125.Udfps 1.0

/* Optical UDFPS overlay for SM7125 (1080x2400 AMOLED).
 * Sm7125.Udfps (UdfpsHbm) is the single owner of dimlayer_hbm, notify_fppress,
 * and hbm sysfs transitions, matching the Sailfish OS architecture.
 */
Item {
    id: udfps

    UdfpsHbm {
        id: udfpsHbm
        width: 0
        height: 0
        visible: true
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

    property var shellStage: null
    property var shellLauncher: null
    property var shellPanel: null
    property var greeterView: null
    property bool hbmEnabled: false
    property bool hbmPressed: false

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
        if (!shellPanel)
            shellPanel = findChildByObjectName(udfps.parent, "panel");
        if (!greeterView)
            greeterView = findChildByObjectName(udfps.parent, "GreeterView");
    }

    function releaseHbm(allowCooldown) {
        // Moving outside the sensor can be followed by release/cancel.
        // A duplicate release must not bring the idle ring back early.
        if (allowCooldown && !hbmPressed) return;
        hbmPressed = false;
        udfpsHbm.setPressed(false);
        // Only the greeter needs to suppress a flash while it unlocks.
        // Enrollment stays in the same HBM session across successful taps.
        if (allowCooldown && showOverlay && udfps.parent && udfps.parent.showingGreeter) {
            ringCooldownTimer.restart();
        } else {
            ringCooldownTimer.stop();
        }
    }

    // Hide immediately on recent apps, drawer, panel, passcode keypad, or while
    // GreeterView fades out after unlock (locked/enabled turn false before biometryd
    // drops hbmEnabled, which would otherwise flash the FOD ring back onto the screen).
    readonly property bool inSpreadOrDrawer: !!(shellStage && (shellStage.spreadShown || shellStage.rightEdgeDragProgress > 0)) ||
                                             !!(shellLauncher && shellLauncher.drawerShown)
    readonly property bool passwordPromptShown: !!(greeterView && greeterView.visible &&
                                                   (greeterView.passwordPromptShown || !greeterView.locked || !greeterView.enabled))
    readonly property bool panelOpen: !!(shellPanel && shellPanel.fullyClosed === false)
    readonly property bool showOverlay: udfps.visible && udfps.hbmEnabled && !inSpreadOrDrawer && !panelOpen && !passwordPromptShown

    onHbmEnabledChanged: {
        if (hbmEnabled) {
            resolveShellRefs();
        }
    }

    onVisibleChanged: {
        if (visible) {
            resolveShellRefs();
        } else {
            releaseHbm(false);
        }
    }

    onShowOverlayChanged: {
        if (!showOverlay) {
            releaseHbm(false);
        }
    }

    Component.onCompleted: {
        resolveShellRefs();
        if (cutoutCornerMask.width > 0)
            cutoutCornerMask.requestPaint();
    }

    Component.onDestruction: releaseHbm(false)

    Timer {
        id: ringCooldownTimer
        interval: 250
        repeat: false
    }

    // Keep the last idle frame intact while the driver arms. Swap the ring,
    // pressed icon and corner mask together when the plugin has the dim alpha.
    Rectangle {
        z: 0
        width: udfps.sensorRadius * 2
        height: width
        radius: width / 2
        color: "#44000000"
        border.color: "#e6ffffff"
        border.width: Math.max(2, Math.round(udfps.sensorRadius * 0.06))
        visible: udfps.showOverlay && !udfpsHbm.maskActive && !ringCooldownTimer.running
        x: udfps.sensorLocationX - udfps.sensorRadius
        y: udfps.sensorLocationY - udfps.sensorRadius
    }

    Image {
        z: 1
        width: udfps.sensorRadius * 2
        height: width
        source: Qt.resolvedUrl("udfps_icon_pressed.png")
        smooth: true
        visible: udfpsHbm.maskActive
        x: udfps.sensorLocationX - udfps.sensorRadius
        y: udfps.sensorLocationY - udfps.sensorRadius
    }

    // Pre-painted once at alpha=1.0 (kept visible=true) so Qt Quick never defers
    // Canvas rasterization onto the first tap or applies partial destination-out.
    Canvas {
        id: cutoutCornerMask
        z: 2
        width: Math.round(udfps.sensorRadius * 2)
        height: width
        x: Math.round(udfps.sensorLocationX - width / 2)
        y: Math.round(udfps.sensorLocationY - height / 2)
        visible: true
        opacity: udfpsHbm.maskActive ? udfpsHbm.maskAlpha : 0.0
        onWidthChanged: if (width > 0) requestPaint()
        onPaint: {
            if (width <= 0)
                return;
            var ctx = getContext("2d");
            ctx.reset();
            ctx.globalCompositeOperation = "source-over";
            ctx.fillStyle = "rgba(0, 0, 0, 1.0)";
            ctx.fillRect(0, 0, width, height);
            ctx.globalCompositeOperation = "destination-out";
            ctx.beginPath();
            ctx.arc(width / 2, height / 2, Math.max(1, width / 2 - 0.5), 0, Math.PI * 2, false);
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
            // A rapid retry should also skip the intermediate idle frame.
            udfps.hbmPressed = true;
            udfpsHbm.setPressed(true);
        }
        onPositionChanged: function(mouse) {
            var dx = mouse.x - width / 2;
            var dy = mouse.y - height / 2;
            if (dx * dx + dy * dy > udfps.sensorRadius * udfps.sensorRadius) {
                udfps.releaseHbm(true);
            }
        }
        onReleased: udfps.releaseHbm(true)
        onCanceled: udfps.releaseHbm(true)
    }
}

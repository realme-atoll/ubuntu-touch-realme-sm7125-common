#!/usr/bin/env python3
"""Patch Lomiri PanelItemRow so expanded panel indicators clear punch-hole cutouts."""

import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from qmlpatch import patch_file

LABEL = "sm7125-patch-panel"
PANEL_REL = "usr/share/lomiri/Panel/WithCutouts/LomiriPanel/PanelItemRow.qml"
WIZARD_REL = "usr/share/lomiri/Wizard/Page.qml"
MARKER = "leftCutoutMargin"
WIZARD_MARKER = "sm7125-wizard-cutouts"

WIZARD_REPLACEMENTS = [
    (
        "import Wizard 0.1\n",
        "import Wizard 0.1\n"
        "import Utils 0.1\n",
    ),
    (
        "        // indicators\n"
        "        Row {\n"
        "            id: indicatorRow\n"
        "            visible: !customTitle\n"
        "            anchors {\n"
        "                top: parent.top\n"
        "                right: parent.right\n"
        "                topMargin: units.gu(.5)\n"
        "                rightMargin: units.gu(.5)\n"
        "            }\n",
        "        // sm7125-wizard-cutouts: clear punch-hole/rounded-corner cutouts on setup wizard bar.\n"
        "        property int sm7125CutoutsRev: 0\n"
        "\n"
        "        DisplayCutoutsModel {\n"
        "            id: wizardCutoutsModel\n"
        "            expanded: false\n"
        "            orientation: titleRect.parent && titleRect.parent.width <= titleRect.parent.height ? Qt.PortraitOrientation : Qt.LandscapeOrientation\n"
        "            enabled: true\n"
        "            onModelReset: titleRect.sm7125CutoutsRev++\n"
        "        }\n"
        "\n"
        "        // indicators\n"
        "        Row {\n"
        "            id: indicatorRow\n"
        "            visible: !customTitle\n"
        "            anchors {\n"
        "                top: parent.top\n"
        "                right: parent.right\n"
        "                topMargin: {\n"
        "                    titleRect.sm7125CutoutsRev;\n"
        "                    let cutoutH = 0;\n"
        "                    for (let i = 0; i < wizardCutoutsModel.rowCount(); i++) {\n"
        "                        const c = wizardCutoutsModel.data(wizardCutoutsModel.index(i, 0));\n"
        "                        if (c && c.height > cutoutH) {\n"
        "                            cutoutH = c.height;\n"
        "                        }\n"
        "                    }\n"
        "                    return cutoutH > 0 ? Math.max(units.gu(.5), (cutoutH - indicatorRow.height) / 2) : units.gu(.5);\n"
        "                }\n"
        "                rightMargin: {\n"
        "                    titleRect.sm7125CutoutsRev;\n"
        "                    let margin = units.gu(.5);\n"
        "                    if (titleRect.width > 0) {\n"
        "                        for (let i = 0; i < wizardCutoutsModel.rowCount(); i++) {\n"
        "                            const c = wizardCutoutsModel.data(wizardCutoutsModel.index(i, 0));\n"
        "                            if (c && c.x + c.width >= titleRect.width - 2) {\n"
        "                                margin = Math.max(margin, Math.ceil(titleRect.width - c.x));\n"
        "                            }\n"
        "                        }\n"
        "                    }\n"
        "                    return margin;\n"
        "                }\n"
        "            }\n",
    ),
]

REPLACEMENTS = [
    (
        "        property bool isHorizontal: root.orientation === Qt.Horizontal\n"
        "\n"
        "        function recalculateLater() {\n",
        "        property bool isHorizontal: root.orientation === Qt.Horizontal\n"
        "\n"
        "        readonly property real leftCutoutMargin: {\n"
        "            if (!isHorizontal || root.width <= 0) return 0;\n"
        "            let margin = 0;\n"
        "            for (let i = 0; i < cutoutsModel.rowCount(); i++) {\n"
        "                const c = cutoutsModel.data(cutoutsModel.index(i, 0));\n"
        "                if (c && c.x <= 2) {\n"
        "                    margin = Math.max(margin, Math.ceil(c.x + c.width));\n"
        "                }\n"
        "            }\n"
        "            return margin;\n"
        "        }\n"
        "\n"
        "        readonly property real rightCutoutMargin: {\n"
        "            if (!isHorizontal || root.width <= 0) return 0;\n"
        "            let margin = 0;\n"
        "            for (let i = 0; i < cutoutsModel.rowCount(); i++) {\n"
        "                const c = cutoutsModel.data(cutoutsModel.index(i, 0));\n"
        "                if (c && c.x + c.width >= root.width - 2) {\n"
        "                    margin = Math.max(margin, Math.ceil(root.width - c.x));\n"
        "                }\n"
        "            }\n"
        "            return margin;\n"
        "        }\n"
        "\n"
        "        function recalculateLater() {\n",
    ),
    (
        "            const flickableField = isHorizontal ? 'contentX' : 'contentY';\n"
        "            let currentX = 0;\n",
        "            const flickableField = isHorizontal ? 'contentX' : 'contentY';\n"
        "            const useExpandedMargins = root.expanded && isHorizontal;\n"
        "            let currentX = 0;\n",
    ),
    (
        "                for (let i = 0; i < cutoutsModel.rowCount(); i++) {\n"
        "                    const cutout = cutoutsModel.data(cutoutsModel.index(i, 0));\n"
        "                    if ((d.isFlipped && cutout[posField] + cutout[sizeField] > root.lastSelectedX) || (!d.isFlipped && cutout[posField] < root.lastSelectedX)) {\n"
        "                        sumBefore += cutout[sizeField];\n"
        "                    }\n"
        "                }\n"
        "\n"
        "                if (root.lastSelectedX > 0) {\n"
        "                    flickable[flickableField] = sumBefore - mapped.x;\n"
        "                }\n",
        "                if (!useExpandedMargins) {\n"
        "                    for (let i = 0; i < cutoutsModel.rowCount(); i++) {\n"
        "                        const cutout = cutoutsModel.data(cutoutsModel.index(i, 0));\n"
        "                        if ((d.isFlipped && cutout[posField] + cutout[sizeField] > root.lastSelectedX) || (!d.isFlipped && cutout[posField] < root.lastSelectedX)) {\n"
        "                            sumBefore += cutout[sizeField];\n"
        "                        }\n"
        "                    }\n"
        "                }\n"
        "\n"
        "                if (root.lastSelectedX > 0) {\n"
        "                    flickable[flickableField] = Math.max(0, sumBefore - mapped.x);\n"
        "                }\n",
    ),
    (
        "                screenX = currentX - flickable[flickableField];\n"
        "\n"
        "                for (let ci = 0; ci < cutoutsModel.rowCount(); ci++) {\n"
        "                    const cutout = cutoutsModel.data(cutoutsModel.index(ci, 0));\n"
        "                    const cutoutSize = Math.floor(cutout[sizeField]);\n"
        "                    const cutoutPos = Math.floor(d.isFlipped ? root[sizeField] - cutout[posField] - cutoutSize : cutout[posField]);\n"
        "\n"
        "                    if (screenX > cutoutPos + cutoutSize || screenX + itemSize <= cutoutPos) {\n"
        "                        continue;\n"
        "                    }\n"
        "\n"
        "                    screenX = cutoutPos + cutoutSize;\n"
        "                    currentX = screenX + flickable[flickableField];\n"
        "                }\n",
        "                if (!useExpandedMargins) {\n"
        "                    screenX = currentX - flickable[flickableField];\n"
        "\n"
        "                    for (let ci = 0; ci < cutoutsModel.rowCount(); ci++) {\n"
        "                        const cutout = cutoutsModel.data(cutoutsModel.index(ci, 0));\n"
        "                        const cutoutSize = Math.floor(cutout[sizeField]);\n"
        "                        const cutoutPos = Math.floor(d.isFlipped ? root[sizeField] - cutout[posField] - cutoutSize : cutout[posField]);\n"
        "\n"
        "                        if (screenX > cutoutPos + cutoutSize || screenX + itemSize <= cutoutPos) {\n"
        "                            continue;\n"
        "                        }\n"
        "\n"
        "                        screenX = cutoutPos + cutoutSize;\n"
        "                        currentX = screenX + flickable[flickableField];\n"
        "                    }\n"
        "                }\n",
    ),
    (
        "            const lastCutout = cutoutsModel.data(cutoutsModel.index(cutoutsModel.rowCount() - 1, 0));\n"
        "            const lastSectionSize = Math.floor(root[sizeField] - (lastCutout ? lastCutout[posField] - lastCutout[sizeField] : 0));\n"
        "            const lastItemSize = repeater.itemAt(repeater.count - 1) ? Math.ceil(repeater.itemAt(repeater.count - 1)[sizeField]) : 0;\n"
        "            let cutoutsSize = 0;\n"
        "            for (let i = 0; i < cutoutsModel.rowCount(); i++) {\n"
        "                const cutout = cutoutsModel.data(cutoutsModel.index(i, 0));\n"
        "                cutoutsSize += cutout[sizeField];\n"
        "            }\n"
        "            if (lastSectionSize < lastItemSize) {\n"
        "                // TODO: this is not the proper solution\n"
        "                //       with this, you can slide the last item too far in the direction of the alignment\n"
        "                //       but otherwise the last item will be forced outside the bounds\n"
        "                currentX += cutoutsSize;\n"
        "            }\n",
        "            if (!useExpandedMargins) {\n"
        "                const lastCutout = cutoutsModel.data(cutoutsModel.index(cutoutsModel.rowCount() - 1, 0));\n"
        "                const lastSectionSize = Math.floor(root[sizeField] - (lastCutout ? lastCutout[posField] - lastCutout[sizeField] : 0));\n"
        "                const lastItemSize = repeater.itemAt(repeater.count - 1) ? Math.ceil(repeater.itemAt(repeater.count - 1)[sizeField]) : 0;\n"
        "                let cutoutsSize = 0;\n"
        "                for (let i = 0; i < cutoutsModel.rowCount(); i++) {\n"
        "                    const cutout = cutoutsModel.data(cutoutsModel.index(i, 0));\n"
        "                    cutoutsSize += cutout[sizeField];\n"
        "                }\n"
        "                if (lastSectionSize < lastItemSize) {\n"
        "                    // TODO: this is not the proper solution\n"
        "                    //       with this, you can slide the last item too far in the direction of the alignment\n"
        "                    //       but otherwise the last item will be forced outside the bounds\n"
        "                    currentX += cutoutsSize;\n"
        "                }\n"
        "            }\n",
    ),
    (
        "    Flickable {\n"
        "        id: flickable\n"
        "        pixelAligned: true\n"
        "        anchors.fill: root\n",
        "    Flickable {\n"
        "        id: flickable\n"
        "        pixelAligned: true\n"
        "        anchors {\n"
        "            fill: root\n"
        "            leftMargin: root.expanded && d.isHorizontal ? d.leftCutoutMargin : 0\n"
        "            rightMargin: root.expanded && d.isHorizontal ? d.rightCutoutMargin : 0\n"
        "        }\n",
    ),
]


def main() -> int:
    root = sys.argv[1] if len(sys.argv) > 1 else "/"
    patch_file(os.path.join(root, PANEL_REL), LABEL, MARKER, REPLACEMENTS)
    patch_file(os.path.join(root, WIZARD_REL), LABEL, WIZARD_MARKER, WIZARD_REPLACEMENTS)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())

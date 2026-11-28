import QtQuick
import "../theme"

Item {
    id: root
    property string label: ""
    property int value: 0
    property bool available: true
    property color accent: LcarsUi.orange
    signal committed(int value)

    readonly property int blocks: 16
    readonly property int shownValue: drag.pressed ? drag.preview : value
    height: LcarsUi.u(92)

    LcarsLabel {
        x: 0; y: 0; width: parent.width * 0.72; height: LcarsUi.u(34)
        text: root.label; size: 23; color: root.available ? root.accent : LcarsUi.grey
    }
    LcarsLabel {
        x: parent.width * 0.75; y: 0; width: parent.width * 0.25; height: LcarsUi.u(34)
        horizontalAlignment: Text.AlignRight
        text: root.available ? root.shownValue + "%" : "N/A"
        size: 23; color: root.available ? LcarsUi.ice : LcarsUi.grey
    }
    Row {
        id: bar
        x: 0; y: LcarsUi.u(43)
        width: parent.width
        height: LcarsUi.u(34)
        spacing: LcarsUi.u(4)
        Repeater {
            model: root.blocks
            delegate: Rectangle {
                width: (bar.width - bar.spacing * (root.blocks - 1)) / root.blocks
                height: bar.height
                radius: LcarsUi.u(3)
                color: index < Math.round(root.shownValue * root.blocks / 100)
                    && root.available ? root.accent : "#24212c"
            }
        }
    }
    MouseArea {
        id: drag
        anchors.fill: bar
        enabled: root.available
        hoverEnabled: true
        cursorShape: Qt.PointingHandCursor
        property int preview: root.value
        function fromX(x) { return Math.max(0, Math.min(100, Math.round(x / width * 100))) }
        onPressed: mouse => preview = fromX(mouse.x)
        onPositionChanged: mouse => { if (pressed) preview = fromX(mouse.x) }
        onReleased: mouse => root.committed(fromX(mouse.x))
        Accessible.role: Accessible.Slider
        Accessible.name: root.label
    }
}

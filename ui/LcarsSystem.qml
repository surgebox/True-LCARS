import QtQuick
import Quickshell.Io
import "../theme"

FocusScope {
    id: root
    property bool open: false
    property int cpuPct: 0
    property real memUsedKb: 0
    property real memTotalKb: 0
    property real diskUsedKb: 0
    property real diskTotalKb: 0
    property int volumePct: 0
    property bool volumeMuted: false
    property string netName: ""
    property int netKbps: 0
    property var state: ({uptime: 0, connectivity: "unknown", outputActive: false,
        micActive: false, micPct: 0, micMuted: false, brightness: null})
    signal setOutputVolume(int value)
    signal toggleOutputMute()
    signal openNetwork()
    signal testRedAlert()

    readonly property string backend: decodeURIComponent(Qt.resolvedUrl("../scripts/system.py")
        .toString().replace(/^file:\/\//, ""))
    function refresh() {
        if (open && !statusProc.running) statusProc.running = true
    }
    function command(args) {
        actionProc.exec(["python3", backend].concat(args))
        delayedRefresh.restart()
    }
    function size(kib) {
        return (kib / 1048576).toFixed(1) + " GB"
    }
    function uptime(seconds) {
        const days = Math.floor(seconds / 86400)
        const hours = Math.floor(seconds % 86400 / 3600)
        const mins = Math.floor(seconds % 3600 / 60)
        return (days ? days + "D  " : "") + hours + "H  " + mins + "M"
    }
    function pct(used, total) {
        return total > 0 ? Math.round(100 * used / total) : 0
    }
    Component.onCompleted: refresh()
    onOpenChanged: refresh()
    Timer { interval: 2000; running: root.open; repeat: true; onTriggered: root.refresh() }
    Timer { id: delayedRefresh; interval: 500; onTriggered: root.refresh() }
    Process {
        id: statusProc
        command: ["python3", root.backend, "status"]
        stdout: SplitParser {
            onRead: line => {
                try { root.state = JSON.parse(line) }
                catch (error) { console.warn("LCARS system status:", error) }
            }
        }
    }
    Process { id: actionProc; command: [] }

    Flickable {
        id: scroll
        anchors.fill: parent
        clip: true
        contentWidth: width
        contentHeight: content.height + LcarsUi.u(24)
        boundsBehavior: Flickable.StopAtBounds

        Column {
            id: content
            x: LcarsUi.u(10); y: LcarsUi.u(6)
            width: scroll.width - LcarsUi.u(20)
            spacing: LcarsUi.u(18)

            LcarsLabel {
                width: parent.width; height: LcarsUi.u(48)
                text: "SYSTEM // STATUS & CONTROL"
                color: LcarsUi.amber; size: 36
            }
            Rectangle { width: parent.width; height: LcarsUi.u(5); color: LcarsUi.orange }

            Item {
                width: parent.width
                readonly property bool wide: width >= LcarsUi.u(940)
                // On narrower screens the controls follow the readings vertically.
                // The outer Flickable keeps every setting reachable.
                LcarsFileFrame {
                    id: readings
                    x: 0; y: 0
                    width: parent.wide ? (parent.width - LcarsUi.u(18)) * 0.55 : parent.width
                    height: Math.max(LcarsUi.u(618), scroll.height - LcarsUi.u(110))
                    title: "01 / LIVE TELEMETRY"
                    accent: LcarsUi.amber
                    endAccent: LcarsUi.salmon
                    Column {
                        x: LcarsUi.u(25); y: LcarsUi.u(76)
                        width: parent.width - LcarsUi.u(50)
                        spacing: LcarsUi.u(8)
                        Repeater {
                            model: [
                                {name: "CPU", value: root.cpuPct + "%", level: root.cpuPct, color: LcarsUi.violet},
                                {name: "RAM", value: root.size(root.memUsedKb) + " / " + root.size(root.memTotalKb), level: root.pct(root.memUsedKb, root.memTotalKb), color: LcarsUi.pink},
                                {name: "ROOT DISK", value: root.size(root.diskUsedKb) + " / " + root.size(root.diskTotalKb), level: root.pct(root.diskUsedKb, root.diskTotalKb), color: LcarsUi.peach},
                                {name: "SPEAKER", value: root.volumeMuted ? "MUTED" : root.state.outputActive ? "PLAYING" : "IDLE", level: root.volumeMuted ? 0 : Math.min(100, root.volumePct), color: LcarsUi.gold},
                                {name: "MICROPHONE", value: root.state.micMuted ? "MUTED" : root.state.micActive ? "IN USE" : "IDLE", level: root.state.micMuted ? 0 : root.state.micActive ? root.state.micPct : 0, color: LcarsUi.green},
                                {name: "NETWORK", value: root.state.connectivity.toUpperCase() + (root.netName ? " / " + root.netName.replace(/_/g, " ") : ""), level: root.state.connectivity === "full" ? 100 : root.state.connectivity === "limited" ? 50 : 0, color: LcarsUi.sky},
                                {name: "RUNTIME", value: root.uptime(root.state.uptime), level: 0, color: LcarsUi.mauve}
                            ]
                            delegate: Item {
                                width: parent.width; height: LcarsUi.u(78)
                                LcarsLabel {
                                    x: 0; y: 0; width: parent.width * 0.34; height: LcarsUi.u(37)
                                    text: modelData.name; size: 24; color: modelData.color
                                }
                                LcarsLabel {
                                    x: parent.width * 0.34; y: 0; width: parent.width * 0.66; height: LcarsUi.u(37)
                                    text: modelData.value; size: 22; color: LcarsUi.ice
                                    horizontalAlignment: Text.AlignRight; fit: true
                                }
                                Rectangle {
                                    x: 0; y: LcarsUi.u(44); width: parent.width; height: LcarsUi.u(13)
                                    color: "#24212c"; radius: LcarsUi.u(3)
                                    Rectangle {
                                        width: parent.width * Math.max(0, Math.min(1, modelData.level / 100))
                                        height: parent.height; color: modelData.color; radius: parent.radius
                                    }
                                }
                            }
                        }
                        LcarsLabel {
                            width: parent.width; height: LcarsUi.u(30)
                            text: "NETWORK TRAFFIC  //  " + root.netKbps + " KB/S"
                            size: 19; color: LcarsUi.sky
                        }
                    }
                }
                LcarsFileFrame {
                    id: settings
                    x: parent.wide ? readings.width + LcarsUi.u(18) : 0
                    y: parent.wide ? 0 : readings.height + LcarsUi.u(18)
                    width: parent.wide ? parent.width - x : parent.width
                    height: Math.max(LcarsUi.u(618), scroll.height - LcarsUi.u(110))
                    title: "02 / SETTINGS"
                    accent: LcarsUi.violet
                    endAccent: LcarsUi.salmon
                    Column {
                        x: LcarsUi.u(25); y: LcarsUi.u(78)
                        width: parent.width - LcarsUi.u(50)
                        spacing: LcarsUi.u(36)
                        LcarsSystemSlider {
                            width: parent.width
                            label: "OUTPUT VOLUME"
                            value: root.volumePct
                            accent: LcarsUi.gold
                            onCommitted: value => root.setOutputVolume(value)
                        }
                        LcarsButton {
                            width: parent.width; height: LcarsUi.u(46)
                            text: root.volumeMuted ? "UNMUTE SPEAKER" : "MUTE SPEAKER"
                            color: root.volumeMuted ? LcarsUi.green : LcarsUi.amber
                            size: 22
                            onClicked: root.toggleOutputMute()
                        }
                        LcarsSystemSlider {
                            width: parent.width
                            label: "MICROPHONE LEVEL"
                            value: root.state.micPct
                            accent: LcarsUi.green
                            onCommitted: value => root.command(["mic", String(value)])
                        }
                        LcarsButton {
                            width: parent.width; height: LcarsUi.u(46)
                            text: root.state.micMuted ? "UNMUTE MICROPHONE" : "MUTE MICROPHONE"
                            color: root.state.micMuted ? LcarsUi.green : LcarsUi.mauve
                            size: 22
                            onClicked: root.command(["mic-toggle"])
                        }
                        LcarsSystemSlider {
                            width: parent.width
                            label: "SCREEN BRIGHTNESS"
                            value: root.state.brightness === null ? 0 : root.state.brightness
                            available: root.state.brightness !== null
                            accent: LcarsUi.peach
                            onCommitted: value => root.command(["brightness", String(value)])
                        }
                        LcarsLabel {
                            visible: root.state.brightness === null
                            width: parent.width; height: visible ? LcarsUi.u(26) : 0
                            text: "NO LAPTOP BACKLIGHT DETECTED"
                            size: 18; color: LcarsUi.grey
                        }
                        LcarsButton {
                            width: parent.width; height: LcarsUi.u(46)
                            text: "NETWORK SETTINGS  >"
                            color: LcarsUi.sky; size: 22
                            onClicked: root.openNetwork()
                        }
                    }
                }
                height: parent.wide ? readings.height : readings.height + LcarsUi.u(18) + settings.height
            }
            LcarsButton {
                width: parent.width
                height: LcarsUi.u(54)
                text: "TEST RED ALERT"
                color: LcarsUi.salmon
                size: 25
                onClicked: root.testRedAlert()
            }
        }
    }
}

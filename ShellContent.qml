import QtQuick
import QtQuick.Shapes
import QtQuick.Window
import QtQuick.Controls.Basic
import Quickshell
import Quickshell.Hyprland
import Quickshell.Io

import "theme"
import "ui"

// ===========================================================================
// LCARS desktop shell - layout study 03
//
// Shared content for the windowed layout study and the managed desktop panel.
//
// Sizing model: the layout is authored in *design units* for a 2048x1152
// canvas. `LcarsUi.scale` is height/1152, so every block keeps its intended
// vertical size on any resolution; horizontally the blocks are anchored to the
// window edges instead of being pinned to design-x, so a wider or narrower
// screen stretches the bars rather than clipping them.
//
// Regions:
//
//   CHROME  header      date cap, readout, ACCESS title, CPU/MEM/NET/DSK
//   CHROME  top band    strip band off the COMMAND elbow
//   CHROME  rail        the left column, filled elbow-to-band with bars
//   CHROME  bottom band strip band off the bottom-left elbow
//   APP                 the black field between the two bands
//
// The panel - top band down to bottom band - is the point of the composition,
// so the header above it is kept deliberately short (headH). Everything below
// bandTop is generous by comparison.
// ===========================================================================
Item {
    id: win
    property bool desktopMode: false
    property bool redAlertActive: false
    property string redAlertMessage: ""
    property bool redAlertWhite: false
    readonly property color alertRed: "#8f0000"
    function triggerRedAlert(message) {
        redAlertActive = true
        redAlertMessage = message || "RED ALERT"
        redAlertWhite = false
        soundBoard.alert()
        redAlertVisualTimer.restart()
        redAlertFlashTimer.start()
    }
    Timer { id: redAlertVisualTimer; interval: 20000; onTriggered: { win.redAlertActive = false; win.redAlertMessage = ""; redAlertFlashTimer.stop() } }
    Timer { id: redAlertFlashTimer; interval: 400; repeat: true; onTriggered: win.redAlertWhite = !win.redAlertWhite }
    LcarsSoundBoard { id: soundBoard; active: win.desktopMode }
    Process {
        id: soundWatcher
        command: ["python3", Qt.resolvedUrl("scripts/sound_watch.py").toString().replace(/^file:\/\//, "")]
        running: win.desktopMode
        stdout: SplitParser {
            onRead: line => {
                try {
                    const event = JSON.parse(line).event
                    if (event === "transfer") soundBoard.transfer()
                    else if (event === "red_alert") win.triggerRedAlert("NETWORK LOST")
                } catch (e) { console.warn("LCARS sound watcher:", line) }
            }
        }
    }
    Timer {
        interval: 10000
        running: win.desktopMode
        repeat: true
        onTriggered: { if (!soundWatcher.running) soundWatcher.running = true }
    }
    Connections {
        target: Hyprland
        function onRawEvent(event) {
            if (win.desktopMode && event.name === "openwindow") soundBoard.windowSpawn()
        }
    }
    property string monitorName: ""
    property var hyprMonitor: null
    property var activeWindow: null
    readonly property int activeWorkspaceNumber: desktopMode
        ? (hyprMonitor && hyprMonitor.activeWorkspace ? hyprMonitor.activeWorkspace.id : 0)
        : 3
    readonly property real appAreaX: appArea.x
    readonly property real appAreaY: appArea.y
    readonly property real appAreaWidth: appArea.width
    readonly property real appAreaHeight: appArea.height
    readonly property bool internalPage: activeFn === "archive" || activeFn === "network" || activeFn === "launch" || activeFn === "system"
    readonly property bool powerMenuOpen: powerMenu.visible
    readonly property bool networkMenuOpen: networkMenu.open
    readonly property bool captureAppArea: internalPage || powerMenuOpen || networkMenuOpen
    property bool arrangeMode: false
    property bool dragMode: false
    property var nativeDrag: null
    property bool authenticationOpen: false
    property var arrangedWindows: []
    property var pendingArrangedWindows: null
    property string dragSource: ""
    property string dropTarget: ""
    property string dropZone: ""
    property var dropWorkspace: 0
    property string selectedArrangeWindow: ""
    readonly property var selectedArrangeItem: arrangedWindows.find(
        item => item.address === selectedArrangeWindow) || null
    onArrangeModeChanged: {
        if (!arrangeMode) {
            selectedArrangeWindow = ""
            dropWorkspace = 0
            if (!dragMode) windowControlIdle.stop()
        } else touchWindowControl()
    }
    // Release either window-control mode after five seconds without a drag.
    function touchWindowControl() {
        if (dragMode || arrangeMode) windowControlIdle.restart()
    }
    onDragModeChanged: {
        if (dragMode) touchWindowControl()
        else if (!arrangeMode) windowControlIdle.stop()
    }
    onDragSourceChanged: touchWindowControl()
    onNativeDragChanged: {
        // Native drag updates can arrive every poll; the timeout only matters
        // after release, so restart it when the drag becomes idle.
        if (!nativeDrag) touchWindowControl()
    }
    Timer {
        id: windowControlIdle
        interval: 5000
        onTriggered: {
            if (win.dragSource || win.nativeDrag) {
                restart()
                return
            }
            win.dragMode = false
            win.arrangeMode = false
        }
    }
    onArrangedWindowsChanged: {
        if (selectedArrangeWindow && !arrangedWindows.some(
                item => item.address === selectedArrangeWindow))
            selectedArrangeWindow = ""
    }
    readonly property int arrangeBarHeight: Math.round(LcarsUi.u(34))
    readonly property int arrangeFrameWidth: Math.round(LcarsUi.u(10))
    readonly property int arrangeGap: Math.round(LcarsUi.u(16))
    function arrangementPoint(x, y) {
        for (let i = 0; i < arrangedWindows.length; i++) {
            const item = arrangedWindows[i]
            const r = item.rect
            if (item.address === dragSource || x < r[0] || x > r[0] + r[2]
                    || y < r[1] || y > r[1] + r[3]) continue
            const dx = (x - r[0]) / r[2]
            const dy = (y - r[1]) / r[3]
            const edge = 0.23
            const distances = [dx, 1 - dx, dy, 1 - dy]
            const zones = ["left", "right", "top", "bottom"]
            let smallest = 1
            let zone = "center"
            for (let j = 0; j < distances.length; j++) {
                if (distances[j] < edge && distances[j] < smallest) {
                    smallest = distances[j]
                    zone = zones[j]
                }
            }
            return {address: item.address, zone: zone, rect: r}
        }
        return null
    }
    function updateArrangeDrag(x, y) {
        dropWorkspace = arrangementWorkspaceAt(x, y)
        if (dropWorkspace) {
            dropTarget = ""
            dropZone = ""
            return
        }
        const target = arrangementPoint(x, y)
        dropTarget = target ? target.address : ""
        dropZone = target ? target.zone : ""
    }
    function arrangementWorkspaceAt(x, y) {
        const origin = workspaceCapsule.mapToItem(win, 0, 0)
        if (x < origin.x || x >= origin.x + workspaceCapsule.width
                || y < origin.y || y >= origin.y + workspaceCapsule.height)
            return 0
        return Math.min(5, Math.floor(5 * (x - origin.x) / workspaceCapsule.width) + 1)
    }
    function endArrangeDrag() {
        if (dragSource && dropWorkspace && windowLayout.running)
            windowLayout.write(JSON.stringify({action: "move_workspace", source: dragSource,
                workspace: dropWorkspace}) + "\n")
        else if (dragSource && dropTarget && windowLayout.running)
            windowLayout.write(JSON.stringify({action: "drop", source: dragSource,
                target: dropTarget, zone: dropZone}) + "\n")
        dragSource = ""
        dropTarget = ""
        dropZone = ""
        dropWorkspace = 0
        if (pendingArrangedWindows !== null) {
            arrangedWindows = pendingArrangedWindows
            pendingArrangedWindows = null
        }
    }
    readonly property bool appInputAvailable: desktopMode && !!activeWindow
        && !captureAppArea && !notificationMenu.open && !authenticationOpen
    onAppInputAvailableChanged: {
        if (!appInputAvailable) keyboardDock.externalFocus(false)
    }

    Process {
        id: appKeyboard
        command: ["python3", decodeURIComponent(Qt.resolvedUrl("scripts/keyboard.py").toString().replace(/^file:\/\//, ""))]
        running: win.desktopMode
        stdinEnabled: true
        stdout: SplitParser {
            onRead: line => keyboardDock.externalFocus(line === "editable" && win.appInputAvailable)
        }
    }

    readonly property real dh: 1152 // design canvas height

    anchors.fill: parent

    // The layer-shell surface is transparent over APP so compositor windows
    // can show through it. The four remaining rectangles keep the chrome black.
    Rectangle { visible: win.desktopMode; x: 0; y: 0; width: win.width; height: appArea.y; color: LcarsUi.black }
    Rectangle { visible: win.desktopMode; x: 0; y: appArea.y; width: appArea.x; height: appArea.height; color: LcarsUi.black }
    Rectangle { visible: win.desktopMode; x: appArea.x + appArea.width; y: appArea.y; width: win.width - x; height: appArea.height; color: LcarsUi.black }
    Rectangle { visible: win.desktopMode; x: 0; y: appArea.y + appArea.height; width: win.width; height: win.height - y; color: LcarsUi.black }

    Process {
        id: windowLayout
        command: ["python3", "-u", decodeURIComponent(Qt.resolvedUrl("scripts/app_layout.py").toString().replace(/^file:\/\//, ""))]
        stdinEnabled: true
        running: win.desktopMode
        stdout: SplitParser {
            onRead: line => {
                try {
                    const response = JSON.parse(line)
                    win.authenticationOpen = !!response.authenticationOpen
                    win.nativeDrag = response.nativeDrag || null
                    const windows = response.windows
                    if (!Array.isArray(windows)) return
                    if (win.dragSource) win.pendingArrangedWindows = windows
                    else win.arrangedWindows = windows
                } catch (error) {
                    console.warn("LCARS arrange response:", error)
                }
            }
        }
    }
    Timer {
        id: geometryUpdate
        interval: 60
        repeat: true
        running: win.desktopMode
        onTriggered: {
            if (!windowLayout.running) return
            const pills = workspaceCapsule.mapToItem(win, 0, 0)
            windowLayout.write(JSON.stringify({
                x: win.appAreaX, y: win.appAreaY,
                width: win.appAreaWidth, height: win.appAreaHeight,
                blocked: win.internalPage,
                arrange: win.arrangeMode,
                dragMode: win.dragMode && !win.captureAppArea
                    && !notificationMenu.open && !win.authenticationOpen,
                barHeight: win.arrangeBarHeight,
                frameWidth: win.arrangeFrameWidth,
                arrangeGap: win.arrangeGap,
                monitor: win.monitorName,
                workspacePills: {x: pills.x, y: pills.y,
                    width: workspaceCapsule.width, height: workspaceCapsule.height},
                screen: win.width + "x" + win.height
            }) + "\n")
        }
    }

    Binding {
        target: LcarsUi
        property: "scale"
        value: win.height / win.dh
    }

    // ---- metrics (design units) -------------------------------------------
    readonly property real m: 10           // margin from the screen edge
    readonly property real g: 10           // gap between regions
    readonly property real railW: 210      // left rail / elbow column width
    readonly property real r: 46           // big outer corner
    readonly property real r2: 28

    // ---- the HELLO bar, across the very top of the screen ------------------
    readonly property real helloH: 56      // bar zone; caps + long run + title
    readonly property real helloY: m
    readonly property real minAppH: 400
    readonly property real keyboardGap: 12
    readonly property real compactAppYBase: helloY + helloH + g
        + m + dateCapHFlat - 2 + dateElbowFlat + dateArmGap + elbowArm + g
    readonly property real compactLimitTop: compactAppYBase + minAppH + keyboardGap
    readonly property real minimumKeyboardTop: compactLimitTop - helloH - g
    readonly property real keyboardLift: Math.max(0, Math.min(1,
        (keyboardDock.normalTop - keyboardDock.coveredTop)
        / Math.max(1, keyboardDock.normalTop - keyboardDock.raisedTop)))
    readonly property real allowedExpand: Math.max(0, 1 - keyboardLift / 0.6)
    readonly property real helloRelief: (helloH + g) * Math.max(0,
        Math.min(1, (keyboardLift - 0.6) / 0.4))
    readonly property real helloShrink: Math.min(22, helloRelief)
    readonly property real helloSlide: Math.max(0, helloRelief - helloShrink)
    readonly property real visibleHelloH: helloH - helloShrink

    // ---- header ------------------------------------------------------------
    readonly property real headTop: helloY + visibleHelloH + g - helloSlide

    // =======================================================================
    // COLLAPSE / EXPAND
    //
    // `expand` is the single driver: 0 is the collapsed strip, 1 is the full
    // panel. Everything that moves is a lerp on it, and because the layout's
    // own metrics (headH, bandTop, railTop, appY) are derived from dateElbowH,
    // animating this one number walks the whole panel open - the band, the rail
    // and the app field all follow without knowing anything about it.
    //
    // The chevron animates the requested amount. The keyboard can cap the
    // visible amount directly so it tracks a finger without a second animation.
    // =======================================================================
    property real requestedExpand: 0
    readonly property real expand: Math.min(requestedExpand, allowedExpand)
    readonly property real expandedDetailOpacity: Math.max(0,
        Math.min(1, (expand - 0.5) * 2))

    // 600ms: the panel travels 134 units vertically, so it wants longer than a
    // hover transition to read as one deliberate movement rather than a snap.
    Behavior on requestedExpand {
        NumberAnimation { duration: 600; easing.type: Easing.InOutQuad }
    }

    function lerp(a, b) {
        return a + (b - a) * win.expand
    }

    // ---- the date column ---------------------------------------------------
    // The cap itself collapses: the stardate is the line that folds away, which
    // is most of what makes the flat state short. The Earth date stays and is
    // the bigger of the two now.
    readonly property real dateCapHFlat: 38      // one line: the Earth date only
    readonly property real dateCapHOpen: 96
    readonly property real dateCapH: lerp(dateCapHFlat, dateCapHOpen)

    // 2 units of overlap, not a butt joint: two same-coloured shapes meeting
    // exactly leave a hairline where their antialiased edges land on different
    // pixels. The cap is drawn last, so it hides the overlap.
    readonly property real dateElbowTop: m + dateCapH - 2

    // The elbow box is what collapses: flat, the arm sits just under the cap;
    // open, the column runs the full height it used to.
    readonly property real dateElbowFlat: 44
    readonly property real dateElbowOpen: 120
    readonly property real dateElbowH: lerp(dateElbowFlat, dateElbowOpen)

    readonly property real dateArmThick: 24                 // its thin horizontal bar

    // A gap cut across the DATE column, matching the gaps between the column
    // buttons. Sits about halfway down the column, below the date itself.
    readonly property real dateStripH: railGap
    readonly property real dateStripY:
        dateElbowTop + (dateElbowH - dateArmThick) / 2 - dateStripH / 2
    readonly property real dateArmGap: 12                   // black before the top band

    // the chevron rides the arm itself rather than sitting on a segment of its
    // own, centred on the screen; it is transparent, so all you see is the glyph
    readonly property real chevW: 96
    readonly property real chevH: 36

    readonly property real headH: dateElbowTop + dateElbowH + g
    // ---- the two arms ------------------------------------------------------
    // Both arms are the same object mirrored about the screen's midline: the
    // elbows are topLeft and bottomLeft, and the segments running out of them
    // are the same four colours in the same order at the same lengths. A
    // vertical flip preserves left-to-right order, so "flipped image of each
    // other" and "same order" are the same thing here.
    readonly property real elbowArmLen: 440        // how far each elbow's arm runs
    readonly property real bandGap: 4              // the thin dividers, half of railGap
    readonly property var armColors: [LcarsUi.gold, LcarsUi.peach,
                                      LcarsUi.violet, LcarsUi.mauve]

    // segment geometry, in device pixels, shared by both bands
    readonly property real bandSegStart: LcarsUi.u(elbowArmLen + bandGap)
    readonly property real bandSegW:
        (LcarsUi.u(edge) - bandSegStart - LcarsUi.u(bandGap) * (armColors.length - 1))
        / armColors.length

    readonly property real bandTop: headTop + dateElbowTop + dateElbowH + dateArmGap

    // the collapsed panel's height, held constant so the flat row does not drift
    // while the animation runs
    readonly property real headHFlat: m + dateCapHFlat - 2 + dateElbowFlat + g

    // ---- the volume column, in the gutter between the DATE column and the
    //      numeric readout. These are ABSOLUTE design y values; the header's
    //      children are offset by headTop, so the placements subtract it back.
    readonly property real volX: 262        // clear of the DATE column (ends at 210)
    readonly property real volW: 42
    readonly property real volY: 90
    readonly property real volH: 120
    readonly property real volBtnY: volY + volH + 6     // 216
    readonly property real volBtnH: 30
    readonly property real batX: volX + volW + 12
    readonly property real readoutX: batX + volW + 14   // 266

    // ---- the CPU / MEM / NET / DSK buttons ---------------------------------
    // Collapsed they are one row across the panel; open they gather into the 2x2
    // grid on the right. Every position is a lerp between the two.
    readonly property real clusterW: 440
    readonly property real clusterX: edge - clusterW
    readonly property real capsuleW: (clusterW - g) / 2     // the open grid's cell
    readonly property real capsuleH: 38
    readonly property real capsuleRow1: 72                  // below the ACCESS title
    readonly property real capsuleRow2: 72 + capsuleH + g

    // ---- the horizontal volume control, collapsed panel only ----------------
    readonly property real compactMeterH: 26                // reserve room for status below
    readonly property real volHX: volX + volW + 12          // right of the speaker
    readonly property real volHCompactW: 46                 // idle: one block
    readonly property real volHOpenW: 200                   // open: the meter
    // Compact telemetry ends before the title, which occupies the right edge.
    readonly property real compactTitleW: 260
    readonly property real capsuleRowX: edge - compactTitleW - g - 4 * capsuleW - 3 * g
    readonly property real modeFlatX: edge - compactTitleW

    // =======================================================================
    // THE ACTIVE FUNCTION
    //
    // Picking a column block recolours the two elbows - the COMMAND one and the
    // LCARS one at the bottom - with that block's colour, and prints the
    // function's name in the COMMAND block. With nothing picked both elbows sit
    // on their own default colours, so the resting state is exactly what it was.
    //
    // Clicking the active block again clears it. Archives opens the file browser.
    // =======================================================================
    property string activeFn: ""
    onActiveFnChanged: {
        if (activeFn !== "archive") {
            if (win.fileBrowser) {
                if (keyboardDock.target === win.fileBrowser.locationField)
                    keyboardDock.clearTarget(win.fileBrowser.locationField)
                win.fileBrowser.locationField.focus = false
                if (keyboardDock.target === win.fileBrowser.filterField)
                    keyboardDock.clearTarget(win.fileBrowser.filterField)
                win.fileBrowser.filterField.focus = false
            }
        }
        if (activeFn !== "network") {
            if (keyboardDock.target === networkScreen.passwordField)
                keyboardDock.clearTarget(networkScreen.passwordField)
            if (keyboardDock.target === networkScreen.pingField)
                keyboardDock.clearTarget(networkScreen.pingField)
        }
        if (activeFn !== "launch" && keyboardDock.target === launchScreen.searchField)
            keyboardDock.clearTarget(launchScreen.searchField)
    }
    property color activeAccent: LcarsUi.brick
    readonly property LcarsFileBrowser fileBrowser: fileLoader.item as LcarsFileBrowser
    readonly property string modeTitle: {
        if (win.redAlertActive) return win.redAlertMessage
        for (const block of win.defaultRailBlocks) {
            if (block.fn === win.activeFn) return block.text
        }
        return "LCARS ACCESS 441"
    }

    function resetMode() { win.activeFn = "" }

    function activateRailAction(fn, acc) {
        if (win.activeFn === "network") {
            if (fn === "main") win.resetMode()
            else networkScreen.metricFocus = networkScreen.metricFocus === fn ? "" : fn
            return
        }
        if (win.activeFn === "launch" && fn === "main") {
            win.resetMode()
            return
        }
        if (win.activeFn === "archive" && fn === "main") { win.resetMode(); return }
        if (win.activeFn !== "archive") { win.selectFn(fn, acc); return }
        const browser = win.fileBrowser
        if (!browser || !browser.ready) return
        switch (fn) {
        case "up": browser.up(); break
        case "home": browser.navigate(browser.homePath); break
        case "rename": browser.beginRename(browser.selectedPath); break
        case "delete": browser.confirmTrash(); break
        case "trash": browser.openTrash(); break
        case "hidden": browser.toggleHidden(); break
        }
    }

    function selectFn(fn, acc) {
        if (win.activeFn === fn) {
            win.activeFn = ""
        } else {
            win.activeFn = fn
            win.activeAccent = acc
        }
    }

    // Every segment of both arms goes through this: with a function picked they
    // all take its colour, so the whole arm reads as belonging to that function
    // rather than just the elbow at its end.
    function themed(defaultColor) {
        return win.activeFn === "" ? defaultColor : win.activeAccent
    }

    readonly property color commandColor:
        win.activeFn === "" ? LcarsUi.brick : win.activeAccent
    readonly property color lcarsColor:
        win.activeFn === "" ? LcarsUi.mauve : win.activeAccent

    readonly property string activeFnName: {
        if (win.activeFn === "")
            return ""
        const b = win.defaultRailBlocks
        for (let i = 0; i < b.length; i++) {
            if (b[i].fn === win.activeFn)
                return b[i].fnName
        }
        return ""
    }
    // header-relative: flat, the row's top edge sits flush with the top of the
    // date shape rather than floating in the middle of the panel
    readonly property real capsuleFlatY: m

    // The buttons keep ONE size in both states - only their positions move. A
    // stretching cell meant the flat row had to be tall enough to hold the
    // stretched shape, which is height the collapsed panel does not have.
    readonly property real capW: capsuleW

    function capX(i) {
        const flat = capsuleRowX + i * (capsuleW + g)
        const open = (i % 2 === 0) ? clusterX : clusterX + clusterW - capsuleW
        return lerp(flat, open)
    }
    function capY(i) {
        const open = m + (i < 2 ? capsuleRow1 : capsuleRow2)
        return lerp(capsuleFlatY, open)
    }

    readonly property real elbowArm: 48    // the COMMAND elbow's own bar
    // The three middle segments: half the thickness of the elbow and the last
    // segment, top-aligned with them so all four share one top edge. Only the
    // depth changes, so the band's underside steps in and out.
    readonly property real bandThick: 19
    readonly property real elbowH: 100     // elbow box height

    // ---- the bottom band ---------------------------------------------------
    readonly property real bandBottomEdge: dh
    readonly property real bottomThick: 16  // half the old 32 - a thin closing bar
    readonly property real bottomElbowH: 110
    readonly property real bottomBandTop: bandBottomEdge - bottomElbowH

    // ---- region anchors ------------------------------------------------------
    readonly property real railTop: bandTop + elbowH + g
    readonly property real railSpan: bottomBandTop - g - railTop

    readonly property real appX: railW + g
    readonly property real appY: LcarsUi.u(bandTop + g) + commandBandHeight
    readonly property real commandBandHeight: desktopMode
        ? Math.max(44, LcarsUi.u(elbowArm)) : LcarsUi.u(elbowArm)
    // the bottom elbow's column only occupies x 0..railW, so the app field is
    // free to run past the elbow's box and down to its bar
    readonly property real appBottom: bandBottomEdge - bottomThick - g

    // design-space width of the window, and the right-hand edge of every bar
    readonly property real dw: width / LcarsUi.scale
    readonly property real edge: dw - m

    Shortcut {
        sequence: "Escape"
        onActivated: {
            if (powerMenu.open) powerMenu.close()
            else if (keyboardDock.open) keyboardDock.close()
            else if (networkMenu.open) networkMenu.close()
            else if (notificationMenu.open) notificationMenu.close()
            else if (win.dragMode) win.dragMode = false
            else if (win.arrangeMode) win.arrangeMode = false
            else if (!win.desktopMode) Qt.quit()
        }
    }

    // ---- Star Trek style stardate ------------------------------------------
    // 1000 stardates per year, anchored so 1970-01-01 is 0. That puts the
    // present day in the familiar five-digit TNG band. It is decorative - there
    // is no canon mapping from the 21st century onto TNG stardates - but it is
    // deterministic and advances at the rate the shows used.
    property date now: new Date()

    readonly property string stardate:
        (win.now.getTime() / 86400000 / 365.25 * 1000).toFixed(1)

    function two(n) {
        return (n < 10 ? "0" : "") + n
    }

    // The Earth date, for the readout under the stardate.
    readonly property string earthDate:
        win.now.getFullYear() + "." + two(win.now.getMonth() + 1) + "." + two(win.now.getDate())

    Timer {
        interval: 1000         // the header clock includes seconds
        running: true
        repeat: true
        onTriggered: win.now = new Date()
    }

    // =======================================================================
    // "HELLO <NAME>" - across the very top of the screen.
    //
    // Ported from Project-Eve. The OS username is often "firstlast"
    // ("henrysalvador"), so prefer friendlier sources: git user.name, then the
    // passwd GECOS field, and only then the raw username.
    // =======================================================================
    property string userName: "there"
    property string hostName: ""
    Process {
        command: ["hostname"]
        running: true
        stdout: StdioCollector {
            id: hostOut
            waitForEnd: true
            onStreamFinished: win.hostName = ("" + hostOut.text).trim()
        }
    }

    Process {
        id: nameQuery
        command: ["bash", "-lc",
            "n=$(git config --get user.name 2>/dev/null); " +
            "[ -z \"$n\" ] && n=$(getent passwd \"$(whoami)\" | cut -d: -f5 | sed 's/,.*//'); " +
            "f=${n%% *}; [ -n \"$f\" ] || f=$(whoami); printf '%s' \"$f\""]
        running: true
        stdout: StdioCollector {
            id: nameOut
            waitForEnd: true
            onStreamFinished: {
                const t = "" + nameOut.text
                if (t.trim().length > 0)
                    win.userName = t.trim()
            }
        }
    }

    // =======================================================================
    // Live stats for the CPU / MEM / NET / DSK capsules.
    //
    // scripts/stats.sh is a one-line-per-second poller, so this is one
    // long-lived child process rather than a fork every second - we just read
    // its stdout. The parse is total: a malformed line leaves the last good
    // values on screen rather than blanking the capsules.
    // =======================================================================
    property var battery: ({present: false, percent: 0, plugged: false, status: "UNAVAILABLE"})
    property bool batteryInitialized: false
    property bool previousPlugged: false
    property bool batteryAlerted: false
    onBatteryChanged: {
        if (!battery.present) return
        if (batteryInitialized && !previousPlugged && battery.plugged) soundBoard.charge()
        previousPlugged = battery.plugged
        batteryInitialized = true
        if (battery.percent < 10) {
            if (!batteryAlerted) win.triggerRedAlert("LOW BATTERY")
            batteryAlerted = true
        } else batteryAlerted = false
    }
    Process {
        id: batteryProc
        command: ["python3", Qt.resolvedUrl("scripts/battery.py").toString().replace(/^file:\/\//, "")]
        running: true
        stdout: SplitParser {
            onRead: line => {
                try { win.battery = JSON.parse(line) } catch (e) { /* retain last reading */ }
            }
        }
    }
    Timer { interval: 10000; running: true; repeat: true; onTriggered: { if (!batteryProc.running) batteryProc.running = true } }

    property int volumePct: 40
    property bool muted: false
    property bool dragging: false      // the bar owns the level mid-drag
    property real dragLevel: 0
    // The bar shows the drag value while you are dragging it and the poller's
    // value the rest of the time, so it tracks your finger without fighting the
    // 1 Hz refresh.
    readonly property real shownLevel: dragging ? dragLevel : volumePct / 100

    readonly property string audioCmd:
        Qt.resolvedUrl("scripts/audio.sh").toString().replace(/^file:\/\//, "")

    function audio(args) {
        audioProc.command = ["bash", win.audioCmd].concat(args)
        audioProc.running = true
    }

    Process {
        id: audioProc
        command: []
        running: false
    }

    property int cpuPct: 0
    property real memUsedKb: 0
    property real memTotalKb: 0
    property string netIface: ""
    property int netKbps: 0
    property real dskUsedKb: 0
    property real dskTotalKb: 0

    readonly property string statsCmd:
        Qt.resolvedUrl("scripts/stats.sh").toString().replace(/^file:\/\//, "")

    function applyStats(line) {
        const f = line.trim().split(/\s+/)
        if (f.length < 7)
            return
        win.cpuPct = parseInt(f[0]) || 0
        win.memUsedKb = parseFloat(f[1]) || 0
        win.memTotalKb = parseFloat(f[2]) || 0
        win.netIface = f[3] === "-" ? "" : f[3]
        win.netKbps = parseInt(f[4]) || 0
        win.dskUsedKb = parseFloat(f[5]) || 0
        win.dskTotalKb = parseFloat(f[6]) || 0
        if (f.length >= 9) {
            win.volumePct = parseInt(f[7]) || 0
            win.muted = (parseInt(f[8]) || 0) === 1
        }
    }

    // KiB -> whole GB. The capsules are narrow, so no decimals.
    function gb(kib) {
        return Math.round(kib / 1048576) + "GB"
    }
    function pair(usedKb, totalKb) {
        if (totalKb <= 0)
            return "--"
        return gb(usedKb) + "/" + gb(totalKb)
    }

    readonly property string memText: pair(memUsedKb, memTotalKb)
    readonly property string dskText: pair(dskUsedKb, dskTotalKb)
    readonly property int memPct: memTotalKb > 0 ? Math.round(100 * memUsedKb / memTotalKb) : 0
    readonly property int dskPct: dskTotalKb > 0 ? Math.round(100 * dskUsedKb / dskTotalKb) : 0

    // The capsules are buttons: each one flips between its two readings.
    property bool memShowPercent: false
    property bool dskShowPercent: false

    // KB/s reads badly once it climbs, so switch units at a megabyte
    readonly property string netText: {
        if (win.netIface.length === 0)
            return "NO LINK"
        const rate = win.netKbps >= 1024
            ? (win.netKbps / 1024).toFixed(1) + "M/s"
            : win.netKbps + "K/s"
        return win.netIface.toUpperCase() + " " + rate
    }

    Process {
        id: statsProc
        command: ["bash", win.statsCmd]
        running: true
        stdout: SplitParser {
            onRead: (line) => win.applyStats(line)
        }
    }

    // Quickshell carries a Process across config reloads on purpose, so it will
    // not restart one that has died - the capsules would just freeze on their
    // last reading. A slow heartbeat brings it back. (Hooking onExited instead
    // trips qmllint, which cannot resolve QProcess::ExitStatus without a QtCore
    // import, and a 2s timer costs nothing.)
    Timer {
        interval: 2000
        running: true
        repeat: true
        onTriggered: {
            if (!statsProc.running)
                statsProc.running = true
        }
    }

    Item {
        id: helloBar
        x: 0                                  // edge to edge, caps on the screen edges
        y: LcarsUi.u(win.helloY - win.helloSlide)
        width: win.width
        height: LcarsUi.u(win.visibleHelloH)

        LcarsTextBar {
            anchors.fill: parent
            barHeight: win.visibleHelloH
            notificationCount: notificationMenu.notificationCount
            notificationOpen: notificationMenu.open
            onNotificationsClicked: {
                if (networkMenu.open) networkMenu.close()
                if (keyboardDock.open) keyboardDock.close()
                notificationMenu.toggle()
            }
            clockText: win.two(win.now.getHours() % 12 || 12) + ":"
                + win.two(win.now.getMinutes())
                + (win.expand >= 0.5 ? ":" + win.two(win.now.getSeconds()) : "")
            text: "Hello " + win.userName
            accent: win.redAlertActive ? win.alertRed : LcarsUi.yellow
            clockColor: win.redAlertActive ? LcarsUi.shade : LcarsUi.black
            ink: LcarsUi.honey

            powerButton: win.desktopMode
            onPowerClicked: {
                if (powerMenu.open) {
                    powerMenu.close()
                } else {
                    networkMenu.close()
                    notificationMenu.close()
                    keyboardDock.close()
                    powerMenu.show()
                }
            }
        }
    }

    // =======================================================================
    // RAIL CONTENT
    //
    // `w` is a *relative* height. The blocks are normalised against the space
    // actually available between the elbow and the bottom band, so the column
    // is always filled bar-to-bar and tuning a block means changing its number
    // here, never a cascade of y offsets.
    // =======================================================================
    readonly property real railGap: 8

    // `fn` is the id of the view this block selects; `fnName` is what the
    // COMMAND block displays once it is the active one. The visible labels are
    // left exactly as they were - the numbers are part of the look - so the
    // mapping lives here until there are real views to name them after.
    // Every block is set the same way - right-aligned against the same pad, at
    // the same size - so the column reads as one list rather than six labels
    // that happen to be stacked. (COMMAND and LCARS are elbow captions, not
    // column blocks, and keep their own alignment.)
    readonly property var defaultRailBlocks: [
        { w: 1.0, color: win.redAlertActive ? LcarsUi.red : LcarsUi.rust,   text: "SYSTEM",  size: 34, align: "right", pad: 22,
          fn: "system",  fnName: "SYSTEM" },
        { w: 1.0, color: win.redAlertActive ? LcarsUi.red : LcarsUi.violet, text: "ARCHIVES", size: 34, align: "right", pad: 22,
          fn: "archive", fnName: "FILE ARCHIVE" },
        { w: 1.0, color: win.redAlertActive ? LcarsUi.red : LcarsUi.gold,   text: "NETWORK", size: 34, align: "right", pad: 22,
          fn: "network", fnName: "NETWORK" },
        { w: 1.0, color: win.redAlertActive ? LcarsUi.red : LcarsUi.peach,  text: "LAUNCH",  size: 34, align: "right", pad: 22,
          fn: "launch",  fnName: "APP LAUNCHER" },
        { w: 1.0, color: win.redAlertActive ? LcarsUi.red : LcarsUi.violet, text: "MAIN",    size: 34, align: "right", pad: 22,
          fn: "home",    fnName: "MAIN DISPLAY" }
    ]

    readonly property var fileRailBlocks: [
        { fn: "up", text: "UP", enabled: !!fileBrowser && fileBrowser.canGoUp },
        { fn: "home", text: "HOME", enabled: !!fileBrowser && fileBrowser.ready },
        { fn: "rename", text: "RENAME", enabled: !!fileBrowser && fileBrowser.canRename },
        { fn: "delete", text: "DELETE", enabled: !!fileBrowser && fileBrowser.canDelete },
        { fn: "trash", text: "TRASH", enabled: !!fileBrowser && fileBrowser.ready,
          selected: !!fileBrowser && fileBrowser.inTrash },
        { fn: "hidden", text: "HIDDEN", enabled: !!fileBrowser && fileBrowser.ready,
          selected: !!fileBrowser && fileBrowser.showHidden },
        { fn: "main", text: "MAIN", enabled: true }
    ].map((block, i) => Object.assign({w: 1, color: [LcarsUi.rust, LcarsUi.violet,
        LcarsUi.gold, LcarsUi.peach, LcarsUi.mauve, LcarsUi.violet][i],
        size: 34, align: "right", pad: 22}, block))

    readonly property var networkRailBlocks: [
        {fn: "download", color: LcarsUi.sky, text: "DOWNLOAD\n" + networkScreen.rate(networkScreen.liveInfo.downloadBps), selected: networkScreen.metricFocus === "download"},
        {fn: "upload", color: LcarsUi.violet, text: "UPLOAD\n" + networkScreen.rate(networkScreen.liveInfo.uploadBps), selected: networkScreen.metricFocus === "upload"},
        {fn: "frequency", color: LcarsUi.rust, text: "FREQUENCY\n" + networkScreen.metric(networkScreen.liveInfo.freq, " MHz"), selected: networkScreen.metricFocus === "frequency"},
        {fn: "speed", color: LcarsUi.peach, text: "LINK SPEED\n" + (networkScreen.liveInfo.bitrate || networkScreen.metric(networkScreen.liveInfo.speed, " Mbit/s")), selected: networkScreen.metricFocus === "speed"},
        {fn: "ping", color: LcarsUi.mauve, text: "GATEWAY PING\n" + networkScreen.metric(networkScreen.liveInfo.gateway_ping_ms, " ms"), selected: networkScreen.metricFocus === "ping"},
        {fn: "main", color: LcarsUi.violet, text: "MAIN", size: 34, pad: 22}
    ].map(block => Object.assign({w: 1, size: 24, align: "right", pad: 18}, block))

    readonly property var railBlocks: win.activeFn === "archive" ? fileRailBlocks
        : win.activeFn === "network" ? networkRailBlocks : defaultRailBlocks

    readonly property var railLayout: {
        const blocks = win.railBlocks
        const n = blocks.length
        const span = win.railSpan - win.railGap * (n - 1)
        let sum = 0
        for (let i = 0; i < n; i++)
            sum += blocks[i].w
        const out = []
        let y = 0
        for (let i = 0; i < n; i++) {
            const h = span * blocks[i].w / sum
            out.push({
                y: y, h: h, color: blocks[i].color, text: blocks[i].text,
                size: blocks[i].size, align: blocks[i].align, pad: blocks[i].pad,
                fn: blocks[i].fn, fnName: blocks[i].fnName,
                enabled: blocks[i].enabled !== false, selected: blocks[i].selected === true
            })
            y += h + win.railGap
        }
        return out
    }

    // =======================================================================
    // APP AREA - every app window lands here, bounded by the two bands.
    // =======================================================================
    Item {
        id: appArea
        x: LcarsUi.u(win.appX)
        y: win.appY
        width: win.width - x - LcarsUi.u(win.m)
        height: Math.max(0, Math.min(LcarsUi.u(win.appBottom) - y,
            keyboardDock.coveredTop - y - LcarsUi.u(win.keyboardGap)))

        // Dim outline + corner brackets, only so the reserved field is obvious
        // while there is no real content in it. Delete this block once apps
        // actually render here.
        LcarsRect {
            anchors.fill: parent
            color: win.desktopMode && !win.internalPage ? "transparent" : "#050505"
            borderColor: win.desktopMode && !win.internalPage ? "transparent" : Qt.rgba(1, 0.61, 0, 0.22)
            borderWidth: win.desktopMode && !win.internalPage ? 0 : 1
        }

        Repeater {
            model: 4

            delegate: Item {
                id: bracket
                readonly property real arm: LcarsUi.u(64)
                readonly property real thick: LcarsUi.u(4)
                readonly property bool lhs: index === 0 || index === 2
                readonly property bool topSide: index < 2

                x: lhs ? 0 : appArea.width - arm
                y: topSide ? 0 : appArea.height - arm
                width: arm
                height: arm

                LcarsRect {
                    width: bracket.arm
                    height: bracket.thick
                    y: bracket.topSide ? 0 : bracket.arm - height
                    color: Qt.rgba(1, 0.61, 0, 0.35)
                }
                LcarsRect {
                    width: bracket.thick
                    height: bracket.arm
                    x: bracket.lhs ? 0 : bracket.arm - width
                    color: Qt.rgba(1, 0.61, 0, 0.35)
                }
            }
        }

        Column {
            visible: !win.desktopMode && !win.internalPage
            anchors.centerIn: parent
            spacing: LcarsUi.u(8)

            LcarsLabel {
                anchors.horizontalCenter: parent.horizontalCenter
                text: "APPLICATION AREA"
                color: Qt.rgba(1, 0.61, 0, 0.26)
                size: 34
                tracking: true
            }
            LcarsLabel {
                anchors.horizontalCenter: parent.horizontalCenter
                text: "shell chrome stays on top \u00b7 windows open here"
                color: Qt.rgba(1, 0.61, 0, 0.15)
                size: 18
                caps: false
            }
        }

        Item {
            id: fileViewport
            anchors.fill: parent
            clip: true
            enabled: win.activeFn === "archive"

            Item {
                id: fileStage
                width: fileViewport.width
                height: fileViewport.height
                x: fileSlide * fileViewport.width
                property real fileSlide: win.activeFn === "archive"
                    && fileLoader.status === Loader.Ready ? 0 : 1
                Behavior on fileSlide {
                    NumberAnimation { duration: 420; easing.type: Easing.InOutCubic }
                }

                Loader {
                    id: fileLoader
                    anchors.fill: parent
                    anchors.margins: LcarsUi.u(12)
                    // Keep navigation in memory when another rail button is selected.
                    active: win.activeFn === "archive" || item !== null
                    visible: win.activeFn === "archive"
                        || fileStage.x < fileViewport.width - 0.5
                    sourceComponent: LcarsFileBrowser {
                        onFileChanged: soundBoard.transfer()
                        onInputFocused: (field, label) => keyboardDock.show(field, label)
                        onInputBlurred: field => keyboardDock.clearTarget(field)
                        onOpenedExternally: win.resetMode()
                    }
                }
            }
        }
        Item {
            id: networkViewport
            anchors.fill: parent
            clip: true
            enabled: win.activeFn === "network"

            Item {
                id: networkStage
                width: networkViewport.width
                height: networkViewport.height
                x: networkSlide * networkViewport.width
                property real networkSlide: win.activeFn === "network" ? 0 : 1
                Behavior on networkSlide {
                    NumberAnimation { duration: 420; easing.type: Easing.InOutCubic }
                }

                LcarsNetworkMenu {
                    id: networkScreen
                    objectName: "networkScreen"
                    anchors.fill: parent
                    anchors.margins: LcarsUi.u(2)
                    embedded: true
                    // Keep the contents alive until the exit reaches the edge.
                    open: win.activeFn === "network"
                        || networkStage.x < networkViewport.width - 0.5
                    backendEnabled: open
                    onScanStarted: soundBoard.installingStarted()
                    onPingStarted: soundBoard.ping()
                    onDismissed: win.resetMode()
                    onInputFocused: (field, label) => keyboardDock.show(field, label)
                    onInputBlurred: field => keyboardDock.clearTarget(field)
                }
            }
        }
        Item {
            id: systemViewport
            anchors.fill: parent
            clip: true
            enabled: win.activeFn === "system"

            Item {
                id: systemStage
                width: systemViewport.width
                height: systemViewport.height
                x: systemSlide * systemViewport.width
                property real systemSlide: win.activeFn === "system" ? 0 : 1
                Behavior on systemSlide {
                    NumberAnimation { duration: 420; easing.type: Easing.InOutCubic }
                }
                LcarsSystem {
                    anchors.fill: parent
                    anchors.margins: LcarsUi.u(12)
                    open: win.activeFn === "system"
                    cpuPct: win.cpuPct
                    memUsedKb: win.memUsedKb
                    memTotalKb: win.memTotalKb
                    diskUsedKb: win.dskUsedKb
                    diskTotalKb: win.dskTotalKb
                    volumePct: win.volumePct
                    volumeMuted: win.muted
                    netName: win.netIface
                    netKbps: win.netKbps
                    onSetOutputVolume: value => win.audio(["set", String(value)])
                    onToggleOutputMute: win.audio(["toggle-mute"])
                    onOpenNetwork: win.activeFn = "network"
                    onTestRedAlert: win.triggerRedAlert("TEST RED ALERT")
                }
            }
        }
        Item {
            id: launchViewport
            anchors.fill: parent
            clip: true
            enabled: win.activeFn === "launch"

            Item {
                id: launchStage
                width: launchViewport.width
                height: launchViewport.height
                x: launchSlide * launchViewport.width
                property real launchSlide: win.activeFn === "launch" ? 0 : 1
                Behavior on launchSlide {
                    NumberAnimation { duration: 420; easing.type: Easing.InOutCubic }
                }
                LcarsLauncher {
                    id: launchScreen
                    anchors.fill: parent
                    anchors.margins: LcarsUi.u(12)
                    open: win.activeFn === "launch" || launchStage.x < launchViewport.width - 0.5
                    onSearchStarted: soundBoard.installingStarted()
                    onInstallCompleted: soundBoard.transfer()
                    onLaunched: win.resetMode()
                    onInputFocused: (field, label) => keyboardDock.show(field, label)
                    onInputBlurred: field => keyboardDock.clearTarget(field)
                }
            }
        }
    }

    Item {
        id: arrangeOverlay
        anchors.fill: parent
        z: 4000
        visible: win.desktopMode && (win.arrangeMode || !!win.nativeDrag)
            && !win.captureAppArea
            && !win.authenticationOpen

        Rectangle {
            id: dropPreview
            readonly property string activeTarget: win.nativeDrag
                ? win.nativeDrag.target : win.dropTarget
            readonly property string zone: win.nativeDrag
                ? win.nativeDrag.zone : win.dropZone
            readonly property var target: win.arrangedWindows.find(
                item => item.address === activeTarget)
            readonly property var box: target ? target.rect : [0, 0, 0, 0]
            visible: !!target && zone !== ""
            x: box[0] + (zone === "right" ? box[2] / 2 : 0)
            y: box[1] + (zone === "bottom" ? box[3] / 2 : 0)
            width: box[2] * (zone === "left" || zone === "right" ? 0.5 : 1)
            height: box[3] * (zone === "top" || zone === "bottom" ? 0.5 : 1)
            color: Qt.rgba(1, 0.8, 0, 0.7)
            border.color: LcarsUi.gold
            border.width: Math.max(3, LcarsUi.u(4))
            radius: LcarsUi.u(12)
            readonly property real iconSize: Math.min(LcarsUi.u(138), width * 0.43, height * 0.53)
            Accessible.role: Accessible.StaticText
            Accessible.name: zone === "center" ? "Swap windows"
                : "Place window " + zone

            Text {
                anchors.centerIn: parent
                visible: dropPreview.zone !== "center"
                text: "\uf077"
                font.family: "Font Awesome 7 Free Solid"
                font.pixelSize: Math.round(dropPreview.iconSize * 0.67)
                color: LcarsUi.black
                rotation: dropPreview.zone === "right" ? 90
                    : dropPreview.zone === "bottom" ? 180
                    : dropPreview.zone === "left" ? 270 : 0
            }

            Item {
                anchors.centerIn: parent
                width: dropPreview.iconSize * 1.35
                height: dropPreview.iconSize
                visible: dropPreview.zone === "center"
                Text {
                    anchors.horizontalCenter: parent.horizontalCenter
                    y: parent.height * 0.05
                    text: "\uf054"
                    font.family: "Font Awesome 7 Free Solid"
                    font.pixelSize: Math.round(dropPreview.iconSize * 0.49)
                    color: LcarsUi.black
                }
                Text {
                    anchors.horizontalCenter: parent.horizontalCenter
                    y: parent.height * 0.49
                    text: "\uf053"
                    font.family: "Font Awesome 7 Free Solid"
                    font.pixelSize: Math.round(dropPreview.iconSize * 0.49)
                    color: LcarsUi.black
                }
            }
        }

        Repeater {
            model: win.arrangedWindows
            delegate: Item {
                visible: win.arrangeMode
                id: titleBar
                required property var modelData
                readonly property var box: modelData.rect
                x: box[0]
                y: box[1]
                width: box[2]
                height: box[3]
                z: 1

                // The vertical arms occupy the space reserved around the app.
                // They join the top caps and the bottom strips into a frame.
                LcarsRect {
                    x: 0
                    y: headerBar.height - 1
                    width: win.arrangeFrameWidth
                    height: Math.max(0, titleBar.height - y)
                    color: win.selectedArrangeWindow === titleBar.modelData.address
                        ? LcarsUi.gold : LcarsUi.lilac
                    radiusBL: width / 2
                }
                LcarsRect {
                    x: titleBar.width - width
                    y: headerBar.height - 1
                    width: win.arrangeFrameWidth
                    height: Math.max(0, titleBar.height - y)
                    color: LcarsUi.salmon
                    radiusBR: width / 2
                }
                LcarsRect {
                    x: 0
                    y: titleBar.height - height
                    width: (titleBar.width - LcarsUi.u(8)) / 2
                    height: win.arrangeFrameWidth
                    color: LcarsUi.lilac
                    radiusBL: height / 2
                }
                LcarsRect {
                    x: (titleBar.width + LcarsUi.u(8)) / 2
                    y: titleBar.height - height
                    width: (titleBar.width - LcarsUi.u(8)) / 2
                    height: win.arrangeFrameWidth
                    color: LcarsUi.salmon
                    radiusBR: height / 2
                }

                Item {
                    id: headerBar
                    x: 0
                    y: 0
                    width: titleBar.width
                    height: win.arrangeBarHeight

                    LcarsRect {
                        id: leftCap
                        x: 0
                        y: 0
                        width: Math.min(LcarsUi.u(70), headerBar.width / 6)
                        height: headerBar.height
                        color: win.selectedArrangeWindow === titleBar.modelData.address
                            ? LcarsUi.gold : LcarsUi.lilac
                        radiusTL: height / 2
                    }
                    Rectangle {
                        x: leftCap.width
                        y: 0
                        width: Math.max(0, statsSegment.x - x)
                        height: parent.height
                        color: LcarsUi.black
                    }
                    LcarsLabel {
                        id: windowTitle
                        x: leftCap.width + LcarsUi.u(8)
                        width: Math.min(LcarsUi.u(270), headerBar.width * 0.32)
                        height: parent.height
                        text: titleBar.modelData.title
                        color: LcarsUi.gold
                        size: 25
                        elide: Text.ElideRight
                    }
                    Rectangle {
                        id: statsSegment
                        x: windowTitle.x + windowTitle.width + LcarsUi.u(8)
                        y: 0
                        width: Math.max(0, closeButton.x - x - LcarsUi.u(4))
                        height: parent.height
                        color: LcarsUi.gold
                        Text {
                            anchors.fill: parent
                            anchors.leftMargin: LcarsUi.u(8)
                            anchors.rightMargin: LcarsUi.u(8)
                            verticalAlignment: Text.AlignVCenter
                            horizontalAlignment: Text.AlignHCenter
                            elide: Text.ElideRight
                            text: titleBar.modelData.ram === null
                                ? "RAM// --"
                                : "RAM// " + titleBar.modelData.ram + " MB"
                            color: LcarsUi.black
                            font.family: LcarsUi.font
                            font.pixelSize: LcarsUi.u(25)
                            font.weight: Font.Normal
                        }
                    }
                    LcarsRect {
                        id: closeButton
                        x: parent.width - width
                        y: 0
                        width: Math.min(LcarsUi.u(57), headerBar.width / 7)
                        height: parent.height
                        color: LcarsUi.salmon
                        radiusTR: height / 2
                        Text {
                            anchors.centerIn: parent
                            text: "×"
                            color: LcarsUi.black
                            font.pixelSize: LcarsUi.u(27)
                            font.bold: true
                        }
                        MouseArea {
                            anchors.fill: parent
                            cursorShape: Qt.PointingHandCursor
                            onClicked: windowLayout.write(JSON.stringify({action: "close",
                                source: titleBar.modelData.address}) + "\n")
                            Accessible.role: Accessible.Button
                            Accessible.name: "Close " + titleBar.modelData.title
                        }
                    }
                    MouseArea {
                        id: dragArea
                        property bool moved: false
                        property real pressX: 0
                        property real pressY: 0
                        x: 0
                        width: closeButton.x
                        height: parent.height
                        cursorShape: Qt.OpenHandCursor
                        onPressed: mouse => {
                            const point = mapToItem(win, mouse.x, mouse.y)
                            pressX = point.x
                            pressY = point.y
                            moved = false
                            win.dragSource = titleBar.modelData.address
                            win.dropTarget = ""
                            win.dropZone = ""
                            win.dropWorkspace = 0
                        }
                        onPositionChanged: mouse => {
                            if (!pressed) return
                            const point = mapToItem(win, mouse.x, mouse.y)
                            if (Math.hypot(point.x - pressX, point.y - pressY) > LcarsUi.u(8))
                                moved = true
                            if (moved) win.updateArrangeDrag(point.x, point.y)
                        }
                        onReleased: mouse => {
                            if (moved) {
                                const point = mapToItem(win, mouse.x, mouse.y)
                                win.updateArrangeDrag(point.x, point.y)
                            } else {
                                win.selectedArrangeWindow = win.selectedArrangeWindow === titleBar.modelData.address
                                    ? "" : titleBar.modelData.address
                            }
                            win.endArrangeDrag()
                        }
                        onCanceled: win.endArrangeDrag()
                        Accessible.role: Accessible.Button
                        Accessible.name: "Arrange " + titleBar.modelData.title
                            + "; tap for window controls, drag to reposition or move workspace"
                    }
                }
            }
        }

        Rectangle {
            id: windowControls
            visible: !!win.selectedArrangeItem
            z: 4
            x: win.appAreaX + (win.appAreaWidth - width) / 2
            y: win.appAreaY + win.appAreaHeight - height - LcarsUi.u(16)
            width: Math.max(0, Math.min(win.appAreaWidth - LcarsUi.u(24), LcarsUi.u(590)))
            height: LcarsUi.u(105)
            radius: LcarsUi.u(16)
            color: LcarsUi.black
            border.color: LcarsUi.lilac
            border.width: Math.max(2, LcarsUi.u(3))

            MouseArea { anchors.fill: parent }
            LcarsLabel {
                x: LcarsUi.u(18); y: LcarsUi.u(7)
                width: parent.width - LcarsUi.u(80); height: LcarsUi.u(32)
                text: win.selectedArrangeItem
                    ? "WINDOW // " + win.selectedArrangeItem.title : "WINDOW"
                color: LcarsUi.gold; size: 24; elide: Text.ElideRight
            }
            LcarsFileAction {
                x: parent.width - width - LcarsUi.u(9); y: LcarsUi.u(5)
                width: LcarsUi.u(48); height: LcarsUi.u(34)
                text: "×"
                onClicked: win.selectedArrangeWindow = ""
                Accessible.name: "Close window controls"
            }
            Row {
                anchors.horizontalCenter: parent.horizontalCenter
                y: LcarsUi.u(46)
                spacing: LcarsUi.u(7)
                LcarsLabel {
                    width: LcarsUi.u(107); height: LcarsUi.u(48)
                    text: "MOVE TO"; color: LcarsUi.peach; size: 23
                }
                Repeater {
                    model: 5
                    delegate: LcarsFileAction {
                        required property int index
                        readonly property int destination: index + 1
                        width: LcarsUi.u(62); height: LcarsUi.u(48)
                        text: destination < 10 ? "0" + destination : String(destination)
                        selected: win.activeWorkspaceNumber === destination
                        enabled: win.activeWorkspaceNumber !== destination
                        onClicked: {
                            if (!win.selectedArrangeItem || !windowLayout.running) return
                            windowLayout.write(JSON.stringify({action: "move_workspace",
                                source: win.selectedArrangeItem.address,
                                workspace: destination}) + "\n")
                            win.selectedArrangeWindow = ""
                        }
                        Accessible.name: "Move selected window to workspace " + destination
                    }
                }
            }
        }
    }

    // =======================================================================
    // HEADER - deliberately short; the panel below it is the subject.
    // =======================================================================
    Item {
        id: header
        x: 0
        y: LcarsUi.u(win.headTop)
        width: win.width
        height: LcarsUi.u(win.headH)

        // ---- DATE elbow --------------------------------------------------------
        // The date column turns into an upside-down elbow: arm to the right, outer
        // corner rounded at the bottom-left, concave shoulder above it. The arm
        // spans the full width and sits `dateArmGap` above the top band, so the
        // two read as two separate bars with a plain black gap between them.
        // Collapsed, the column is short enough that the arm tucks in right
        // under the chevron.
        LcarsElbow {
            id: dateElbow
            x: LcarsUi.u(win.m)
            y: LcarsUi.u(win.dateElbowTop)
            width: LcarsUi.u(win.edge - win.m)
            height: LcarsUi.u(win.dateElbowH)
            corner: "bottomLeft"
            color: win.redAlertActive ? win.alertRed : LcarsUi.lilac
            barThickness: LcarsUi.u(win.dateArmThick)
            columnThickness: LcarsUi.u(win.railW - win.m)
            outerRadius: LcarsUi.u(win.dateArmThick)
            innerRadius: LcarsUi.u(24)
        }

        // ---- date cap ---------------------------------------------------------
        LcarsRect {
            x: LcarsUi.u(win.m)
            y: LcarsUi.u(win.m)
            width: LcarsUi.u(win.railW - win.m)
            height: LcarsUi.u(win.dateCapH)
            color: win.redAlertActive ? win.alertRed : LcarsUi.lilac
            radiusTL: LcarsUi.u(30)
        }

        // The cap carries both dates now: the stardate and the Earth date are what
        // stay legible when everything else folds away.
        // Drawn over the elbow and the cap, so it reads as a gap rather than a
        // bar. Fades with the panel - collapsed there is no room for it to read
        // as anything but a seam.
        LcarsRect {
            x: LcarsUi.u(win.m)
            y: LcarsUi.u(win.dateStripY)
            width: LcarsUi.u(win.railW - win.m)
            height: LcarsUi.u(win.dateStripH)
            color: LcarsUi.black
            opacity: win.expandedDetailOpacity
        }

        Column {
            x: LcarsUi.u(win.m + 12)
            y: LcarsUi.u(win.m + 4)
            spacing: 0

            // Flat, the label goes too - the date speaks for itself and the cap
            // shrinks to a single line, which is most of the remaining height.
            LcarsLabel {
                text: "DATE"
                color: win.redAlertActive ? win.alertRed : LcarsUi.ink
                size: 16
                height: LcarsUi.u(20 * win.expand)
                opacity: win.expandedDetailOpacity
            }
            // Thin and a different colour from the date below it, so the two read
            // as different kinds of readout rather than two lines of the same one.
            LcarsLabel {
                text: win.stardate
                color: win.redAlertActive ? win.alertRed : LcarsUi.plum
                weight: Font.Light
                size: 28
                height: LcarsUi.u(34 * win.expand)
                opacity: win.expandedDetailOpacity
            }
            LcarsLabel {
                text: win.earthDate
                color: win.redAlertActive ? win.alertRed : LcarsUi.ink
                size: 24
                height: LcarsUi.u(30)
            }
        }

        // ---- collapse / expand chevron -----------------------------------------
        // Transparent, so there is no segment colour to clash with the arm - just
        // the glyph, sitting on the arm itself and centred on the screen. It rides
        // the arm as the panel animates, because its y is measured off the elbow.
        LcarsIconButton {
            x: LcarsUi.u(win.dw / 2 - win.chevW / 2)
            y: LcarsUi.u(win.dateElbowTop + win.dateElbowH
                         - win.dateArmThick / 2 - win.chevH / 2)
            width: LcarsUi.u(win.chevW)
            height: LcarsUi.u(win.chevH)
            // points the way the panel will move
            glyph: win.requestedExpand < 0.5 ? "\uf078" : "\uf077"
            glyphSize: 20
            iconColor: LcarsUi.ink
            onClicked: {
                win.requestedExpand = win.requestedExpand < 0.5 ? 1 : 0
                volHoriz.open = false       // it belongs to the flat panel
            }
        }

        // ---- volume column -----------------------------------------------------
        // Sits in the gutter between the DATE column and the numbers, and stays
        // put: it is chrome, so it is on top of whatever the app field renders.
        LcarsVolumeBar {
            id: volumeBar
            x: LcarsUi.u(win.volX)
            y: LcarsUi.u(win.volY - win.headTop)
            width: LcarsUi.u(win.volW)
            height: LcarsUi.u(win.volH)
            // squared, so the meter is mostly gone before the speaker rises
            // through where it was
            opacity: win.expandedDetailOpacity * win.expandedDetailOpacity
            level: win.shownLevel
            muted: win.muted
            bars: 16
            gap: 2
            radius: 0            // square boxes, old-school

            onMoved: (l) => {
                win.dragging = true
                win.dragLevel = l
            }
            onCommitted: (l) => {
                win.dragging = false
                win.audio(["set", Math.round(l * 100)])
            }
        }

        // The speaker rides up into the flat row as the panel closes.
        LcarsIconButton {
            id: speakerButton
            x: LcarsUi.u(win.volX)
            y: LcarsUi.u(win.lerp(win.capsuleFlatY + (win.compactMeterH - win.volBtnH) / 2 - 2,
                                  win.volBtnY - win.headTop - 3))
            width: LcarsUi.u(win.volW)
            height: LcarsUi.u(win.volBtnH)
            // Font Awesome ships three speakers: none, one wave, two. The count
            // follows the level, so the glyph reads as the head of the gauge the
            // same way its colour does.
            glyph: win.shownLevel <= 0 ? "\uf026"
                 : (win.shownLevel < 0.5 ? "\uf027" : "\uf028")
            // The battery icon shrinks in the expanded column, so the
            // speaker's ink height follows it while the hit area stays put.
            glyphSize: win.lerp(19, 15)
            // idle, the glyph takes the meter's own current colour, so it
            // reads as the head of the gauge: green low, red at max
            iconColor: volumeBar.levelColor
            active: win.muted                  // muted: red block + cut glyph
            onClicked: win.audio(["toggle-mute"])
        }

        // ---- horizontal volume control (collapsed panel only) -------------------
        LcarsVolumeBarH {
            id: volHoriz
            x: LcarsUi.u(win.volHX)
            y: LcarsUi.u(win.capsuleFlatY)
            height: LcarsUi.u(win.compactMeterH)
            opacity: 1 - win.expand     // the vertical meter takes over when open
            level: win.shownLevel
            muted: win.muted
            boxes: 12
            gap: 2

            onMoved: (l) => {
                win.dragging = true
                win.dragLevel = l
            }
            onCommitted: (l) => {
                win.dragging = false
                win.audio(["set", Math.round(l * 100)])
            }
        }

        LcarsBattery {
            x: LcarsUi.u(win.batX)
            y: LcarsUi.u(win.volY - win.headTop)
            width: LcarsUi.u(win.volW)
            height: LcarsUi.u(156)
            opacity: win.expandedDetailOpacity * win.expandedDetailOpacity
            visible: opacity > 0
            present: win.battery.present
            percent: win.battery.percent
            plugged: win.battery.plugged
            status: win.battery.status
        }
        LcarsBattery {
            x: LcarsUi.u(win.volHX + volHoriz.designWidth + win.g)
            y: LcarsUi.u(win.capsuleFlatY)
            width: LcarsUi.u(118)
            height: LcarsUi.u(win.compactMeterH)
            opacity: 1 - win.expand
            visible: opacity > 0
            vertical: false
            present: win.battery.present
            percent: win.battery.percent
            plugged: win.battery.plugged
            status: win.battery.status
        }

        // ---- numeric cascade ---------------------------------------------------
        LcarsReadout {
            id: headerReadout
            sweepEnabled: win.expand === 1
            x: LcarsUi.u(win.readoutX)
            y: LcarsUi.u(14)
            width: Math.max(0, LcarsUi.u(win.clusterX) - x - LcarsUi.u(20))
            height: LcarsUi.u(128)
            opacity: win.expandedDetailOpacity
            visible: opacity > 0
            networkMetrics: win.activeFn === "network"
                ? networkScreen.connectionInfo : networkMenu.connectionInfo
            size: 20
            rows: 4
            rowSpacing: 6
            colWidths: [130, 140, 88, 110, 110, 110, 110, 110, 110, 110]
            colDigits: [4, 7, 2, 4, 4, 4, 4, 4, 4, 4]
            textColor: win.redAlertActive ? win.alertRed : LcarsUi.amber
        }

        // ---- ACCESS title ------------------------------------------------------
        Item {
            objectName: "modeHeading"
            x: LcarsUi.u(win.lerp(win.modeFlatX, win.clusterX))
            y: LcarsUi.u(win.lerp(win.capsuleFlatY + (win.capsuleH - 62) / 2, win.m))
            width: LcarsUi.u(win.lerp(win.compactTitleW, win.clusterW))
            height: LcarsUi.u(62)
            TextMetrics {
                id: modeTitleMetrics
                font.family: LcarsUi.font
                font.pixelSize: Math.round(LcarsUi.u(win.lerp(36, 34)))
                font.weight: Font.DemiBold
                text: win.modeTitle
            }
            LcarsLabel {
                objectName: "modeTitle"
                x: Math.max(0, (1 - win.expand) * (parent.width - modeTitleMetrics.advanceWidth))
                width: parent.width - x
                height: LcarsUi.u(win.lerp(62, 38))
                text: win.modeTitle
                color: win.redAlertActive ? (win.redAlertWhite ? LcarsUi.shade : win.alertRed) : LcarsUi.orange
                size: win.lerp(36, 34)
                horizontalAlignment: Text.AlignLeft
                fit: true
            }
            LcarsLabel {
                objectName: "hostName"
                y: LcarsUi.u(win.lerp(62, 38))
                width: parent.width
                height: LcarsUi.u(24)
                text: win.hostName
                color: win.redAlertActive ? win.alertRed : LcarsUi.sky
                size: 25
                caps: false
                horizontalAlignment: Text.AlignLeft
                elide: Text.ElideRight
                clip: true
                opacity: win.expandedDetailOpacity
                visible: opacity > 0
            }
        }

        // ---- CPU / MEM / NET / DSK ---------------------------------------------
        // One row when collapsed, the 2x2 grid when open - see capX/capY.
        LcarsCapsule {
            x: LcarsUi.u(win.capX(0))
            y: LcarsUi.u(win.capY(0))
            width: LcarsUi.u(win.capW)
            height: LcarsUi.u(win.capsuleH)
            label: "CPU"
            value: win.cpuPct + "%"
            color: win.redAlertActive ? win.alertRed : LcarsUi.violet
            labelColor: LcarsUi.shade
            valueColor: LcarsUi.shade
            labelSize: 17
            valueSize: 17
            padLeft: 14
            padRight: 14
        }
        LcarsCapsule {
            x: LcarsUi.u(win.capX(1))
            y: LcarsUi.u(win.capY(1))
            width: LcarsUi.u(win.capW)
            height: LcarsUi.u(win.capsuleH)
            label: "MEM"
            value: win.memShowPercent ? win.memPct + "%" : win.memText
            color: win.redAlertActive ? win.alertRed : LcarsUi.pink
            labelColor: LcarsUi.shade
            valueColor: LcarsUi.shade
            labelSize: 17
            valueSize: 17
            padLeft: 14
            padRight: 14
            onClicked: win.memShowPercent = !win.memShowPercent
        }
        LcarsCapsule {
            x: LcarsUi.u(win.capX(2))
            y: LcarsUi.u(win.capY(2))
            width: LcarsUi.u(win.capW)
            height: LcarsUi.u(win.capsuleH)
            onClicked: networkMenu.show()
            label: "NET"
            value: win.netText
            color: win.redAlertActive ? win.alertRed : LcarsUi.peach
            labelColor: LcarsUi.shade
            valueColor: LcarsUi.shade
            labelSize: 17
            valueSize: 17
            padLeft: 14
            padRight: 14
        }
        LcarsCapsule {
            x: LcarsUi.u(win.capX(3))
            y: LcarsUi.u(win.capY(3))
            width: LcarsUi.u(win.capW)
            height: LcarsUi.u(win.capsuleH)
            label: "DSK"
            value: win.dskShowPercent ? win.dskPct + "%" : win.dskText
            color: win.redAlertActive ? win.alertRed : LcarsUi.violet
            labelColor: LcarsUi.shade
            valueColor: LcarsUi.shade
            labelSize: 17
            valueSize: 17
            padLeft: 14
            padRight: 14
            onClicked: win.dskShowPercent = !win.dskShowPercent
        }
    }

    // =======================================================================
    // TOP BAND - the strip band, growing out of the COMMAND elbow.
    //
    // The elbow's own arm is `elbowArm` thick; the band continuing from it is
    // `bandThick`, a notch thinner, and both are top-aligned so the top edge
    // stays one continuous horizon and the arm keeps a small lip underneath.
    // =======================================================================
    Item {
        id: topBand
        x: 0
        width: win.width
        height: LcarsUi.u(win.elbowH)
        readonly property real armLift: 0
        y: LcarsUi.u(win.bandTop)

        LcarsElbow {
            id: bandElbow
            x: 0
            y: 0
            width: LcarsUi.u(win.elbowArmLen)
            height: LcarsUi.u(win.elbowH)
            corner: "topLeft"
            color: win.redAlertActive ? win.alertRed : win.commandColor
            barThickness: LcarsUi.u(win.elbowArm)
            columnThickness: LcarsUi.u(win.railW)
            outerRadius: LcarsUi.u(win.r)
            innerRadius: LcarsUi.u(24)
        }

        Column {
            x: LcarsUi.u(22)
            y: LcarsUi.u(4)
            spacing: 0

            LcarsLabel {
                text: win.activeFn === "network" ? "NETWORK"
                    : win.activeFn === "archive" ? "ARCHIVES" : "COMMAND"
                color: LcarsUi.shade
                size: win.activeFn === "network" || win.activeFn === "archive" ? 30 : 34
            }
            LcarsLabel {
                text: win.activeFn === "network" ? "// COMMUNICATION"
                    : win.activeFn === "archive" ? "// FILE ACCESS"
                    : win.activeFn !== "" ? "MAIN MENU" : "67187585"
                color: Qt.rgba(0.1, 0.06, 0.03, 0.75)
                size: win.activeFn === "network" ? 16 : 18
            }
        }

        MouseArea {
            objectName: "commandReset"
            width: Math.max(LcarsUi.u(win.railW), LcarsUi.u(78))
            height: topBand.height
            cursorShape: Qt.PointingHandCursor
            onClicked: win.resetMode()
        }

        // ---- the arm: four equal segments, thin dividers between ------------
        // The middle three run at the band's thickness; the last one is cut at
        // the elbow's own, so the arm steps down out of the elbow and back up
        // again at its far end. All top-aligned, so the step shows as a hard
        // change of depth along the bottom edge.
        Repeater {
            model: win.armColors.length - 1

            delegate: LcarsStrip {
                x: win.bandSegStart + index * (win.bandSegW + LcarsUi.u(win.bandGap))
                y: topBand.armLift
                width: win.bandSegW
                height: LcarsUi.u(win.bandThick)
                color: win.redAlertActive ? win.alertRed : win.themed(win.armColors[index])
            }
        }

        Item {
            id: arrangeSegment
            x: win.bandSegStart + (win.armColors.length - 1)
                * (win.bandSegW + LcarsUi.u(win.bandGap))
            y: topBand.armLift
            width: win.bandSegW
            height: LcarsUi.u(win.elbowArm)
            LcarsStrip {
                anchors.fill: parent
                color: win.redAlertActive ? win.alertRed : win.dragMode ? LcarsUi.green
                    : win.arrangeMode ? LcarsUi.gold
                    : win.themed(win.armColors[win.armColors.length - 1])
            }
            Text {
                width: parent.width
                anchors.verticalCenter: parent.verticalCenter
                text: win.dragMode ? "\uf255" : "\uf256"
                color: LcarsUi.black
                font.family: "Font Awesome 7 Free Solid"
                font.pixelSize: Math.round(LcarsUi.u(33))
                horizontalAlignment: Text.AlignHCenter
            }
            MouseArea {
                anchors.fill: parent
                enabled: win.desktopMode
                cursorShape: Qt.PointingHandCursor
                property bool held: false
                // A touchscreen tap can last longer than the platform default
                // press-and-hold interval. Keep tap-to-toggle drag reliable and
                // reserve the detail frame for a deliberate, longer hold.
                pressAndHoldInterval: 1200
                onPressed: {
                    held = false
                    win.touchWindowControl()
                }
                onPressAndHold: {
                    held = true
                    win.dragMode = false
                    win.arrangeMode = !win.arrangeMode
                }
                onClicked: {
                    if (held) return
                    win.arrangeMode = false
                    win.dragMode = !win.dragMode
                }
                Accessible.role: Accessible.Button
                Accessible.name: win.dragMode ? "Finish moving windows"
                    : "Move windows; hold for window details"
                Accessible.onPressAction: {
                    win.arrangeMode = false
                    win.dragMode = !win.dragMode
                }
            }
        }

        // Workspace controls sit centered over the top band's thin strip. The
        // panel remains above application windows on every workspace, so an
        // internal LCARS page can stay open while the app workspace changes.
        Item {
            id: workspaceRail
            objectName: "workspaceRail"
            readonly property real lineStart: win.bandSegStart
            readonly property real lineEnd: win.bandSegStart + (win.armColors.length - 1) * (win.bandSegW + LcarsUi.u(win.bandGap)) - LcarsUi.u(win.bandGap)
            x: lineStart
            y: 0
            width: Math.max(0, lineEnd - lineStart)
            height: LcarsUi.u(48)

            LcarsRect {
                x: 0
                anchors.verticalCenter: parent.verticalCenter
                width: parent.width
                height: LcarsUi.u(5)
                radiusTL: height / 2
                radiusTR: height / 2
                radiusBL: height / 2
                radiusBR: height / 2
                color: win.redAlertActive ? win.alertRed : LcarsUi.lilac
            }

            Rectangle {
                id: workspaceCapsule
                objectName: "workspaceCapsule"
                width: Math.max(0, Math.min(parent.width - LcarsUi.u(82), LcarsUi.u(830)))
                x: (parent.width - width - LcarsUi.u(82)) / 2
                height: LcarsUi.u(48)
                anchors.verticalCenter: parent.verticalCenter
                radius: height / 2
                color: LcarsUi.black
                border.width: Math.max(2, LcarsUi.u(4))
                border.color: win.redAlertActive ? win.alertRed : LcarsUi.lilac

                Row {
                    anchors.fill: parent
                    anchors.margins: Math.max(3, LcarsUi.u(5))

                    Repeater {
                        model: 5

                        delegate: Item {
                            id: workspaceTab
                            readonly property int workspaceNumber: index + 1
                            readonly property bool selected: win.activeWorkspaceNumber === workspaceNumber
                            width: workspaceCapsule.width / 5 - Math.max(3, LcarsUi.u(5)) * 2 / 5
                            height: parent.height

                            Rectangle {
                                anchors.fill: parent
                                radius: height / 2
                color: win.redAlertActive ? win.alertRed
                    : win.dropWorkspace === workspaceTab.workspaceNumber
                                    || (win.nativeDrag && win.nativeDrag.workspace === workspaceTab.workspaceNumber)
                                    ? LcarsUi.peach : LcarsUi.gold
                                visible: workspaceTab.selected
                                    || win.dropWorkspace === workspaceTab.workspaceNumber
                                    || (win.nativeDrag && win.nativeDrag.workspace === workspaceTab.workspaceNumber)
                            }

                            LcarsLabel {
                                anchors.fill: parent
                                text: workspaceTab.workspaceNumber < 10
                                    ? "0" + workspaceTab.workspaceNumber : String(workspaceTab.workspaceNumber)
                                color: workspaceTab.selected
                                    || win.dropWorkspace === workspaceTab.workspaceNumber
                                    || (win.nativeDrag && win.nativeDrag.workspace === workspaceTab.workspaceNumber)
                                    ? LcarsUi.shade : LcarsUi.lilac
                                size: 32
                                horizontalAlignment: Text.AlignHCenter
                            }

                            MouseArea {
                                anchors.fill: parent
                                cursorShape: Qt.PointingHandCursor
                                Accessible.role: Accessible.Button
                                Accessible.name: "Workspace " + workspaceTab.workspaceNumber
                                Accessible.onPressAction: workspaceTab.activate()
                                onClicked: workspaceTab.activate()
                            }

                            function activate() {
                                if (!win.desktopMode || workspaceTab.selected)
                                    return
                                if (win.monitorName)
                                    Hyprland.dispatch("hl.dsp.focus({ monitor = '" + win.monitorName + "' })")
                                Hyprland.dispatch("hl.dsp.focus({ workspace = "
                                    + workspaceTab.workspaceNumber + ", on_current_monitor = true })")
                            }
                        }
                    }
                }
            }
        }

    }

    // =======================================================================
    // LEFT RAIL - hangs off the elbow's column, filled down to the bottom band.
    // =======================================================================
    Item {
        id: rail
        x: 0
        y: LcarsUi.u(win.railTop)
        width: LcarsUi.u(win.railW)
        height: LcarsUi.u(win.railSpan)

        Repeater {
            model: win.railLayout

            delegate: Item {
                x: 0
                y: LcarsUi.u(modelData.y)
                width: rail.width
                height: LcarsUi.u(modelData.h)
                enabled: modelData.enabled
                opacity: enabled ? 1 : 0.35

                LcarsRect {
                    anchors.fill: parent
                    color: modelData.color
                }

                // hover lift, so the column reads as pressable
                LcarsRect {
                    anchors.fill: parent
                    color: "white"
                    opacity: barMouse.containsMouse ? 0.12 : 0
                    Behavior on opacity { NumberAnimation { duration: 90 } }
                }

                // The active block is marked rather than recoloured - its own
                // colour is the thing the arms are matching, so it has to stay
                // itself. A '>' off the left edge reads as "this one".
                Shape {
                    id: mark
                    visible: win.activeFn === modelData.fn || modelData.selected
                    x: 0
                    anchors.verticalCenter: parent.verticalCenter
                    width: LcarsUi.u(15)
                    height: LcarsUi.u(26)
                    preferredRendererType: Shape.CurveRenderer
                    antialiasing: true

                    ShapePath {
                        fillColor: LcarsUi.ink
                        PathSvg {
                            path: "M 0 0 L " + mark.width + " " + (mark.height / 2)
                                + " L 0 " + mark.height + " Z"
                        }
                    }
                }

                LcarsLabel {
                    // `left` / `right` are FINAL on Item - hence isRight
                    readonly property bool isRight: modelData.align === "right"
                    x: isRight ? 0 : LcarsUi.u(modelData.pad)
                    width: parent.width - LcarsUi.u(modelData.pad) * (isRight ? 1 : 1.6)
                    height: parent.height
                    text: modelData.text
                    color: LcarsUi.shade
                    size: modelData.size
                    horizontalAlignment: isRight ? Text.AlignRight : Text.AlignLeft
                    fit: true
                }

                MouseArea {
                    id: barMouse
                    anchors.fill: parent
                    hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: win.activateRailAction(modelData.fn, modelData.color)
                }
            }
        }
    }

    // =======================================================================
    // BOTTOM BAND - the closing strip band, off the bottom-left elbow.
    // =======================================================================
    Item {
        id: bottomBand
        x: 0
        y: LcarsUi.u(win.bottomBandTop)
        width: win.width
        height: LcarsUi.u(win.bottomElbowH)
        z: keyboardDock.coveredTop < win.height ? 3500 : 0

        LcarsElbow {
            id: bottomElbow
            x: 0
            y: 0
            width: LcarsUi.u(win.elbowArmLen)
            height: LcarsUi.u(win.bottomElbowH)
            corner: "bottomLeft"
            color: win.redAlertActive ? win.alertRed : win.lcarsColor
            barThickness: LcarsUi.u(win.bottomThick)
            columnThickness: LcarsUi.u(win.railW)
            outerRadius: LcarsUi.u(win.r)
            innerRadius: LcarsUi.u(24)
        }

        LcarsLabel {
            x: LcarsUi.u(22)
            y: LcarsUi.u(14)
            text: "KEYBOARD"
            color: LcarsUi.shade
            size: 34
        }

        MouseArea {
            objectName: "keyboardButton"
            width: LcarsUi.u(win.railW)
            height: bottomBand.height
            cursorShape: Qt.PointingHandCursor
            onClicked: keyboardDock.toggle()
            Accessible.role: Accessible.Button
            Accessible.name: keyboardDock.open ? "Close keyboard" : "Open keyboard"
        }

        LcarsStrip {
            x: LcarsUi.u(win.elbowArmLen - 2)
            y: bottomBand.height - LcarsUi.u(win.bottomThick)
            width: win.width - x - LcarsUi.u(win.m)
            height: LcarsUi.u(win.bottomThick)
            color: win.redAlertActive ? win.alertRed : win.lcarsColor
        }
    }

    LcarsNetworkMenu {
        id: networkMenu
        onScanStarted: soundBoard.installingStarted()
        onPingStarted: soundBoard.ping()
        anchors.fill: parent
        telemetryActive: headerReadout.visible && win.activeFn !== "network"
        reservedBottom: Math.max(0, win.height - keyboardDock.coveredTop)
        onInputFocused: (field, label) => keyboardDock.show(field, label)
        onInputBlurred: field => keyboardDock.clearTarget(field)
        onOpenChanged: {
            if (open) {
                notificationMenu.close()
                keyboardDock.close()
                keyboardDock.target = null
                keyboardDock.targetLabel = ""
                if (win.fileBrowser) {
                    win.fileBrowser.locationField.focus = false
                    win.fileBrowser.filterField.focus = false
                }
            } else {
                keyboardDock.clearTarget(networkMenu.passwordField)
                keyboardDock.clearTarget(networkMenu.pingField)
            }
        }
    }

    LcarsNotificationMenu {
        id: notificationMenu
        onArrived: soundBoard.notification()
        anchors.fill: parent
        z: 2100
        originY: helloBar.y + helloBar.height
        backendEnabled: win.desktopMode
        bannerAllowed: !powerMenu.visible && !networkMenu.open
    }

    LcarsPowerMenu {
        id: powerMenu
        anchors.fill: parent
        originY: helloBar.y + helloBar.height
    }

    LcarsKeyboardDock {
        id: keyboardDock
        onKeyActivated: key => soundBoard.key()
        objectName: "keyboardDock"
        anchors.fill: parent
        z: 3000
        contentLeft: appArea.x
        contentWidth: appArea.width
        frameColor: win.redAlertActive ? win.alertRed : win.lcarsColor
        minimumTop: LcarsUi.u(win.minimumKeyboardTop)
        externalTarget: win.appInputAvailable
        onExternalKey: (key, special) => {
            if (appKeyboard.running)
                appKeyboard.write(JSON.stringify({key: key, special: special}) + "\n")
        }
        onEnterPressed: {
            if (win.fileBrowser && target === win.fileBrowser.locationField) {
                win.fileBrowser.submitLocation()
                close()
            } else if (target === networkMenu.passwordField) {
                networkMenu.connectSelected()
                close()
            } else if (target === networkScreen.passwordField) {
                networkScreen.connectSelected()
                close()
            } else if (target === networkMenu.pingField) {
                networkMenu.startPing()
                close()
            } else if (target === networkScreen.pingField) {
                networkScreen.startPing()
                close()
            } else if (win.fileBrowser && target === win.fileBrowser.filterField) {
                win.fileBrowser.focusColumn(0)
                close()
            } else if (target === launchScreen.searchField) {
                close()
            } else if (target === launchScreen.terminalField) {
                launchScreen.submitTerminalInput()
                close()
            }
        }
    }

    Item {
        id: keyboardChevron
        objectName: "keyboardChevron"
        readonly property bool trayVisible:
            keyboardDock.coveredTop < bottomBand.y - LcarsUi.u(40)
        visible: keyboardDock.open || (!networkMenu.open && !notificationMenu.open && !powerMenu.visible)
        x: LcarsUi.u(win.dw / 2 - win.chevW / 2)
        y: Math.min(bottomBand.y + bottomBand.height - LcarsUi.u(win.bottomThick / 2),
            keyboardDock.coveredTop + LcarsUi.u(20)) - height / 2
        width: LcarsUi.u(win.chevW)
        height: LcarsUi.u(48)
        z: 4000

        Text {
            visible: !keyboardChevron.trayVisible
            anchors.centerIn: parent
            text: "\uf077"
            color: LcarsUi.ink
            font.family: "Font Awesome 7 Free Solid"
            font.pixelSize: Math.round(LcarsUi.u(21))
        }
        Column {
            visible: keyboardChevron.trayVisible
            anchors.centerIn: parent
            spacing: LcarsUi.u(4)
            Repeater {
                model: 3
                delegate: Rectangle {
                    width: LcarsUi.u(38)
                    height: LcarsUi.u(4)
                    radius: height / 2
                    color: LcarsUi.ink
                }
            }
        }
        MouseArea {
            anchors.fill: parent
            cursorShape: Qt.PointingHandCursor
            onPressed: mouse => keyboardDock.beginDrag(
                keyboardChevron.mapToItem(win, mouse.x, mouse.y).y)
            onPositionChanged: mouse => keyboardDock.updateDrag(
                keyboardChevron.mapToItem(win, mouse.x, mouse.y).y)
            onReleased: mouse => keyboardDock.endDrag(
                keyboardChevron.mapToItem(win, mouse.x, mouse.y).y)
            onCanceled: keyboardDock.cancelDrag()
        }
        Accessible.role: Accessible.Button
        Accessible.name: keyboardChevron.trayVisible
            ? "Keyboard drag handle; tap to close or drag to reposition"
            : "Keyboard handle; tap or swipe up to open"
    }


}

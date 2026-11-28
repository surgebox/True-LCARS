import QtQuick
import QtQuick.Controls.Basic
import Quickshell.Io
import "../theme"

Rectangle {
    id: root
    color: LcarsUi.black
    clip: true
    property var columns: []
    property var preview: ({})
    property bool previewLoading: false
    property bool showHidden: false
    property string homePath: ""
    property string selectedPath: ""
    property string serviceError: ""
    property string actionError: ""
    property string actionStatus: ""
    property var pendingMutation: null
    property var pendingTrash: null
    property int nextId: 0
    property int previewId: -1
    property var history: []
    property int historyIndex: -1
    property bool ready: false
    readonly property string currentPath: columns.length ? columns[columns.length - 1].path : ""
    readonly property bool inTrash: currentPath === "trash:///"
    readonly property bool canRename: ready && !inTrash && !pendingMutation && !!selectedPath && !!entryFor(selectedPath)
    readonly property bool canDelete: canRename
    readonly property bool canRestore: ready && inTrash && !pendingMutation && !!selectedPath && !!entryFor(selectedPath)
    readonly property bool canGoBack: ready && historyIndex > 0
    readonly property bool canGoForward: ready && historyIndex + 1 < history.length
    readonly property bool canGoUp: ready && currentPath !== "" && currentPath !== "/" && !inTrash
    readonly property real gap: LcarsUi.u(10)
    readonly property real previewWidth: Math.min(width * (columns.length < 2 ? 0.49 : 0.36),
        Math.max(LcarsUi.u(280), width - LcarsUi.u(330)))

    function send(op, path, page, extra) {
        const id = ++nextId
        service.write(JSON.stringify(Object.assign(
            {id: id, op: op, path: path, hidden: showHidden, page: page || 1}, extra || {})) + "\n")
        return id
    }
    function atOrInside(path, ancestor) {
        return path === ancestor || path.startsWith(ancestor + "/")
    }
    function replacedPath(path, oldPath, newPath) {
        return atOrInside(path, oldPath) ? newPath + path.slice(oldPath.length) : path
    }
    function entryFor(path) {
        for (const column of columns) {
            const entry = (column.entries || []).find(item => item.path === path)
            if (entry) return entry
        }
        return null
    }
    function beginRename(path) {
        if (!ready || inTrash || pendingMutation) return
        revealTimer.stop()
        const index = columns.findIndex(column => (column.entries || []).some(
            entry => entry.path === path))
        if (index < 0) return
        const copy = columns.slice()
        copy[index] = Object.assign({}, copy[index], {selected: path})
        columns = copy
        inspect(path)
        const column = columnRepeater.itemAt(index) as LcarsFileColumn
        if (!column) return
        columnScroll.contentX = Math.max(0, Math.min(
            columnScroll.contentWidth - columnScroll.width, column.x))
        column.editEntry(path)
    }
    function renameEntry(entry, name) {
        if (inTrash || pendingMutation || name === entry.name) return
        actionError = ""
        pendingMutation = {op: "rename", path: entry.path,
            id: send("rename", entry.path, 1, {name: name})}
    }
    function confirmTrash() {
        if (!canDelete || pendingMutation) return
        const entry = entryFor(selectedPath)
        if (entry) pendingTrash = {path: entry.path, name: entry.name,
            directory: entry.directory}
    }
    function trashConfirmed() {
        if (!pendingTrash || pendingMutation) return
        const item = pendingTrash
        pendingTrash = null
        actionError = ""
        pendingMutation = {op: "trash", path: item.path,
            id: send("trash", item.path)}
    }
    function openTrash() { navigate("trash:///") }
    function restoreSelected() {
        if (!canRestore || pendingMutation) return
        actionError = ""
        pendingMutation = {op: "restore", path: selectedPath,
            id: send("restore", selectedPath)}
    }
    function mutationResult(message) {
        const mutation = pendingMutation
        if (!mutation || message.id !== mutation.id) return
        pendingMutation = null
        if (message.error) {
            actionError = message.error
            return
        }
        actionError = ""
        fileChanged()
        if (mutation.op === "restore") {
            previewId = -1
            preview = ({})
            previewLoading = false
            selectedPath = ""
            actionStatus = "RESTORED TO " + (message.restoredPath || "ORIGINAL LOCATION")
        } else if (mutation.op === "rename") {
            const oldPath = mutation.path
            const newPath = message.newPath
            columns = columns.map(column => Object.assign({}, column, {
                path: replacedPath(column.path, oldPath, newPath),
                selected: replacedPath(column.selected || "", oldPath, newPath)}))
            history = history.map(path => replacedPath(path, oldPath, newPath))
            selectedPath = replacedPath(selectedPath, oldPath, newPath)
            actionStatus = "RENAMED TO " + newPath.split("/").pop()
        } else {
            const removed = mutation.path
            const parent = removed.substring(0, removed.lastIndexOf("/")) || "/"
            previewId = -1
            preview = ({})
            previewLoading = false
            selectedPath = ""
            history = history.filter(path => !atOrInside(path, removed))
            historyIndex = Math.min(historyIndex, history.length - 1)
            columns = columns.filter(column => !atOrInside(column.path, removed)).map(
                column => Object.assign({}, column, {selected: atOrInside(
                    column.selected || "", removed) ? "" : column.selected}))
            if (!columns.length) columns = [makeColumn(parent)]
            record(currentPath)
            actionStatus = "MOVED TO TRASH"
        }
        statusTimer.restart()
        refresh()
    }
    function record(path) {
        if (historyIndex >= 0 && history[historyIndex] === path) return
        const copy = history.slice(0, historyIndex + 1)
        copy.push(path)
        history = copy
        historyIndex = copy.length - 1
    }
    function makeColumn(path) {
        return {path: path, name: path === "trash:///" ? "TRASH" : (path.split("/").pop() || "/"),
                entries: [], selected: "", loading: true,
                request: send("list", path)}
    }
    function navigate(path, remember) {
        if (!ready) return
        previewId = -1
        preview = ({})
        previewLoading = false
        selectedPath = ""
        nameFilter.text = ""
        columns = [makeColumn(path)]
        if (remember !== false) record(path)
        columnScroll.contentX = 0
    }
    function focusLocation() {
        directoryPath.text = currentPath
        directoryPath.forceActiveFocus()
        directoryPath.selectAll()
    }
    function submitLocation() {
        const path = directoryPath.text.trim()
        if (!path) return
        navigate(path)
        focusColumn(0)
    }
    onCurrentPathChanged: {
        if (!directoryPath.activeFocus) directoryPath.text = currentPath
    }
    function up() {
        if (!currentPath || currentPath === "/" || inTrash) return
        const path = currentPath.substring(0, currentPath.lastIndexOf("/")) || "/"
        if (columns.length > 1) {
            columns = columns.slice(0, -1)
            previewId = -1; preview = ({}); previewLoading = false; selectedPath = ""
            record(path)
        } else navigate(path)
    }
    function goBack() {
        if (!canGoBack) return
        historyIndex--
        navigate(history[historyIndex], false)
    }
    function goForward() {
        if (!canGoForward) return
        historyIndex++
        navigate(history[historyIndex], false)
    }
    function toggleHidden() {
        showHidden = !showHidden
        refresh()
    }
    function inspect(path, page) {
        selectedPath = path
        previewLoading = true
        if (!page) preview = ({name: path.split("/").pop()})
        previewId = send("preview", path, page)
    }
    function choose(column, entry) {
        const copy = columns.slice(0, column + 1)
        copy[column] = Object.assign({}, copy[column], {selected: entry.path})
        if (entry.directory) {
            copy.push(makeColumn(entry.path))
            record(entry.path)
        }
        columns = copy
        inspect(entry.path)
        revealTimer.restart()
    }
    function revealLast() {
        columnScroll.contentX = Math.max(0, columnScroll.contentWidth - columnScroll.width)
    }
    function focusColumn(index) {
        const column = columnRepeater.itemAt(Math.max(0, Math.min(columns.length - 1, index))) as LcarsFileColumn
        if (column) column.focusList()
    }
    function openFile(entry) {
        if (inTrash) return
        // Build a file URL without treating filename characters as URI syntax.
        openFileUrl("file://" + entry.path.split("/").map(encodeURIComponent).join("/"))
    }
    function openFileUrl(url) {
        Qt.openUrlExternally(url)
        openedExternally()
    }
    function refresh() {
        const copy = columns.map(c => Object.assign({}, c, {loading: true, error: "", request: send("list", c.path)}))
        columns = copy
        if (selectedPath) inspect(selectedPath)
    }
    function receive(message) {
        if (!homePath && message.home) homePath = message.home
        if (message.op === "list") {
            const index = columns.findIndex(c => c.request === message.id)
            if (index < 0) return
            const copy = columns.slice()
            copy[index] = Object.assign({}, copy[index], message, {loading: false,
                name: message.path === "trash:///" ? "TRASH" : (message.path.split("/").pop() || "/")})
            columns = copy
            revealTimer.restart()
        } else if (message.op === "rename" || message.op === "trash" || message.op === "restore") {
            mutationResult(message)
        } else if (message.id === previewId) {
            preview = message
            previewLoading = false
        }
    }

    Process {
        id: service
        command: ["python3", "-u", decodeURIComponent(Qt.resolvedUrl("../scripts/files.py").toString().replace(/^file:\/\//, ""))]
        stdinEnabled: true
        running: true
        onStarted: { root.ready = true; root.serviceError = ""; root.navigate(root.currentPath || "") }
        onExited: {
            root.ready = false
            root.previewLoading = false
            root.serviceError = "File service stopped. Select RECONNECT to retry."
        }
        stdout: SplitParser {
            onRead: data => {
                try { root.receive(JSON.parse(data)) }
                catch (error) { root.serviceError = "Could not read a file-service response: " + error }
            }
        }
    }

    signal inputFocused(var field, string label)
    signal inputBlurred(var field)
    signal openedExternally()
    signal fileChanged()
    readonly property var filterField: nameFilter
    readonly property var locationField: directoryPath
    Shortcut { sequence: "Ctrl+L"; enabled: root.visible; onActivated: root.focusLocation() }
    Shortcut { sequence: "Alt+Up"; enabled: root.visible; onActivated: root.up() }
    Shortcut { sequence: "Alt+Left"; enabled: root.visible && root.canGoBack; onActivated: root.goBack() }
    Shortcut { sequence: "Alt+Right"; enabled: root.visible && root.canGoForward; onActivated: root.goForward() }
    Shortcut { sequence: "Ctrl+H"; enabled: root.visible; onActivated: root.toggleHidden() }
    Shortcut { sequence: "F5"; enabled: root.visible; onActivated: root.refresh() }
    Shortcut { sequence: "F2"; enabled: root.visible && root.canRename; onActivated: root.beginRename(root.selectedPath) }
    Shortcut { sequence: "Delete"; enabled: root.visible && root.canDelete; onActivated: root.confirmTrash() }

    Timer { id: revealTimer; interval: 310; onTriggered: root.revealLast() }
    Timer { id: statusTimer; interval: 4500; onTriggered: root.actionStatus = "" }

    Rectangle {
        id: toolbar
        anchors { top: parent.top; left: parent.left; right: parent.right }
        readonly property bool compact: width < LcarsUi.u(1100)
        readonly property real searchStart: width - Math.max(LcarsUi.u(355), Math.min(width * 0.25, LcarsUi.u(520)))
        height: compact ? LcarsUi.u(122) : LcarsUi.u(66)
        color: "#131016"
        border.color: "#513627"
        border.width: 1

        Rectangle { width: LcarsUi.u(10); height: parent.height; color: LcarsUi.rust }
        LcarsLabel {
            id: pathLabel
            x: LcarsUi.u(24); y: 0; width: LcarsUi.u(112); height: LcarsUi.u(66)
            text: "PATH /"; color: LcarsUi.honey; size: 28
        }
        TextField {
            id: directoryPath
            objectName: "directoryPath"
            x: pathLabel.x + pathLabel.width
            y: LcarsUi.u(7)
            width: Math.max(0, (toolbar.compact ? toolbar.width - LcarsUi.u(12)
                : toolbar.searchStart - LcarsUi.u(16)) - x)
            height: LcarsUi.u(52)
            enabled: root.ready
            text: root.currentPath
            placeholderText: "DIRECTORY PATH"
            color: LcarsUi.honey
            placeholderTextColor: LcarsUi.mauve
            selectionColor: LcarsUi.violet
            selectedTextColor: LcarsUi.black
            font.family: LcarsUi.font
            font.pixelSize: LcarsUi.u(29)
            font.weight: Font.Bold
            leftPadding: LcarsUi.u(15)
            selectByMouse: true
            onAccepted: root.submitLocation()
            onActiveFocusChanged: {
                if (activeFocus) root.inputFocused(directoryPath, "DIRECTORY PATH")
                else root.inputBlurred(directoryPath)
            }
            background: Rectangle {
                color: "#1b1620"
                border.color: directoryPath.activeFocus ? LcarsUi.gold : LcarsUi.peach
                border.width: 2
                radius: LcarsUi.u(8)
            }
        }
        LcarsLabel {
            id: searchLabel
            x: toolbar.compact ? LcarsUi.u(24) : toolbar.searchStart
            y: toolbar.compact ? LcarsUi.u(56) : 0
            width: LcarsUi.u(104); height: LcarsUi.u(66)
            text: "SEARCH /"; color: LcarsUi.peach; size: 22
        }
        TextField {
            id: nameFilter
            x: searchLabel.x + searchLabel.width
            y: toolbar.compact ? LcarsUi.u(63) : LcarsUi.u(7)
            width: Math.max(0, toolbar.width - x - LcarsUi.u(78))
            height: LcarsUi.u(52)
            placeholderText: "SEARCH FILES / FOLDERS"
            color: LcarsUi.ice
            placeholderTextColor: LcarsUi.mauve
            font.family: LcarsUi.font
            font.pixelSize: LcarsUi.u(21)
            leftPadding: LcarsUi.u(15)
            onActiveFocusChanged: {
                if (activeFocus) root.inputFocused(nameFilter, "FILE SEARCH")
                else root.inputBlurred(nameFilter)
            }
            background: Rectangle {
                color: "#1b1620"
                border.color: nameFilter.activeFocus ? LcarsUi.violet : "#5d465c"
                border.width: nameFilter.activeFocus ? 2 : 1
                radius: LcarsUi.u(8)
            }
        }
        LcarsFileAction {
            id: clearFilter
            x: nameFilter.x + nameFilter.width + LcarsUi.u(8)
            y: nameFilter.y
            width: LcarsUi.u(58); height: LcarsUi.u(52)
            text: "×"; visible: nameFilter.text.length > 0
            onClicked: nameFilter.clear()
            Accessible.role: Accessible.Button
            Accessible.name: "Clear file search"
        }
    }
    Flickable {
        id: columnScroll
        anchors { top: toolbar.bottom; left: parent.left; right: previewPane.left; bottom: footer.top; topMargin: root.gap; rightMargin: root.gap; bottomMargin: root.gap }
        clip: true
        contentWidth: columnRow.width
        contentHeight: height
        boundsBehavior: Flickable.StopAtBounds
        ScrollBar.horizontal: ScrollBar { policy: ScrollBar.AsNeeded }
        Row {
            id: columnRow
            height: columnScroll.height - LcarsUi.u(12)
            spacing: root.gap
            Repeater {
                id: columnRepeater
                model: root.columns.length
                delegate: LcarsFileColumn {
                    width: Math.max(LcarsUi.u(300), (columnScroll.width
                        - root.gap * (Math.min(3, root.columns.length) - 1))
                        / Math.min(3, Math.max(1, root.columns.length)))
                    Behavior on width { NumberAnimation { duration: 270; easing.type: Easing.InOutQuad } }
                    height: columnRow.height
                    directory: root.columns[index]
                    columnIndex: index
                    filter: nameFilter.text
                    onChosen: entry => root.choose(index, entry)
                    onOpenFile: entry => root.openFile(entry)
                    onEditRequested: entry => root.beginRename(entry.path)
                    onRenameRequested: (entry, name) => root.renameEntry(entry, name)
                    onInputFocused: (field, label) => root.inputFocused(field, label)
                    onInputBlurred: field => root.inputBlurred(field)
                    onMoveFocus: direction => root.focusColumn(index + direction)
                }
            }
        }
    }
    LcarsFilePreview {
        id: previewPane
        anchors { top: columnScroll.top; bottom: columnScroll.bottom; right: parent.right }
        width: root.previewWidth
        Behavior on width { NumberAnimation { duration: 270; easing.type: Easing.InOutQuad } }
        file: root.preview
        loading: root.previewLoading
        trashView: root.inTrash
        browserVisible: root.visible
        onPageRequested: page => root.inspect(root.selectedPath, page)
        onOpenRequested: root.openFileUrl(root.preview.url)
        onRestoreRequested: root.restoreSelected()
    }
    Rectangle {
        id: footer
        anchors { left: parent.left; right: parent.right; bottom: parent.bottom }
        height: LcarsUi.u(root.serviceError || root.actionError ? 56 : 42)
        color: "#17121a"
        Rectangle { width: parent.width; height: LcarsUi.u(3); color: LcarsUi.rust }
        LcarsFileAction {
            x: LcarsUi.u(10); anchors.verticalCenter: parent.verticalCenter
            height: LcarsUi.u(48)
            text: "RECONNECT"; visible: !!root.serviceError
            onClicked: service.running = true
        }
        LcarsLabel {
            x: root.serviceError ? LcarsUi.u(160) : LcarsUi.u(16)
            anchors.verticalCenter: parent.verticalCenter
            width: parent.width - x - LcarsUi.u(16)
            text: root.serviceError || root.actionError || root.actionStatus
                || (root.inTrash ? "TRASH   /   SELECT AN ITEM TO RESTORE"
                    : root.columns.length + " COLUMNS   /   TAP A FOLDER TO EXPAND   /   TAP A FILE TO PREVIEW   /   HOLD TO RENAME")
            color: root.serviceError || root.actionError ? LcarsUi.salmon : LcarsUi.mauve
            size: 18; fit: true
        }
    }
    Rectangle {
        id: trashOverlay
        anchors.fill: parent
        z: 100
        visible: !!root.pendingTrash
        color: Qt.rgba(0, 0, 0, 0.78)
        MouseArea { anchors.fill: parent }
        Rectangle {
            anchors.centerIn: parent
            width: Math.min(parent.width - LcarsUi.u(36), LcarsUi.u(660))
            height: LcarsUi.u(255)
            color: LcarsUi.black
            border.color: LcarsUi.salmon
            border.width: Math.max(2, LcarsUi.u(3))
            radius: LcarsUi.u(18)
            LcarsLabel {
                x: LcarsUi.u(23); y: LcarsUi.u(15)
                width: parent.width - LcarsUi.u(46); height: LcarsUi.u(42)
                text: "MOVE TO TRASH?"
                color: LcarsUi.salmon; size: 32
            }
            Text {
                x: LcarsUi.u(23); y: LcarsUi.u(67)
                width: parent.width - LcarsUi.u(46); height: LcarsUi.u(42)
                text: root.pendingTrash ? root.pendingTrash.name : ""
                color: LcarsUi.honey
                font.family: "sans-serif"
                font.pixelSize: LcarsUi.u(25)
                elide: Text.ElideMiddle
                verticalAlignment: Text.AlignVCenter
            }
            LcarsLabel {
                x: LcarsUi.u(23); y: LcarsUi.u(119)
                width: parent.width - LcarsUi.u(46); height: LcarsUi.u(36)
                text: "YOU CAN RESTORE IT FROM TRASH"
                color: LcarsUi.mauve; size: 20
            }
            Row {
                anchors.right: parent.right
                anchors.rightMargin: LcarsUi.u(22)
                y: parent.height - LcarsUi.u(68)
                spacing: LcarsUi.u(11)
                LcarsFileAction {
                    width: LcarsUi.u(124); height: LcarsUi.u(48)
                    text: "CANCEL"
                    onClicked: root.pendingTrash = null
                }
                LcarsFileAction {
                    width: LcarsUi.u(184); height: LcarsUi.u(48)
                    text: "MOVE TO TRASH"
                    onClicked: root.trashConfirmed()
                }
            }
        }
    }
}

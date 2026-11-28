import QtQuick
import QtQuick.Controls.Basic
import "../theme"

Rectangle {
    id: root
    property var directory: ({entries: []})
    property string filter: ""
    property int columnIndex: 0
    readonly property var headerPalette: [LcarsUi.amber, LcarsUi.peach, LcarsUi.mauve,
        LcarsUi.sky, LcarsUi.gold, LcarsUi.lilac, LcarsUi.rust]
    readonly property color headerColor: headerPalette[columnIndex % headerPalette.length]
    readonly property var sourceEntries: directory.entries || []
    readonly property var entries: sourceEntries.filter(e => e.name.toLowerCase().indexOf(filter.toLowerCase()) >= 0)
    function entryType(entry) {
        if (entry.directory || entry.trashedDirectory)
            return {glyph: "\uf07b", label: "FOLDER", color: root.headerColor}
        if (entry.symlink)
            return {glyph: "\uf0c1", label: "LINK", color: LcarsUi.lilac}
        const name = (entry.name || "").toLowerCase()
        const dot = name.lastIndexOf(".")
        const ext = dot > 0 ? name.slice(dot + 1) : ""
        if (["mp4", "mkv", "mov", "webm", "avi", "m4v"].includes(ext))
            return {glyph: "\uf1c8", label: "VIDEO / " + ext.toUpperCase(), color: LcarsUi.peach}
        if (["txt", "log", "md", "rst", "nfo"].includes(ext))
            return {glyph: "\uf15c", label: "TEXT / " + ext.toUpperCase(), color: LcarsUi.ice}
        if (["png", "jpg", "jpeg", "gif", "webp", "svg", "bmp", "heic", "avif"].includes(ext))
            return {glyph: "\uf1c5", label: "IMAGE / " + ext.toUpperCase(), color: LcarsUi.sky}
        if (["mp3", "flac", "wav", "ogg", "m4a", "opus", "aac"].includes(ext))
            return {glyph: "\uf1c7", label: "AUDIO / " + ext.toUpperCase(), color: LcarsUi.mauve}
        if (ext === "pdf")
            return {glyph: "\uf1c1", label: "PDF DOCUMENT", color: LcarsUi.salmon}
        if (["py", "js", "ts", "qml", "html", "css", "json", "xml", "sh", "rs", "go",
             "c", "cpp", "h", "java", "toml", "yaml", "yml", "sql"].includes(ext))
            return {glyph: "\uf1c9", label: "CODE / " + ext.toUpperCase(), color: LcarsUi.green}
        if (["zip", "tar", "gz", "xz", "7z", "rar", "zst", "bz2"].includes(ext))
            return {glyph: "\uf1c6", label: "ARCHIVE / " + ext.toUpperCase(), color: LcarsUi.gold}
        if (["doc", "docx", "odt"].includes(ext))
            return {glyph: "\uf1c2", label: "DOCUMENT / " + ext.toUpperCase(), color: LcarsUi.sky}
        if (["xls", "xlsx", "ods", "csv", "tsv"].includes(ext))
            return {glyph: "\uf1c3", label: "SHEET / " + ext.toUpperCase(), color: LcarsUi.green}
        if (["ppt", "pptx", "odp"].includes(ext))
            return {glyph: "\uf1c4", label: "SLIDES / " + ext.toUpperCase(), color: LcarsUi.orange}
        if (["rpm", "flatpakref", "appimage", "desktop"].includes(ext))
            return {glyph: "\uf1b2", label: "APPLICATION / " + ext.toUpperCase(), color: LcarsUi.violet}
        return {glyph: "\uf15b", label: ext ? "FILE / " + ext.toUpperCase() : "FILE", color: LcarsUi.lilac}
    }
    signal chosen(var entry)
    signal openFile(var entry)
    signal editRequested(var entry)
    signal renameRequested(var entry, string name)
    signal inputFocused(var field, string label)
    signal inputBlurred(var field)
    signal moveFocus(int direction)
    color: LcarsUi.black

    function focusList() { list.forceActiveFocus() }
    function editEntry(path) {
        const index = entries.findIndex(entry => entry.path === path)
        if (index < 0) return
        editingPath = path
        list.positionViewAtIndex(index, ListView.Contain)
        Qt.callLater(() => {
            const row = list.itemAtIndex(index)
            if (row) row.focusRename()
        })
    }
    property string editingPath: ""
    onFilterChanged: list.contentY = 0

    LcarsFileFrame {
        id: frame
        anchors.fill: parent
        title: (root.columnIndex + 1).toString().padStart(2, "0")
            + "  /  " + (root.directory.name || "HOME")
        accent: root.headerColor
    }
    ListView {
        id: list
        objectName: "fileEntryList"
        anchors {
            top: parent.top; topMargin: frame.headerHeight + LcarsUi.u(14)
            bottom: foot.top; bottomMargin: LcarsUi.u(8)
            left: parent.left; leftMargin: LcarsUi.u(14)
            right: parent.right; rightMargin: LcarsUi.u(14)
        }
        clip: true
        model: root.entries
        spacing: LcarsUi.u(7)
        currentIndex: -1
        onModelChanged: currentIndex = -1
        boundsBehavior: Flickable.StopAtBounds
        ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }
        Keys.onRightPressed: {
            if (currentIndex >= 0 && root.entries[currentIndex].directory)
                root.chosen(root.entries[currentIndex])
            root.moveFocus(1)
        }
        Keys.onLeftPressed: root.moveFocus(-1)
        Keys.onReturnPressed: {
            if (currentIndex >= 0) {
                const entry = root.entries[currentIndex]
                if (entry.directory) { root.chosen(entry); root.moveFocus(1) }
                else root.openFile(entry)
            }
        }
        Keys.onUpPressed: {
            currentIndex = Math.max(0, currentIndex - 1)
            if (root.entries.length) root.chosen(root.entries[currentIndex])
        }
        Keys.onDownPressed: {
            currentIndex = Math.min(count - 1, currentIndex + 1)
            if (currentIndex >= 0) root.chosen(root.entries[currentIndex])
        }
        delegate: Rectangle {
            id: entryRow
            required property var modelData
            required property int index
            readonly property var typeInfo: root.entryType(modelData)
            readonly property bool selectedEntry: modelData.path === root.directory.selected
            readonly property bool editing: root.editingPath === modelData.path
            function focusRename() {
                renameField.text = modelData.name
                renameField.forceActiveFocus()
                renameField.selectAll()
            }
            width: list.width - LcarsUi.u(3)
            height: LcarsUi.u(68)
            radius: LcarsUi.u(10)
            color: selectedEntry ? "#2b2432" : (hover.containsMouse ? "#1b1822" : "#15121b")
            border.color: selectedEntry ? root.headerColor : "#392e3e"
            border.width: selectedEntry ? 2 : 1
            Rectangle {
                x: 0; y: 0; width: LcarsUi.u(9); height: parent.height
                radius: LcarsUi.u(5)
                color: entryRow.typeInfo.color
            }
            Rectangle {
                x: LcarsUi.u(16); y: LcarsUi.u(11)
                width: LcarsUi.u(44); height: LcarsUi.u(46)
                radius: LcarsUi.u(8)
                color: "#211c29"
                border.color: entryRow.typeInfo.color
                border.width: 1
                Text {
                    anchors.centerIn: parent
                    text: entryRow.typeInfo.glyph
                    font.family: "Font Awesome 7 Free Solid"
                    font.pixelSize: LcarsUi.u(27)
                    color: entryRow.typeInfo.color
                }
            }
            Text {
                x: LcarsUi.u(70); y: LcarsUi.u(7)
                width: parent.width - LcarsUi.u(118); height: LcarsUi.u(32)
                visible: !entryRow.editing
                text: entryRow.modelData.name
                font.family: "sans-serif"; font.pixelSize: LcarsUi.u(21)
                color: LcarsUi.ice; elide: Text.ElideMiddle
                verticalAlignment: Text.AlignVCenter
            }
            TextField {
                id: renameField
                x: LcarsUi.u(68); y: LcarsUi.u(5)
                width: parent.width - LcarsUi.u(108); height: LcarsUi.u(37)
                visible: entryRow.editing
                z: 2
                color: LcarsUi.ice
                selectionColor: root.headerColor
                selectedTextColor: LcarsUi.black
                font.family: "sans-serif"
                font.pixelSize: LcarsUi.u(21)
                leftPadding: LcarsUi.u(8)
                selectByMouse: true
                property bool wasFocused: false
                property bool finishing: false
                function finish(commit) {
                    if (finishing || !entryRow.editing) return
                    finishing = true
                    const name = text
                    root.editingPath = ""
                    if (commit && name !== entryRow.modelData.name)
                        root.renameRequested(entryRow.modelData, name)
                    finishing = false
                }
                onAccepted: finish(true)
                Keys.onEscapePressed: finish(false)
                onActiveFocusChanged: {
                    if (activeFocus) {
                        wasFocused = true
                        root.inputFocused(renameField, "RENAME FILE OR FOLDER")
                    } else {
                        root.inputBlurred(renameField)
                        if (wasFocused && entryRow.editing) finish(true)
                        wasFocused = false
                    }
                }
                background: Rectangle {
                    color: "#201a28"
                    border.color: root.headerColor
                    border.width: 2
                    radius: LcarsUi.u(5)
                }
            }
            LcarsLabel {
                x: LcarsUi.u(71); y: LcarsUi.u(39)
                width: parent.width - LcarsUi.u(119); height: LcarsUi.u(20)
                text: entryRow.typeInfo.label
                size: 15; color: entryRow.typeInfo.color
            }
            LcarsLabel {
                anchors.right: parent.right; anchors.rightMargin: LcarsUi.u(14)
                anchors.verticalCenter: parent.verticalCenter
                text: entryRow.modelData.directory ? "›" : "↗"
                color: root.headerColor; size: 32
            }
            MouseArea {
                id: hover
                anchors.fill: parent
                enabled: !entryRow.editing
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                property bool held: false
                onPressed: held = false
                onPressAndHold: {
                    held = true
                    list.currentIndex = index
                    if (root.directory.path === "trash:///") root.chosen(entryRow.modelData)
                    else root.editRequested(entryRow.modelData)
                }
                onClicked: {
                    if (held) return
                    list.currentIndex = index
                    list.forceActiveFocus()
                    root.chosen(entryRow.modelData)
                }
                onDoubleClicked: { if (!entryRow.modelData.directory) root.openFile(entryRow.modelData) }
            }
            Accessible.role: Accessible.Button
            Accessible.name: entryRow.modelData.name + (entryRow.modelData.directory ? ", directory" : ", file")
        }
        LcarsLabel {
            anchors.centerIn: parent
            width: parent.width - LcarsUi.u(24)
            text: root.directory.loading ? "READING DIRECTORY…"
                : (root.directory.error || (root.filter ? "NO MATCHING NAMES" : "EMPTY DIRECTORY"))
            visible: list.count === 0
            wrapMode: Text.Wrap
            horizontalAlignment: Text.AlignHCenter
            color: root.directory.error ? LcarsUi.salmon : LcarsUi.mauve
            size: 21
        }
    }
    LcarsLabel {
        id: foot
        anchors { bottom: parent.bottom; left: parent.left; right: parent.right; margins: LcarsUi.u(14) }
        height: LcarsUi.u(30)
        text: root.directory.truncated ? "FIRST 10,000 ITEMS / REFINE LOCATION" : list.count + " ITEMS"
        color: LcarsUi.mauve; size: 18
    }
}

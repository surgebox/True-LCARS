import QtQuick
import Quickshell
import Quickshell.Hyprland
import Quickshell.Wayland

// Full-screen desktop chrome. APP is a transparent input hole over normal
// Hyprland windows; the controller keeps those windows inside the hole.
ShellRoot {
    // Reloading the full-screen layer surface can invalidate app input and
    // crash Wayland Chrome. Keep the login session stable while editing files;
    // run.sh's separate windowed preview still hot-reloads for development.
    Component.onCompleted: Quickshell.watchFiles = false

    IntroScreen { }

    // Keep the wallpaper beneath normal app windows and the LCARS chrome.
    PanelWindow {
        anchors { top: true; right: true; bottom: true; left: true }
        WlrLayershell.layer: WlrLayer.Background
        exclusiveZone: 0
        color: "black"

        Item {
            anchors.fill: parent
            clip: true
            Image {
                readonly property real coverScale: sourceSize.width > 0 && sourceSize.height > 0
                    ? Math.max(parent.width / sourceSize.width, parent.height / sourceSize.height) : 1
                width: sourceSize.width * coverScale
                height: sourceSize.height * coverScale
                x: content.appAreaX + content.appAreaWidth / 2 - width / 2
                y: content.appAreaY + content.appAreaHeight / 2 - height / 2
                source: Qt.resolvedUrl("assets/lcars-wallpaper.png")
                fillMode: Image.Stretch
            }
        }
    }

    PanelWindow {
        id: panel
        anchors { top: true; right: true; bottom: true; left: true }
        color: "transparent"
        aboveWindows: true
        WlrLayershell.keyboardFocus: content.powerMenuOpen ? WlrKeyboardFocus.Exclusive
            : content.internalPage || content.networkMenuOpen
                ? WlrKeyboardFocus.OnDemand : WlrKeyboardFocus.None
        exclusiveZone: 0
        surfaceFormat.opaque: false
        mask: Region {
            width: panel.width
            height: panel.height
            Region {
                x: content.appAreaX
                y: content.appAreaY
                width: content.authenticationOpen || !(content.captureAppArea || content.arrangeMode)
                    ? content.appAreaWidth : 0
                height: content.authenticationOpen || !(content.captureAppArea || content.arrangeMode)
                    ? content.appAreaHeight : 0
                intersection: Intersection.Subtract
            }
        }

        ShellContent {
            id: content
            desktopMode: true
            monitorName: panel.screen ? panel.screen.name : ""
            hyprMonitor: panel.screen ? Hyprland.monitorFor(panel.screen) : null
            activeWindow: ToplevelManager.activeToplevel
        }
    }
}

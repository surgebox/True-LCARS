import QtQuick
import QtMultimedia

// The desktop owns one sound board so cooldowns apply across every screen.
Item {
    id: root
    property bool active: false
    property int lastKeyIndex: -1
    property double lastNotificationAt: 0
    property double lastTransferAt: 0
    property double lastSearchAt: 0

    function restart(player) {
        if (!active) return
        player.stop()
        player.play()
    }
    function key() {
        if (!active) return
        // Choose uniformly among the other three sounds; never repeat one.
        let index = Math.floor(Math.random() * (lastKeyIndex < 0 ? 4 : 3))
        if (lastKeyIndex >= 0 && index >= lastKeyIndex) index++
        lastKeyIndex = index
        ;[key1, key2, key3, key5][index].play()
    }
    function alert() {
        if (!active) return
        if (redAlert.playing) { alertLimit.restart(); return }
        redAlert.loops = MediaPlayer.Infinite
        redAlert.play()
        alertLimit.restart()
    }
    function windowSpawn() { restart(windowSound) }
    function charge() { restart(chargingSound) }
    function transfer() {
        const now = Date.now()
        if (now - lastTransferAt < 2500) return
        lastTransferAt = now
        restart(transferSound)
    }
    function notification() {
        const now = Date.now()
        if (now - lastNotificationAt < 60000) return
        lastNotificationAt = now
        restart(notificationSound)
    }
    function installingStarted() {
        const now = Date.now()
        if (now - lastSearchAt < 2500) return
        lastSearchAt = now
        restart(searchSound)
    }
    function ping() { restart(pingSound) }

    SoundEffect { id: key1; source: root.active ? Qt.resolvedUrl("../assets/sounds/keyok1.wav") : ""; volume: 0.35 }
    SoundEffect { id: key2; source: root.active ? Qt.resolvedUrl("../assets/sounds/keyok2.wav") : ""; volume: 0.35 }
    SoundEffect { id: key3; source: root.active ? Qt.resolvedUrl("../assets/sounds/keyok3.wav") : ""; volume: 0.35 }
    SoundEffect { id: key5; source: root.active ? Qt.resolvedUrl("../assets/sounds/keyok5.wav") : ""; volume: 0.35 }

    MediaPlayer {
        id: redAlert
        source: root.active ? Qt.resolvedUrl("../assets/sounds/red_alert.mp3") : ""
        audioOutput: AudioOutput { volume: 0.45 }
        onErrorOccurred: (error, message) => console.warn("LCARS red alert sound:", message)
    }
    Timer { id: alertLimit; interval: 20000; onTriggered: redAlert.stop() }
    MediaPlayer {
        id: windowSound
        source: root.active ? Qt.resolvedUrl("../assets/sounds/windowspawn.mp3") : ""
        audioOutput: AudioOutput { volume: 0.38 }
        onErrorOccurred: (error, message) => console.warn("LCARS window sound:", message)
    }
    MediaPlayer {
        id: chargingSound
        source: root.active ? Qt.resolvedUrl("../assets/sounds/charging_battery.mp3") : ""
        audioOutput: AudioOutput { volume: 0.45 }
        onErrorOccurred: (error, message) => console.warn("LCARS charging sound:", message)
    }
    MediaPlayer {
        id: transferSound
        source: root.active ? Qt.resolvedUrl("../assets/sounds/startrek_transfer.mp3") : ""
        audioOutput: AudioOutput { volume: 0.42 }
        onErrorOccurred: (error, message) => console.warn("LCARS transfer sound:", message)
    }
    MediaPlayer {
        id: notificationSound
        source: root.active ? Qt.resolvedUrl("../assets/sounds/star_trek_notification.mp3") : ""
        audioOutput: AudioOutput { volume: 0.42 }
        onErrorOccurred: (error, message) => console.warn("LCARS notification sound:", message)
    }
    MediaPlayer {
        id: searchSound
        source: root.active ? Qt.resolvedUrl("../assets/sounds/installing_started.mp3") : ""
        audioOutput: AudioOutput { volume: 0.38 }
        onErrorOccurred: (error, message) => console.warn("LCARS search sound:", message)
    }
    MediaPlayer {
        id: pingSound
        source: root.active ? Qt.resolvedUrl("../assets/sounds/startrek_cool_sound.mp3") : ""
        audioOutput: AudioOutput { volume: 0.38 }
        onErrorOccurred: (error, message) => console.warn("LCARS ping sound:", message)
    }
}

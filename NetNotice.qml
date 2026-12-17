import QtQuick
import Quickshell
import Quickshell.Wayland
import qs.Commons as Commons

// Oma_HUD connectivity notice: a compact top-center toast shown when the device
// goes offline or comes back online. Uses the same uppercase system font and
// digital typewriter / hacker scramble effect as the opening greeting. No
// input mask, so clicks pass through to the desktop.
PanelWindow {
  id: win

  property string mode: "offline"        // "offline" | "online"
  property int updateCount: -1           // -1 = not checked yet
  property bool updatesBusy: false
  property color accentColor: "#E62E35"
  property color textColor: "#FFFFFF"
  property bool reduceMotion: false
  signal finished()

  property double updateShownAtMs: 0

  readonly property bool onlineMode: win.mode === "online"
  property real cardOpacity: 0
  property real cardLift: 12
  property real lineGrow: 0
  property bool closing: false

  property double startedAtMs: 0
  property int elapsedMs: 0
  property int scrambleTick: 0

  anchors {
    top: true
    bottom: true
    left: true
    right: true
  }
  color: "transparent"
  exclusionMode: ExclusionMode.Ignore
  mask: Region {}
  WlrLayershell.layer: WlrLayer.Overlay
  WlrLayershell.keyboardFocus: WlrKeyboardFocus.None
  WlrLayershell.namespace: "oma-hud-notice"

  readonly property string accentCss: win.colorCss(win.accentColor)
  readonly property string sysFont: Commons.Style.font.family

  function colorCss(c) {
    function byte(v) {
      var s = Math.max(0, Math.min(255, Math.round(Number(v) * 255))).toString(16)
      return s.length < 2 ? "0" + s : s
    }
    return "#" + byte(c.r) + byte(c.g) + byte(c.b)
  }

  function escHtml(s) {
    return String(s || "")
      .replace(/&/g, "&amp;")
      .replace(/</g, "&lt;")
      .replace(/>/g, "&gt;")
      .replace(/"/g, "&quot;")
  }

  readonly property string eyebrowText: win.onlineMode ? "NETWORK // ONLINE" : "NETWORK // OFFLINE"
  readonly property string titleText: win.onlineMode ? "CONNECTION RESTORED" : "CONNECTION LOST"
  readonly property string sublineText: win.onlineMode
    ? "BACK ONLINE — FULL EFFECTS ACTIVE."
    : "NO INTERNET — SOME SYSTEM FUNCTIONS ARE OFFLINE."

  readonly property bool showUpdates: win.onlineMode && (win.updatesBusy || win.updateCount >= 0)
  readonly property string updateText: win.updatesBusy
    ? "CHECKING SYSTEM UPDATES..."
    : (win.updateCount === 1
        ? "1 SYSTEM UPDATE AVAILABLE"
        : (win.updateCount > 0
            ? win.updateCount + " SYSTEM UPDATES AVAILABLE"
            : "SYSTEM IS UP TO DATE"))

  readonly property int ebStart: 60
  readonly property int ebSpeed: 18
  readonly property int titleStart: 190
  readonly property int titleSpeed: 26
  readonly property int titleEnd: win.titleStart + win.titleText.length * win.titleSpeed
  readonly property int subStart: win.titleEnd + 100
  readonly property int subSpeed: 11
  readonly property int decodeEndMs: Math.max(
    win.ebStart + win.eyebrowText.length * win.ebSpeed,
    win.subStart + win.sublineText.length * win.subSpeed
  )

  function randChar() {
    var chars = "ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789#$%&@!?<>/\\=+*"
    return chars.charAt(Math.floor(Math.random() * chars.length))
  }

  function charHtml(ch, idx, scrambled, accentAll) {
    if (ch === " ") return " "
    var esc = win.escHtml(ch)
    if (accentAll || scrambled) {
      return "<font color=\"" + win.accentCss + "\">" + esc + "</font>"
    }
    return esc
  }

  function richLine(raw, elapsed, start, speed, tailChars, accentAll) {
    var tick = win.scrambleTick // dependency so every tick re-randomizes
    if (elapsed < start) return ""
    var n = raw.length
    var locked = Math.floor((elapsed - start) / speed)
    var out = ""
    if (locked >= n) {
      for (var i = 0; i < n; i++) {
        out += win.charHtml(raw.charAt(i), i, false, accentAll)
      }
      return out
    }
    var visible = Math.min(n, locked + tailChars)
    for (var j = 0; j < visible; j++) {
      var ch = raw.charAt(j)
      var isAlnum = /[A-Za-z0-9]/.test(ch)
      var scrambled = j >= locked && isAlnum
      var shown = scrambled ? win.randChar() : ch
      out += win.charHtml(shown, j, scrambled, accentAll)
    }
    return out
  }

  Rectangle {
    id: card
    anchors.horizontalCenter: parent.horizontalCenter
    y: 96 + win.cardLift
    width: Math.min(parent.width - 64, 496)
    height: col.height + 44
    radius: 6
    color: Qt.rgba(5 / 255, 7 / 255, 11 / 255, 0.88)
    border.width: 1
    border.color: Qt.rgba(win.accentColor.r, win.accentColor.g, win.accentColor.b, 0.40)
    opacity: win.cardOpacity

    Column {
      id: col
      anchors.centerIn: parent
      width: parent.width - 44
      spacing: 8

      Rectangle {
        width: 46 * win.lineGrow
        height: 1
        anchors.horizontalCenter: parent.horizontalCenter
        color: win.accentColor
        opacity: 0.80 * win.lineGrow
        visible: width > 0.5
      }

      Text {
        width: parent.width
        height: 16
        horizontalAlignment: Text.AlignHCenter
        verticalAlignment: Text.AlignVCenter
        textFormat: Text.RichText
        color: win.accentColor
        font.family: win.sysFont
        font.pixelSize: 10
        font.letterSpacing: 2.0
        text: win.richLine(win.eyebrowText, win.elapsedMs, win.ebStart, win.ebSpeed, 4, true)
      }

      Text {
        width: parent.width
        height: 36
        horizontalAlignment: Text.AlignHCenter
        verticalAlignment: Text.AlignVCenter
        textFormat: Text.RichText
        color: win.textColor
        font.family: win.sysFont
        font.pixelSize: 26
        font.weight: Font.Medium
        text: win.richLine(win.titleText, win.elapsedMs, win.titleStart, win.titleSpeed, 6, false)
      }

      Text {
        width: parent.width
        height: 20
        horizontalAlignment: Text.AlignHCenter
        verticalAlignment: Text.AlignVCenter
        textFormat: Text.RichText
        color: win.textColor
        opacity: 0.82
        font.family: win.sysFont
        font.pixelSize: 13
        text: win.richLine(win.sublineText, win.elapsedMs, win.subStart, win.subSpeed, 5, false)
      }

      Rectangle {
        id: updateBadge
        visible: win.showUpdates
        width: visible ? Math.min(parent.width, updateRow.width + 26) : 0
        height: visible ? 26 : 0
        anchors.horizontalCenter: parent.horizontalCenter
        radius: 4
        color: Qt.rgba(win.accentColor.r, win.accentColor.g, win.accentColor.b, 0.13)
        border.width: 1
        border.color: Qt.rgba(win.accentColor.r, win.accentColor.g, win.accentColor.b, 0.45)

        Row {
          id: updateRow
          anchors.centerIn: parent
          spacing: 7
          Text {
            anchors.verticalCenter: parent.verticalCenter
            text: "\uF021"
            color: win.accentColor
            font.family: win.sysFont
            font.pixelSize: 11
          }
          Text {
            anchors.verticalCenter: parent.verticalCenter
            text: win.updateText
            color: win.accentColor
            font.family: win.sysFont
            font.pixelSize: 10
            font.letterSpacing: 1.1
          }
        }
      }
    }

    Behavior on height { NumberAnimation { duration: 200; easing.type: Easing.OutCubic } }
  }

  NumberAnimation {
    id: cardIn
    target: win; property: "cardOpacity"
    from: 0; to: 1
    duration: win.reduceMotion ? 1 : 220; easing.type: Easing.OutCubic
  }

  ParallelAnimation {
    id: slideIn
    NumberAnimation {
      target: win; property: "cardLift"
      from: win.reduceMotion ? 0 : 12; to: 0
      duration: win.reduceMotion ? 1 : 320; easing.type: Easing.OutCubic
    }
    NumberAnimation {
      target: win; property: "lineGrow"
      from: 0; to: 1
      duration: win.reduceMotion ? 1 : 420; easing.type: Easing.OutCubic
    }
  }

  Timer {
    id: scrambleTimer
    interval: 33
    repeat: true
    running: false
    onTriggered: {
      var t = Date.now() - win.startedAtMs
      win.scrambleTick++
      if (t >= win.decodeEndMs) {
        win.elapsedMs = win.decodeEndMs
        stop()
      } else {
        win.elapsedMs = Math.max(0, t)
      }
    }
  }

  Timer {
    id: holdTimer
    repeat: false
    onTriggered: {
      var now = Date.now()
      // While coming back online, keep the toast up until the update check
      // finishes (max 9.5 s) and let the result stay readable for 2.3 s.
      if (win.onlineMode && win.updatesBusy && (now - win.startedAtMs) < 9500) {
        interval = 150
        restart()
        return
      }
      if (win.onlineMode && win.updateShownAtMs > 0) {
        var remaining = 2300 - (now - win.updateShownAtMs)
        if (remaining > 0) {
          interval = Math.max(50, remaining)
          restart()
          return
        }
      }
      win.beginExit()
    }
  }

  onUpdatesBusyChanged: {
    if (win.onlineMode && !win.updatesBusy && win.updateCount >= 0) win.updateShownAtMs = Date.now()
  }

  onUpdateCountChanged: {
    if (win.onlineMode && !win.updatesBusy && win.updateCount >= 0) win.updateShownAtMs = Date.now()
  }

  NumberAnimation {
    id: outro
    target: win; property: "cardOpacity"
    to: 0
    duration: win.reduceMotion ? 1 : 360; easing.type: Easing.InCubic
    onFinished: win.finished()
  }

  function beginExit() {
    if (win.closing) return
    win.closing = true
    holdTimer.stop()
    scrambleTimer.stop()
    outro.start()
  }

  Component.onCompleted: {
    win.startedAtMs = Date.now() + 60
    win.elapsedMs = 0
    win.scrambleTick = 0
    if (win.onlineMode && !win.updatesBusy && win.updateCount >= 0) win.updateShownAtMs = Date.now()
    cardIn.start()
    slideIn.start()
    scrambleTimer.start()
    holdTimer.interval = 3200
    holdTimer.start()
  }
}

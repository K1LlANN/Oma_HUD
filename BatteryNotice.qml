import QtQuick
import Quickshell
import Quickshell.Wayland
import qs.Commons as Commons

// Oma_HUD low-battery reminder: a compact top-center warning card shown when the
// battery drops below 20% while not charging (and repeated every ~5 min while
// it stays low). Same uppercase system font and hacker scramble decode as the
// opening greeting, connectivity notice and media toast. No input mask, so
// clicks pass through to the desktop.
PanelWindow {
  id: win

  property int percent: 0
  property color accentColor: "#E62E35"
  property color textColor: "#FFFFFF"
  property bool reduceMotion: false
  signal finished()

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
  WlrLayershell.namespace: "oma-hud-battery"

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

  function clip(text, max) {
    var t = String(text || "")
    return t.length > max ? t.slice(0, max - 1) + "\u2026" : t
  }

  readonly property string eyebrowText: "POWER // LOW BATTERY"
  readonly property string titleText: "BATTERY LOW \u2014 " + Math.max(0, Math.min(100, win.percent)) + "%"
  readonly property string sublineText: "PLUG IN CHARGER \u2014 BATTERY BELOW 20%"

  readonly property int ebStart: 40
  readonly property int ebSpeed: 16
  readonly property int titleStart: 140
  readonly property int titleSpeed: 22
  readonly property int titleEnd: win.titleStart + win.titleText.length * win.titleSpeed
  readonly property int subStart: win.titleEnd + 90
  readonly property int subSpeed: 10
  readonly property int decodeEndMs: Math.max(
    win.ebStart + win.eyebrowText.length * win.ebSpeed,
    win.subStart + win.sublineText.length * win.subSpeed
  )

  function randChar() {
    var chars = "ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789#$%&@!?<>/\\=+*"
    return chars.charAt(Math.floor(Math.random() * chars.length))
  }

  function charHtml(ch, scrambled, accentAll) {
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
      for (var i = 0; i < n; i++) out += win.charHtml(raw.charAt(i), false, accentAll)
      return out
    }
    var visible = Math.min(n, locked + tailChars)
    for (var j = 0; j < visible; j++) {
      var ch = raw.charAt(j)
      var isAlnum = /[A-Za-z0-9]/.test(ch)
      var scrambled = j >= locked && isAlnum
      var shown = scrambled ? win.randChar() : ch
      out += win.charHtml(shown, scrambled, accentAll)
    }
    return out
  }

  Rectangle {
    id: card
    anchors.horizontalCenter: parent.horizontalCenter
    y: 96 + win.cardLift
    width: Math.min(parent.width - 64, 540)
    height: col.height + 38
    radius: 6
    color: Qt.rgba(5 / 255, 7 / 255, 11 / 255, 0.90)
    border.width: 1
    border.color: Qt.rgba(win.accentColor.r, win.accentColor.g, win.accentColor.b, 0.55)
    opacity: win.cardOpacity

    Column {
      id: col
      anchors.centerIn: parent
      width: parent.width - 44
      spacing: 7

      Rectangle {
        width: 46 * win.lineGrow
        height: 1
        anchors.horizontalCenter: parent.horizontalCenter
        color: win.accentColor
        opacity: 0.85 * win.lineGrow
        visible: width > 0.5
      }

      Text {
        width: parent.width
        height: 15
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
        height: 33
        horizontalAlignment: Text.AlignHCenter
        verticalAlignment: Text.AlignVCenter
        textFormat: Text.RichText
        color: win.textColor
        font.family: win.sysFont
        font.pixelSize: 23
        font.weight: Font.Medium
        text: win.richLine(win.titleText, win.elapsedMs, win.titleStart, win.titleSpeed, 6, false)
      }

      Text {
        width: parent.width
        height: 18
        horizontalAlignment: Text.AlignHCenter
        verticalAlignment: Text.AlignVCenter
        textFormat: Text.RichText
        color: win.textColor
        opacity: 0.82
        font.family: win.sysFont
        font.pixelSize: 12
        font.letterSpacing: 1.1
        text: win.richLine(win.sublineText, win.elapsedMs, win.subStart, win.subSpeed, 5, false)
      }
    }
  }

  NumberAnimation {
    id: cardIn
    target: win; property: "cardOpacity"
    from: 0; to: 1
    duration: win.reduceMotion ? 1 : 220
    easing.type: Easing.OutCubic
  }

  ParallelAnimation {
    id: slideIn
    NumberAnimation {
      target: win; property: "cardLift"
      from: win.reduceMotion ? 0 : 12; to: 0
      duration: win.reduceMotion ? 1 : 320
      easing.type: Easing.OutCubic
    }
    NumberAnimation {
      target: win; property: "lineGrow"
      from: 0; to: 1
      duration: win.reduceMotion ? 1 : 420
      easing.type: Easing.OutCubic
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
    onTriggered: win.beginExit()
  }

  NumberAnimation {
    id: outro
    target: win; property: "cardOpacity"
    to: 0
    duration: win.reduceMotion ? 1 : 360
    easing.type: Easing.InCubic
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
    win.startedAtMs = Date.now() + 40
    win.elapsedMs = 0
    win.scrambleTick = 0
    cardIn.start()
    slideIn.start()
    scrambleTimer.start()
    holdTimer.interval = 5400
    holdTimer.start()
  }
}

import QtQuick
import Quickshell
import Quickshell.Wayland
import qs.Commons as Commons

// Oma_HUD media toast: a compact top-center "now playing" card shown when the
// MPRIS track changes while playing. Same uppercase system font and hacker
// scramble decode as the opening greeting and connectivity notice. No input
// mask, so clicks pass through to the desktop.
PanelWindow {
  id: win

  property string title: ""
  property string artist: ""
  property string album: ""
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
  WlrLayershell.namespace: "oma-hud-track"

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

  readonly property string eyebrowText: "NOW PLAYING // MEDIA"

  // --- adaptive title layout (fixed toast box) -----------------------------
  // The card dimensions never change. If the title does not fit on one line at
  // the base size it wraps onto a second line and the font shrinks until both
  // lines fit the fixed title box (33 px tall, column width). Measuring uses
  // FontMetrics at 100 px as a reference and scales linearly.
  readonly property real titleBoxHeight: 33
  readonly property real titleBasePx: 23
  readonly property int titleMinPx: 9
  readonly property real titleLineHeight: 0.88
  readonly property real cardWidth: Math.min(win.width - 64, 540)
  readonly property real titleMaxWidth: Math.max(80, win.cardWidth - 44 - 8)

  FontMetrics {
    id: titleMetrics
    font.family: win.sysFont
    font.pixelSize: 100
    font.weight: Font.Medium
  }
  readonly property real titleMetricsRatio: titleMetrics.height / 100.0

  function measureTitle(text, px) {
    return titleMetrics.advanceWidth(String(text || "")) * px / 100.0
  }

  function splitLongTitleWord(word, px, maxWidth) {
    var chunks = []
    var rest = word
    while (rest.length > 0) {
      if (win.measureTitle(rest, px) <= maxWidth) {
        chunks.push(rest)
        break
      }
      var lo = 1
      var hi = rest.length
      while (lo < hi) {
        var mid = Math.ceil((lo + hi) / 2)
        if (win.measureTitle(rest.slice(0, mid), px) <= maxWidth) lo = mid
        else hi = mid - 1
      }
      chunks.push(rest.slice(0, lo))
      rest = rest.slice(lo)
    }
    return chunks
  }

  function wrapTitleLines(text, px, maxWidth) {
    var words = String(text || "").split(/\s+/)
    var lines = []
    var cur = ""
    for (var i = 0; i < words.length; i++) {
      var word = words[i]
      if (word.length === 0) continue
      if (win.measureTitle(word, px) > maxWidth) {
        if (cur.length > 0) {
          lines.push(cur)
          cur = ""
        }
        var pieces = win.splitLongTitleWord(word, px, maxWidth)
        for (var p = 0; p < pieces.length - 1; p++) lines.push(pieces[p])
        cur = pieces.length > 0 ? pieces[pieces.length - 1] : ""
        continue
      }
      var candidate = cur.length > 0 ? cur + " " + word : word
      if (win.measureTitle(candidate, px) <= maxWidth) {
        cur = candidate
      } else {
        if (cur.length > 0) lines.push(cur)
        cur = word
      }
    }
    if (cur.length > 0) lines.push(cur)
    return lines
  }

  function fitTitleLines(text, px, maxWidth) {
    var lines = win.wrapTitleLines(text, px, maxWidth)
    if (lines.length <= 2) return lines
    // Still too long even at the smallest size: keep as much as fits on two
    // lines and elide the tail.
    var lo = 1
    var hi = text.length
    var best = "\u2026"
    while (lo <= hi) {
      var mid = Math.floor((lo + hi) / 2)
      var cut = text.slice(0, mid).replace(/\s+$/, "")
      var attempt = win.wrapTitleLines(cut + "\u2026", px, maxWidth)
      if (attempt.length <= 2) {
        best = cut + "\u2026"
        lo = mid + 1
      } else {
        hi = mid - 1
      }
    }
    var result = win.wrapTitleLines(best, px, maxWidth)
    return result.length > 2 ? result.slice(0, 2) : result
  }

  readonly property string titleRaw: {
    var raw = String(win.title || "").toUpperCase().replace(/\s+/g, " ").trim()
    return raw.length > 0 ? raw : "UNKNOWN TRACK"
  }

  readonly property var titleLayout: {
    var raw = win.titleRaw
    var maxW = win.titleMaxWidth
    var basePx = win.titleBasePx
    // Reference runtime metric dependency (also keeps layout in sync when the
    // theme/font changes).
    var ratio = Math.max(0.9, win.titleMetricsRatio)
    if (win.measureTitle(raw, basePx) <= maxW) {
      return { size: basePx, text: raw, lines: 1, lineHeight: 1.0 }
    }
    // Two lines must fit inside the fixed 33 px title box.
    var maxWrapPx = Math.floor((win.titleBoxHeight - 1.5) / (2 * ratio * win.titleLineHeight))
    maxWrapPx = Math.max(win.titleMinPx, Math.min(basePx - 1, maxWrapPx))
    for (var px = maxWrapPx; px >= win.titleMinPx; px--) {
      var lines = win.wrapTitleLines(raw, px, maxW)
      if (lines.length <= 2) {
        return {
          size: px,
          text: lines.join("\n"),
          lines: lines.length,
          lineHeight: lines.length > 1 ? win.titleLineHeight : 1.0
        }
      }
    }
    var fallback = win.fitTitleLines(raw, win.titleMinPx, maxW)
    return {
      size: win.titleMinPx,
      text: fallback.join("\n"),
      lines: fallback.length,
      lineHeight: win.titleLineHeight
    }
  }

  readonly property string titleText: win.titleLayout.text
  readonly property string sublineText: {
    var artist = String(win.artist || "").toUpperCase()
    var album = String(win.album || "").toUpperCase()
    var line = artist.length > 0 ? artist : "UNKNOWN ARTIST"
    if (album.length > 0) line += " \u2014 " + win.clip(album, 32)
    return line
  }

  readonly property int ebStart: 40
  readonly property int ebSpeed: 16
  readonly property int titleStart: 140
  readonly property int titleSpeed: win.titleText.length > 70
    ? Math.max(6, Math.round(1400 / win.titleText.length)) : 20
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
    if (ch === "\n") return "<br/>"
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
    color: Qt.rgba(5 / 255, 7 / 255, 11 / 255, 0.88)
    border.width: 1
    border.color: Qt.rgba(win.accentColor.r, win.accentColor.g, win.accentColor.b, 0.36)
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
        opacity: 0.80 * win.lineGrow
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
        height: win.titleBoxHeight
        horizontalAlignment: Text.AlignHCenter
        verticalAlignment: Text.AlignVCenter
        textFormat: Text.RichText
        color: win.textColor
        font.family: win.sysFont
        font.pixelSize: win.titleLayout.size
        font.weight: Font.Medium
        lineHeight: win.titleLayout.lineHeight
        lineHeightMode: Text.ProportionalHeight
        wrapMode: Text.NoWrap
        clip: true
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
    holdTimer.interval = 3400
    holdTimer.start()
  }
}

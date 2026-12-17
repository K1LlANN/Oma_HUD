import QtQuick
import Quickshell
import Quickshell.Wayland
import qs.Commons as Commons

// Oma_HUD opening overlay: a transient full-screen greeting shown on boot and
// when coming back from suspend/hibernate/unlock. Text only — the Oma_HUD is
// hidden while the greeting plays and returns 0.5 s after it disappears.
// No input mask, so clicks pass through to the desktop.
PanelWindow {
  id: win

  property string mode: "boot"            // "boot" | "welcome"
  property string userName: "Operator"
  property string deviceName: "Oma_HUD"
  property int awaySeconds: 0
  property int updateCount: 0
  property string summary: ""
  property bool summaryReady: false
  property bool reduceMotion: false
  property color accentColor: "#E62E35"
  property color textColor: "#FFFFFF"
  signal finished()

  readonly property bool welcomeMode: win.mode === "welcome"
  property real scrimOpacity: 0
  property real textOpacity: 0
  property real textLift: 16
  property real lineGrow: 0
  property bool closing: false

  // --- digital typewriter / hacker scramble state ---------------------------
  property double startedAtMs: 0
  property int elapsedMs: 0
  property int scrambleTick: 0
  property double summaryArrivedAtMs: 0

  anchors {
    top: true
    bottom: true
    left: true
    right: true
  }
  color: "transparent"
  exclusionMode: ExclusionMode.Ignore
  // Only the update badge takes pointer input (click = open update manager);
  // the rest of the greeting stays click-through.
  mask: Region { item: win.updateCount > 0 ? updateBadge : null }
  WlrLayershell.layer: WlrLayer.Overlay
  WlrLayershell.keyboardFocus: WlrKeyboardFocus.None
  WlrLayershell.namespace: "oma-hud-opening"

  function escHtml(s) {
    return String(s || "")
      .replace(/&/g, "&amp;")
      .replace(/</g, "&lt;")
      .replace(/>/g, "&gt;")
      .replace(/"/g, "&quot;")
  }

  function colorCss(c) {
    function byte(v) {
      var s = Math.max(0, Math.min(255, Math.round(Number(v) * 255))).toString(16)
      return s.length < 2 ? "0" + s : s
    }
    return "#" + byte(c.r) + byte(c.g) + byte(c.b)
  }

  readonly property string displayUser: {
    var u = String(win.userName || "Operator")
    return u.charAt(0).toUpperCase() + u.slice(1)
  }
  readonly property string accentCss: win.colorCss(win.accentColor)
  readonly property string textCss: win.colorCss(win.textColor)
  // Follow the live system font (fontconfig monospace alias managed by
  // `omarchy font set`), same as the rest of the Omarchy shell.
  readonly property string sysFont: Commons.Style.font.family

  function timeGreeting() {
    var h = new Date().getHours()
    if (h >= 5 && h < 12) return "Good morning, " + win.displayUser + "."
    if (h >= 12 && h < 17) return "Good afternoon, " + win.displayUser + "."
    if (h >= 17 && h < 22) return "Good evening, " + win.displayUser + "."
    return "The night is yours, " + win.displayUser + "."
  }

  function formatAway(sec) {
    var s = Math.max(0, Math.round(Number(sec) || 0))
    if (s < 60) return "a moment"
    var m = Math.floor(s / 60)
    if (m < 60) return m === 1 ? "1 minute" : m + " minutes"
    var h = Math.floor(m / 60)
    var remM = m % 60
    if (h < 24) {
      var hs = h === 1 ? "1 hour" : h + " hours"
      if (remM > 0) hs += " " + (remM === 1 ? "1 minute" : remM + " minutes")
      return hs
    }
    var d = Math.floor(h / 24)
    var remH = h % 24
    var ds = d === 1 ? "1 day" : d + " days"
    if (remH > 0) ds += " " + (remH === 1 ? "1 hour" : remH + " hours")
    return ds
  }

  readonly property string eyebrowText: win.welcomeMode ? "—  SESSION // RESTORED  —" : "—  SYSTEM // ONLINE  —"
  readonly property string awayText: win.formatAway(win.awaySeconds)
  readonly property string subPrefix: win.welcomeMode ? "You've been off the grid for " : ""
  readonly property string titleText: (win.welcomeMode
    ? ("Welcome back, " + win.displayUser + ".")
    : win.timeGreeting()).toUpperCase()
  readonly property string sublineText: (win.welcomeMode
    ? (win.subPrefix + win.awayText + ".")
    : (win.deviceName + " is online — all systems nominal.")).toUpperCase()
  readonly property int hiStart: win.welcomeMode ? win.subPrefix.length : -1
  readonly property int hiEnd: win.welcomeMode ? win.subPrefix.length + win.awayText.length : -1

  // Decode timing (ms from overlay start): eyebrow first, then title, then the
  // subline. Each character locks left to right at `speed` ms; the next `tail`
  // characters keep flickering random letters/digits (hacker decode effect).
  readonly property int ebStart: 120
  readonly property int ebSpeed: 22
  readonly property int titleStart: 360
  readonly property int titleSpeed: 32
  readonly property int titleEnd: win.titleStart + win.titleText.length * win.titleSpeed
  readonly property int subStart: win.titleEnd + 150
  readonly property int subSpeed: 14
  readonly property int decodeEndMs: Math.max(
    win.ebStart + win.eyebrowText.length * win.ebSpeed,
    win.subStart + win.sublineText.length * win.subSpeed
  )

  readonly property string badgeText: win.updateCount === 1
    ? "1 SYSTEM UPDATE AVAILABLE"
    : (win.updateCount + " SYSTEM UPDATES AVAILABLE")

  function randChar() {
    var chars = "ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789#$%&@!?<>/\\=+*"
    return chars.charAt(Math.floor(Math.random() * chars.length))
  }

  function charHtml(ch, idx, scrambled, hiStart, hiEnd, accentAll) {
    if (ch === " ") return " "
    var esc = win.escHtml(ch)
    var inHi = hiStart >= 0 && idx >= hiStart && idx < hiEnd
    if (accentAll || scrambled) {
      return "<font color=\"" + win.accentCss + "\">" + esc + "</font>"
    }
    if (inHi) {
      return "<font color=\"" + win.accentCss + "\"><b>" + esc + "</b></font>"
    }
    return esc
  }

  function richLine(raw, elapsed, start, speed, hiStart, hiEnd, tailChars, accentAll) {
    var tick = win.scrambleTick // dependency so every tick re-randomizes
    if (elapsed < start) return ""
    var n = raw.length
    var locked = Math.floor((elapsed - start) / speed)
    var out = ""
    if (locked >= n) {
      for (var i = 0; i < n; i++) {
        out += win.charHtml(raw.charAt(i), i, false, hiStart, hiEnd, accentAll)
      }
      return out
    }
    var visible = Math.min(n, locked + tailChars)
    for (var j = 0; j < visible; j++) {
      var ch = raw.charAt(j)
      var isAlnum = /[A-Za-z0-9]/.test(ch)
      var scrambled = j >= locked && isAlnum
      var shown = scrambled ? win.randChar() : ch
      out += win.charHtml(shown, j, scrambled, hiStart, hiEnd, accentAll)
    }
    return out
  }

  // Summary line (weather · battery · agent) arrives asynchronously from
  // today.py; decode it relative to its own arrival so a late line still gets
  // the full scramble reveal without delaying the main greeting.
  onSummaryChanged: {
    if (win.summary.length > 0 && win.summaryArrivedAtMs === 0) {
      win.summaryArrivedAtMs = Date.now()
      if (!win.closing && !scrambleTimer.running) scrambleTimer.start()
    }
  }

  readonly property int sumSpeed: 11
  function summaryDecodeElapsed() {
    var tick = win.scrambleTick // dependency: re-evaluate on every scramble tick
    if (win.summary.length === 0 || win.summaryArrivedAtMs === 0) return -1
    return Date.now() - win.summaryArrivedAtMs + 120
  }
  function summaryLine() {
    if (win.summary.length === 0) return ""
    return win.richLine(win.summary, win.summaryDecodeElapsed(), 0, win.sumSpeed, 5, false)
  }

  function openUpdateManager() {
    if (win.updateCount <= 0) return
    Quickshell.execDetached(["omarchy-launch-floating-terminal-with-presentation", "omarchy-update"])
  }

  // Full-screen dark scrim for legibility on any wallpaper.
  Rectangle {
    anchors.fill: parent
    color: "#05070b"
    opacity: win.scrimOpacity
  }

  Column {
    id: textCol
    anchors.centerIn: parent
    anchors.verticalCenterOffset: win.updateCount > 0 ? -28 : 0
    width: Math.min(parent.width - 96, 900)
    spacing: 13
    opacity: win.textOpacity
    transform: Translate { y: win.textLift }
    Behavior on anchors.verticalCenterOffset { NumberAnimation { duration: win.reduceMotion ? 0 : 420; easing.type: Easing.OutCubic } }

    Rectangle {
      width: 68 * win.lineGrow
      height: 1
      anchors.horizontalCenter: parent.horizontalCenter
      color: win.accentColor
      opacity: 0.75 * win.lineGrow
      visible: width > 0.5
    }

    Text {
      width: parent.width
      height: 18
      horizontalAlignment: Text.AlignHCenter
      verticalAlignment: Text.AlignVCenter
      textFormat: Text.RichText
      color: win.accentColor
      font.family: win.sysFont
      font.pixelSize: 11
      font.letterSpacing: 2.2
      text: win.richLine(win.eyebrowText, win.elapsedMs, win.ebStart, win.ebSpeed, -1, -1, 5, true)
    }

    Text {
      width: parent.width
      height: 58
      horizontalAlignment: Text.AlignHCenter
      verticalAlignment: Text.AlignVCenter
      textFormat: Text.RichText
      color: win.textColor
      font.family: win.sysFont
      font.pixelSize: 40
      font.weight: Font.Medium
      text: win.richLine(win.titleText, win.elapsedMs, win.titleStart, win.titleSpeed, -1, -1, 7, false)
    }

    Text {
      width: parent.width
      height: 30
      horizontalAlignment: Text.AlignHCenter
      verticalAlignment: Text.AlignVCenter
      textFormat: Text.RichText
      color: win.textColor
      opacity: 0.84
      font.family: win.sysFont
      font.pixelSize: 17
      text: win.richLine(win.sublineText, win.elapsedMs, win.subStart, win.subSpeed, win.hiStart, win.hiEnd, 6, false)
    }

    Text {
      width: parent.width
      height: win.summary.length > 0 ? 24 : 0
      visible: win.summary.length > 0
      horizontalAlignment: Text.AlignHCenter
      verticalAlignment: Text.AlignVCenter
      textFormat: Text.RichText
      color: win.textColor
      opacity: 0.68
      font.family: win.sysFont
      font.pixelSize: 12
      font.letterSpacing: 1.2
      text: win.summaryLine()
    }
  }

  Rectangle {
    id: updateBadge
    anchors.top: textCol.bottom
    anchors.topMargin: 26
    anchors.horizontalCenter: parent.horizontalCenter
    height: 32
    width: badgeRow.width + 30
    radius: 4
    color: Qt.rgba(win.accentColor.r, win.accentColor.g, win.accentColor.b, 0.14)
    border.width: 1
    border.color: Qt.rgba(win.accentColor.r, win.accentColor.g, win.accentColor.b, 0.55)
    opacity: win.updateCount > 0 ? 1 : 0
    visible: opacity > 0.001
    Behavior on opacity { NumberAnimation { duration: 420; easing.type: Easing.OutCubic } }

    Row {
      id: badgeRow
      anchors.centerIn: parent
      spacing: 9
      Text {
        anchors.verticalCenter: parent.verticalCenter
        text: "\uF021"
        color: win.accentColor
        font.family: win.sysFont
        font.pixelSize: 13
      }
      Text {
        anchors.verticalCenter: parent.verticalCenter
        text: win.badgeText
        color: win.accentColor
        font.family: win.sysFont
        font.pixelSize: 11
        font.letterSpacing: 1.4
      }
    }

    MouseArea {
      anchors.fill: parent
      enabled: win.updateCount > 0
      cursorShape: Qt.PointingHandCursor
      onClicked: win.openUpdateManager()
    }
  }

  // --- timeline --------------------------------------------------------------
  NumberAnimation {
    id: scrimIn
    target: win; property: "scrimOpacity"
    from: 0; to: 0.70
    duration: win.reduceMotion ? 1 : 520; easing.type: Easing.OutCubic
  }

  SequentialAnimation {
    id: textIn
    PauseAnimation { duration: win.reduceMotion ? 0 : 120 }
    ParallelAnimation {
      NumberAnimation {
        target: win; property: "textOpacity"
        from: 0; to: 1
        duration: win.reduceMotion ? 1 : 460; easing.type: Easing.OutCubic
      }
      NumberAnimation {
        target: win; property: "textLift"
        from: win.reduceMotion ? 0 : 16; to: 0
        duration: win.reduceMotion ? 1 : 640; easing.type: Easing.OutCubic
      }
    }
  }

  NumberAnimation {
    id: lineIn
    target: win; property: "lineGrow"
    from: 0; to: 1
    duration: win.reduceMotion ? 1 : 640; easing.type: Easing.OutCubic
  }

  Timer {
    id: scrambleTimer
    interval: 33
    repeat: true
    running: false
    onTriggered: {
      var now = Date.now()
      var t = now - win.startedAtMs
      win.scrambleTick++
      var baseDone = t >= win.decodeEndMs
      var sumDone = true
      if (win.summary.length > 0) {
        if (win.summaryArrivedAtMs === 0) sumDone = false
        else sumDone = (now - win.summaryArrivedAtMs) >= win.summary.length * win.sumSpeed + 500
      } else if (!win.summaryReady) {
        sumDone = t > 5800
      }
      if (baseDone && sumDone) {
        win.elapsedMs = win.decodeEndMs
        stop()
      } else {
        win.elapsedMs = Math.min(win.decodeEndMs, Math.max(0, t))
      }
    }
  }

  Timer {
    id: holdTimer
    repeat: false
    onTriggered: win.beginExit()
  }

  ParallelAnimation {
    id: outro
    NumberAnimation {
      target: win; property: "textOpacity"
      to: 0
      duration: win.reduceMotion ? 1 : 420; easing.type: Easing.InCubic
    }
    NumberAnimation {
      target: win; property: "lineGrow"
      to: 0
      duration: win.reduceMotion ? 1 : 420; easing.type: Easing.InCubic
    }
    NumberAnimation {
      target: win; property: "scrimOpacity"
      to: 0
      duration: win.reduceMotion ? 1 : 640; easing.type: Easing.InOutCubic
    }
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
    win.startedAtMs = Date.now() + 180
    win.elapsedMs = 0
    win.scrambleTick = 0
    scrimIn.start()
    textIn.start()
    lineIn.start()
    scrambleTimer.start()
    holdTimer.interval = win.welcomeMode ? 7000 : 8400
    holdTimer.start()
  }
}

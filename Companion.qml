import QtQuick
import Quickshell
import qs.Commons as Commons
import Quickshell.Hyprland
import Quickshell.Io
import Quickshell.Wayland

// Oma_HUD companion: a small square HUD on its own layer surface.
//
// The surface is exactly the companion rect (never fullscreen). It takes no
// input at all on the top layer until the pointer rests on it for
// `hoverDelayMs`; normal and bottom layers take input right away. Click
// toggles `assembled`, drag moves the window and persists x/y on release.
//
// Every value comes from ~/.config/omarchy/oma-hud/settings.json (oma-hud-settings)
// and the agent state from ~/.local/state/omarchy/oma-hud/agent.json. Writes go
// only through `oma-hud-settings set`.
Item {
  id: root

  readonly property string home: Quickshell.env("HOME") || ""
  readonly property string settingsPath: root.home + "/.config/omarchy/oma-hud/settings.json"
  readonly property string agentPath: root.home + "/.local/state/omarchy/oma-hud/agent.json"
  readonly property string settingsBin: root.home + "/.local/bin/oma-hud-settings"

  // --- settings, one property per field so a reload notifies bindings ---
  property bool cfgVisible: true
  property string cfgLayer: "top"
  property string cfgHudName: "Oma_HUD"
  property int cfgX: 1452
  property int cfgY: 612
  property int cfgSize: 420
  property real cfgOpacity: 1.0
  property bool cfgAllWorkspaces: true
  property bool cfgAgentEffects: true
  property bool cfgShowStats: true
  property bool cfgShowStatText: true
  property bool cfgCenterOnEmpty: true
  property bool cfgAutoAssemble: true
  property bool cfgThemeAware: true
  property bool cfgSoundEnabled: true
  property real cfgSoundVolume: 0.5
  property int cfgHoverDelay: 3000
  property bool cfgAssembled: false
  property string cfgProfile: "normal"
  property real cfgGlowIntensity: 1.0
  property bool cfgReduceMotion: false
  // Opt-in network features (default off): connectivity uses the local route
  // only unless onlineCheck is true; the opening summary only contacts
  // wttr.in when weatherLookup is true.
  property bool cfgOnlineCheck: false
  property bool cfgWeatherLookup: false
  property var cfgPositions: ({})
  // Reduce motion follows the stored toggle OR Omarchy's own setting.
  readonly property bool effectiveReduceMotion: root.cfgReduceMotion || Commons.Style.reduceMotion

  // Active Omarchy theme palette (Commons.Color updates live on theme switch).
  readonly property color themeAccent: Commons.Color.accent
  readonly property color themeText: Commons.Color.foreground

  // --- agent state ---
  property bool agentBusy: false
  property bool agentMissing: true
  property bool agentPrimed: false
  property int agentSessions: 0
  property int agentTasks: 0
  property bool agentApproval: false
  property string agentError: ""
  property real agentStarted: 0
  property int agentTokens: 0
  // Incremented when the agent goes busy -> idle; Hud plays a stronger glow
  // pulse with a slight bounce for it.
  property int finishPulse: 0
  // Mirrored from Hud for the IPC status (the Hud lives inside a Loader).
  property bool hudFinishActive: false
  property real hudFinishGlow: 0
  property real hudBounceScale: 1
  property real hudEffectGlow: 0

  // --- system stats (stats.sh stream: cpu %, ram %, cpu °C or -1) ---
  property int statCpu: 0
  property int statRam: 0
  property int statTemp: -1
  property real cpuSpeed: 1
  property real ramSpeed: 1
  readonly property string statsScript: Qt.resolvedUrl("stats.sh").toString().replace("file://", "")
  readonly property string waveConfig: Qt.resolvedUrl("waveform.conf").toString().replace("file://", "")

  // --- audio waveform (cava stream of the default sink monitor) ---
  property bool audioActive: false
  property var audioBars: []
  property real audioPeak: 0

  // --- media track-change toast (playerctl polling) ---
  property string mediaTitle: ""
  property string mediaArtist: ""
  property string mediaAlbum: ""
  property string mediaStatus: ""
  property string mediaKey: ""
  property bool mediaPrimed: false
  readonly property string mediaScript: Qt.resolvedUrl("media.py").toString().replace("file://", "")
  property bool trackNoticeActive: false
  property string trackTitle: ""
  property string trackArtist: ""
  property string trackAlbum: ""
  property string pendingTrackToast: ""

  // --- system events (syswatch.py stream) ---
  property string sysScript: Qt.resolvedUrl("syswatch.py").toString().replace("file://", "")
  property int sysVolume: -1
  property int sysBrightness: -1
  property bool sysMic: false
  property bool sysCam: false
  property int sysBatteryPercent: -1
  property string sysBatteryStatus: ""
  property string sysBatteryLevel: "ok"
  // Real syswatch values are kept separately so previewBattery can override
  // the display for visual tests and clearPreviewBattery restores live data.
  property bool batteryPreview: false
  property int realBatteryPercent: -1
  property string realBatteryStatus: ""
  property string realBatteryLevel: "ok"
  property bool batteryAlerted: false
  // Active power profile (power-profiles-daemon) for the HUD corner badge.
  property string sysPowerMode: ""
  property string realPowerMode: ""
  property bool powerPreview: false
  property bool batteryNoticeActive: false
  property bool pendingBatteryNotice: false
  property int batteryNoticePercent: 0
  property int eventPulse: 0
  property string eventKind: ""
  property string eventLabel: ""

  // --- internet connectivity (online.py stream: online 1/0) ---
  // When offline, the HUD dims its glow (see Hud.online). netOverride is a
  // visual-test hook (-1 = follow detection, 0 = force offline, 1 = online).
  property bool netDetected: true
  property bool netPrimed: false
  property bool netSuppressNotice: false
  property int netOverride: -1
  readonly property bool netOnline: root.netOverride >= 0 ? root.netOverride === 1 : root.netDetected
  readonly property string onlineScript: Qt.resolvedUrl("online.py").toString().replace("file://", "")

  // Connectivity notice toast (same scramble effect as the opening).
  property bool noticeActive: false
  property string noticeMode: "offline"
  property string pendingNetNotice: ""

  // Latest system update count (-1 = check in progress / unknown). Shared by
  // the opening badge and the "back online" notice.
  property int systemUpdates: -1
  property bool updatesBusy: false

  // --- opening greeting (cold boot / welcome back / updates) ---
  property bool openingActive: false
  property string openingMode: "boot"
  property int openingAwaySeconds: 0
  property int openingUpdates: 0
  property string openingSummary: ""
  property bool openingSummaryReady: false
  readonly property string todayScript: Qt.resolvedUrl("today.py").toString().replace("file://", "")
  property string hostName: ""
  property string pendingOpeningMode: "boot"
  property int pendingOpeningSeconds: 0
  // Oma_HUD stays hidden while the greeting plays and fades in 500 ms after the
  // greeting disappears (or after a short startup grace on silent restarts).
  property bool hudReady: false
  property real hudReveal: 0
  readonly property string sessionScript: Qt.resolvedUrl("session.py").toString().replace("file://", "")
  readonly property string updatesScript: Qt.resolvedUrl("updates.sh").toString().replace("file://", "")
  readonly property string userName: Quickshell.env("USER") || Quickshell.env("LOGNAME") || "Operator"

  // --- interaction ---
  property bool hoverArmed: false
  property bool remapHold: false
  property bool dragging: false
  property int dragX: 0
  property int dragY: 0
  // Drag follows Hyprland's global pointer through its request socket.
  // Surface-local MouseArea coordinates lag behind our own margin updates
  // (the surface moves under the pointer), which fed back into the drag and
  // made the HUD jump around erratically.
  property bool pressTracking: false
  property bool pressMoved: false
  property real pressGlobalX: 0
  property real pressGlobalY: 0
  property int pressMarginX: 0
  property int pressMarginY: 0
  property bool dragCursorInFlight: false
  property string dragCursorBuffer: ""
  readonly property string hyprRequestSocket: (Quickshell.env("XDG_RUNTIME_DIR") || "/run/user/1000")
    + "/hypr/" + (Quickshell.env("HYPRLAND_INSTANCE_SIGNATURE") || "") + "/.socket.sock"
  // Temporary centered position while the focused workspace is empty; cfgX /
  // cfgY stay untouched so leaving the empty workspace restores the old spot.
  property bool centered: false
  property int centeredX: 0
  property int centeredY: 0
  // Rendered geometry (top-left + size). Moving between the persisted spot
  // and the empty-workspace center uses a clear disappear/reappear sequence:
  // hold 300 ms at the old spot, fade out (160 ms), stay invisible 200 ms
  // while position+size snap, then fade in (200 ms) at the new spot.
  property real animX: 0
  property real animY: 0
  property real animSize: 0
  property bool animInit: false
  property real transitionFade: 1
  property bool transitionActive: false
  property string transitionPhase: "idle"
  property string transitionTargetKey: ""
  // Workspace auto-mode switch deferred until the HUD has arrived at its new
  // spot: -1 none, 0 disassemble (applied after appearing at center so the
  // HUD visibly morphs assembled -> disassembled there), 1 assemble (applied
  // while hidden so it reappears already assembled).
  property int pendingAssembled: -1
  property bool positionRestored: false
  property bool settingsLoaded: false
  // Last workspace/emptiness the auto assemble logic saw; transitions only, so
  // a manual toggle stays untouched until the next workspace state change.
  property bool workspaceStatePrimed: false
  property int lastWorkspaceId: -2
  property bool lastWorkspaceEmpty: false
  property int homeWorkspaceId: -1
  property real cursorX: -1
  property real cursorY: -1

  // --- settings parsing -----------------------------------------------------

  function colorHex(c) {
    var r = Number(c.r)
    var g = Number(c.g)
    var b = Number(c.b)
    if (!isFinite(r) || !isFinite(g) || !isFinite(b)) return String(c || "")
    var scale = (r > 1 || g > 1 || b > 1) ? 1 : 255
    function byte(v) {
      var s = Math.max(0, Math.min(255, Math.round(v))).toString(16)
      return s.length < 2 ? "0" + s : s
    }
    return "#" + byte(r * scale) + byte(g * scale) + byte(b * scale)
  }

  function asNumber(value, fallback) {
    var number = Number(value)
    return isFinite(number) ? number : fallback
  }

  function clampValue(value, min, max) {
    return Math.min(max, Math.max(min, value))
  }

  function asLayer(value) {
    var name = String(value || "")
    return name === "normal" || name === "bottom" ? name : "top"
  }

  function asBoolean(value, fallback) {
    return typeof value === "boolean" ? value : fallback
  }

  function readSettings(raw) {
    var parsed = null
    try {
      parsed = JSON.parse(String(raw || ""))
    } catch (error) {
      parsed = null
    }
    if (!parsed || typeof parsed !== "object" || Array.isArray(parsed)) parsed = ({})

    var prevOnlineCheck = root.cfgOnlineCheck
    root.cfgVisible = root.asBoolean(parsed.visible, true)
    root.cfgLayer = root.asLayer(parsed.layer)
    var rawName = (parsed.hudName === undefined || parsed.hudName === null) ? "" : String(parsed.hudName)
    rawName = rawName.replace(/\s+/g, " ").trim().slice(0, 16)
    root.cfgHudName = rawName.length > 0 ? rawName : "Oma_HUD"
    root.cfgX = Math.round(root.clampValue(root.asNumber(parsed.x, 1452), -100000, 100000))
    root.cfgY = Math.round(root.clampValue(root.asNumber(parsed.y, 612), -100000, 100000))
    root.cfgSize = Math.round(root.clampValue(root.asNumber(parsed.size, 420), 240, 720))
    root.cfgOpacity = root.clampValue(root.asNumber(parsed.opacity, 1.0), 0.3, 1.0)
    root.cfgAllWorkspaces = root.asBoolean(parsed.allWorkspaces, true)
    root.cfgAgentEffects = root.asBoolean(parsed.agentEffects, true)
    root.cfgShowStats = root.asBoolean(parsed.showStats, true)
    root.cfgShowStatText = root.asBoolean(parsed.showStatText, true)
    root.cfgCenterOnEmpty = root.asBoolean(parsed.centerOnEmpty, true)
    root.cfgAutoAssemble = root.asBoolean(parsed.autoAssemble, true)
    root.cfgThemeAware = root.asBoolean(parsed.themeAware, true)
    root.cfgSoundEnabled = root.asBoolean(parsed.soundEnabled, true)
    root.cfgSoundVolume = root.clampValue(root.asNumber(parsed.soundVolume, 0.5), 0, 1)
    root.cfgHoverDelay = Math.round(root.clampValue(root.asNumber(parsed.hoverDelayMs, 3000), 0, 60000))
    root.cfgAssembled = root.asBoolean(parsed.assembled, false)
    root.cfgProfile = (parsed.profile === "compact" || parsed.profile === "showoff" || parsed.profile === "custom") ? parsed.profile : "normal"
    root.cfgGlowIntensity = root.clampValue(root.asNumber(parsed.glowIntensity, 1.0), 0.4, 1.6)
    root.cfgReduceMotion = root.asBoolean(parsed.reduceMotion, false)
    root.cfgOnlineCheck = root.asBoolean(parsed.onlineCheck, false)
    root.cfgWeatherLookup = root.asBoolean(parsed.weatherLookup, false)
    root.cfgPositions = (parsed.positions && typeof parsed.positions === "object" && !Array.isArray(parsed.positions)) ? parsed.positions : ({})
    root.settingsLoaded = true
    if (prevOnlineCheck !== root.cfgOnlineCheck) root.restartOnlineWatcher()
    // Settings arrive asynchronously after Component.onCompleted, so the
    // remembered-position restore must be (re)armed here once they exist.
    Qt.callLater(root.restoreRememberedPosition)
    if (!root.positionRestored) positionRestoreTimer.restart()
  }

  function readAgent(raw) {
    var parsed = null
    try {
      parsed = JSON.parse(String(raw || ""))
    } catch (error) {
      parsed = null
    }
    var wasBusy = root.agentBusy
    var prevApproval = root.agentApproval
    var prevError = root.agentError
    var prevTasks = root.agentTasks
    if (!parsed || typeof parsed !== "object" || Array.isArray(parsed)) {
      root.agentMissing = true
      root.agentBusy = false
      root.agentSessions = 0
      root.agentTasks = 0
      root.agentApproval = false
      root.agentError = ""
      root.agentStarted = 0
      root.agentTokens = 0
    } else {
      root.agentMissing = false
      root.agentBusy = parsed.busy === true
      var sessions = Math.floor(root.asNumber(parsed.sessions, 0))
      var tasks = Math.floor(root.asNumber(parsed.tasks, 0))
      var tokens = Math.floor(root.asNumber(parsed.tokens, 0))
      var started = Math.floor(root.asNumber(parsed.started, 0))
      root.agentSessions = isFinite(sessions) ? Math.max(0, Math.min(99, sessions)) : 0
      root.agentTasks = isFinite(tasks) ? Math.max(0, Math.min(9999, tasks)) : 0
      root.agentApproval = parsed.approval === true
      root.agentError = typeof parsed.error === "string" ? parsed.error.slice(0, 120) : ""
      root.agentStarted = isFinite(started) ? Math.max(0, started) : 0
      root.agentTokens = isFinite(tokens) ? Math.max(0, tokens) : 0
    }
    if (!wasBusy && root.agentBusy) {
      root.playSound("busy")
    } else if (wasBusy && !root.agentBusy) {
      root.playSound("finish")
      if (root.cfgAgentEffects) root.finishPulse += 1
    }
    if (root.agentPrimed) {
      if (!prevApproval && root.agentApproval) root.pushEvent("approval", "AGENT AWAITING APPROVAL")
      if (!root.agentApproval && prevApproval && root.agentBusy) root.pushEvent("approval", "APPROVAL GRANTED")
      if (root.agentError !== "" && !root.agentBusy && root.agentError !== prevError) root.pushEvent("error", "AGENT ERROR")
      if (root.agentTasks > prevTasks && root.cfgAgentEffects && root.agentBusy) {
        root.pushEvent("tasks", "AGENT TASKS " + root.agentTasks)
      }
    }
    root.agentPrimed = true
  }

  FileView {
    id: settingsFile
    path: root.settingsPath
    blockLoading: true
    watchChanges: true
    printErrors: false
    onLoaded: root.readSettings(text())
    onLoadFailed: root.readSettings("")
    onFileChanged: reload()
  }

  FileView {
    id: agentFile
    path: root.agentPath
    blockLoading: true
    watchChanges: true
    printErrors: false
    onLoaded: root.readAgent(text())
    onLoadFailed: root.readAgent("")
    onFileChanged: reload()
  }

  // Watching a file that does not exist yet may never fire, so poll while it
  // is missing; once it exists the watcher above takes over.
  Timer {
    interval: 2000
    repeat: true
    running: root.agentMissing
    onTriggered: agentFile.reload()
  }

  // --- sound effects --------------------------------------------------------
  // Tech-flavoured WAV assets live in sounds/, played through pw-play at the
  // configured volume. Each event spawns one detached player, so overlapping
  // cues (e.g. mode change + auto-center slide) mix naturally.
  readonly property string soundsDir: Qt.resolvedUrl("sounds").toString().replace("file://", "")
  property bool audioReady: false
  property int soundsPlayed: 0
  property string lastSound: ""
  property real lastHoverSoundMs: 0

  Timer {
    interval: 900
    repeat: false
    running: true
    onTriggered: root.audioReady = true
  }

  function playSound(name) {
    if (!root.cfgSoundEnabled || !root.audioReady) return false
    var vol = root.clampValue(root.cfgSoundVolume, 0, 1)
    if (vol <= 0.001) return false
    if (name === "hover") {
      var now = Date.now()
      if (now - root.lastHoverSoundMs < 300) return false
      root.lastHoverSoundMs = now
    }
    var path = root.soundsDir + "/" + name + ".wav"
    Quickshell.execDetached(["pw-play", "--latency=32ms", "--volume=" + vol.toFixed(3), path])
    root.soundsPlayed += 1
    root.lastSound = name
    return true
  }

  // --- system stats ---------------------------------------------------------

  function readStats(line) {
    var parts = String(line || "").trim().split(/\s+/)
    if (parts.length < 6 || parts[0] !== "cpu" || parts[2] !== "ram" || parts[4] !== "temp") return
    var cpu = parseInt(parts[1], 10)
    var ram = parseInt(parts[3], 10)
    if (isFinite(cpu)) root.statCpu = Math.max(0, Math.min(100, cpu))
    if (isFinite(ram)) root.statRam = Math.max(0, Math.min(100, ram))
    root.statTemp = parts[5] === "-" ? -1 : (isFinite(parseInt(parts[5], 10)) ? parseInt(parts[5], 10) : -1)
  }

  // One long-lived sampler instead of spawning helpers every second.
  Process {
    id: statsProc
    command: ["bash", root.statsScript]
    running: true
    stdout: SplitParser {
      onRead: function(line) { root.readStats(line) }
    }
  }

  // Restart the sampler if it ever exits (e.g. shell resumed from suspend).
  Timer {
    interval: 5000
    repeat: true
    running: true
    onTriggered: if (!statsProc.running) statsProc.running = true
  }

  // --- system event reactions (syswatch.py) ---------------------------------
  function pushEvent(kind, label) {
    if (!root.hudReady || root.openingActive) return
    root.eventKind = String(kind || "")
    root.eventLabel = String(label || "")
    root.eventPulse += 1
  }

  // --- low battery reminder (< 20%, not charging) ---------------------------
  function applyBatteryState(pct, status, level) {
    root.sysBatteryPercent = pct
    root.sysBatteryStatus = String(status || "")
    root.sysBatteryLevel = String(level || "ok")
    root.evaluateBatteryReminder()
  }

  function evaluateBatteryReminder() {
    var pct = root.sysBatteryPercent
    var status = root.sysBatteryStatus
    var low = pct >= 0 && pct < 20 && status !== "charging" && status !== "full"
    if (low && !root.batteryAlerted) {
      root.batteryAlerted = true
      root.requestBatteryNotice()
      batteryRepeatTimer.restart()
    } else if (!low && root.batteryAlerted) {
      root.batteryAlerted = false
      root.pendingBatteryNotice = false
      batteryRepeatTimer.stop()
    }
  }

  function requestBatteryNotice() {
    root.batteryNoticePercent = root.sysBatteryPercent
    if (!root.hudReady || root.openingActive || root.noticeActive
        || root.trackNoticeActive || root.batteryNoticeActive) {
      root.pendingBatteryNotice = true
      return
    }
    root.pendingBatteryNotice = false
    root.batteryNoticeActive = true
  }

  function readSyswatchLine(line) {
    var parts = String(line || "").trim().split(/\s+/)
    if (parts.length < 2) return
    var isEvent = parts[0] === "event"
    if (!isEvent && parts[0] !== "state") return
    var kind = parts[1]
    if (kind === "volume" || kind === "brightness") {
      var v = parseInt(parts[2], 10)
      if (!isFinite(v)) return
      v = Math.max(0, Math.min(100, v))
      if (kind === "volume") root.sysVolume = v
      else root.sysBrightness = v
      if (isEvent) root.pushEvent(kind, kind.toUpperCase() + " " + v + "%")
      return
    }
    if (kind === "mic" || kind === "cam") {
      var on = parseInt(parts[2], 10) === 1
      if (kind === "mic") root.sysMic = on
      else root.sysCam = on
      if (isEvent) {
        if (kind === "mic") root.pushEvent("mic", on ? "MIC ON" : "MIC OFF")
        else root.pushEvent("cam", on ? "CAMERA ON" : "CAMERA OFF")
      }
      return
    }
    if (kind === "battery") {
      var pct = parseInt(parts[2], 10)
      if (!isFinite(pct)) return
      pct = Math.max(0, Math.min(100, pct))
      var status = String(parts[3] || "unknown")
      var level = String(parts[4] || "ok")
      root.realBatteryPercent = pct
      root.realBatteryStatus = status
      root.realBatteryLevel = level
      if (!root.batteryPreview) root.applyBatteryState(pct, status, level)
      if (isEvent) {
        var label
        if (level === "critical") label = "BATTERY CRITICAL " + pct + "%"
        else if (level === "low") label = "BATTERY LOW " + pct + "%"
        else if (status === "charging") label = "CHARGING " + pct + "%"
        else label = "BATTERY " + pct + "%"
        root.pushEvent("battery", label)
      }
      return
    }
    if (kind === "power") {
      var mode = String(parts[2] || "").toLowerCase()
      if (mode !== "power-saver" && mode !== "balanced" && mode !== "performance") return
      root.realPowerMode = mode
      if (!root.powerPreview) root.sysPowerMode = mode
      return
    }
    if (isEvent && kind === "screenshot") root.pushEvent("screenshot", "SCREENSHOT CAPTURED")
    else if (isEvent && kind === "notification") root.pushEvent("notification", "NOTIFICATION")
  }

  Process {
    id: syswatchProc
    command: ["python3", root.sysScript]
    running: true
    stdout: SplitParser {
      onRead: function(line) { root.readSyswatchLine(line) }
    }
  }

  Timer {
    interval: 5000
    repeat: true
    running: true
    onTriggered: if (!syswatchProc.running) syswatchProc.running = true
  }

  // --- media track-change toast (MPRIS via playerctl) -----------------------
  function readMediaText(raw) {
    var line = String(raw || "").trim()
    if (line.length === 0 || line.indexOf("No players found") >= 0) {
      root.mediaTitle = ""
      root.mediaArtist = ""
      root.mediaAlbum = ""
      root.mediaStatus = ""
      root.mediaKey = ""
      root.mediaPrimed = true
      return
    }
    // trim() drops the trailing tab when album is empty, so require 3 fields.
    var parts = line.split(/\t/)
    if (parts.length < 3) return
    var status = String(parts[0] || "").trim()
    var artist = String(parts[1] || "").trim()
    var title = String(parts[2] || "").trim()
    var album = String(parts[3] || "").trim()
    if (status.length === 0) return
    root.mediaStatus = status
    root.mediaTitle = title
    root.mediaArtist = artist
    root.mediaAlbum = album
    var key = artist + "\u0001" + title + "\u0001" + album
    var playing = status.toLowerCase() === "playing" && title.length > 0
    if (!root.mediaPrimed) {
      root.mediaPrimed = true
      root.mediaKey = key
      return
    }
    // Only claim a new key once it actually plays, so a track that changed
    // while paused still toasts when playback resumes.
    if (playing && key !== root.mediaKey) {
      root.mediaKey = key
      root.queueTrackToast(title, artist, album)
    }
  }

  function queueTrackToast(title, artist, album) {
    root.trackTitle = String(title || "")
    root.trackArtist = String(artist || "")
    root.trackAlbum = String(album || "")
    if (!root.hudReady || root.openingActive || root.noticeActive
        || root.batteryNoticeActive) {
      root.pendingTrackToast = "1"
      return
    }
    root.pendingTrackToast = ""
    if (root.trackNoticeActive) {
      root.trackNoticeActive = false
      Qt.callLater(function() {
        if (root.hudReady && !root.openingActive && !root.noticeActive
            && !root.batteryNoticeActive) root.trackNoticeActive = true
        else root.pendingTrackToast = "1"
      })
    } else {
      root.trackNoticeActive = true
    }
  }

  function maybeShowPendingTrack() {
    if (!root.hudReady || root.openingActive || root.noticeActive) return
    if (root.pendingTrackToast.length > 0 && !root.trackNoticeActive
        && !root.batteryNoticeActive) {
      root.pendingTrackToast = ""
      root.trackNoticeActive = true
      return
    }
    if (root.pendingBatteryNotice && !root.batteryNoticeActive
        && !root.trackNoticeActive) {
      root.pendingBatteryNotice = false
      root.batteryNoticeActive = true
    }
  }

  Process {
    id: mediaProc
    command: ["python3", root.mediaScript]
    running: true
    stdout: SplitParser {
      onRead: function(line) { root.readMediaText(line) }
    }
  }

  Timer {
    interval: 5000
    repeat: true
    running: true
    onTriggered: if (!mediaProc.running) mediaProc.running = true
  }

  // --- audio waveform -------------------------------------------------------
  // cava reads the default sink's monitor (source = auto) and emits one line
  // of 32 ASCII bar heights (0..100, ';' separated) per frame at 30 fps. All
  // zeroes while nothing is audible, so any non-trivial bar means audio is
  // playing. A short hold keeps the ring from flickering between beats.
  function readWaveLine(line) {
    var parts = String(line || "").split(";")
    if (parts.length < 8) return false
    var bars = []
    var peak = 0
    for (var i = 0; i < parts.length; i++) {
      var raw = parts[i]
      if (raw === "") continue
      var v = parseFloat(raw)
      if (!isFinite(v) || v < 0) v = 0
      if (v > 100) v = 100
      bars.push(v / 100)
      if (v > peak) peak = v
    }
    if (bars.length < 8) return false
    root.audioBars = bars
    root.audioPeak = peak / 100
    if (peak >= 3) {
      if (!root.audioActive) root.audioActive = true
      audioIdleTimer.restart()
    }
    return true
  }

  Process {
    id: waveProc
    command: ["cava", "-p", root.waveConfig]
    running: true
    stdout: SplitParser {
      onRead: function(line) { root.readWaveLine(line) }
    }
  }

  Timer {
    id: audioIdleTimer
    interval: 700
    repeat: false
    onTriggered: {
      root.audioActive = false
      root.audioPeak = 0
    }
  }

  // Restart the visualizer if cava exits or cannot start.
  Timer {
    interval: 3000
    repeat: true
    running: true
    onTriggered: {
      if (!waveProc.running) waveProc.running = true
    }
  }

  // --- internet connectivity -------------------------------------------------
  function readOnlineLine(line) {
    var parts = String(line || "").trim().split(/\s+/)
    if (parts.length < 2 || parts[0] !== "online") return
    var on = parts[1] === "1"
    if (!root.netPrimed) {
      // First sample is the startup state, not a transition: adopt it silently.
      root.netSuppressNotice = true
      root.netPrimed = true
      root.netDetected = on
      root.netSuppressNotice = false
      return
    }
    root.netDetected = on
  }

  function restartOnlineWatcher() {
    if (!onlineProc) return
    if (!onlineProc.running) {
      onlineProc.running = true
      return
    }
    onlineProc.running = false
    Qt.callLater(function() { onlineProc.running = true })
  }

  Process {
    id: onlineProc
    // Default local-only: no packets leave the machine unless the user opts
    // into the external reachability check (`onlineCheck`).
    command: ["python3", root.onlineScript, root.cfgOnlineCheck ? "--external" : "--local"]
    running: true
    stdout: SplitParser {
      onRead: function(line) { root.readOnlineLine(line) }
    }
  }

  onCfgOnlineCheckChanged: if (root.settingsLoaded) root.restartOnlineWatcher()

  Timer {
    interval: 5000
    repeat: true
    running: true
    onTriggered: if (!onlineProc.running) onlineProc.running = true
  }

  // --- opening greeting -----------------------------------------------------
  // session.py emits "host <name>" and "event boot" / "event welcome <secs>"
  // based on boot_id, logind PrepareForSleep and the Omarchy lockscreen state.
  function readSessionLine(line) {
    var parts = String(line || "").trim().split(/\s+/)
    if (parts.length < 2) return
    if (parts[0] === "host") {
      root.hostName = parts[1]
      return
    }
    if (parts[0] !== "event") return
    if (parts[1] === "boot") {
      root.queueOpening("boot", 0)
    } else if (parts[1] === "welcome") {
      var away = parseFloat(parts[2] || "0")
      root.queueOpening("welcome", isFinite(away) ? Math.max(0, Math.round(away)) : 0)
    }
  }

  function hideHudForOpening() {
    startupRevealTimer.stop()
    revealDelayTimer.stop()
    pendingNoticeTimer.stop()
    hudRevealAnim.stop()
    root.noticeActive = false
    root.hudReady = false
    root.hudReveal = 0
  }

  function revealHud() {
    if (root.hudReady) return
    root.hudReady = true
    root.hudReveal = 0
    hudRevealAnim.restart()
    if (root.pendingNetNotice.length > 0) pendingNoticeTimer.restart()
    else trackPendingTimer.restart()
  }

  function showNetNotice(online) {
    var mode = online ? "online" : "offline"
    if (!root.hudReady || root.openingActive) {
      root.pendingNetNotice = mode
      return
    }
    root.pendingNetNotice = ""
    if (root.trackNoticeActive) {
      root.trackNoticeActive = false
      root.pendingTrackToast = "1"
    }
    if (root.batteryNoticeActive) {
      root.batteryNoticeActive = false
      root.pendingBatteryNotice = root.batteryAlerted
    }
    root.noticeMode = mode
    if (mode === "online") {
      root.systemUpdates = -1
      root.refreshUpdates()
    }
    if (root.noticeActive) {
      root.noticeActive = false
      Qt.callLater(function() {
        if (root.hudReady && !root.openingActive) root.noticeActive = true
      })
    } else {
      root.noticeActive = true
    }
  }

  onNetOnlineChanged: {
    if (root.netPrimed && !root.netSuppressNotice) root.showNetNotice(root.netOnline)
  }

  function finishOpening() {
    root.openingActive = false
    revealDelayTimer.restart()
  }

  function queueOpening(kind, seconds) {
    root.hideHudForOpening()
    root.pendingOpeningMode = kind
    root.pendingOpeningSeconds = seconds
    openingDelayTimer.interval = kind === "boot" ? 900 : 150
    openingDelayTimer.restart()
  }

  function refreshUpdates() {
    if (updatesProc.running) {
      root.updatesBusy = true
      return
    }
    root.updatesBusy = true
    updatesProc.running = true
  }

  function showOpening(kind, seconds) {
    root.hideHudForOpening()
    root.openingMode = kind === "welcome" ? "welcome" : "boot"
    root.openingAwaySeconds = Math.max(0, Math.round(Number(seconds) || 0))
    root.openingUpdates = 0
    root.openingSummary = ""
    root.openingSummaryReady = false
    summaryTimeout.restart()
    if (!todayProc.running) todayProc.running = true
    if (root.openingActive) {
      root.openingActive = false
      Qt.callLater(function() { root.openingActive = true })
    } else {
      root.openingActive = true
    }
    root.refreshUpdates()
  }

  Timer {
    id: openingDelayTimer
    interval: 900
    repeat: false
    onTriggered: root.showOpening(root.pendingOpeningMode, root.pendingOpeningSeconds)
  }

  // Silent shell restart (no opening): show Oma_HUD after the startup grace.
  // If session.py queues a boot/welcome opening first, this timer is stopped.
  Timer {
    id: startupRevealTimer
    interval: 1200
    repeat: false
    onTriggered: root.revealHud()
  }

  // 0.5 s pause after the greeting disappears before Oma_HUD returns.
  Timer {
    id: revealDelayTimer
    interval: 500
    repeat: false
    onTriggered: root.revealHud()
  }


  NumberAnimation {
    id: hudRevealAnim
    target: root
    property: "hudReveal"
    from: 0
    to: 1
    duration: root.effectiveReduceMotion ? 1 : 520
    easing.type: Easing.OutCubic
  }

  Process {
    id: sessionProc
    command: ["python3", root.sessionScript]
    running: true
    stdout: SplitParser {
      onRead: function(line) { root.readSessionLine(line) }
    }
  }

  Timer {
    interval: 5000
    repeat: true
    running: true
    onTriggered: if (!sessionProc.running) sessionProc.running = true
  }

  Process {
    id: updatesProc
    command: ["bash", root.updatesScript]
    running: false
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        var n = parseInt(String(text || "").trim(), 10)
        if (!isFinite(n) || n < 0) n = 0
        root.updatesBusy = false
        root.systemUpdates = n
        if (root.openingActive) root.openingUpdates = n
      }
    }
  }

  // Opening summary line: optional weather · battery · agent (today.py).
  Process {
    id: todayProc
    command: ["python3", root.todayScript, root.cfgWeatherLookup ? "--weather" : "--local"]
    running: false
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        summaryTimeout.stop()
        var line = String(text || "").trim().split(/\r?\n/)[0]
        root.openingSummary = line
        root.openingSummaryReady = true
      }
    }
  }

  Timer {
    id: summaryTimeout
    interval: 6200
    repeat: false
    onTriggered: root.openingSummaryReady = true
  }

  Timer {
    id: pendingNoticeTimer
    interval: 1100
    repeat: false
    onTriggered: {
      var mode = root.pendingNetNotice
      root.pendingNetNotice = ""
      if (mode.length > 0) root.showNetNotice(mode === "online")
    }
  }

  Timer {
    id: trackPendingTimer
    interval: 900
    repeat: false
    onTriggered: root.maybeShowPendingTrack()
  }

  // Re-remind every 5 minutes while the battery stays below 20% and unplugged.
  Timer {
    id: batteryRepeatTimer
    interval: 300000
    repeat: true
    running: false
    onTriggered: {
      if (root.batteryAlerted) root.requestBatteryNotice()
    }
  }

  // --- monitor / geometry ---------------------------------------------------

  function monitorAt(px, py) {
    var monitors = Hyprland.monitors.values
    for (var i = 0; i < monitors.length; i++) {
      var monitor = monitors[i]
      if (!monitor || !(monitor.width > 0) || !(monitor.height > 0)) continue
      if (px >= monitor.x && px < monitor.x + monitor.width && py >= monitor.y && py < monitor.y + monitor.height) return monitor
    }
    return null
  }

  // Effective anchor: the temporary centered spot wins over the persisted
  // x/y while the focused workspace is empty.
  readonly property int anchorX: root.centered ? root.centeredX : root.cfgX
  readonly property int anchorY: root.centered ? root.centeredY : root.cfgY
  onAnchorXChanged: geometryEvalTimer.restart()
  onAnchorYChanged: geometryEvalTimer.restart()

  // x/y are the companion's top-left in layout coordinates; the monitor that
  // holds that point hosts the surface, and the margins are measured from it.
  readonly property var targetMonitor: {
    var monitor = root.monitorAt(root.anchorX, root.anchorY)
    if (monitor) return monitor
    if (Hyprland.focusedMonitor) return Hyprland.focusedMonitor
    var monitors = Hyprland.monitors.values
    return monitors.length > 0 ? monitors[0] : null
  }

  readonly property var targetScreen: {
    var monitor = root.targetMonitor
    var screens = Quickshell.screens
    if (monitor && monitor.name) {
      for (var i = 0; i < screens.length; i++)
        if (screens[i].name === monitor.name) return screens[i]
    }
    return screens.length > 0 ? screens[0] : null
  }

  readonly property int monitorX: root.targetMonitor ? root.targetMonitor.x : 0
  readonly property int monitorY: root.targetMonitor ? root.targetMonitor.y : 0
  readonly property int monitorWidth: root.targetMonitor && root.targetMonitor.width > 0 ? root.targetMonitor.width
    : (root.targetScreen ? root.targetScreen.width : root.effectiveSize)
  readonly property int monitorHeight: root.targetMonitor && root.targetMonitor.height > 0 ? root.targetMonitor.height
    : (root.targetScreen ? root.targetScreen.height : root.effectiveSize)

  // Displayed square edge; the PanelWindow, margins, hit-test and HUD
  // baseRadius all follow this while a size/position transition runs.
  readonly property int windowSize: Math.max(1, Math.round(root.animInit ? root.animSize : root.effectiveSize))
  readonly property int maxMarginX: Math.max(0, root.monitorWidth - root.windowSize)
  readonly property int maxMarginY: Math.max(0, root.monitorHeight - root.windowSize)
  readonly property int desiredX: root.dragging ? root.dragX : (root.animInit ? Math.round(root.animX) : root.anchorX)
  readonly property int desiredY: root.dragging ? root.dragY : (root.animInit ? Math.round(root.animY) : root.anchorY)
  readonly property int marginX: Math.round(root.clampValue(root.desiredX - root.monitorX, 0, root.maxMarginX))
  readonly property int marginY: Math.round(root.clampValue(root.desiredY - root.monitorY, 0, root.maxMarginY))
  readonly property int windowX: root.monitorX + root.marginX
  readonly property int windowY: root.monitorY + root.marginY

  // --- workspace visibility -------------------------------------------------

  readonly property var monitorWorkspace: root.targetMonitor ? root.targetMonitor.activeWorkspace : null

  // With allWorkspaces off the companion belongs to the workspace it was on
  // when that was turned off, so switching away hides it and coming back
  // shows it again.
  function captureHomeWorkspace() {
    var workspace = root.monitorWorkspace || Hyprland.focusedWorkspace
    if (workspace && workspace.id > 0) root.homeWorkspaceId = workspace.id
  }

  readonly property bool onHomeWorkspace: {
    var focused = Hyprland.focusedWorkspace
    if (!focused) return true
    if (root.homeWorkspaceId > 0) return focused.id === root.homeWorkspaceId
    return !!root.monitorWorkspace && root.monitorWorkspace.id === focused.id
  }

  readonly property bool shown: root.cfgVisible && root.targetMonitor !== null
    && (root.cfgAllWorkspaces || root.onHomeWorkspace)

  onCfgAllWorkspacesChanged: if (!root.cfgAllWorkspaces) root.captureHomeWorkspace()
  onMonitorWorkspaceChanged: if (root.homeWorkspaceId < 0) root.captureHomeWorkspace()

  // --- center on empty workspace --------------------------------------------

  // A workspace is empty when no normal toplevel lives on it (layer surfaces
  // such as the bar or this companion do not count). Special workspaces
  // (negative ids) are ignored.
  readonly property bool activeWorkspaceEmpty: {
    var ws = Hyprland.focusedWorkspace
    if (!ws || ws.id <= 0) return false
    var model = ws.toplevels
    if (!model) return false
    var vals = model.values
    return !!vals && vals.length === 0
  }

  // Empty-workspace disassembly gets a larger default footprint (500 px),
  // regardless of the configured size. Only applies while disassembled on an
  // empty workspace; assembled or non-empty workspaces use cfgSize.
  readonly property int emptyDisassembleSize: 500
  // The target mode decides the target footprint, so the move to center is
  // sized for the disassembled (500 px) state before the mode actually flips.
  readonly property bool targetAssembled: root.pendingAssembled >= 0 ? root.pendingAssembled === 1 : root.cfgAssembled
  readonly property bool useEmptyDisassembleSize: root.activeWorkspaceEmpty && !root.targetAssembled
  readonly property int effectiveSize: root.useEmptyDisassembleSize ? root.emptyDisassembleSize : root.cfgSize

  function centerOnFocusedMonitor() {
    var ws = Hyprland.focusedWorkspace
    var mon = (ws && ws.monitor) ? ws.monitor : Hyprland.focusedMonitor
    if (!mon) mon = root.targetMonitor
    if (!mon) return null
    var mw = mon.width > 0 ? mon.width : root.monitorWidth
    var mh = mon.height > 0 ? mon.height : root.monitorHeight
    return {
      x: Math.round(mon.x + (mw - root.effectiveSize) / 2),
      y: Math.round(mon.y + (mh - root.effectiveSize) / 2)
    }
  }

  function updateCentering() {
    if (root.dragging) return
    if (!root.cfgCenterOnEmpty) {
      root.centered = false
      return
    }
    if (root.activeWorkspaceEmpty) {
      var c = root.centerOnFocusedMonitor()
      if (!c) return
      root.centeredX = c.x
      root.centeredY = c.y
      root.centered = true
    } else {
      root.centered = false
    }
  }

  function geometryTargetKey() {
    return root.anchorX + ":" + root.anchorY + ":" + root.effectiveSize
  }

  function cancelGeometryFade() {
    holdTimer.stop()
    gapTimer.stop()
    fadeOutAnim.stop()
    fadeInAnim.stop()
    sizeAnim.stop()
    root.transitionActive = false
    root.transitionPhase = "idle"
    root.transitionTargetKey = ""
    root.transitionFade = 1
  }

  function snapGeometry() {
    sizeAnim.stop()
    root.animX = root.anchorX
    root.animY = root.anchorY
    root.animSize = root.effectiveSize
    root.animInit = true
  }

  function commitPendingMode() {
    if (root.pendingAssembled < 0) return
    var value = root.pendingAssembled === 1
    // Apply the actual mode before clearing the pending marker so the target
    // size/anchor stay stable through the switch.
    if (root.cfgAssembled !== value) {
      root.cfgAssembled = value
      root.persist("assembled", value ? "true" : "false")
    }
    root.pendingAssembled = -1
  }

  function startFadeOut() {
    fadeInAnim.stop()
    root.transitionPhase = "fadeout"
    fadeOutAnim.from = root.transitionFade
    fadeOutAnim.to = 0
    fadeOutAnim.duration = Math.max(60, Math.round(160 * root.transitionFade))
    fadeOutAnim.start()
  }

  function startFadeInNow() {
    fadeOutAnim.stop()
    root.transitionPhase = "fadein"
    fadeInAnim.from = root.transitionFade
    fadeInAnim.to = 1
    fadeInAnim.duration = Math.max(80, Math.round(200 * (1 - root.transitionFade)))
    fadeInAnim.start()
  }

  function evaluateGeometry() {
    if (root.dragging) return
    if (!root.animInit || root.effectiveReduceMotion) {
      root.cancelGeometryFade()
      root.snapGeometry()
      if (root.pendingAssembled >= 0) root.commitPendingMode()
      return
    }
    var key = root.geometryTargetKey()
    if (root.transitionActive) {
      if (key === root.transitionTargetKey) return
      root.transitionTargetKey = key
      var matchesShown = Math.abs(root.anchorX - root.animX) <= 0.5
        && Math.abs(root.anchorY - root.animY) <= 0.5
        && Math.abs(root.effectiveSize - root.animSize) <= 0.5
      if (matchesShown) {
        root.commitPendingMode()
        if (root.transitionPhase === "hold") root.cancelGeometryFade()
        else if (root.transitionPhase === "fadeout") root.startFadeInNow()
        // gap: let the 200 ms gap finish; fadein: already heading to shown spot
        return
      }
      if (root.transitionPhase === "fadein") root.startFadeOut()
      else if (root.transitionPhase === "gap") {
        if (root.pendingAssembled === 1) root.commitPendingMode()
        root.snapGeometry()
      }
      // hold/fadeout keep running; commit+snap at fadeout end reads latest target
      return
    }
    var posChanged = Math.abs(root.anchorX - root.animX) > 0.5
      || Math.abs(root.anchorY - root.animY) > 0.5
    var sizeChanged = Math.abs(root.effectiveSize - root.animSize) > 0.5
    if (!posChanged && root.pendingAssembled >= 0) {
      // Already at the target spot (e.g. centerOnEmpty off, or dragged there):
      // the mode change can happen right here.
      root.commitPendingMode()
    }
    if (posChanged) {
      sizeAnim.stop()
      root.transitionActive = true
      root.transitionTargetKey = key
      root.transitionPhase = "hold"
      // Coming from a workspace into an empty one: 300 ms hold first. Going
      // back to a filled workspace: no hold, disappear immediately.
      holdTimer.interval = root.activeWorkspaceEmpty ? 300 : 0
      holdTimer.restart()
      return
    }
    if (sizeChanged) {
      sizeAnim.stop()
      sizeAnim.from = root.animSize
      sizeAnim.to = root.effectiveSize
      sizeAnim.start()
    }
  }

  // Coalesce the anchor/size signals that fire in the same tick (mode change
  // then centering) into one transition with the final target.
  Timer {
    id: geometryEvalTimer
    interval: 0
    repeat: false
    onTriggered: root.evaluateGeometry()
  }

  // 1) Hold briefly at the old spot so the move is a clear disappear/reappear.
  Timer {
    id: holdTimer
    interval: 300
    repeat: false
    onTriggered: {
      if (!root.transitionActive || root.transitionPhase !== "hold") return
      root.startFadeOut()
    }
  }

  NumberAnimation {
    id: fadeOutAnim
    target: root
    property: "transitionFade"
    duration: 160
    easing.type: Easing.InQuad
    onFinished: {
      if (!root.transitionActive || root.transitionPhase !== "fadeout") return
      root.transitionFade = 0
      // Returning to a filled workspace: commit the assembled mode here so the
      // HUD reappears already assembled. Going to an empty workspace keeps the
      // current (assembled) mode through the fade-in at center; the pending
      // disassemble is committed once the HUD is visible at center.
      if (root.pendingAssembled === 1) root.commitPendingMode()
      root.snapGeometry()
      root.transitionPhase = "gap"
      gapTimer.restart()
    }
  }

  // 2) Stay fully invisible for 200 ms with the new position+size already set,
  // then fade back in.
  Timer {
    id: gapTimer
    interval: 200
    repeat: false
    onTriggered: {
      if (!root.transitionActive || root.transitionPhase !== "gap") return
      root.startFadeInNow()
    }
  }

  NumberAnimation {
    id: fadeInAnim
    target: root
    property: "transitionFade"
    duration: 200
    easing.type: Easing.OutQuad
    onFinished: {
      if (!root.transitionActive || root.transitionPhase !== "fadein") return
      root.transitionFade = 1
      root.transitionActive = false
      root.transitionPhase = "idle"
      root.transitionTargetKey = ""
      // HUD is now visible at center: apply the deferred disassemble so it
      // morphs assembled -> disassembled right there.
      if (root.pendingAssembled >= 0) root.commitPendingMode()
    }
  }

  NumberAnimation {
    id: sizeAnim
    target: root
    property: "animSize"
    duration: 220
    easing.type: Easing.InOutCubic
    onFinished: {
      if (root.animInit && !root.dragging && !root.transitionActive)
        root.animSize = root.effectiveSize
    }
  }

  // Auto mode on workspace transitions: empty workspace prefers disassembled,
  // non-empty prefers assembled. Only runs when the focused workspace or its
  // emptiness actually changes, so the user can still toggle freely afterwards
  // and the saved mode at startup is never overridden. Special workspaces are
  // ignored.
  function updateWorkspaceAutomation() {
    var ws = Hyprland.focusedWorkspace
    if (!ws || ws.id <= 0) return
    var id = ws.id
    var empty = root.activeWorkspaceEmpty
    if (!root.workspaceStatePrimed) {
      root.workspaceStatePrimed = true
      root.lastWorkspaceId = id
      root.lastWorkspaceEmpty = empty
      return
    }
    var changed = id !== root.lastWorkspaceId || empty !== root.lastWorkspaceEmpty
    root.lastWorkspaceId = id
    root.lastWorkspaceEmpty = empty
    if (!changed || !root.cfgAutoAssemble) return
    if (empty) {
      root.pendingAssembled = root.cfgAssembled ? 0 : -1
    } else {
      root.pendingAssembled = root.cfgAssembled ? -1 : 1
    }
    geometryEvalTimer.restart()
  }

  // Defer briefly so Hyprland's workspace/toplevel models have settled after
  // the raw event that triggered this.
  Timer {
    id: centerEvalTimer
    interval: 60
    repeat: false
    onTriggered: {
      // Queue the workspace mode switch (committed once the HUD has moved and
      // faded in place) and update the target position in the same tick.
      root.updateWorkspaceAutomation()
      root.updateCentering()
    }
  }

  Connections {
    target: Hyprland
    function onRawEvent(event) {
      var name = event && event.name ? event.name : ""
      if (name === "workspace" || name === "focusedmon" || name === "openwindow"
          || name === "closewindow" || name === "movewindow" || name === "movewindowv2"
          || name === "activewindow" || name === "activespecial"
          || name === "createworkspace" || name === "destroyworkspace") {
        centerEvalTimer.restart()
      }
    }
  }

  onActiveWorkspaceEmptyChanged: centerEvalTimer.restart()
  onCfgCenterOnEmptyChanged: centerEvalTimer.restart()
  onCfgSizeChanged: if (root.centered) centerEvalTimer.restart()
  onEffectiveSizeChanged: {
    if (root.centered) root.updateCentering()
    geometryEvalTimer.restart()
  }
  onMonitorWidthChanged: if (root.centered) centerEvalTimer.restart()
  onMonitorHeightChanged: if (root.centered) centerEvalTimer.restart()

  // --- input gating ---------------------------------------------------------

  readonly property bool topLayer: root.cfgLayer === "top"
  readonly property bool inputActive: root.hudReady && (!root.topLayer || root.hoverArmed || root.dragging)
  readonly property bool polling: root.topLayer && root.shown && root.hudReady && !root.dragging
  readonly property bool cursorInside: root.cursorX >= root.windowX && root.cursorX < root.windowX + root.windowSize
    && root.cursorY >= root.windowY && root.cursorY < root.windowY + root.windowSize
  onCursorInsideChanged: if (root.cursorInside && root.hudReady && !root.dragging) root.playSound("hover")

  onTopLayerChanged: {
    root.hoverArmed = false
    hoverTimer.stop()
  }

  // Hyprland only moves pointer focus on pointer motion or when a surface
  // maps. If the pointer rests still for the whole hover delay, the mask turns
  // clickable but a click without the slightest motion would still reach the
  // window below. Briefly unmap/remap the surface at the moment it arms so
  // the compositor hands pointer focus to the companion right away.
  onHoverArmedChanged: {
    if (!root.hoverArmed || !root.topLayer || root.dragging) return
    root.remapHold = true
    Qt.callLater(function() { root.remapHold = false })
  }

  onPollingChanged: if (root.polling) root.requestCursor()

  function requestCursor() {
    if (!cursorProc.running) cursorProc.running = true
  }

  function noteCursor(px, py) {
    root.cursorX = px
    root.cursorY = py
    if (!root.topLayer || root.dragging) return
    if (root.cursorInside) {
      if (!root.hoverArmed && !hoverTimer.running) hoverTimer.start()
    } else {
      hoverTimer.stop()
      root.hoverArmed = false
    }
  }

  function requestDragCursor() {
    if (!root.pressTracking) return
    if (root.dragCursorInFlight || dragCursorSocket.connected) return
    root.dragCursorBuffer = ""
    root.dragCursorInFlight = true
    dragCursorSocket.connected = true
  }

  function applyDragCursor(px, py) {
    if (!root.pressTracking) return
    root.cursorX = px
    root.cursorY = py
    var dx = px - root.pressGlobalX
    var dy = py - root.pressGlobalY
    if (!root.pressMoved) {
      if (Math.abs(dx) + Math.abs(dy) < 4) return
      root.pressMoved = true
      root.moveTo(root.pressMarginX + dx, root.pressMarginY + dy)
      return
    }
    root.dragX = root.monitorX + Math.round(root.clampValue(root.pressMarginX + dx, 0, root.maxMarginX))
    root.dragY = root.monitorY + Math.round(root.clampValue(root.pressMarginY + dy, 0, root.maxMarginY))
  }

  function beginPress(mouseX, mouseY) {
    root.pressTracking = true
    root.pressMoved = false
    root.pressGlobalX = root.windowX + mouseX
    root.pressGlobalY = root.windowY + mouseY
    root.pressMarginX = root.marginX
    root.pressMarginY = root.marginY
    root.dragCursorBuffer = ""
    root.requestDragCursor()
  }

  function endPress() {
    root.pressTracking = false
    root.pressMoved = false
    root.dragCursorBuffer = ""
    root.dragCursorInFlight = false
    if (dragCursorSocket.connected) dragCursorSocket.connected = false
  }

  Process {
    id: cursorProc
    command: ["hyprctl", "cursorpos", "-j"]
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: {
        var parsed = null
        try {
          parsed = JSON.parse(text)
        } catch (error) {
          parsed = null
        }
        if (!parsed || typeof parsed !== "object") return
        var px = Number(parsed.x)
        var py = Number(parsed.y)
        if (!isFinite(px) || !isFinite(py)) return
        root.noteCursor(px, py)
      }
    }
  }

  Timer {
    id: cursorTimer
    interval: root.inputActive ? 500 : 200
    repeat: true
    running: root.polling
    onTriggered: root.requestCursor()
  }

  // Global pointer stream while a click/drag is in progress. Hyprland closes
  // its request socket after each reply, so each poll is a tiny connect/query.
  Socket {
    id: dragCursorSocket
    path: root.hyprRequestSocket
    parser: SplitParser {
      onRead: function(line) {
        root.dragCursorBuffer += String(line) + "\n"
        if (String(line).trim() !== "}") return
        var parsed = null
        try {
          parsed = JSON.parse(root.dragCursorBuffer)
        } catch (error) {
          parsed = null
        }
        root.dragCursorBuffer = ""
        root.dragCursorInFlight = false
        dragCursorSocket.connected = false
        if (!parsed || typeof parsed !== "object") return
        var px = Number(parsed.x)
        var py = Number(parsed.y)
        if (!isFinite(px) || !isFinite(py)) return
        root.applyDragCursor(px, py)
      }
    }
    onConnectionStateChanged: {
      if (connected) {
        root.dragCursorBuffer = ""
        write("j/cursorpos")
        flush()
      } else {
        root.dragCursorInFlight = false
      }
    }
  }

  Timer {
    id: dragCursorTimer
    interval: 8
    repeat: true
    running: root.pressTracking && !root.dragCursorInFlight
    onTriggered: root.requestDragCursor()
  }

  Timer {
    id: hoverTimer
    interval: Math.max(0, root.cfgHoverDelay)
    repeat: false
    onTriggered: {
      if (root.topLayer && !root.dragging && root.cursorInside) root.hoverArmed = true
    }
  }

  // --- writes ---------------------------------------------------------------

  function persist(key, value) {
    Quickshell.execDetached([root.settingsBin, "set", String(key), String(value)])
  }

  function setAssembled(value) {
    // Manual toggle/IPC wins over a pending workspace mode change.
    root.pendingAssembled = -1
    if (root.cfgAssembled !== value) {
      root.cfgAssembled = value
      root.persist("assembled", value ? "true" : "false")
    }
    geometryEvalTimer.restart()
  }

  function toggleAssembled() {
    root.setAssembled(!root.cfgAssembled)
  }

  function moveTo(marginLeft, marginTop) {
    root.cancelGeometryFade()
    root.animSize = root.effectiveSize
    root.animInit = true
    root.dragX = root.monitorX + Math.round(root.clampValue(marginLeft, 0, root.maxMarginX))
    root.dragY = root.monitorY + Math.round(root.clampValue(marginTop, 0, root.maxMarginY))
    // Dragging takes over from any transition immediately.
    root.animX = root.dragX
    root.animY = root.dragY
    root.dragging = true
  }

  function finishDrag() {
    if (!root.dragging) return
    var nextX = root.windowX
    var nextY = root.windowY
    var size = root.effectiveSize
    // Edge/corner snapping: within 32 px of a monitor edge (or corner) the
    // window snaps flush to it.
    var mon = root.monitorAt(nextX + size * 0.5, nextY + size * 0.5)
      || root.monitorAt(nextX, nextY)
      || root.targetMonitor
    if (mon && mon.width > 0 && mon.height > 0) {
      var maxX = Math.max(0, mon.width - size)
      var maxY = Math.max(0, mon.height - size)
      var localX = root.clampValue(nextX - mon.x, 0, maxX)
      var localY = root.clampValue(nextY - mon.y, 0, maxY)
      var snapDist = 32
      if (localX <= snapDist) localX = 0
      else if (maxX - localX <= snapDist) localX = maxX
      if (localY <= snapDist) localY = 0
      else if (maxY - localY <= snapDist) localY = maxY
      nextX = Math.round(mon.x + localX)
      nextY = Math.round(mon.y + localY)
    }
    // Keep the settings-derived position in step before the window stops
    // following the pointer, so the surface never jumps back for a frame.
    root.cfgX = nextX
    root.cfgY = nextY
    // Dragging while centered means the user picked this spot on purpose; stay
    // there instead of snapping back to center or to the pre-center position.
    root.centered = false
    root.animX = nextX
    root.animY = nextY
    root.animSize = size
    root.animInit = true
    root.dragging = false
    geometryEvalTimer.restart()
    if (mon && mon.name && mon.width > 0 && mon.height > 0) {
      Quickshell.execDetached([root.settingsBin, "remember-position", String(mon.name),
        String(mon.x), String(mon.y), String(nextX), String(nextY)])
    } else {
      root.persist("x", nextX)
      root.persist("y", nextY)
    }
  }

  function cancelDrag() {
    root.dragging = false
    geometryEvalTimer.restart()
  }

  // --- per-monitor position memory / corner snapping -------------------------
  // positions[monitorName] stores { left, top, x, y }: the monitor layout origin
  // at save time plus the global window position. On startup the saved offset
  // inside the monitor is re-applied to the monitor's current origin, so a
  // changed display arrangement still lands the HUD where it was on that
  // screen. "Restore last position" falls back to the persisted global x/y.
  function restoreRememberedPosition() {
    if (root.positionRestored || root.dragging || !root.settingsLoaded) return
    var monitors = Hyprland.monitors.values
    if (!monitors || monitors.length === 0) return
    root.positionRestored = true
    var positions = root.cfgPositions
    if (!positions || typeof positions !== "object") return
    var mon = root.monitorAt(root.cfgX + root.cfgSize * 0.5, root.cfgY + root.cfgSize * 0.5)
      || root.monitorAt(root.cfgX, root.cfgY)
    var onScreen = mon !== null
    if (!mon) mon = Hyprland.focusedMonitor || monitors[0]
    if (!mon || !mon.name) return
    var saved = positions[mon.name]
    if (!saved || typeof saved !== "object") {
      if (onScreen) return
      // Window is off-screen and this monitor has no memory: center on it.
      var cx = Math.round(mon.x + Math.max(0, mon.width - root.cfgSize) / 2)
      var cy = Math.round(mon.y + Math.max(0, mon.height - root.cfgSize) / 2)
      root.applyRestoredPosition(cx, cy)
      return
    }
    var left = root.asNumber(saved.left, NaN)
    var top = root.asNumber(saved.top, NaN)
    var sx = root.asNumber(saved.x, NaN)
    var sy = root.asNumber(saved.y, NaN)
    if (!isFinite(left) || !isFinite(top) || !isFinite(sx) || !isFinite(sy)) return
    var localX = sx - left
    var localY = sy - top
    var nx = Math.round(mon.x + root.clampValue(localX, 0, Math.max(0, mon.width - root.cfgSize)))
    var ny = Math.round(mon.y + root.clampValue(localY, 0, Math.max(0, mon.height - root.cfgSize)))
    if (nx === root.cfgX && ny === root.cfgY && onScreen) return
    root.applyRestoredPosition(nx, ny)
  }

  function applyRestoredPosition(nx, ny) {
    root.cfgX = nx
    root.cfgY = ny
    root.centered = false
    root.cancelGeometryFade()
    root.snapGeometry()
    root.persist("x", nx)
    root.persist("y", ny)
  }

  Timer {
    id: positionRestoreTimer
    interval: 250
    repeat: true
    running: !root.positionRestored
    onTriggered: root.restoreRememberedPosition()
  }

  Component.onCompleted: {
    root.captureHomeWorkspace()
    root.snapGeometry()
    root.restoreRememberedPosition()
    positionRestoreTimer.restart()
    centerEvalTimer.restart()
    startupRevealTimer.start()
  }

  // --- ipc ------------------------------------------------------------------

  // Small hook for the CLI: `quickshell ipc --pid <shell> call bjorn.oma-hud status`
  // returns the live interaction state, which makes the hover gate and the
  // window geometry checkable without a pointer.
  IpcHandler {
    target: "bjorn.oma-hud"

    function status(): string {
      return JSON.stringify({
        shown: root.shown,
        layer: root.cfgLayer,
        hudName: root.cfgHudName,
        x: root.windowX,
        y: root.windowY,
        size: root.windowSize,
        targetSize: root.effectiveSize,
        configuredSize: root.cfgSize,
        emptyDisassembleSize: root.useEmptyDisassembleSize ? root.emptyDisassembleSize : 0,
        opacity: root.cfgOpacity,
        assembled: root.cfgAssembled,
        targetAssembled: root.targetAssembled,
        pendingAssembled: root.pendingAssembled,
        busy: root.agentBusy && root.cfgAgentEffects,
        stats: root.cfgShowStats,
        statText: root.cfgShowStatText,
        centerOnEmpty: root.cfgCenterOnEmpty,
        autoAssemble: root.cfgAutoAssemble,
        themeAware: root.cfgThemeAware,
        soundEnabled: root.cfgSoundEnabled,
        soundVolume: root.cfgSoundVolume,
        soundsPlayed: root.soundsPlayed,
        lastSound: root.lastSound,
        accent: root.colorHex(root.cfgThemeAware ? root.themeAccent : "#E62E35"),
        foreground: root.colorHex(root.cfgThemeAware ? root.themeText : "#FFFFFF"),
        centered: root.centered,
        emptyWorkspace: root.activeWorkspaceEmpty,
        posAnimating: root.transitionActive || sizeAnim.running,
        finishActive: root.hudFinishActive,
        finishGlow: root.hudFinishGlow,
        bounceScale: root.hudBounceScale,
        effectGlow: root.hudEffectGlow,
        cpu: root.statCpu,
        ram: root.statRam,
        temp: root.statTemp,
        cpuSpeed: root.cpuSpeed,
        ramSpeed: root.ramSpeed,
        audioPlaying: root.audioActive,
        audioPeak: root.audioPeak,
        audioBins: root.audioBars.length,
        online: root.netOnline,
        onlineDetected: root.netDetected,
        noticeActive: root.noticeActive,
        noticeMode: root.noticeMode,
        systemUpdates: root.systemUpdates,
        updatesBusy: root.updatesBusy,
        openingActive: root.openingActive,
        hudReady: root.hudReady,
        hudReveal: root.hudReveal,
        openingMode: root.openingMode,
        openingAwaySeconds: root.openingAwaySeconds,
        openingUpdates: root.openingUpdates,
        openingSummary: root.openingSummary,
        openingSummaryReady: root.openingSummaryReady,
        hostName: root.hostName,
        profile: root.cfgProfile,
        glowIntensity: root.cfgGlowIntensity,
        reduceMotion: root.effectiveReduceMotion,
        reduceMotionStored: root.cfgReduceMotion,
        onlineCheck: root.cfgOnlineCheck,
        weatherLookup: root.cfgWeatherLookup,
        omarchyReduceMotion: Commons.Style.reduceMotion,
        positions: root.cfgPositions,
        monitor: root.targetMonitor ? root.targetMonitor.name : "",
        volume: root.sysVolume,
        brightness: root.sysBrightness,
        mic: root.sysMic,
        cam: root.sysCam,
        batteryPercent: root.sysBatteryPercent,
        batteryStatus: root.sysBatteryStatus,
        batteryLevel: root.sysBatteryLevel,
        eventKind: root.eventKind,
        eventLabel: root.eventLabel,
        eventPulse: root.eventPulse,
        agentSessions: root.agentSessions,
        agentTasks: root.agentTasks,
        agentApproval: root.agentApproval,
        agentError: root.agentError,
        agentStarted: root.agentStarted,
        agentTokens: root.agentTokens,
        mediaTitle: root.mediaTitle,
        mediaArtist: root.mediaArtist,
        mediaStatus: root.mediaStatus,
        trackNoticeActive: root.trackNoticeActive,
        pendingTrackToast: root.pendingTrackToast,
        batteryAlerted: root.batteryAlerted,
        batteryNoticeActive: root.batteryNoticeActive,
        pendingBatteryNotice: root.pendingBatteryNotice,
        batteryNoticePercent: root.batteryNoticePercent,
        batteryPreview: root.batteryPreview,
        realBatteryPercent: root.realBatteryPercent,
        realBatteryStatus: root.realBatteryStatus,
        powerMode: root.sysPowerMode,
        powerPreview: root.powerPreview,
        realPowerMode: root.realPowerMode,
        cursorX: root.cursorX,
        cursorY: root.cursorY,
        cursorInside: root.cursorInside,
        hoverArmed: root.hoverArmed,
        inputActive: root.inputActive
      })
    }

    function toggle(): void { root.toggleAssembled() }
    function preview(kind: string, seconds: int): void { root.showOpening(kind, seconds) }
    function previewOnline(flag: bool): void {
      root.netPrimed = true
      root.netOverride = flag ? 1 : 0
    }
    function clearPreviewOnline(): void { root.netOverride = -1 }
    function previewEvent(kind: string, label: string): void {
      root.eventKind = kind
      root.eventLabel = label
      root.eventPulse += 1
    }
    function previewPrivacy(mic: bool, cam: bool): void {
      root.sysMic = mic
      root.sysCam = cam
    }
    function previewTrack(title: string, artist: string, album: string): void {
      root.mediaTitle = title
      root.mediaArtist = artist
      root.mediaAlbum = album
      root.queueTrackToast(title, artist, album)
    }
    function previewBattery(percent: int, status: string, level: string): void {
      root.batteryPreview = true
      var pct = Math.max(0, Math.min(100, percent))
      var lvl = (level === "critical" || level === "low" || level === "ok") ? level : "ok"
      root.applyBatteryState(pct, status, lvl)
    }
    function clearPreviewBattery(): void {
      root.batteryPreview = false
      if (root.realBatteryPercent >= 0) {
        root.applyBatteryState(root.realBatteryPercent, root.realBatteryStatus, root.realBatteryLevel)
      }
    }
    function previewPower(mode: string): void {
      var m = String(mode || "").toLowerCase()
      if (m !== "power-saver" && m !== "balanced" && m !== "performance") return
      root.powerPreview = true
      root.sysPowerMode = m
    }
    function clearPreviewPower(): void {
      root.powerPreview = false
      root.sysPowerMode = root.realPowerMode
    }
  }

  // --- window ---------------------------------------------------------------

  // WlrLayer has only Background/Bottom/Top/Overlay — wlr-layer-shell has no
  // "Normal" layer. "normal" therefore shares the Top glass layer (above
  // windows); it differs from "top" in taking pointer input at once instead
  // of staying click-through until hovered.
  readonly property int effectiveLayer: root.cfgLayer === "bottom" ? WlrLayer.Bottom : WlrLayer.Top

  // A mapped layer surface cannot change its layer in place, so the layer
  // switch remaps: the old surface is dropped and a fresh one is created on
  // the new layer. Every other setting updates the live window in place.
  onEffectiveLayerChanged: {
    surfaceLoader.active = false
    Qt.callLater(function() { surfaceLoader.active = true })
  }

  Loader {
    id: noticeLoader
    active: root.noticeActive
    sourceComponent: Component {
      NetNotice {
        screen: root.targetScreen
        mode: root.noticeMode
        updateCount: root.systemUpdates
        updatesBusy: root.updatesBusy
        accentColor: root.cfgThemeAware ? root.themeAccent : "#E62E35"
        textColor: root.cfgThemeAware ? root.themeText : "#FFFFFF"
        reduceMotion: root.effectiveReduceMotion
        onFinished: {
          root.noticeActive = false
          root.maybeShowPendingTrack()
        }
      }
    }
  }

  Loader {
    id: trackNoticeLoader
    active: root.trackNoticeActive
    sourceComponent: Component {
      TrackToast {
        screen: root.targetScreen
        title: root.trackTitle
        artist: root.trackArtist
        album: root.trackAlbum
        accentColor: root.cfgThemeAware ? root.themeAccent : "#E62E35"
        textColor: root.cfgThemeAware ? root.themeText : "#FFFFFF"
        reduceMotion: root.effectiveReduceMotion
        onFinished: {
          root.trackNoticeActive = false
          root.maybeShowPendingTrack()
        }
      }
    }
  }

  Loader {
    id: batteryNoticeLoader
    active: root.batteryNoticeActive
    sourceComponent: Component {
      BatteryNotice {
        screen: root.targetScreen
        percent: root.batteryNoticePercent
        accentColor: root.cfgThemeAware ? root.themeAccent : "#E62E35"
        textColor: root.cfgThemeAware ? root.themeText : "#FFFFFF"
        reduceMotion: root.effectiveReduceMotion
        onFinished: {
          root.batteryNoticeActive = false
          root.maybeShowPendingTrack()
        }
      }
    }
  }

  Loader {
    id: openingLoader
    active: root.openingActive
    sourceComponent: Component {
      Opening {
        screen: root.targetScreen
        mode: root.openingMode
        userName: root.userName
        deviceName: root.hostName || "Oma_HUD"
        awaySeconds: root.openingAwaySeconds
        updateCount: root.openingUpdates
        summary: root.openingSummary
        summaryReady: root.openingSummaryReady
        reduceMotion: root.effectiveReduceMotion
        accentColor: root.cfgThemeAware ? root.themeAccent : "#E62E35"
        textColor: root.cfgThemeAware ? root.themeText : "#FFFFFF"
        onFinished: Qt.callLater(root.finishOpening)
      }
    }
  }

  Loader {
    id: surfaceLoader
    active: true
    sourceComponent: Component {
      PanelWindow {
        id: companion

        visible: root.shown && !root.remapHold && root.hudReady
        screen: root.targetScreen
        color: "transparent"
        surfaceFormat.opaque: false
        exclusionMode: ExclusionMode.Ignore
        WlrLayershell.namespace: "Oma_HUD"
        WlrLayershell.keyboardFocus: WlrKeyboardFocus.None
        WlrLayershell.layer: root.effectiveLayer

        implicitWidth: root.windowSize
        implicitHeight: root.windowSize

        anchors {
          top: true
          left: true
        }

        margins {
          top: root.marginY
          left: root.marginX
        }

        // Empty region: no pointer input at all, clicks reach whatever is below.
        mask: Region {
          item: root.inputActive ? inputSurface : null
        }

        Item {
          id: inputSurface
          anchors.fill: parent
        }

        Item {
          id: content
          anchors.fill: parent
          opacity: root.cfgOpacity * root.hudReveal * root.transitionFade
          scale: 0.90 + 0.10 * root.hudReveal
          transformOrigin: Item.Center

          Hud {
            id: hud
            anchors.fill: parent
            assembled: root.cfgAssembled
            snapMode: root.transitionActive && root.transitionPhase === "gap"
            busy: root.agentBusy && root.cfgAgentEffects
            finishPulse: root.finishPulse
            effectsEnabled: root.cfgAgentEffects
            baseRadius: root.windowSize / 2 * 0.5048
            hudName: root.cfgHudName
            accentColor: root.cfgThemeAware ? root.themeAccent : "#E62E35"
            textColor: root.cfgThemeAware ? root.themeText : "#FFFFFF"
            statsEnabled: root.cfgShowStats
            statsTextEnabled: root.cfgShowStatText
            cpuLoad: root.statCpu / 100
            ramLoad: root.statRam / 100
            cpuTemp: root.statTemp
            audioActive: root.audioActive
            waveform: root.audioBars
            online: root.netOnline
            glowIntensity: root.cfgGlowIntensity
            reduceMotion: root.effectiveReduceMotion
            privacyMic: root.sysMic
            privacyCam: root.sysCam
            batteryPercent: root.sysBatteryPercent
            batteryStatus: root.sysBatteryStatus
            batteryLevel: root.sysBatteryLevel
            powerMode: root.sysPowerMode
            eventPulse: root.eventPulse
            eventKind: root.eventKind
            eventLabel: root.eventLabel
            agentSessions: root.agentSessions
            agentTasks: root.agentTasks
            agentApproval: root.agentApproval
            agentError: root.agentError
            agentStarted: root.agentStarted
            agentTokens: root.agentTokens
            onCpuSpeedFactorChanged: root.cpuSpeed = cpuSpeedFactor
            onRamSpeedFactorChanged: root.ramSpeed = ramSpeedFactor
            onFinishActiveChanged: root.hudFinishActive = finishActive
            onFinishGlowChanged: root.hudFinishGlow = finishGlow
            onBounceScaleChanged: root.hudBounceScale = bounceScale
            onEffectGlowChanged: root.hudEffectGlow = effectGlow
            active: companion.visible && root.cfgOpacity > 0.01 && root.hudReady
          }
        }

        MouseArea {
          id: pointer
          anchors.fill: parent
          enabled: root.inputActive
          acceptedButtons: Qt.LeftButton
          hoverEnabled: true
          cursorShape: root.dragging ? Qt.ClosedHandCursor : Qt.OpenHandCursor

          property bool pressActive: false

          onEntered: if (!root.topLayer && !root.dragging) root.playSound("hover")

          onPressed: function(mouse) {
            pointer.pressActive = true
            root.playSound("click")
            // Local coords are accurate here because the surface has not moved
            // yet; all later drag motion comes from Hyprland's global pointer.
            root.beginPress(mouse.x, mouse.y)
          }

          onReleased: {
            if (!pointer.pressActive) return
            pointer.pressActive = false
            var moved = root.pressMoved
            root.endPress()
            if (moved) root.finishDrag()
            else root.toggleAssembled()
          }

          onCanceled: {
            pointer.pressActive = false
            root.endPress()
            root.cancelDrag()
          }
        }
      }
    }
  }
}

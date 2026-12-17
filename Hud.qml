import QtQuick

// Oma_HUD — a direct port of the Canvas2D animation in
// ~/Projects/Companion/the original HUD live-wallpaper HTML
// (read-only source). The wallpaper paints a #151515 background; a companion
// must not, so only the mechanism is drawn here, on a transparent surface.
//
// Public API (see SPEC.md):
//   assembled, busy, effectsEnabled, baseRadius
// The testMode/testTime/testMorph hooks render a deterministic frame for
// pixel comparison against the original HTML.
Item {
  id: root

  property bool assembled: false
  property bool busy: false
  property bool effectsEnabled: true
  property real baseRadius: 106
  property bool active: true

  // System stats. cpuLoad/ramLoad are 0..1, cpuTemp is °C (-1 = no sensor).
  // `front-white` (CPU) and `rear-dial` (RAM) spin faster with load;
  // the numbers are printed inside the bottom-left HUD bracket while assembled.
  property bool statsEnabled: false
  // When false, only the bottom-left text/icon readout is hidden; statsEnabled
  // still drives ring rotation from CPU/RAM load.
  property bool statsTextEnabled: true
  property real cpuLoad: 0
  property real ramLoad: 0
  property real cpuTemp: -1

  // Audio waveform: Companion feeds 32 normalized spectrum bars (0..1) while
  // audio is audible. When audioActive flips on, a new outer ring fades in and
  // its radius is modulated by the bars.
  property bool audioActive: false
  property var waveform: []
  property real waveMix: 0

  // Internet connectivity: when the device has no internet the ambient glow
  // is dimmed to glowScale (smoothly, so a reconnect fades back in).
  property bool online: true
  property real offlineMix: 0
  // Overall glow multiplier (profile/preset glow slider, 0.4..1.6).
  property real glowIntensity: 1.0
  readonly property real glowScale: (1 - 0.68 * root.offlineMix) * (0.55 + 0.45 * root.glowIntensity)
  // Decorative rings (not tied to stats/audio) fade out while offline.
  readonly property real offlineRingAlpha: 1 - root.offlineMix

  // Reduce motion: snap morphs, freeze ring rotation/breathing and the
  // completion bounce (glow changes stay). Follows Omarchy Style.reduceMotion
  // via Companion.
  property bool reduceMotion: false

  // System event reactions (syswatch.py): volume/brightness/screenshot/
  // notification/mic/cam/battery. `eventPulse` bumps on each new event while
  // eventKind/eventLabel carry what to show.
  property bool privacyMic: false
  property bool privacyCam: false
  property int batteryPercent: -1
  property string batteryStatus: ""
  property string batteryLevel: "ok"
  // Active power profile: "power-saver" | "balanced" | "performance" | ""
  property string powerMode: ""
  property int eventPulse: 0
  property string eventKind: ""
  property string eventLabel: ""
  property bool eventActive: false
  property real eventStartMs: 0
  property real eventProgress: 0
  property real eventRing: 0

  // Detailed agent state for the assembled block.
  property int agentSessions: 0
  property int agentTasks: 0
  property bool agentApproval: false
  property string agentError: ""
  property real agentStarted: 0
  property int agentTokens: 0

  // Bass energy of the waveform, drives the beat-reactive audio ring.
  property real beatMix: 0

  property bool testMode: false
  property real testTime: 0
  property real testMorph: 0

  // Theme palette: the companion passes the active Omarchy theme's accent and
  // foreground; the full crimson/white ramp is derived from those two so the
  // HUD follows theme switches (defaults = the original Oma_HUD palette).
  property color accentColor: "#E62E35"
  property color textColor: "#FFFFFF"
  readonly property string accentHex: root.colorToHex(root.accentColor)
  readonly property string textHex: root.colorToHex(root.textColor)
  readonly property string colCrimson: root.shadeHex(root.accentHex, -0.30)
  readonly property string colCrimsonBright: root.accentHex
  readonly property string colCrimsonHot: root.shadeHex(root.accentHex, 0.18)
  readonly property string colCrimsonMuted: root.shadeHex(root.accentHex, -0.52)
  readonly property string colCoralMuted: root.mixHex(root.accentHex, root.textHex, 0.18)
  readonly property string colWhite: root.textHex

  property real morphProgress: 0
  // While hidden in the gap between fade-out and fade-in, snap the assembly
  // morph so the HUD reappears already in the target mode.
  property bool snapMode: false
  // Custom center label (shown in assembled mode); empty falls back to Oma_HUD.
  property string hudName: "Oma_HUD"
  property real busyMix: 0
  // Completion pulse: Companion bumps finishPulse on busy -> idle. The HUD
  // answers with a stronger glow burst and a slight damped bounce.
  property int finishPulse: 0
  property bool finishActive: false
  property real finishStartMs: 0
  property real finishGlow: 0
  property real bounceScale: 1
  // Agent busy glow is 1.5x the original strength; the completion burst is
  // stronger still.
  readonly property real glowGain: 1.5
  readonly property real finishGlowGain: 2.4
  readonly property real effectGlow: (root.busyMix * root.glowGain + root.finishGlow * root.finishGlowGain) * root.glowIntensity
  // Smoothed 0..1 load used to drive rotation; raw readings jump once a second.
  property real cpuMix: 0
  property real ramMix: 0
  // Accumulated rotation for the two load-driven rings. Multiplying absolute
  // time by a changing speed would make the ring jump whenever the load
  // sample changes, so these are integrated per frame instead.
  property real dialRotation: 0
  property real whiteRotation: 0
  // 0 % load = 0.3x base speed, 100 % = 5x. With stats off the rings run at
  // the original speed.
  readonly property real cpuSpeedFactor: root.statsEnabled ? 0.3 + 4.7 * root.cpuMix : 1
  readonly property real ramSpeedFactor: root.statsEnabled ? 0.3 + 4.7 * root.ramMix : 1
  property real elapsed: 0
  property real lastMs: Date.now()
  readonly property real startMs: Date.now()

  FontLoader {
    id: interMedium
    source: "fonts/Inter-Medium.ttf"
  }

  Timer {
    interval: 33
    repeat: true
    running: root.active && !root.testMode
    onTriggered: root.tick()
  }

  function tick() {
    var now = Date.now()
    var dt = Math.min(0.05, Math.max(0, (now - root.lastMs) / 1000))
    root.lastMs = now
    if (dt <= 0) return
    root.elapsed = (now - root.startMs) / 1000

    // Same exponential approach as the source (lerpSpeed 4.6).
    var target = root.assembled ? 1 : 0
    if (root.reduceMotion || root.snapMode) {
      root.morphProgress = target
    } else {
      root.morphProgress += (target - root.morphProgress) * (1 - Math.exp(-4.6 * dt))
      if (Math.abs(target - root.morphProgress) < 0.0005) root.morphProgress = target
    }

    // Busy accent fades in/out a little slower than the morph.
    var busyTarget = (root.busy && root.effectsEnabled) ? 1 : 0
    root.busyMix += (busyTarget - root.busyMix) * (1 - Math.exp(-7.0 * dt))
    if (Math.abs(busyTarget - root.busyMix) < 0.002) root.busyMix = busyTarget

    // Completion envelope: quick attack, exponential decay, plus a damped
    // spring for the bounce (~1.4 s total).
    if (root.finishActive) {
      var ft = Math.max(0, (now - root.finishStartMs) / 1000)
      if (ft >= 1.4) {
        root.finishActive = false
        root.finishGlow = 0
        root.bounceScale = 1
      } else {
        root.finishGlow = (1 - Math.exp(-30 * ft)) * Math.exp(-3.2 * ft)
        root.bounceScale = root.reduceMotion ? 1 : 1 + 0.035 * Math.exp(-4.5 * ft) * Math.sin(15 * ft)
      }
    }

    // Load smoothing: the stats stream updates once a second, the rings run at
    // 30 fps, so the mix eases toward the sample instead of stepping.
    var cpuTarget = root.statsEnabled ? Math.min(1, Math.max(0, root.cpuLoad)) : 0
    var ramTarget = root.statsEnabled ? Math.min(1, Math.max(0, root.ramLoad)) : 0
    root.cpuMix += (cpuTarget - root.cpuMix) * (1 - Math.exp(-2.5 * dt))
    root.ramMix += (ramTarget - root.ramMix) * (1 - Math.exp(-2.5 * dt))

    // Integrate the two load-driven rings; the busy boost also applies.
    var speedBoost = 1 + 0.35 * root.busyMix
    if (!root.reduceMotion) {
      root.dialRotation += dt * 0.16 * root.ramSpeedFactor * speedBoost
      root.whiteRotation += dt * 0.28 * root.cpuSpeedFactor * speedBoost
    }

    // Audio waveform ring fades in quickly when sound starts, out gently when
    // it stops (Companion holds audioActive briefly so beats don't flicker).
    var waveTarget = root.audioActive ? 1 : 0
    var waveRate = waveTarget > root.waveMix ? 9.0 : 5.0
    root.waveMix += (waveTarget - root.waveMix) * (1 - Math.exp(-waveRate * dt))
    if (Math.abs(waveTarget - root.waveMix) < 0.002) root.waveMix = waveTarget

    // Offline glow dim: ease toward 1 when offline, back to 0 when online.
    var offlineTarget = root.online ? 0 : 1
    root.offlineMix += (offlineTarget - root.offlineMix) * (1 - Math.exp(-3.2 * dt))
    if (Math.abs(offlineTarget - root.offlineMix) < 0.002) root.offlineMix = offlineTarget

    // Beat-reactive bass envelope: average of the low spectrum bins, with a
    // fast attack and a softer release so the ring pumps with the kick.
    var bass = 0
    var bars = root.waveform
    if (root.audioActive && bars && bars.length >= 8) {
      var count = Math.min(8, bars.length)
      for (var bi = 0; bi < count; bi++) {
        var bv = Number(bars[bi])
        if (isFinite(bv) && bv > 0) bass += bv
      }
      bass = Math.min(1, (bass / count) * 1.35)
    }
    var beatTarget = (root.audioActive && root.waveMix > 0.05) ? bass : 0
    var beatRate = beatTarget > root.beatMix ? 14.0 : 4.5
    root.beatMix += (beatTarget - root.beatMix) * (1 - Math.exp(-beatRate * dt))
    if (Math.abs(beatTarget - root.beatMix) < 0.002) root.beatMix = beatTarget

    // System event pulse envelope (~1.25 s expanding ring + label).
    if (root.eventActive) {
      var et = Math.max(0, (now - root.eventStartMs) / 1000)
      var ed = 1.25
      if (et >= ed) {
        root.eventActive = false
        root.eventProgress = 0
        root.eventRing = 0
      } else {
        root.eventProgress = et / ed
        root.eventRing = (1 - Math.exp(-16 * et)) * Math.exp(-2.8 * et)
      }
    }

    canvas.requestPaint()
  }

  Canvas {
    id: canvas
    anchors.fill: parent
    renderStrategy: Canvas.Cooperative
    onPaint: root.renderFrame(getContext("2d"))
  }

  function colorToHex(c) {
    var r = Number(c.r)
    var g = Number(c.g)
    var b = Number(c.b)
    if (isFinite(r) && isFinite(g) && isFinite(b)) {
      // QML color channels are 0..1; tolerate 0..255 just in case.
      var scale = (r > 1 || g > 1 || b > 1) ? 1 : 255
      return root.rgbHex(r * scale, g * scale, b * scale)
    }
    var s = String(c || "")
    var m = s.match(/^#([0-9a-fA-F]{6})$/)
    if (m) return "#" + m[1]
    var short = s.match(/^#([0-9a-fA-F]{3})$/)
    if (short) {
      var h = short[1]
      return "#" + h.charAt(0) + h.charAt(0) + h.charAt(1) + h.charAt(1) + h.charAt(2) + h.charAt(2)
    }
    return "#E62E35"
  }

  function parseHex(hex) {
    return {
      r: parseInt(hex.substr(1, 2), 16),
      g: parseInt(hex.substr(3, 2), 16),
      b: parseInt(hex.substr(5, 2), 16)
    }
  }

  function rgbHex(r, g, b) {
    function byte(v) {
      var s = Math.max(0, Math.min(255, Math.round(v))).toString(16)
      return s.length < 2 ? "0" + s : s
    }
    return "#" + byte(r) + byte(g) + byte(b)
  }

  function shadeHex(hex, amount) {
    var c = root.parseHex(hex)
    var k = Math.max(-1, Math.min(1, amount))
    var target = k >= 0 ? 255 : 0
    var a = Math.abs(k)
    return root.rgbHex(c.r + (target - c.r) * a, c.g + (target - c.g) * a, c.b + (target - c.b) * a)
  }

  function mixHex(hexA, hexB, t) {
    var a = root.parseHex(hexA)
    var b = root.parseHex(hexB)
    return root.rgbHex(a.r + (b.r - a.r) * t, a.g + (b.g - a.g) * t, a.b + (b.b - a.b) * t)
  }

  function rgba(hex, a) {
    var c = root.parseHex(hex)
    return "rgba(" + c.r + "," + c.g + "," + c.b + "," + a + ")"
  }

  function easeInOutCubic(t) {
    return t < 0.5 ? 4 * t * t * t : 1 - Math.pow(-2 * t + 2, 3) / 2
  }

  // ---------------------------------------------------------------- geometry

  readonly property real diagAngle: (-28 * Math.PI) / 180
  readonly property real focalLength: 680

  function projectPoint(axialX, ringY, ringZ, yawAngle, px, py, W, H) {
    var cosY = Math.cos(yawAngle)
    var sinY = Math.sin(yawAngle)
    var x1 = axialX * cosY + ringZ * sinY
    var z1 = -axialX * sinY + ringZ * cosY
    var y1 = ringY

    var cosPx = Math.cos(px)
    var sinPx = Math.sin(px)
    var x2 = x1 * cosPx + z1 * sinPx
    var z2 = -x1 * sinPx + z1 * cosPx

    var cosPy = Math.cos(py)
    var sinPy = Math.sin(py)
    var y2 = y1 * cosPy - z2 * sinPy
    var z3 = y1 * sinPy + z2 * cosPy

    var diag = root.diagAngle * (1 - easeInOutCubic(root.morphProgress))
    var cosD = Math.cos(diag)
    var sinD = Math.sin(diag)
    var xDiag = x2 * cosD - y2 * sinD
    var yDiag = x2 * sinD + y2 * cosD

    var scale = root.focalLength / (root.focalLength + z3)
    return { x: W * 0.5 + xDiag * scale, y: H * 0.5 + yDiag * scale, z: z3, scale: scale }
  }

  // --------------------------------------------------------------- primitives

  // A projected arc; the busy state adds a soft crimson bloom around it
  // instead of shadowBlur (three cheap wide strokes, no per-frame blur).
  function draw3DArc(ctx, axialX, radius, a0, a1, segments, yaw, px, py, W, H, strokeStyle, lineWidth, glow) {
    ctx.beginPath()
    for (var i = 0; i <= segments; i++) {
      var theta = a0 + (a1 - a0) * (i / segments)
      var pt = projectPoint(axialX, Math.cos(theta) * radius, Math.sin(theta) * radius, yaw, px, py, W, H)
      if (i === 0) ctx.moveTo(pt.x, pt.y)
      else ctx.lineTo(pt.x, pt.y)
    }
    if (glow > 0.008) {
      ctx.strokeStyle = root.rgba(root.colCrimsonHot, 0.05 * glow)
      ctx.lineWidth = lineWidth + 11 * glow
      ctx.stroke()
      ctx.strokeStyle = root.rgba(root.colCrimsonBright, 0.09 * glow)
      ctx.lineWidth = lineWidth + 4.5 * glow
      ctx.stroke()
    }
    ctx.strokeStyle = strokeStyle
    ctx.lineWidth = lineWidth
    ctx.lineCap = "butt"
    ctx.stroke()
  }

  function probeWidth(ctx, text) {
    return ctx.measureText(text).width
  }

  // ------------------------------------------------------------------- rings

  function drawDiagonalAxis(ctx, eased, yaw, W, H) {
    var axisAlpha = 1 - eased * 0.92
    if (axisAlpha <= 0.01) return
    var halfLen = root.baseRadius * 2.45
    var pStart = projectPoint(-halfLen, 0, 0, yaw, 0, 0, W, H)
    var pEnd = projectPoint(halfLen, 0, 0, yaw, 0, 0, W, H)

    var grad = ctx.createLinearGradient(pStart.x, pStart.y, pEnd.x, pEnd.y)
    grad.addColorStop(0.0, root.rgba(root.colCrimson, 0))
    grad.addColorStop(0.22, root.rgba(root.colCrimson, 0.55 * axisAlpha))
    grad.addColorStop(0.5, root.rgba(root.colCrimsonBright, 0.9 * axisAlpha))
    grad.addColorStop(0.78, root.rgba(root.colCrimson, 0.55 * axisAlpha))
    grad.addColorStop(1.0, root.rgba(root.colCrimson, 0))

    ctx.beginPath()
    ctx.moveTo(pStart.x, pStart.y)
    ctx.lineTo(pEnd.x, pEnd.y)
    ctx.strokeStyle = grad
    ctx.lineWidth = 0.95
    ctx.stroke()
  }

  function renderRearDial(ctx, axialX, radius, rot, yaw, px, py, W, H, glow) {
    draw3DArc(ctx, axialX, radius, rot + 0.15, rot + Math.PI * 1.85, 72, yaw, px, py, W, H,
              root.rgba(root.colCrimson, 0.58), 0.9, glow * 0.6)

    var tickCount = 48
    // One path per line width: 44 separate stroke() calls cost more than the
    // whole rest of the frame.
    for (var pass = 0; pass < 2; pass++) {
      var major = pass === 0
      ctx.beginPath()
      for (var i = 0; i < tickCount; i++) {
        if (i % 12 === 11) continue
        if ((i % 6 === 0) !== major) continue
        var theta = rot + (i / tickCount) * Math.PI * 2
        var innerR = radius * (major ? 0.89 : 0.94)
        var p1 = projectPoint(axialX, Math.cos(theta) * innerR, Math.sin(theta) * innerR, yaw, px, py, W, H)
        var p2 = projectPoint(axialX, Math.cos(theta) * radius, Math.sin(theta) * radius, yaw, px, py, W, H)
        ctx.moveTo(p1.x, p1.y)
        ctx.lineTo(p2.x, p2.y)
      }
      ctx.strokeStyle = root.rgba(root.colCrimson, 0.72)
      ctx.lineWidth = major ? 1.15 : 0.75
      ctx.stroke()
    }
  }

  function renderRearSegmented(ctx, axialX, radius, rot, yaw, px, py, W, H, glow) {
    var arcs = [[0.1, 1.65], [2.15, 3.85], [4.35, 5.85]]
    for (var i = 0; i < arcs.length; i++) {
      draw3DArc(ctx, axialX, radius, rot + arcs[i][0], rot + arcs[i][1], 36, yaw, px, py, W, H,
                root.rgba(root.colCrimsonMuted, 0.85), 1.1, glow * 0.5)
    }

    ctx.fillStyle = root.colCrimson
    for (var j = 0; j < 3; j++) {
      var theta = rot + (j * Math.PI * 2) / 3 + 0.85
      var p = projectPoint(axialX, Math.cos(theta) * radius, Math.sin(theta) * radius, yaw, px, py, W, H)
      ctx.fillRect(p.x - 1.5, p.y - 1.5, 3, 3)
    }
  }

  function renderCentralCore(ctx, axialX, radius, rot, time, yaw, px, py, W, H, glow) {
    // A faster pulse while the agent works, still a soft breathing rhythm; the
    // bass of playing music adds a small kick on top.
    var beat = root.waveMix * root.beatMix
    var pulse = 0.88 + 0.12 * Math.sin(time * (2.1 + 0.9 * root.busyMix)) + 0.16 * beat
    var glowBoost = (1 + 0.85 * root.effectGlow + 0.35 * beat) * root.glowScale

    // Primary glowing crimson core: wide translucent passes emulate the
    // source's 18 px shadowBlur without a blur per frame.
    ctx.beginPath()
    for (var i = 0; i <= 96; i++) {
      var theta = rot + (Math.PI * 2) * (i / 96)
      var pt = projectPoint(axialX, Math.cos(theta) * radius, Math.sin(theta) * radius, yaw, px, py, W, H)
      if (i === 0) ctx.moveTo(pt.x, pt.y)
      else ctx.lineTo(pt.x, pt.y)
    }
    var hot = root.colCrimsonHot
    var bright = root.colCrimsonBright
    ctx.strokeStyle = root.rgba(hot, 0.030 * pulse * glowBoost)
    ctx.lineWidth = 34
    ctx.stroke()
    ctx.strokeStyle = root.rgba(hot, 0.050 * pulse * glowBoost)
    ctx.lineWidth = 22
    ctx.stroke()
    ctx.strokeStyle = root.rgba(hot, 0.10 * pulse * glowBoost)
    ctx.lineWidth = 10
    ctx.stroke()
    ctx.strokeStyle = root.rgba(bright, 0.20 * pulse * glowBoost)
    ctx.lineWidth = 4.5
    ctx.stroke()
    ctx.strokeStyle = bright
    ctx.lineWidth = 2.0
    ctx.lineCap = "butt"
    ctx.stroke()

    draw3DArc(ctx, axialX, radius * 0.91, rot + 0.4, rot + Math.PI * 1.72, 64, yaw, px, py, W, H,
              root.rgba(root.colCrimson, 0.85), 1.0, 0.35 * pulse * glowBoost)

    draw3DArc(ctx, axialX, radius * 0.83, -rot * 1.35 + 0.5, -rot * 1.35 + 2.35, 44, yaw, px, py, W, H,
              root.rgba(root.colWhite, 0.92), 1.25, 0)
  }

  function renderFrontWhite(ctx, axialX, radius, rot, yaw, px, py, W, H, glow) {
    draw3DArc(ctx, axialX, radius, rot + 0.18, rot + 2.45, 48, yaw, px, py, W, H,
              root.rgba(root.colWhite, 0.85), 1.0, glow * 0.35)
    draw3DArc(ctx, axialX, radius, rot + 3.05, rot + 5.65, 52, yaw, px, py, W, H,
              root.rgba(root.colWhite, 0.85), 1.0, glow * 0.35)

    draw3DArc(ctx, axialX, radius * 1.03, rot + 0.55, rot + 1.25, 24, yaw, px, py, W, H,
              root.colWhite, 2.2, glow * 0.5)
    draw3DArc(ctx, axialX, radius * 1.03, rot + 3.65, rot + 4.35, 24, yaw, px, py, W, H,
              root.colWhite, 2.2, glow * 0.5)

    var dots = [rot + 2.75, rot + 5.95]
    ctx.fillStyle = root.colCrimsonBright
    for (var i = 0; i < dots.length; i++) {
      var p = projectPoint(axialX, Math.cos(dots[i]) * radius, Math.sin(dots[i]) * radius, yaw, px, py, W, H)
      ctx.beginPath()
      ctx.arc(p.x, p.y, 1.35, 0, Math.PI * 2)
      ctx.fill()
    }
  }

  function renderFrontHairline(ctx, axialX, radius, rot, yaw, px, py, W, H, glow) {
    draw3DArc(ctx, axialX, radius, 0, Math.PI * 2, 96, yaw, px, py, W, H,
              root.rgba(root.colCrimson, 0.48), 0.8, glow * 0.75)

    ctx.strokeStyle = root.rgba(root.colCoralMuted, 0.8)
    ctx.lineWidth = 1.0
    for (var i = 0; i < 4; i++) {
      var theta = rot + (i * Math.PI) / 2
      var p1 = projectPoint(axialX, Math.cos(theta) * (radius * 0.94), Math.sin(theta) * (radius * 0.94), yaw, px, py, W, H)
      var p2 = projectPoint(axialX, Math.cos(theta) * (radius * 1.05), Math.sin(theta) * (radius * 1.05), yaw, px, py, W, H)
      ctx.beginPath()
      ctx.moveTo(p1.x, p1.y)
      ctx.lineTo(p2.x, p2.y)
      ctx.stroke()
    }
  }

  // Audio-reactive ring: a closed circular waveform around the HUD. The 32
  // spectrum bars are mirrored into a triangle envelope around the circle
  // (bass at the seam, treble antiphase) and interpolated onto 112 segments so
  // the outline stays smooth; the radius is displaced outward by the bar value.
  function renderAudioWave(ctx, axialX, radius, time, yaw, px, py, W, H, glow) {
    var mix = root.waveMix
    if (mix <= 0.01) return
    var bars = root.waveform
    if (!bars || bars.length < 8) return

    var n = bars.length
    var segments = 112
    // Beat-reactive amplitude: bass energy pumps the waveform outward.
    var amp = root.baseRadius * (0.085 + 0.06 * root.beatMix)
    var rot = time * 0.22
    var pts = []
    for (var i = 0; i <= segments; i++) {
      var u = i / segments
      var p = 1 - Math.abs(2 * u - 1)
      var fi = p * (n - 1)
      var i0 = Math.floor(fi)
      var frac = fi - i0
      var i1 = Math.min(n - 1, i0 + 1)
      var v = bars[i0] * (1 - frac) + bars[i1] * frac
      if (!isFinite(v) || v < 0) v = 0
      var theta = rot + u * Math.PI * 2
      var rr = radius + amp * Math.pow(Math.min(1, v), 0.85) * mix
      pts.push(projectPoint(axialX, Math.cos(theta) * rr, Math.sin(theta) * rr, yaw, px, py, W, H))
    }

    // Base guide ring that the waveform rides on.
    var guideAlpha = Math.min(1, 0.34 + 0.16 * root.beatMix)
    draw3DArc(ctx, axialX, radius, 0, Math.PI * 2, 96, yaw, px, py, W, H,
              root.rgba(root.colCrimson, guideAlpha * mix), 0.8, glow * 0.35)

    ctx.beginPath()
    for (var j = 0; j < pts.length; j++) {
      if (j === 0) ctx.moveTo(pts[j].x, pts[j].y)
      else ctx.lineTo(pts[j].x, pts[j].y)
    }
    ctx.closePath()
    // Soft bloom passes (same cheap wide-stroke trick as the arc glow).
    var beatBloom = 1 + 0.85 * root.beatMix
    ctx.strokeStyle = root.rgba(root.colCrimsonHot, 0.055 * mix * root.glowScale * beatBloom)
    ctx.lineWidth = 7.5 + 2.0 * root.beatMix
    ctx.lineCap = "round"
    ctx.lineJoin = "round"
    ctx.stroke()
    ctx.strokeStyle = root.rgba(root.colCrimsonBright, 0.11 * mix * root.glowScale * beatBloom)
    ctx.lineWidth = 3.4
    ctx.stroke()
    ctx.strokeStyle = root.rgba(root.colCrimsonBright, 0.92 * mix)
    ctx.lineWidth = 1.35 + 0.45 * root.beatMix
    ctx.stroke()
    ctx.lineCap = "butt"
    ctx.lineJoin = "miter"
  }

  function renderParticles(ctx, time, eased, yaw, W, H) {
    var alphaScale = (1 - eased * 0.65) * (1 + 0.3 * root.busyMix + 0.5 * root.finishGlow) * (0.7 + 0.3 * root.glowIntensity)
    if (alphaScale <= 0.02) return
    var sizeScale = 1 + 0.12 * root.busyMix + 0.25 * root.finishGlow
    // Fixed crimson indicator: these floating dots stay #AA1E23 regardless
    // of the active theme (the one intentional non-theme-aware part).
    var particleColor = "#AA1E23"
    var particles = [
      { axial: -0.88, radial: 1.18, angle: 0.6, speed: 0.12, size: 1.2, color: particleColor, alpha: 0.65 },
      { axial: -0.25, radial: 1.26, angle: 2.4, speed: -0.15, size: 1.4, color: particleColor, alpha: 0.75 },
      { axial: 0.32, radial: 1.15, angle: 4.1, speed: 0.18, size: 1.1, color: particleColor, alpha: 0.55 },
      { axial: 0.85, radial: 1.24, angle: 5.3, speed: -0.11, size: 1.3, color: particleColor, alpha: 0.80 },
      { axial: 0.08, radial: 1.34, angle: 1.5, speed: 0.09, size: 1.0, color: particleColor, alpha: 0.60 }
    ]
    for (var idx = 0; idx < particles.length; idx++) {
      var p = particles[idx]
      var theta = p.angle + time * p.speed
      var breath = Math.sin(time * 0.9 + idx * 1.7) * 4
      var axialX = p.axial * root.baseRadius * 1.25 * (1 - eased) + breath * (1 - eased)
      var r = p.radial * root.baseRadius * (1 - eased * 0.12)
      var pt = projectPoint(axialX, Math.cos(theta) * r, Math.sin(theta) * r, yaw, 0, 0, W, H)
      ctx.globalAlpha = Math.min(1, p.alpha * alphaScale)
      ctx.fillStyle = p.color
      ctx.beginPath()
      ctx.arc(pt.x, pt.y, p.size * sizeScale * pt.scale, 0, Math.PI * 2)
      ctx.fill()
    }
    ctx.globalAlpha = 1
  }

  // Bottom-left system stats: icon : value, one row per metric. Uses the same
  // Nerd Font glyphs as the bar (microchip = CPU, memory = RAM, thermometer =
  // temperature). Fades with the assembled HUD and stays visible while busy.
  function drawStatsBlock(ctx, W, H, hudAlpha) {
    if (!root.statsEnabled || !root.statsTextEnabled) return
    // Same bracket geometry as renderAssembledHUD: the block sits just inside
    // the bottom-left bracket corner, not in the window corner outside it.
    var cx = W * 0.5
    var cy = H * 0.5
    var bracketDist = root.baseRadius * 1.38
    var bracketLen = Math.max(8, root.baseRadius * 0.11)
    var fs = Math.max(7, Math.min(11, Math.round(root.baseRadius * 0.085)))
    var lineH = Math.round(fs * 1.35)
    var x = Math.round(cx - bracketDist + bracketLen + 3)
    var bottomY = Math.round(cy + bracketDist - lineH * 0.7)
    var iconCol = Math.round(fs * 1.05)
    var valueCol = Math.round(fs * 0.95)

    var cpu = Math.round(Math.min(1, Math.max(0, root.cpuLoad)) * 100)
    var ram = Math.round(Math.min(1, Math.max(0, root.ramLoad)) * 100)
    var temp = root.cpuTemp >= 0 ? Math.round(root.cpuTemp) + " \u00b0C" : "\u2014"
    var rows = [
      { icon: "\uF2DB", value: cpu + " %" },
      { icon: "\uEFC5", value: ram + " %" },
      { icon: "\uF2C9", value: temp }
    ]
    var y = bottomY - lineH * (rows.length - 1)

    ctx.save()
    ctx.globalAlpha = hudAlpha * 0.95
    ctx.textAlign = "left"
    ctx.textBaseline = "middle"
    ctx.font = "400 " + fs + "px 'JetBrainsMono Nerd Font'"
    for (var i = 0; i < rows.length; i++) {
      var rowY = y + i * lineH
      ctx.fillStyle = root.rgba(root.colCrimsonBright, 0.95)
      ctx.fillText(rows[i].icon, x, rowY)
      ctx.fillStyle = root.rgba(root.colWhite, 0.92)
      ctx.fillText(":", x + iconCol, rowY)
      ctx.fillText(rows[i].value, x + iconCol + valueCol, rowY)
    }
    ctx.restore()
  }

  function formatTokens(n) {
    var v = Math.max(0, Math.round(Number(n) || 0))
    if (v >= 1000000) return (v / 1000000).toFixed(1) + "M"
    if (v >= 1000) return (v / 1000).toFixed(1) + "K"
    return String(v)
  }

  function formatDuration(sec) {
    var s = Math.max(0, Math.floor(Number(sec) || 0))
    var h = Math.floor(s / 3600)
    var m = Math.floor((s % 3600) / 60)
    var ss = s % 60
    function pad(v) { return v < 10 ? "0" + v : String(v) }
    return h > 0 ? (h + ":" + pad(m) + ":" + pad(ss)) : (m + ":" + pad(ss))
  }

  // Agent detail block: BUSY (plus elapsed time and session count), queued
  // tasks, approval/error state and the token count when reported. Sits just
  // above the top-left HUD bracket corner (left-aligned with it, growing
  // upward when extra rows exist), always visible in assembled AND
  // disassembled mode (not bound to the HUD morph fade).
  function drawAgentBlock(ctx, W, H) {
    if (!root.effectsEnabled) return
    var busy = root.busy && root.effectsEnabled
    var showError = !busy && !root.agentApproval && root.agentError !== ""
    if (!busy && !root.agentApproval && !showError && root.agentTasks <= 0) return

    var rows = []
    if (root.agentApproval) {
      rows.push({ icon: "\uF071", value: "APPROVAL", hot: true })
    } else if (busy) {
      var label = "BUSY"
      if (root.agentSessions > 1) label += " \u00d7" + root.agentSessions
      if (root.agentStarted > 0) {
        var secs = Math.floor(Date.now() / 1000 - root.agentStarted)
        if (secs >= 0) label += " " + root.formatDuration(secs)
      }
      rows.push({ icon: "\uF085", value: label })
    } else if (showError) {
      var msg = String(root.agentError || "").toUpperCase()
      if (msg.length > 16) msg = msg.slice(0, 15) + "\u2026"
      rows.push({ icon: "\uF071", value: msg.length > 0 ? msg : "ERROR", hot: true })
    }
    if (root.agentTasks > 0) {
      if (rows.length === 0) {
        rows.push({ icon: "\uF0AE", value: root.agentTasks + (root.agentTasks === 1 ? " TASK" : " TASKS") })
      } else {
        rows.push({ icon: "\uF0AE", value: root.agentTasks + (root.agentTasks === 1 ? " TASK" : " TASKS") })
      }
    }
    if (rows.length === 0) return
    if (root.agentTokens > 0 && (busy || root.agentApproval)) {
      rows.push({ icon: "\uF1C0", value: root.formatTokens(root.agentTokens) })
    }

    var cx = W * 0.5
    var cy = H * 0.5
    var bracketDist = root.baseRadius * 1.38
    var fs = Math.max(9, Math.min(12, Math.round(root.baseRadius * 0.10)))
    var lineH = Math.round(fs * 1.55)
    var x = Math.round(cx - bracketDist)
    var baseY = Math.round(cy - bracketDist - fs * 0.85)
    var y = baseY - (rows.length - 1) * lineH

    ctx.save()
    ctx.globalAlpha = 0.96
    ctx.textAlign = "left"
    ctx.textBaseline = "middle"
    ctx.font = "600 " + fs + "px 'JetBrainsMono Nerd Font'"
    for (var i = 0; i < rows.length; i++) {
      var rowY = y + i * lineH
      var hot = !!rows[i].hot
      var prefix = rows[i].icon + " "
      ctx.fillStyle = root.rgba(hot ? root.colCrimsonHot : root.colCrimsonBright, 0.95)
      ctx.fillText(prefix, x, rowY)
      ctx.fillStyle = root.rgba(hot ? root.colCrimsonBright : root.colWhite, 0.92)
      ctx.fillText(rows[i].value, x + ctx.measureText(prefix).width, rowY)
    }
    ctx.restore()
  }

  // Top-right status badges, always visible in assembled AND disassembled
  // mode (not bound to the HUD morph fade): battery status, microphone and
  // camera privacy indicators. Sits just above the top-right HUD bracket
  // corner (right-aligned with it, growing upward when extra rows exist).
  // Low/critical battery is accent-hot, normal battery stays in the
  // foreground tone.
  function drawStatusBadges(ctx, W, H) {
    var items = []
    if (root.batteryPercent >= 0) {
      var pct = Math.round(root.batteryPercent)
      var charging = root.batteryStatus === "charging"
      var battLow = root.batteryLevel === "low" || root.batteryLevel === "critical" || pct < 20
      items.push({
        text: (charging ? "\uF0E7 " : "\uF240 ") + pct + "%",
        hot: battLow && !charging,
        charging: charging
      })
    }
    if (root.privacyMic) items.push({ text: "\uF130 MIC", hot: true, charging: false })
    if (root.privacyCam) items.push({ text: "\uF030 CAM", hot: true, charging: false })
    if (items.length === 0) return
    var cx = W * 0.5
    var cy = H * 0.5
    var bracketDist = root.baseRadius * 1.38
    var fs = Math.max(9, Math.min(12, Math.round(root.baseRadius * 0.10)))
    var lineH = Math.round(fs * 1.55)
    // Assembled: right-aligned with the top-right bracket corner. Disassembled:
    // slide slightly right toward the window edge so the battery text clears
    // the 3D ring arc instead of overlapping it.
    var eased = easeInOutCubic(root.morphProgress)
    var anchorX = cx + bracketDist
    var disX = W - 10
    // morphProgress: 0 = disassembled (3D), 1 = assembled reticle.
    var x = Math.round(anchorX + (disX - anchorX) * (1 - eased))
    var baseY = Math.round(cy - bracketDist - fs * 0.85)
    var topY = baseY - (items.length - 1) * lineH
    ctx.save()
    ctx.textAlign = "right"
    ctx.textBaseline = "middle"
    ctx.font = "600 " + fs + "px 'JetBrainsMono Nerd Font'"
    for (var i = 0; i < items.length; i++) {
      var color = items[i].charging ? root.colCrimsonBright : (items[i].hot ? root.colCrimsonHot : root.colWhite)
      ctx.fillStyle = root.rgba(color, items[i].hot || items[i].charging ? 0.95 : 0.88)
      ctx.fillText(items[i].text, x, topY + i * lineH)
    }
    ctx.restore()
  }

  // Bottom-right power-profile icon, shown only while the HUD is assembled
  // (fades with the HUD morph like the stats block; hidden in disassembled
  // mode). Icon-only (no text), twice the bottom-left system-stats icon size:
  // power-saver = green leaf, balanced = blue battery, performance = yellow
  // bolt. Sits inside the bottom-right HUD bracket corner, mirroring the stats
  // block.
  function drawPowerBadge(ctx, W, H, hudAlpha) {
    if (hudAlpha <= 0.01) return
    var mode = String(root.powerMode || "").toLowerCase()
    if (mode !== "power-saver" && mode !== "balanced" && mode !== "performance") return
    var icon, color
    if (mode === "power-saver") {
      icon = "\uF06C"; color = "#4ADE80"
    } else if (mode === "performance") {
      icon = "\uF0E7"; color = "#FFD43B"
    } else {
      icon = "\uF240"; color = "#4A9EFF"
    }

    var cx = W * 0.5
    var cy = H * 0.5
    var bracketDist = root.baseRadius * 1.38
    var bracketLen = Math.max(8, root.baseRadius * 0.11)
    // Twice the bottom-left system-stats icon size (same scaling/weight).
    var fs = 2 * Math.max(7, Math.min(11, Math.round(root.baseRadius * 0.085)))
    var lineH = Math.round(fs * 1.35)
    var rightX = Math.round(cx + bracketDist - bracketLen - 3)
    var y = Math.round(cy + bracketDist - lineH * 0.7)

    ctx.save()
    ctx.globalAlpha = hudAlpha * 0.95
    ctx.textAlign = "right"
    ctx.textBaseline = "middle"
    ctx.font = "400 " + fs + "px 'JetBrainsMono Nerd Font'"
    ctx.fillStyle = root.rgba(color, 0.95)
    ctx.fillText(icon, rightX, y)
    ctx.restore()
  }

  // Expand-and-fade ring + short label for external system events.
  function renderEvent(ctx, W, H) {
    if (!root.eventActive) return
    var p = Math.max(0, Math.min(1, root.eventProgress))
    var ease = 1 - Math.pow(1 - p, 3)
    var fade = Math.pow(1 - p, 1.6)
    var cx = W * 0.5
    var cy = H * 0.5
    var r = root.baseRadius * (1.16 + 0.56 * ease)
    ctx.save()
    ctx.strokeStyle = root.rgba(root.colCrimsonBright, 0.75 * fade * root.glowScale)
    ctx.lineWidth = 1.0 + 1.4 * (1 - p)
    ctx.beginPath()
    ctx.arc(cx, cy, r, 0, Math.PI * 2)
    ctx.stroke()
    ctx.strokeStyle = root.rgba(root.colCrimsonHot, 0.35 * fade * root.glowScale)
    ctx.lineWidth = 1.0
    ctx.beginPath()
    ctx.arc(cx, cy, r * 1.06, 0, Math.PI * 2)
    ctx.stroke()
    if (root.eventLabel) {
      var fa = Math.min(1, root.eventRing * 1.6)
      var fs = Math.max(9, Math.min(11, Math.round(root.baseRadius * 0.092)))
      ctx.globalAlpha = fa * 0.95
      ctx.fillStyle = root.rgba(root.colCrimsonBright, 0.95)
      ctx.font = "600 " + fs + "px 'JetBrainsMono Nerd Font'"
      ctx.textAlign = "center"
      ctx.textBaseline = "middle"
      ctx.fillText(String(root.eventLabel).toUpperCase(), cx, cy + root.baseRadius * 1.38 + fs * 1.55)
    }
    ctx.restore()
  }

  function renderAssembledHUD(ctx, eased, W, H) {
    var hudAlpha = Math.max(0, (eased - 0.45) / 0.55)
    if (hudAlpha <= 0.01) return

    var cx = W * 0.5
    var cy = H * 0.5
    var bracketDist = root.baseRadius * 1.38 + (1 - hudAlpha) * 14
    var bracketLen = Math.max(8, root.baseRadius * 0.11)

    // Busy/finish halo: two hairline circles breathing around the reticle.
    if (root.effectGlow > 0.01) {
      var haloPulse = 0.65 + 0.35 * Math.sin(root.elapsed * 2.4)
      ctx.strokeStyle = root.rgba(root.colCrimsonBright, 0.10 * root.effectGlow * haloPulse * root.glowScale)
      ctx.lineWidth = 1
      ctx.beginPath()
      ctx.arc(cx, cy, root.baseRadius * 1.30, 0, Math.PI * 2)
      ctx.stroke()
      ctx.strokeStyle = root.rgba(root.colCrimsonHot, 0.07 * root.effectGlow * (1.3 - haloPulse) * root.glowScale)
      ctx.beginPath()
      ctx.arc(cx, cy, root.baseRadius * 1.36, 0, Math.PI * 2)
      ctx.stroke()
    }

    var corners = [[-1, -1], [1, -1], [1, 1], [-1, 1]]
    ctx.globalAlpha = hudAlpha
    for (var i = 0; i < corners.length; i++) {
      var sx = corners[i][0]
      var sy = corners[i][1]
      var bx = cx + sx * bracketDist
      var by = cy + sy * bracketDist
      ctx.strokeStyle = root.rgba(root.colCrimson, 0.85)
      ctx.lineWidth = 1.1
      ctx.beginPath()
      ctx.moveTo(bx - sx * bracketLen, by)
      ctx.lineTo(bx, by)
      ctx.lineTo(bx, by - sy * bracketLen)
      ctx.stroke()

      ctx.fillStyle = root.colWhite
      ctx.fillRect(bx - 0.75, by - 0.75, 1.5, 1.5)
    }

    // Center name at 11 px, tracked out 0.4 em (default 'Oma_HUD'). Qt Canvas
    // has no letterSpacing, so each glyph is placed by hand (same optical
    // offset as the source). Custom names shrink to fit inside the center.
    var text = String(root.hudName || "").replace(/\s+/g, " ").trim().slice(0, 16)
    if (text.length === 0) text = "Oma_HUD"
    var fontSize = 11
    var track = 0.4 * fontSize
    var maxTextWidth = root.baseRadius * 1.22
    function labelTotal(s, fs) {
      var tr = 0.4 * fs
      ctx.font = "500 " + fs + "px Inter"
      var sum = 0
      for (var i = 0; i < s.length; i++) sum += probeWidth(ctx, s.charAt(i))
      if (s.length > 1) sum += tr * (s.length - 1)
      return sum
    }
    var total = labelTotal(text, fontSize)
    while (total > maxTextWidth && fontSize > 5) {
      fontSize -= 1
      total = labelTotal(text, fontSize)
    }
    track = 0.4 * fontSize
    ctx.font = "500 " + fontSize + "px Inter"
    ctx.fillStyle = root.colWhite
    ctx.textAlign = "left"
    ctx.textBaseline = "middle"
    var widths = []
    for (var k = 0; k < text.length; k++) widths.push(probeWidth(ctx, text.charAt(k)))
    var startX = cx + 2.2 - total * 0.5
    for (var m = 0; m < text.length; m++) {
      ctx.fillText(text.charAt(m), startX, cy + 0.5)
      startX += widths[m] + track
    }
    ctx.globalAlpha = 1

    root.drawStatsBlock(ctx, W, H, hudAlpha)
    root.drawPowerBadge(ctx, W, H, hudAlpha)
  }

  // -------------------------------------------------------------------- frame

  readonly property var ringCfg: [
    { id: "rear-dial", radiusRatio: 1.04, axialOffsetRatio: -1.18, assembledRadiusRatio: 1.06, speed: 0.16, phase: 0.4, breathAmp: 4.5, breathFreq: 0.9, breathPhase: 0.0 },
    { id: "rear-segmented", radiusRatio: 0.82, axialOffsetRatio: -0.62, assembledRadiusRatio: 0.90, speed: -0.24, phase: 1.9, breathAmp: 3.5, breathFreq: 1.1, breathPhase: 1.2 },
    { id: "central-core", radiusRatio: 0.68, axialOffsetRatio: 0.0, assembledRadiusRatio: 0.72, speed: -0.32, phase: 0.8, breathAmp: 2.2, breathFreq: 1.25, breathPhase: 2.4 },
    { id: "front-white", radiusRatio: 0.76, axialOffsetRatio: 0.64, assembledRadiusRatio: 0.56, speed: 0.28, phase: 2.7, breathAmp: 3.8, breathFreq: 1.0, breathPhase: 3.7 },
    { id: "front-hairline", radiusRatio: 0.94, axialOffsetRatio: 1.16, assembledRadiusRatio: 1.18, speed: -0.14, phase: 4.1, breathAmp: 4.8, breathFreq: 0.85, breathPhase: 5.0 },
    { id: "audio-wave", radiusRatio: 0.98, axialOffsetRatio: 1.20, assembledRadiusRatio: 1.18, speed: 0.0, phase: 0.0, breathAmp: 0.0, breathFreq: 0.0, breathPhase: 0.0 }
  ]

  function renderFrame(ctx) {
    var W = root.width
    var H = root.height
    if (W <= 0.5 || H <= 0.5) return

    if (root.testMode) {
      root.elapsed = root.testTime
      root.morphProgress = root.testMorph
      root.busyMix = (root.busy && root.effectsEnabled) ? 1 : 0
      root.finishGlow = 0
      root.bounceScale = 1
    }

    // Canvas keeps the previous frame; clear it so the surface stays
    // transparent (the source fills #151515, a companion must not).
    ctx.clearRect(0, 0, W, H)

    var time = (root.reduceMotion && !root.testMode) ? 0 : root.elapsed
    var eased = easeInOutCubic(root.morphProgress)
    var yaw = 0.75 + (Math.PI * 0.5 - 0.75) * eased

    // Slight completion bounce: scale the whole HUD around its center.
    var bounced = Math.abs(root.bounceScale - 1) > 0.0002
    if (bounced) {
      ctx.save()
      ctx.translate(W * 0.5, H * 0.5)
      ctx.scale(root.bounceScale, root.bounceScale)
      ctx.translate(-W * 0.5, -H * 0.5)
    }

    // No background fill: the companion is transparent by design.
    drawDiagonalAxis(ctx, eased, yaw, W, H)

    var states = []
    var speedBoost = 1 + 0.35 * root.busyMix
    for (var i = 0; i < ringCfg.length; i++) {
      var r = ringCfg[i]
      var breath = Math.sin(time * r.breathFreq + r.breathPhase) * r.breathAmp * (1 - eased)
      var baseAxial = r.axialOffsetRatio * root.baseRadius * 1.22 * (1 - eased)
      var axialX = baseAxial + breath
      var radius = root.baseRadius * (r.radiusRatio * (1 - eased) + r.assembledRadiusRatio * eased)
      var rotation
      if (root.testMode) {
        // Deterministic frame for the pixel comparison against the original.
        rotation = r.phase + time * r.speed * speedBoost
      } else if (r.id === "rear-dial") {
        rotation = r.phase + root.dialRotation
      } else if (r.id === "front-white") {
        rotation = r.phase + root.whiteRotation
      } else {
        rotation = r.phase + time * r.speed * speedBoost
      }
      var center = projectPoint(axialX, 0, 0, yaw, 0, 0, W, H)
      states.push({ cfg: r, axialX: axialX, radius: radius, rotation: rotation, depth: center.z })
    }
    states.sort(function (a, b) { return b.depth - a.depth })

    var glow = root.effectGlow * root.glowScale
    var ringAlpha = root.offlineRingAlpha
    for (var s = 0; s < states.length; s++) {
      var st = states[s]
      // Only the decorative rings disappear offline; rear-dial (RAM),
      // front-white (CPU), central-core and audio-wave stay.
      var optionalRing = st.cfg.id === "rear-segmented" || st.cfg.id === "front-hairline"
      if (optionalRing && ringAlpha < 0.01) continue
      if (optionalRing) {
        ctx.save()
        ctx.globalAlpha *= ringAlpha
      }
      switch (st.cfg.id) {
      case "rear-dial":
        renderRearDial(ctx, st.axialX, st.radius, st.rotation, yaw, 0, 0, W, H, glow)
        break
      case "rear-segmented":
        renderRearSegmented(ctx, st.axialX, st.radius, st.rotation, yaw, 0, 0, W, H, glow)
        break
      case "central-core":
        renderCentralCore(ctx, st.axialX, st.radius, st.rotation, time, yaw, 0, 0, W, H, glow)
        break
      case "front-white":
        renderFrontWhite(ctx, st.axialX, st.radius, st.rotation, yaw, 0, 0, W, H, glow)
        break
      case "front-hairline":
        renderFrontHairline(ctx, st.axialX, st.radius, st.rotation, yaw, 0, 0, W, H, glow)
        break
      case "audio-wave":
        renderAudioWave(ctx, st.axialX, st.radius, time, yaw, 0, 0, W, H, glow)
        break
      }
      if (optionalRing) ctx.restore()
    }

    renderParticles(ctx, time, eased, yaw, W, H)
    renderAssembledHUD(ctx, eased, W, H)
    drawAgentBlock(ctx, W, H)
    drawStatusBadges(ctx, W, H)
    renderEvent(ctx, W, H)
    if (bounced) ctx.restore()
  }

  function triggerFinish() {
    if (!root.effectsEnabled || root.testMode) return
    root.finishActive = true
    root.finishStartMs = Date.now()
    root.finishGlow = 0
    root.bounceScale = 1
    root.lastMs = Date.now()
    canvas.requestPaint()
  }

  onFinishPulseChanged: {
    if (root.finishPulse > 0) root.triggerFinish()
  }

  onEventPulseChanged: {
    if (root.eventPulse <= 0 || root.testMode) return
    root.eventActive = true
    root.eventStartMs = Date.now()
    root.eventProgress = 0
    root.eventRing = 0
    root.lastMs = Date.now()
    canvas.requestPaint()
  }

  onEffectsEnabledChanged: {
    if (!root.effectsEnabled) {
      root.finishActive = false
      root.finishGlow = 0
      root.bounceScale = 1
    }
  }

  onAssembledChanged: if (!testMode) lastMs = Date.now()
}

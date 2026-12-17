// OpenCode v2 -> Oma_HUD companion agent state bridge.
//
// Tracks which OpenCode sessions are executing and mirrors that into
// ~/.local/state/omarchy/oma-hud/agent.json, the single file the Oma_HUD
// companion (and the bjorn.oma-hud-control bar popup) reads:
//
//   { "busy": true, "sessions": 1, "tasks": 0, "approval": false,
//     "error": "", "started": 1765900000, "updated": 1765900005, "tokens": 0 }
//
// "busy" is what the companion draws; "sessions" is how many sessions are busy
// right now; "approval" is true while a permission prompt is pending; "error"
// carries the last failure message; "started" is when the current busy run
// began; "tokens" is the latest reported token usage when the event carries
// it; "updated" is epoch seconds of the last write. A missing file means idle,
// so there is nothing to clean up on exit.
//
// OpenCode v2 plugins default-export a definition with `id` and `setup(ctx)`
// (or `effect`). Events arrive on ctx.event.subscribe() as
// { type, data: { sessionID, ... } }. Some events are delivered more than once,
// so busy sessions live in a Set and writes happen on transitions only.
//
// Writes land through tmp + rename under the same flock file the `oma-hud-agent`
// CLI takes (agent.lock), so CLI and plugin cannot interleave a half-written
// file.
//
// Nothing in here may throw or block the client: a missing, unwritable or
// garbage state dir just means the file is not written this time.

import fs from "node:fs"
import path from "node:path"
import { spawnSync } from "node:child_process"

const DEBOUNCE_MS = 150

function stateDir() {
  const home = process.env.HOME || process.env.USERPROFILE || "/tmp"
  const base = process.env.XDG_STATE_HOME || path.join(home, ".local", "state")
  return path.join(base, "omarchy", "oma-hud")
}

// Atomic write of the whole state. Never throws.
function writeState(state) {
  const dir = stateDir()
  const file = path.join(dir, "agent.json")
  const lock = path.join(dir, "agent.lock")
  const now = Math.floor(Date.now() / 1000)
  const busy = Boolean(state.busy)
  const payload = `${JSON.stringify({
    busy,
    sessions: Math.max(0, Math.trunc(Number(state.sessions) || 0)),
    tasks: Math.max(0, Math.trunc(Number(state.tasks) || 0)),
    approval: Boolean(state.approval),
    error: typeof state.error === "string" ? state.error.slice(0, 120) : "",
    started: busy ? Math.max(0, Math.trunc(Number(state.started) || 0)) : 0,
    updated: now,
    tokens: Math.max(0, Math.trunc(Number(state.tokens) || 0)),
  })}\n`
  let tmp = null
  try {
    fs.mkdirSync(dir, { recursive: true })
    tmp = path.join(dir, `.agent.json.${process.pid}.${Date.now().toString(36)}.${Math.random().toString(36).slice(2, 8)}`)
    fs.writeFileSync(tmp, payload, { mode: 0o644 })
    // Same lock path as the CLI: `flock <lock> mv <tmp> <file>` makes the
    // critical section a single atomic rename across processes.
    try {
      const r = spawnSync("flock", ["-w", "1", lock, "mv", "-f", tmp, file], { stdio: "ignore", timeout: 1500 })
      if (r && r.status === 0) {
        tmp = null
        return
      }
    } catch {
      // no flock binary: fall through, rename alone is still atomic
    }
    fs.renameSync(tmp, file)
    tmp = null
  } catch {
    // state dir missing/unwritable, rename raced, whatever: stay silent
  } finally {
    if (tmp) {
      try {
        fs.unlinkSync(tmp)
      } catch {}
    }
  }
}

function sessionID(event) {
  const p = event?.data || {}
  return p.sessionID || p.sessionId || p.info?.id || p.id || event?.sessionID || null
}

// A session is working from the moment it starts executing until that run
// finishes. Step and tool events are included as defensive signals (the plugin
// can be hot-reloaded in the middle of a turn, after execution.started fired).
const START_EVENTS = new Set([
  "session.execution.started",
  "session.step.started",
  "session.compaction.started",
  "session.tool.input.started",
  "session.tool.called",
  "session.tool.progress",
])

const END_EVENTS = new Set([
  "session.execution.succeeded",
  "session.execution.failed",
  "session.execution.interrupted",
  "session.step.failed",
  "session.compaction.ended",
  "session.compaction.failed",
  "session.idle",
  "session.error",
  "session.deleted",
])

const FAIL_EVENTS = new Set([
  "session.execution.failed",
  "session.step.failed",
  "session.error",
])

function errorText(event) {
  try {
    const p = event?.data || {}
    const e = p.error ?? p.reason ?? p.message ?? p.info?.error
    const text = typeof e === "string" ? e : (e?.message || e?.data?.message || e?.name || "")
    return String(text || "Execution failed").slice(0, 120)
  } catch {
    return "Execution failed"
  }
}

// Best-effort token extraction from message.updated / session.updated events.
function tokenCount(event) {
  try {
    const p = event?.data || {}
    const info = p.info || p.message || p
    const candidates = [info.tokens, info.usage, p.tokens, p.usage]
    for (const t of candidates) {
      if (typeof t === "number" && isFinite(t) && t >= 0) return Math.trunc(t)
      if (t && typeof t === "object") {
        if (typeof t.total === "number" && isFinite(t.total)) return Math.trunc(t.total)
        const cache = t.cache && typeof t.cache === "object" ? t.cache : {}
        const sum = [t.input, t.output, t.reasoning, cache.read, cache.write]
          .reduce((a, v) => a + (typeof v === "number" && isFinite(v) ? v : 0), 0)
        if (sum > 0) return Math.trunc(sum)
      }
    }
  } catch {}
  return null
}

function approvalKey(event) {
  const p = event?.data || {}
  const sid = sessionID(event) || ""
  const rid = p.requestID || p.id || p.permissionID || p.approvalID || ""
  return { sid, key: `${sid}:${rid}` }
}

export default {
  id: "oma-hud-agent",
  setup(ctx) {
    const busy = new Set()
    const approvals = new Set()
    let tasks = 0
    let error = ""
    let started = 0
    let tokens = 0
    let timer = null
    let pending = false
    let lastKey = ""

    function snapshot() {
      const isBusy = busy.size > 0
      const now = Math.floor(Date.now() / 1000)
      if (isBusy) {
        if (!started) started = now
      } else {
        started = 0
      }
      return {
        busy: isBusy,
        sessions: busy.size,
        tasks,
        approval: approvals.size > 0,
        error,
        started,
        tokens,
      }
    }

    function flush() {
      try {
        timer = null
        if (!pending) return
        pending = false
        const s = snapshot()
        const key = JSON.stringify(s)
        if (key === lastKey) return
        writeState(s)
        lastKey = key
      } catch {}
    }

    function schedule() {
      try {
        pending = true
        if (timer) return
        timer = setTimeout(flush, DEBOUNCE_MS)
        timer.unref?.()
      } catch {}
    }

    function clearApprovals(sid) {
      if (!sid) return false
      let changed = false
      for (const k of [...approvals]) {
        if (k.startsWith(`${sid}:`)) {
          approvals.delete(k)
          changed = true
        }
      }
      return changed
    }

    function handle(event) {
      try {
        const type = event?.type
        const p = event?.data || {}
        if (type === "session.status") {
          // Kept for compatibility in case v2 emits v1-style status updates.
          const id = sessionID(event)
          if (!id) return
          const status = typeof p.status === "string" ? p.status : p.status?.type
          if (status === "busy" || status === "retry") {
            if (!busy.has(id)) {
              busy.add(id)
              error = ""
              schedule()
            }
          } else if (status === "idle") {
            const removed = busy.delete(id)
            const cleared = clearApprovals(id)
            if (removed || cleared) schedule()
          }
          return
        }
        if (type === "permission.asked") {
          const { sid, key } = approvalKey(event)
          if (!approvals.has(key)) {
            approvals.add(key)
            schedule()
          }
          if (sid && !busy.has(sid)) {
            busy.add(sid)
            schedule()
          }
          return
        }
        if (type === "permission.replied") {
          const { sid, key } = approvalKey(event)
          let changed = approvals.delete(key)
          if (sid && (!p.requestID && !p.id || !changed)) changed = clearApprovals(sid) || changed
          if (changed) schedule()
          return
        }
        if (type === "message.updated" || type === "session.updated") {
          const n = tokenCount(event)
          if (n !== null && n !== tokens) {
            tokens = n
            schedule()
          }
          return
        }
        if (START_EVENTS.has(type)) {
          const id = sessionID(event)
          // shell.* / global shell events carry no sessionID and are ignored.
          if (!id) return
          if (!busy.has(id)) {
            busy.add(id)
            error = ""
            schedule()
          }
          return
        }
        if (END_EVENTS.has(type)) {
          const id = sessionID(event)
          if (!id) return
          let changed = busy.delete(id)
          if (clearApprovals(id)) changed = true
          if (FAIL_EVENTS.has(type)) {
            const nextError = errorText(event)
            if (nextError && nextError !== error) {
              error = nextError
              changed = true
            }
          }
          if (changed) schedule()
        }
      } catch {}
    }

    const controller = new AbortController()
    void (async () => {
      try {
        for await (const event of ctx.event.subscribe({ signal: controller.signal })) {
          handle(event)
        }
      } catch {}
    })()

    // Start from a clean slate so a previous crash/hot-reload cannot leave a
    // stale busy flag behind; the next event re-asserts busy within a step.
    const initial = { busy: false, sessions: 0, tasks: 0, approval: false, error: "", started: 0, updated: 0, tokens: 0 }
    writeState(initial)
    lastKey = JSON.stringify({ busy: false, sessions: 0, tasks: 0, approval: false, error: "", started: 0, tokens: 0 })

    return () => {
      try {
        controller.abort()
        if (timer) clearTimeout(timer)
        timer = null
        pending = false
        busy.clear()
        approvals.clear()
        tasks = 0
        error = ""
        started = 0
        tokens = 0
        writeState({ busy: false, sessions: 0, tasks: 0, approval: false, error: "", started: 0, tokens: 0 })
      } catch {}
    }
  },
}

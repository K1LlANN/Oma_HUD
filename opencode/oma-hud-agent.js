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
// is a fixed "error" marker (empty when clear), never raw error text; "started"
// is when the current busy run began; "tokens" is the latest reported token
// usage when the event carries it; "updated" is epoch seconds of the last
// write. A missing file means idle, so there is nothing to clean up on exit.
//
// OpenCode v2 plugins default-export a definition with `id` and `setup(ctx)`
// (or `effect`). Events arrive on ctx.event.subscribe() as
// { type, data: { sessionID, ... } }. Some events are delivered more than once,
// so busy sessions live in a Set and writes happen on transitions only.
//
// Writes go through the shared `oma-hud-agent sync-source opencode`
// aggregator (same flock file, tmp+mv), which merges OpenCode with hook/manual
// sources from other agent providers into agent.json. If the CLI is not
// installed, the plugin falls back to writing agent.json directly under the
// same lock. The state directory is kept private (0700, owned by this user)
// and the temp/lock files are created exclusively with mode 0600. `error` is
// only a fixed marker ("error" or "") — raw provider/execution error text is
// never persisted.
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

// Create the state directory if needed, then verify it is a real directory
// owned by us with no group/other permissions. Returns the path or null.
function privateStateDir() {
  const dir = stateDir()
  try {
    fs.mkdirSync(dir, { recursive: true, mode: 0o700 })
    const uid = typeof process.getuid === "function" ? process.getuid() : null
    const first = fs.lstatSync(dir)
    if (!first.isDirectory() || uid === null || first.uid !== uid) return null
    if ((first.mode & 0o077) !== 0) fs.chmodSync(dir, 0o700)
    const verified = fs.lstatSync(dir)
    if (!verified.isDirectory() || verified.uid !== uid || (verified.mode & 0o077) !== 0) return null
    return dir
  } catch {
    return null
  }
}

// Ensure the flock file is a regular file owned by us with mode 0600.
function privateLockFile(lock) {
  const uid = typeof process.getuid === "function" ? process.getuid() : null
  try {
    let st = fs.lstatSync(lock)
    if (!st.isFile() || st.isSymbolicLink() || uid === null || st.uid !== uid) return false
    if ((st.mode & 0o077) !== 0) fs.chmodSync(lock, 0o600)
    st = fs.lstatSync(lock)
    return st.isFile() && st.uid === uid && (st.mode & 0o077) === 0
  } catch {
    try {
      const fd = fs.openSync(lock, "wx", 0o600)
      try {
        fs.fchmodSync(fd, 0o600)
      } finally {
        fs.closeSync(fd)
      }
      return true
    } catch {
      try {
        const st = fs.lstatSync(lock)
        return st.isFile() && st.uid === uid && (st.mode & 0o077) === 0
      } catch {
        return false
      }
    }
  }
}

function stateCli() {
  const home = process.env.HOME || process.env.USERPROFILE || ""
  if (home) {
    const local = path.join(home, ".local", "bin", "oma-hud-agent")
    try {
      if (fs.statSync(local).isFile()) return local
    } catch {}
  }
  return "oma-hud-agent"
}

// Atomic write of the whole state when the aggregator CLI is unavailable.
function writeDirect(fields) {
  const dir = privateStateDir()
  if (!dir) return
  const file = path.join(dir, "agent.json")
  const lock = path.join(dir, "agent.lock")
  const now = Math.floor(Date.now() / 1000)
  const payload = `${JSON.stringify({
    busy: fields.busy,
    sessions: fields.sessions,
    tasks: fields.tasks,
    approval: fields.approval,
    error: fields.error,
    started: fields.started,
    updated: now,
    tokens: fields.tokens,
  })}\n`
  let tmp = null
  try {
    tmp = path.join(dir, `.agent.json.${process.pid}.${Date.now().toString(36)}.${Math.random().toString(36).slice(2, 8)}`)
    const fd = fs.openSync(tmp, "wx", 0o600)
    try {
      fs.fchmodSync(fd, 0o600)
      fs.writeFileSync(fd, payload)
    } finally {
      fs.closeSync(fd)
    }
    // Same lock path as the CLI: `flock <lock> mv <tmp> <file>` makes the
    // critical section a single atomic rename across processes.
    if (privateLockFile(lock)) {
      try {
        const r = spawnSync("flock", ["-w", "1", lock, "mv", "-f", tmp, file], { stdio: "ignore", timeout: 1500 })
        if (r && r.status === 0) {
          tmp = null
          return
        }
      } catch {
        // no flock binary: fall through, rename alone is still atomic
      }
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

// Atomic write of the whole state. Never throws.
function writeState(state) {
  const busy = Boolean(state.busy)
  const hasError = state.error === true || (typeof state.error === "string" && state.error.length > 0)
  const fields = {
    busy,
    sessions: Math.max(0, Math.trunc(Number(state.sessions) || 0)),
    tasks: Math.max(0, Math.trunc(Number(state.tasks) || 0)),
    approval: Boolean(state.approval),
    // Fixed marker only; never persist raw provider or execution error text.
    error: hasError ? "error" : "",
    started: busy ? Math.max(0, Math.trunc(Number(state.started) || 0)) : 0,
    tokens: Math.max(0, Math.trunc(Number(state.tokens) || 0)),
  }
  // Prefer the shared aggregator so OpenCode coexists with other providers'
  // hook/manual state. Fall back to a direct write only when the CLI is absent.
  try {
    const r = spawnSync(stateCli(), ["sync-source", "opencode"], {
      input: `${JSON.stringify(fields)}\n`,
      stdio: ["pipe", "ignore", "ignore"],
      timeout: 1500,
    })
    if (r && !r.error && r.status === 0) return
  } catch {}
  writeDirect(fields)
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

function errorText() {
  // Only signal that a run failed; raw provider/execution error text must not
  // be written to the shared state file.
  return "error"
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

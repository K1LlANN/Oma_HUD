#!/usr/bin/env python3
"""Oma_HUD session / sleep / lock watcher.

Emits small events to Companion.qml on stdout:

    host <hostname>
    event boot                 cold boot (or first run)
    event welcome <seconds>    resume from hibernate/suspend or unlock from lockscreen

State is kept in ~/.local/state/omarchy/oma-hud/session.json:
- boot_id distinguishes a real boot from a shell restart (same boot -> silent,
  so restarting the shell for development does not replay the opening);
- last_seen is a heartbeat used as the fallback away-start time;
- asleep/asleep_since are set from logind's PrepareForSleep signal before
  suspend/hibernate, so a hibernate wake after a fresh boot is still
  recognised as "welcome back" and its off-duration is preserved.

Lock state comes from `omarchy-shell lock status` (the Omarchy Lockscreen uses
ext-session-lock directly, so logind's LockedHint does not reflect it).
"""
import json
import os
import socket
import stat
import subprocess
import sys
import tempfile
import time

import dbus
import dbus.mainloop.glib
from gi.repository import GLib

STATE_DIR = os.path.join(
    os.environ.get("XDG_STATE_HOME") or os.path.join(os.path.expanduser("~"), ".local", "state"),
    "omarchy", "oma-hud",
)
STATE_FILE = os.path.join(STATE_DIR, "session.json")
POLL_MS = 1000
HEARTBEAT_SECONDS = 10.0
UNLOCKED_WAKE_DELAY = 0.9
HIBERNATE_WAKE_SETTLE = 1.2


def emit(line):
    try:
        sys.stdout.write(line + "\n")
        sys.stdout.flush()
    except BrokenPipeError:
        os._exit(0)


def read_boot_id():
    try:
        with open("/proc/sys/kernel/random/boot_id", "r") as f:
            return f.read().strip()
    except Exception:
        return ""


def load_state():
    try:
        with open(STATE_FILE, "r") as f:
            data = json.load(f)
        return data if isinstance(data, dict) else None
    except Exception:
        return None


def private_state_dir():
    try:
        os.makedirs(STATE_DIR, mode=0o700, exist_ok=True)
        st = os.lstat(STATE_DIR)
        if not stat.S_ISDIR(st.st_mode) or stat.S_ISLNK(st.st_mode):
            return False
        if st.st_uid != os.getuid():
            return False
        if st.st_mode & 0o077:
            os.chmod(STATE_DIR, 0o700)
            st = os.lstat(STATE_DIR)
        return not (st.st_mode & 0o077)
    except Exception:
        return False


def save_state(state):
    tmp = ""
    try:
        if not private_state_dir():
            return
        fd, tmp = tempfile.mkstemp(prefix=".session.json.tmp.", dir=STATE_DIR)
        try:
            os.fchmod(fd, 0o600)
            with os.fdopen(fd, "w") as f:
                json.dump(state, f, separators=(",", ":"))
        except Exception:
            try:
                os.close(fd)
            except Exception:
                pass
            raise
        os.replace(tmp, STATE_FILE)
        tmp = ""
    except Exception:
        pass
    finally:
        if tmp:
            try:
                os.unlink(tmp)
            except Exception:
                pass


def session_locked():
    try:
        out = subprocess.run(
            ["omarchy-shell", "lock", "status"],
            stdout=subprocess.PIPE, stderr=subprocess.DEVNULL,
            timeout=1.5, text=True, check=False,
        ).stdout.strip()
        data = json.loads(out)
        return bool(data.get("locked") or data.get("sessionLocked"))
    except Exception:
        return False


def main():
    dbus.mainloop.glib.DBusGMainLoop(set_as_default=True)
    try:
        bus = dbus.SystemBus()
    except Exception:
        bus = None

    now = time.time()
    cur_boot = read_boot_id()
    emit("host %s" % (socket.gethostname() or "Oma_HUD"))

    prev = load_state()
    state = {
        "boot_id": cur_boot,
        "last_seen": int(now),
        "asleep": False,
        "asleep_since": 0,
        "locked": False,
        "locked_at": 0,
    }
    pending_wake_since = None
    pending_emit_after = None

    if prev is None:
        emit("event boot")
    elif str(prev.get("boot_id") or "") != cur_boot:
        if prev.get("asleep"):
            # Hibernate / hybrid sleep: the process did not survive, but the
            # pre-sleep marker did. Wait briefly for a lockscreen to settle.
            pending_wake_since = float(prev.get("asleep_since") or prev.get("last_seen") or now)
            pending_emit_after = now + HIBERNATE_WAKE_SETTLE
        else:
            emit("event boot")
    # Same boot_id: shell restart, stay silent. If the shell died while locked,
    # keep the lock start so the unlock greeting still reports the full time.
    elif prev.get("locked") and prev.get("locked_at"):
        state["locked_at"] = int(prev.get("locked_at") or 0)

    initial_locked = session_locked()
    state["locked"] = initial_locked
    if initial_locked:
        if not state.get("locked_at"):
            state["locked_at"] = int(now)
    else:
        state["locked_at"] = 0
    save_state(state)

    last_save = now
    dirty = [False]

    def on_prepare_for_sleep(active):
        now_cb = time.time()
        if bool(active):
            state["asleep"] = True
            state["asleep_since"] = int(now_cb)
            save_state(state)
            dirty[0] = False
        else:
            nonlocal pending_wake_since, pending_emit_after
            if state.get("asleep"):
                pending_wake_since = float(state.get("asleep_since") or now_cb)
                pending_emit_after = now_cb + UNLOCKED_WAKE_DELAY
            state["asleep"] = False
            state["asleep_since"] = 0
            save_state(state)
            dirty[0] = False

    if bus is not None:
        try:
            bus.add_signal_receiver(
                on_prepare_for_sleep,
                dbus_interface="org.freedesktop.login1.Manager",
                signal_name="PrepareForSleep",
                path="/org/freedesktop/login1",
            )
        except Exception:
            pass

    def tick():
        nonlocal pending_wake_since, pending_emit_after, last_save
        now_t = time.time()
        locked_now = session_locked()

        if locked_now != bool(state.get("locked")):
            if locked_now:
                state["locked"] = True
                state["locked_at"] = int(now_t)
                dirty[0] = True
            else:
                state["locked"] = False
                dirty[0] = True
                if pending_wake_since is not None:
                    start = pending_wake_since
                    pending_wake_since = None
                    pending_emit_after = None
                elif state.get("locked_at"):
                    start = float(state["locked_at"])
                else:
                    start = None
                state["locked_at"] = 0
                if start is not None:
                    away = max(0, int(round(now_t - start)))
                    emit("event welcome %d" % away)

        if pending_wake_since is not None and not state.get("locked"):
            if pending_emit_after is None:
                pending_emit_after = now_t + UNLOCKED_WAKE_DELAY
            if now_t >= pending_emit_after:
                away = max(0, int(round(now_t - pending_wake_since)))
                emit("event welcome %d" % away)
                pending_wake_since = None
                pending_emit_after = None

        state["last_seen"] = int(now_t)
        if dirty[0] or (now_t - last_save) >= HEARTBEAT_SECONDS:
            save_state(state)
            last_save = now_t
            dirty[0] = False
        return True

    GLib.timeout_add(POLL_MS, tick)
    last_save = now
    save_state(state)
    loop = GLib.MainLoop()
    try:
        loop.run()
    except (KeyboardInterrupt, BrokenPipeError):
        pass


if __name__ == "__main__":
    main()

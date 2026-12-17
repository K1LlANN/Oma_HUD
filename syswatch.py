#!/usr/bin/env python3
"""Oma_HUD system-event watcher.

Long-lived, read-only process that streams low-level system events to the
Oma_HUD companion as one line per event on stdout:

  state <kind> ...   initial snapshot at startup (no visual pulse)
  event <kind> ...   real changes (HUD reacts with a pulse / indicator)

Kinds:
  volume <0-100>
  brightness <0-100>
  mic <0|1>
  cam <0|1>
  battery <percent> <status> <level>
  power <profile>
  screenshot
  notification

`--once` prints the current state snapshot and exits (for tests).
"""
import glob
import os
import re
import select
import signal
import subprocess
import sys
import threading
import time

STOP = threading.Event()
PRINT_LOCK = threading.Lock()


def emit(line):
    if STOP.is_set():
        return
    with PRINT_LOCK:
        try:
            sys.stdout.write(line + "\n")
            sys.stdout.flush()
        except (BrokenPipeError, OSError):
            os._exit(0)


def run_cmd(argv, timeout=0.6):
    try:
        p = subprocess.run(
            argv,
            stdout=subprocess.PIPE,
            stderr=subprocess.DEVNULL,
            timeout=timeout,
            text=True,
        )
        return p.stdout if p.returncode == 0 else ""
    except Exception:
        return ""


# --- samplers ---------------------------------------------------------------

def sample_volume():
    out = run_cmd(["wpctl", "get-volume", "@DEFAULT_AUDIO_SINK@"])
    m = re.search(r"Volume:\s*([0-9]*\.?[0-9]+)", out)
    if m:
        try:
            v = float(m.group(1))
            return max(0, min(100, int(round(v * 100))))
        except ValueError:
            pass
    out = run_cmd(["pactl", "get-sink-volume", "@DEFAULT_SINK@"])
    m = re.search(r"(\d+)%", out)
    if m:
        return max(0, min(100, int(m.group(1))))
    return None


def sample_brightness():
    best = glob.glob("/sys/class/backlight/*")
    for d in sorted(best):
        try:
            with open(os.path.join(d, "brightness")) as f:
                cur = int(f.read().strip())
            with open(os.path.join(d, "max_brightness")) as f:
                mx = int(f.read().strip())
            if mx > 0:
                return max(0, min(100, int(round(cur * 100.0 / mx))))
        except Exception:
            continue
    out = run_cmd(["brightnessctl", "-m"])
    if out:
        parts = out.strip().split(",")
        if len(parts) >= 4 and parts[3].endswith("%"):
            try:
                return max(0, min(100, int(round(float(parts[3][:-1])))))
            except ValueError:
                pass
    return None


def sample_mic():
    sources_out = run_cmd(["pactl", "list", "short", "sources"], timeout=0.8)
    monitors = set()
    for line in sources_out.splitlines():
        cols = line.split("\t")
        if len(cols) >= 2 and cols[1].endswith(".monitor"):
            monitors.add(cols[0].strip())
        elif len(cols) >= 2:
            # pactl lists monitor sources as <sink>.monitor; some sinks keep
            # their name without the suffix, so also match the description.
            pass
    names_out = run_cmd(["pactl", "list", "sources"], timeout=0.8)
    idx = None
    for line in names_out.splitlines():
        s = line.strip()
        m = re.match(r"Source #(\d+)", s)
        if m:
            idx = m.group(1)
        elif idx and s.startswith("Monitor of "):
            monitors.add(idx)
    out = run_cmd(["pactl", "list", "source-outputs"], timeout=0.8)
    if not out:
        return None
    active = False
    for block in out.split("Source Output #")[1:]:
        if "Corked: no" not in block:
            continue
        m = re.search(r"^\s*Source:\s*(\d+)", block, re.M)
        src = m.group(1) if m else ""
        if src in monitors:
            continue
        if 'stream.capture.sink = "true"' in block:
            continue
        app = ""
        am = re.search(r'application\.name = "([^"]*)"', block)
        if am:
            app = am.group(1).lower()
        if "cava" in app:
            continue
        active = True
        break
    return 1 if active else 0


def sample_camera():
    me = os.getpid()
    try:
        pids = [p for p in os.listdir("/proc") if p.isdigit() and int(p) != me]
    except Exception:
        return None
    for pid in pids:
        fd_dir = f"/proc/{pid}/fd"
        try:
            fds = os.listdir(fd_dir)
        except Exception:
            continue
        for fd in fds:
            try:
                target = os.readlink(os.path.join(fd_dir, fd))
            except Exception:
                continue
            if target.startswith("/dev/video"):
                return 1
    return 0


def normalize_battery_status(status):
    s = status.strip().lower()
    if s == "not charging":
        return "notcharging"
    if s in ("charging", "discharging", "full"):
        return s
    return "unknown"


def sample_power():
    """Active power profile from power-profiles-daemon over system D-Bus."""
    out = run_cmd([
        "gdbus", "call", "--system",
        "--dest", "net.hadess.PowerProfiles",
        "--object-path", "/net/hadess/PowerProfiles",
        "--method", "org.freedesktop.DBus.Properties.Get",
        "net.hadess.PowerProfiles", "ActiveProfile",
    ], timeout=1.0)
    m = re.search(r"'([^']+)'", out)
    if not m:
        return None
    mode = m.group(1).strip().lower()
    if mode in ("power-saver", "balanced", "performance"):
        return mode
    return None


def sample_battery():
    dirs = sorted(glob.glob("/sys/class/power_supply/BAT*"))
    if not dirs:
        return None
    caps = []
    statuses = set()
    for d in dirs:
        try:
            with open(os.path.join(d, "capacity")) as f:
                caps.append(int(f.read().strip()))
        except Exception:
            pass
        try:
            with open(os.path.join(d, "status")) as f:
                st = normalize_battery_status(f.read())
                if st != "unknown":
                    statuses.add(st)
        except Exception:
            pass
    if not caps:
        return None
    # Multi-battery machines (e.g. BAT0 charging + BAT1 not charging): any
    # charging battery means the system is charging; otherwise prefer an
    # actively discharging battery, then full-only, then not-charging.
    if "charging" in statuses:
        status = "charging"
    elif "discharging" in statuses:
        status = "discharging"
    elif statuses == {"full"}:
        status = "full"
    elif "notcharging" in statuses:
        status = "notcharging"
    else:
        status = "unknown"
    pct = max(0, min(100, int(round(sum(caps) / len(caps)))))
    level = "critical" if pct <= 10 else ("low" if pct < 20 else "ok")
    return pct, status, level


# --- file watchers ----------------------------------------------------------

IMAGE_EXTS = (".png", ".jpg", ".jpeg", ".webp", ".bmp", ".gif")


def screenshot_files():
    home = os.environ.get("HOME") or os.path.expanduser("~")
    found = set()
    shots = os.path.join(home, "Pictures", "Screenshots")
    try:
        for name in os.listdir(shots):
            if name.startswith("."):
                continue
            if name.lower().endswith(IMAGE_EXTS) and os.path.isfile(os.path.join(shots, name)):
                found.add(os.path.join(shots, name))
    except Exception:
        pass
    pics = os.path.join(home, "Pictures")
    try:
        for name in os.listdir(pics):
            low = name.lower()
            if low.startswith("screenshot") and low.endswith(IMAGE_EXTS):
                path = os.path.join(pics, name)
                if os.path.isfile(path):
                    found.add(path)
    except Exception:
        pass
    return found


# --- polling threads --------------------------------------------------------

def poll_simple(kind, sampler, interval, formatter):
    state = None
    primed = False
    while not STOP.is_set():
        value = sampler()
        if value is not None and value != state:
            state = value
            emit(("state " if not primed else "event ") + kind + " " + formatter(value))
            primed = True
        STOP.wait(interval)


def watch_screenshots():
    seen = screenshot_files()
    while not STOP.is_set():
        STOP.wait(0.5)
        cur = screenshot_files()
        new = cur - seen
        if new:
            seen = cur
            for _ in sorted(new):
                emit("event screenshot")
        else:
            seen |= cur


def poll_battery():
    """Battery changes: percent updates are state only; level (low/critical) or
    charger status transitions also emit an event so the HUD pulses."""
    prev = None
    primed = False
    while not STOP.is_set():
        value = sample_battery()
        if value is not None and value != prev:
            pct, status, level = value
            text = f"{pct} {status} {level}"
            if prev is None:
                emit("state battery " + text)
                primed = True
            else:
                emit("state battery " + text)
                charging = status == "charging"
                was_charging = prev[1] == "charging"
                if level != prev[2] or charging != was_charging:
                    emit("event battery " + text)
            prev = value
        STOP.wait(2.0)


def watch_notifications():
    cmd = [
        "dbus-monitor",
        "--session",
        "type='method_call',interface='org.freedesktop.Notifications',member='Notify'",
    ]
    while not STOP.is_set():
        try:
            proc = subprocess.Popen(
                cmd,
                stdout=subprocess.PIPE,
                stderr=subprocess.DEVNULL,
                text=True,
                bufsize=1,
            )
        except Exception:
            STOP.wait(2.0)
            continue
        try:
            while not STOP.is_set():
                line = proc.stdout.readline()
                if not line:
                    break
                if "member=Notify" in line:
                    emit("event notification")
        except Exception:
            pass
        finally:
            try:
                proc.terminate()
                proc.wait(timeout=1.0)
            except Exception:
                try:
                    proc.kill()
                except Exception:
                    pass
        if not STOP.is_set():
            STOP.wait(1.0)


# --- entry ------------------------------------------------------------------

def once():
    v = sample_volume()
    if v is not None:
        print(f"state volume {v}")
    b = sample_brightness()
    if b is not None:
        print(f"state brightness {b}")
    m = sample_mic()
    if m is not None:
        print(f"state mic {m}")
    c = sample_camera()
    if c is not None:
        print(f"state cam {c}")
    bat = sample_battery()
    if bat is not None:
        print(f"state battery {bat[0]} {bat[1]} {bat[2]}")
    pwr = sample_power()
    if pwr is not None:
        print(f"state power {pwr}")


def main():
    if "--once" in sys.argv[1:]:
        once()
        return
    signal.signal(signal.SIGTERM, lambda *_: STOP.set())
    signal.signal(signal.SIGINT, lambda *_: STOP.set())
    threads = []

    def add(target, *args):
        t = threading.Thread(target=target, args=args, daemon=True)
        t.start()
        threads.append(t)

    add(poll_simple, "volume", sample_volume, 0.3, str)
    add(poll_simple, "brightness", sample_brightness, 0.3, str)
    add(poll_simple, "mic", sample_mic, 0.8, str)
    add(poll_simple, "cam", sample_camera, 0.8, str)
    add(poll_battery)
    add(poll_simple, "power", sample_power, 2.0, str)
    add(watch_screenshots)
    add(watch_notifications)
    try:
        while not STOP.is_set():
            time.sleep(0.5)
    except KeyboardInterrupt:
        STOP.set()


if __name__ == "__main__":
    main()

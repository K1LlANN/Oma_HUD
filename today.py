#!/usr/bin/env python3
"""Oma_HUD opening summary: weather, battery and agent status in one line.

Prints one uppercase line joined by " · " for the opening overlay, e.g.

  CIMAHI 22°C PARTLY CLOUDY · BATTERY 80% · AGENT BUSY

Weather lookups are opt-in: only when invoked with `--weather` (the
`weatherLookup` setting) does this read the configured location and send it to
wttr.in. Without it the summary stays fully local (battery and agent state
only). Battery is omitted on machines without one; agent state comes from
~/.local/state/omarchy/oma-hud/agent.json. Never raises to stdout; exits 0 even
when everything is unavailable.
"""
import glob
import json
import os
import subprocess
import sys
import threading
import urllib.parse

HOME = os.path.expanduser("~")


def read_json(path):
    try:
        with open(path, "r", encoding="utf-8") as f:
            data = json.load(f)
        return data if isinstance(data, dict) else {}
    except Exception:
        return {}


def battery_part():
    dirs = sorted(glob.glob("/sys/class/power_supply/BAT*"))
    if not dirs:
        return ""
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
                st = f.read().strip().lower()
                if st:
                    statuses.add(st)
        except Exception:
            pass
    if not caps:
        return ""
    if "charging" in statuses:
        status = "charging"
    elif "discharging" in statuses:
        status = "discharging"
    elif statuses == {"full"}:
        status = "full"
    elif "not charging" in statuses:
        status = "not charging"
    else:
        status = ""
    pct = max(0, min(100, int(round(sum(caps) / len(caps)))))
    if status == "charging":
        return f"CHARGING {pct}%"
    if pct < 20 and status not in ("full", "not charging"):
        return f"BATTERY LOW {pct}%"
    return f"BATTERY {pct}%"


def agent_part():
    data = read_json(os.path.join(HOME, ".local/state/omarchy/oma-hud/agent.json"))
    busy = data.get("busy") is True
    approval = data.get("approval") is True
    error = data.get("error") if isinstance(data.get("error"), str) else ""
    if approval:
        return "AGENT AWAITING APPROVAL"
    if not busy and error.strip():
        return "AGENT ERROR"
    if not busy:
        return "AGENT IDLE"
    try:
        sessions = int(data.get("sessions") or 1)
    except Exception:
        sessions = 1
    try:
        tasks = int(data.get("tasks") or 0)
    except Exception:
        tasks = 0
    if tasks > 0:
        return f"AGENT BUSY {tasks} TASKS"
    if sessions > 1:
        return f"AGENT BUSY \u00d7{sessions}"
    return "AGENT BUSY"


def fetch_weather(result):
    loc = read_json(os.path.join(HOME, ".local/state/omarchy/settings/weather.json")).get("name") or ""
    if not loc:
        loc = read_json(os.path.join(HOME, ".cache/omarchy/island-weather.json")).get("place") or ""
    if not loc:
        try:
            p = subprocess.run(
                ["omarchy-weather-location"],
                stdout=subprocess.PIPE,
                stderr=subprocess.DEVNULL,
                timeout=3,
                text=True,
            )
            loc = p.stdout.strip()
        except Exception:
            loc = ""
    loc = str(loc).strip()
    if not loc:
        return
    try:
        query = urllib.parse.quote(loc)
        url = f"https://wttr.in/{query}?format=%t|%C"
        p = subprocess.run(
            ["curl", "-fsS", "--max-time", "4", url],
            stdout=subprocess.PIPE,
            stderr=subprocess.DEVNULL,
            timeout=5,
            text=True,
        )
        out = p.stdout.strip()
        if not out or "|" not in out:
            return
        temp, cond = out.split("|", 1)
        temp = temp.strip().lstrip("+")
        cond = " ".join(cond.split())
        if not temp:
            return
        text = f"{loc.upper()} {temp}"
        if cond:
            text += " " + cond.upper()
        result["weather"] = text
    except Exception:
        pass


def main():
    weather_enabled = "--weather" in sys.argv[1:]
    result = {}
    if weather_enabled:
        t = threading.Thread(target=fetch_weather, args=(result,), daemon=True)
        t.start()
        # Give weather most of the budget while battery/agent are instant.
        t.join(5.3)
    parts = []
    if result.get("weather"):
        parts.append(result["weather"])
    bat = battery_part()
    if bat:
        parts.append(bat)
    agent = agent_part()
    if agent:
        parts.append(agent)
    if parts:
        sys.stdout.write(" \u00b7 ".join(parts) + "\n")


if __name__ == "__main__":
    try:
        main()
    except Exception:
        pass

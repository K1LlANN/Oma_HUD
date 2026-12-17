#!/usr/bin/env python3
"""Oma_HUD media poller: prints one MPRIS line every ~0.8 s.

Line format: status<TAB>artist<TAB>title<TAB>album. Emits an empty line when
no player is running. Polls instead of --follow so a player appearing after
the shell started is picked up within a second.
"""
import subprocess
import sys
import time

FMT = "{{status}}\t{{artist}}\t{{title}}\t{{album}}"


def sample():
    try:
        r = subprocess.run(
            ["playerctl", "metadata", "--format", FMT],
            capture_output=True, text=True, timeout=1.5,
        )
    except Exception:
        return ""
    if r.returncode != 0:
        return ""
    lines = [ln for ln in r.stdout.splitlines() if ln.strip()]
    return lines[0] if lines else ""


def main():
    while True:
        print(sample(), flush=True)
        time.sleep(0.8)


if __name__ == "__main__":
    try:
        main()
    except (KeyboardInterrupt, BrokenPipeError):
        pass

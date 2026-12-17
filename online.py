#!/usr/bin/env python3
"""Oma_HUD internet connectivity watcher.

Prints `online 1` / `online 0` on stdout whenever the internet reachability
state changes (also once at startup). The HUD reads this to dim its glow when
the device has no internet connection.

Checks a default IPv4 route in /proc/net/route first (instant offline when the
link has no gateway), then makes short TCP connects to well-known public
endpoints (Cloudflare HTTPS/DNS, Google DNS) with a 1.2 s timeout. Runs fully
in-process: no external commands, no DNS lookups, negligible CPU.
"""
import os
import socket
import sys
import time

INTERVAL = 2.0
TIMEOUT = 1.2
TARGETS = (
    ("1.1.1.1", 443),
    ("1.1.1.1", 53),
    ("8.8.8.8", 53),
)


def emit(line):
    try:
        sys.stdout.write(line + "\n")
        sys.stdout.flush()
    except (BrokenPipeError, OSError):
        os._exit(0)


def has_default_route():
    try:
        with open("/proc/net/route", "r") as f:
            next(f, None)
            for line in f:
                cols = line.split()
                if len(cols) > 2 and cols[1] == "00000000":
                    return True
        return False
    except Exception:
        # If /proc is unreadable, let the TCP probes decide.
        return True


def reachable():
    if not has_default_route():
        return False
    for host, port in TARGETS:
        sock = None
        try:
            sock = socket.create_connection((host, port), timeout=TIMEOUT)
            return True
        except OSError:
            pass
        finally:
            if sock is not None:
                try:
                    sock.close()
                except OSError:
                    pass
    return False


def main():
    state = None
    while True:
        on = reachable()
        if on != state:
            state = on
            emit("online 1" if on else "online 0")
        time.sleep(INTERVAL)


if __name__ == "__main__":
    try:
        main()
    except (KeyboardInterrupt, BrokenPipeError):
        pass

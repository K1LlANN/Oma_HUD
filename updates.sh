#!/usr/bin/env bash
# Print the number of available system updates: official repos (checkupdates)
# plus AUR/foreign updates via yay or paru when present. Concurrent helpers,
# hard 12s timeout each; prints 0 if nothing could be determined.
set -u
export LC_ALL=C

tmp=$(mktemp -d "${TMPDIR:-/tmp}/oma-hud-updates.XXXXXX") || { echo 0; exit 0; }
trap 'rm -rf "$tmp"' EXIT

if command -v checkupdates >/dev/null 2>&1; then
  { timeout 12 checkupdates 2>/dev/null | grep -c . || true; } > "$tmp/official" &
  p1=$!
else
  echo 0 > "$tmp/official"
  p1=""
fi

if command -v yay >/dev/null 2>&1; then
  { timeout 12 yay -Qua 2>/dev/null | grep -c . || true; } > "$tmp/aur" &
  p2=$!
elif command -v paru >/dev/null 2>&1; then
  { timeout 12 paru -Qua 2>/dev/null | grep -c . || true; } > "$tmp/aur" &
  p2=$!
else
  echo 0 > "$tmp/aur"
  p2=""
fi

[ -n "$p1" ] && wait "$p1" 2>/dev/null || true
[ -n "$p2" ] && wait "$p2" 2>/dev/null || true

official=$(head -n 1 "$tmp/official" 2>/dev/null | tr -dc '0-9')
aur=$(head -n 1 "$tmp/aur" 2>/dev/null | tr -dc '0-9')
echo $(( ${official:-0} + ${aur:-0} ))

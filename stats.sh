#!/usr/bin/env bash
# Oma_HUD system stats stream: one line per second on stdout.
#
#   cpu <percent> ram <percent> temp <celsius|->
#
# A single long-lived process (started by Companion.qml through a Quickshell
# Process) instead of spawning helpers every second. It exits when stdout
# closes, i.e. when the shell that reads it goes away.
#
# CPU is the busy share of the /proc/stat delta (idle + iowait count as idle),
# RAM is used share of MemTotal (MemTotal - MemAvailable), and temp is the
# coretemp "Package id 0" sensor, falling back to any coretemp sensor and then
# to the ThinkPad/ACPI thermal zone. "-" means no sensor could be read.

set -u
export LC_ALL=C

cpu_line() {
  awk '/^cpu /{print $2, $3, $4, $5, $6, $7, $8, $9; exit}' /proc/stat
}

find_temp() {
  local h name t label
  for h in /sys/class/hwmon/hwmon*; do
    name=$(cat "$h/name" 2>/dev/null) || continue
    [ "$name" = "coretemp" ] || continue
    for t in "$h"/temp*_input; do
      [ -r "$t" ] || continue
      label=$(cat "${t%_input}_label" 2>/dev/null)
      if [ "$label" = "Package id 0" ]; then
        printf '%s\n' "$t"
        return 0
      fi
    done
    for t in "$h"/temp*_input; do
      [ -r "$t" ] && { printf '%s\n' "$t"; return 0; }
    done
  done
  for h in /sys/class/hwmon/hwmon*; do
    name=$(cat "$h/name" 2>/dev/null) || continue
    case "$name" in
      thinkpad|acpitz) printf '%s\n' "$h/temp1_input"; return 0 ;;
    esac
  done
  return 1
}

temp_file=$(find_temp || true)
read -r pu pn ps pi pw pirq psirq pst <<<"$(cpu_line)"

while :; do
  sleep 1 || exit 0
  read -r u n s i w irq sirq st <<<"$(cpu_line)" || exit 0
  read -r total avail <<<"$(awk '/^MemTotal:/{t=$2} /^MemAvailable:/{a=$2} END{print t, a}' /proc/meminfo)"

  cpu=$(awk -v u="$u" -v n="$n" -v s="$s" -v i="$i" -v w="$w" -v irq="$irq" -v sirq="$sirq" -v st="$st" \
             -v pu="$pu" -v pn="$pn" -v ps="$ps" -v pi="$pi" -v pw="$pw" \
             -v pirq="$pirq" -v psirq="$psirq" -v pst="$pst" 'BEGIN {
    dt = (u+n+s+i+w+irq+sirq+st) - (pu+pn+ps+pi+pw+pirq+psirq+pst)
    di = (i + w) - (pi + pw)
    if (dt <= 0) { print 0; exit }
    p = (dt - di) * 100 / dt
    if (p < 0) p = 0
    if (p > 100) p = 100
    printf "%d", p + 0.5
  }')

  ram=$(awk -v t="$total" -v a="$avail" 'BEGIN {
    if (t <= 0) { print 0; exit }
    p = (t - a) * 100 / t
    if (p < 0) p = 0
    if (p > 100) p = 100
    printf "%d", p + 0.5
  }')

  temp="-"
  if [ -n "$temp_file" ] && [ -r "$temp_file" ]; then
    raw=$(cat "$temp_file" 2>/dev/null) || raw=""
    case "$raw" in
      ''|*[!0-9]*) temp="-" ;;
      *) temp=$(( (raw + 500) / 1000 )) ;;
    esac
  fi

  printf 'cpu %s ram %s temp %s\n' "$cpu" "$ram" "$temp" || exit 0

  pu=$u; pn=$n; ps=$s; pi=$i; pw=$w
  pirq=$irq; psirq=$sirq; pst=$st
done

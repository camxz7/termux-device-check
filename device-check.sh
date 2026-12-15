#!/usr/bin/env bash
# Termux Device Check - read-only Android snapshot.
set -uo pipefail
export LC_ALL=C

keys=() labels=() values=()
have() { command -v "$1" >/dev/null 2>&1; }
clean() {
  local s
  s=$(printf '%s' "$1" | tr -d '\000-\037\177')
  printf '%s' "${s:0:160}"
}
add() {
  local v
  v=$(clean "$3")
  [[ -n "$v" && "$v" != null && "$v" != unknown && "$v" != UNKNOWN ]] || return 0
  keys+=("$1"); labels+=("$2"); values+=("$v")
}
prop() { if have getprop; then getprop "$1" 2>/dev/null || :; fi; }
read_first() { [[ -r "$1" ]] && { IFS= read -r v < "$1" || :; printf '%s' "$v"; } || :; }
bounded() { have timeout && have "$1" && timeout -k 1 3 "$@" 2>/dev/null || :; }
mm() { awk -v kb="$1" 'BEGIN {printf "%.2f GiB", kb/1048576}'; }

collect() {
  local no_api="$1" total='' avail='' disk disk_total disk_avail up api p status temp info size density hw cores v
  hw=$(prop ro.product.manufacturer)
  add manufacturer Manufacturer "$hw"
  add brand Brand "$(prop ro.product.brand)"
  add model Model "$(prop ro.product.model)"
  add android Android "$(prop ro.build.version.release)"
  add sdk 'API level' "$(prop ro.build.version.sdk)"
  add security_patch 'Security patch' "$(prop ro.build.version.security_patch)"
  add soc Chipset "$(prop ro.soc.model)"
  add device_codename 'Device codename' "$(prop ro.product.device)"
  add platform Platform "$(prop ro.board.platform)"
  add abi 'CPU ABI' "$(prop ro.product.cpu.abilist)"
  cores=$(getconf _NPROCESSORS_ONLN 2>/dev/null || :)
  [[ "$cores" =~ ^[1-9][0-9]*$ ]] && add online_cpus 'Online CPUs' "$cores"
  add arch Architecture "$(uname -m 2>/dev/null || :)"
  add kernel Kernel "$(uname -sr 2>/dev/null || :)"
  add gpu_driver 'GPU driver' "$(prop ro.hardware.egl)"
  up=$(awk 'NR==1 && $1 ~ /^[0-9]+(\.[0-9]+)?$/ {d=int($1/86400); h=int($1/3600)%24; m=int($1/60)%60; printf "%dd %02dh %02dm",d,h,m}' /proc/uptime 2>/dev/null || :)
  add uptime Uptime "$up"

  read -r total avail < <(awk '/^MemTotal:/ {t=$2} /^MemAvailable:/ {a=$2} END {print t+0,a+0}' /proc/meminfo 2>/dev/null || :) || :
  [[ "${total:-}" =~ ^[1-9][0-9]*$ ]] && add ram_total 'RAM total' "$(mm "$total")"
  [[ "${avail:-}" =~ ^[1-9][0-9]*$ ]] && add ram_available 'RAM available' "$(mm "$avail")"
  disk=$(df -Pk -- "${HOME:-.}" 2>/dev/null | awk 'NR==2{print $2,$4}' || :)
  read -r disk_total disk_avail <<< "$disk"
  [[ "$disk_total" =~ ^[1-9][0-9]*$ ]] && add storage_total 'Storage total' "$(mm "$disk_total")"
  [[ "$disk_avail" =~ ^[0-9]+$ ]] && add storage_available 'Storage free' "$(mm "$disk_avail")"

  info=$(bounded wm size)
  size=$(printf '%s\n' "$info" | awk '/^(Physical|Override) size: [0-9]+x[0-9]+$/ {s=$3} END {if(s)print s}')
  [[ -z "$size" ]] || add display_size 'Display size' "$size"
  info=$(bounded wm density)
  density=$(printf '%s\n' "$info" | awk '/^(Physical|Override) density: [0-9]+$/ {s=$3} END {if(s)print s " dpi"}')
  [[ -n "$density" ]] || { v=$(prop ro.sf.lcd_density); [[ ! "$v" =~ ^[0-9]+$ ]] || density="$v dpi (default)"; }
  add display_density 'Display density' "$density"
  v=$(bounded settings get system screen_brightness)
  [[ ! "$v" =~ ^[0-9]+$ ]] || add brightness_setting 'Brightness (raw)' "$v"

  v=$(bounded settings get system peak_refresh_rate)
  [[ ! "$v" =~ ^[0-9]+(\.[0-9]+)?$ ]] || add refresh_rate_limit 'Refresh cap' "$v Hz"
  add termux_version 'Termux version' "${TERMUX_VERSION:-}"
  v=$(id -u 2>/dev/null || :)
  case "$v" in 0) add session Session 'Root shell';; [0-9]*) add session Session 'Unprivileged';; esac
  if [[ "$no_api" != 1 ]] && have jq && have termux-battery-status; then
    api=$(bounded termux-battery-status)
    p=$(printf '%s' "$api" | jq -er '.percentage | numbers | select(. >= 0 and . <= 100 and floor == .)' 2>/dev/null || :)
    status=$(printf '%s' "$api" | jq -er '.status | strings | select(test("^(CHARGING|DISCHARGING|FULL|NOT_CHARGING|UNKNOWN)$"))' 2>/dev/null || :)
    temp=$(printf '%s' "$api" | jq -er '.temperature | numbers | select(. >= -40 and . <= 100)' 2>/dev/null || :)
    [[ -z "$p" ]] || add battery 'Battery level' "$p%"
    add battery_status 'Battery status' "$status"
    [[ -z "$temp" ]] || add battery_temperature 'Battery temp' "$temp °C"
  fi
  if [[ ! " ${keys[*]} " =~ " battery " ]]; then
    v=$(read_first /sys/class/power_supply/battery/capacity)
    [[ "$v" =~ ^([0-9]{1,2}|100)$ ]] && add battery 'Battery level' "$v%"
  fi
  return 0
}

json_str() {
  local s="$1"
  s=${s//\\/\\\\}; s=${s//\"/\\\"}
  printf '"%s"' "$s"
}
json_report() {
  local i
  printf '{'
  for ((i=0; i<${#keys[@]}; i++)); do
    ((i==0)) || printf ','
    printf '\n  '; json_str "${keys[i]}"; printf ': '; json_str "${values[i]}"
  done
  printf '\n}\n'
}

terminal_report() {
  local want_color="$1" i logo='' label='' reset='' width columns
  local -a art=(
    '    \         /    '
    '     \_______/     '
    '    /         \    '
    '   |  o     o  |   '
    '   +-----------+   '
    ' []|           |[] '
    ' []|  ANDROID  |[] '
    ' []|           |[] '
    '   +-----------+   '
    '     ||     ||     '
    '     ||     ||     '
  )
  columns=$(tput cols 2>/dev/null || :)
  [[ "$columns" =~ ^[0-9]+$ ]] || columns=80
  if [[ "$want_color" == 1 && -t 1 && "${TERM:-dumb}" != dumb && -z "${NO_COLOR:-}" ]]; then
    logo=$'\033[1;32m'; label=$'\033[1;36m'; reset=$'\033[0m'
  fi
  printf '%sTERMUX DEVICE CHECK%s\n\n' "$label" "$reset"
  if ((columns < 58)); then
    for ((i=0;i<${#art[@]};i++)); do printf '%s%s%s\n' "$logo" "${art[i]}" "$reset"; done
    printf '\n'
    for ((i=0;i<${#keys[@]};i++)); do printf '%s%-17s%s %s\n' "$label" "${labels[i]}:" "$reset" "${values[i]}"; done
  else
    width=$(( columns-43 ))
    for ((i=0;i<${#keys[@]} || i<${#art[@]};i++)); do
      if [[ -n "${labels[i]:-}" ]]; then
        printf '%s%-21s%s  %s%-17s%s %.*s\n' "$logo" "${art[i]:-}" "$reset" "$label" "${labels[i]}:" "$reset" "$width" "${values[i]}"
      else
        printf '%s%-21s%s\n' "$logo" "${art[i]:-}" "$reset"
      fi
    done
  fi
}

main() {
  local format=terminal color=1 no_api=0 arg
  for arg in "$@"; do
    case "$arg" in
      --json) format=json;;
      --no-color) color=0;;
      --no-api) no_api=1;;
      -h|--help) printf 'Usage: bash device-check.sh [--json] [--no-color] [--no-api]\nRead-only report. Missing or restricted fields are omitted.\n'; return 0;;
      *) printf 'Unknown option: %s\n' "$(clean "$arg")" >&2; return 2;;
    esac
  done
  collect "$no_api"
  if [[ "$format" == json ]]; then json_report; else terminal_report "$color"; fi
}
if [[ "${BASH_SOURCE[0]}" == "$0" ]]; then main "$@"; fi

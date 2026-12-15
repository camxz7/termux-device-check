#!/usr/bin/env bash
# Termux Device Check - read-only Android snapshot.
set -uo pipefail
export LC_ALL=C

keys=() labels=() values=()
have() { command -v "$1" >/dev/null 2>&1; }
clean() {
  local s LC_ALL=C.UTF-8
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
read_first() { local v=''; [[ -r "$1" ]] && { IFS= read -r v < "$1" || :; printf '%s' "$v"; } || :; }
bounded() { have timeout && have "$1" && timeout -k 1 3 "$@" 2>/dev/null || :; }
rom_version() {
  local version
  version=$(prop "$1")
  [[ "$version" =~ ^[A-Za-z0-9][A-Za-z0-9._()[:space:]-]{0,47}$ && "$version" != unknown && "$version" != UNKNOWN && "$version" != null ]] && printf '%s' "$version"
}
collect_rom() {
  local brand="${1,,}" version='' family=''
  case "$brand" in
    xiaomi|redmi|poco)
      version=$(rom_version ro.mi.os.version.name)
      if [[ -n "$version" ]]; then family=HyperOS
      else
        version=$(rom_version ro.miui.ui.version.name)
        [[ ! "$version" =~ ^V[0-9]{1,2}$ ]] || family=MIUI
      fi;;
    honor)
      version=$(rom_version ro.build.version.magic)
      if [[ -z "$version" ]]; then version=$(rom_version ro.build.version.magicos); fi
      case "${version,,}" in magicos*) family=MagicOS;; magicui*|magic\ ui*) family="Magic UI";; esac;;
    samsung) version=$(rom_version ro.build.version.oneui); [[ -z "$version" ]] || family='One UI';;
    oneplus) version=$(rom_version ro.oxygen.version); [[ -z "$version" ]] || family=OxygenOS;;
    oppo)
      version=$(rom_version ro.build.version.opporom)
      [[ -z "$version" ]] || family=ColorOS;;
    vivo|iqoo)
      version=$(rom_version ro.vivo.os.version)
      case "$(prop ro.vivo.os.name)" in
        Funtouch*|funtouch*) family='Funtouch OS';;
        OriginOS*|originos*) family=OriginOS;;
      esac;;
  esac
  if [[ -n "$family" ]]; then
    add vendor_os 'Brand OS' "$family"
    add vendor_os_version 'OS build label' "$version"
  fi
}
json_field() { local filter="$1" data="$2"; shift 2; jq -er "$@" "$filter" <<< "$data" 2>/dev/null || :; }
collect_media() {
  local api v side facing
  api=$(bounded termux-camera-info)
  for side in back front external; do
    facing="$side"
    if [[ "$side" == external ]]; then facing=2; fi
    v=$(json_field '
      select(type == "array") | [.[] | objects | select((.facing | tostring) == $facing)]
      | select(length > 0) | (length | tostring) + " exposed" +
      ([.[] | .jpeg_output_sizes? | arrays | .[] | objects
          | select((.width | type) == "number" and (.height | type) == "number")
          | select(.width > 0 and .height > 0 and .width <= 65535 and .height <= 65535 and (.width | floor) == .width and (.height | floor) == .height)]
         | if length > 0 then max_by(.width * .height) | " / JPEG " + (.width | tostring) + "x" + (.height | tostring) else "" end)
    ' "$api" --arg facing "$facing")
    case "$side" in back) add camera_rear 'Rear camera' "$v";; front) add camera_front 'Front camera' "$v";; external) add camera_external 'External cam' "$v";; esac
  done
  api=$(bounded termux-audio-info)
  v=$(json_field 'objects | (.PROPERTY_OUTPUT_SAMPLE_RATE // .AUDIOTRACK_SAMPLE_RATE) | tonumber | select(. > 0 and . <= 768000 and floor == .)' "$api")
  [[ -z "$v" ]] || add audio_sample_rate 'Output rate' "$v Hz"
  v=$(json_field 'objects | .BLUETOOTH_A2DP_IS_ON | booleans | if . then "On" else "Off" end' "$api")
  add audio_bluetooth 'Bluetooth A2DP' "$v"
  v=$(json_field 'objects | .WIREDHEADSET_IS_CONNECTED | booleans | if . then "Connected" else "Not connected" end' "$api")
  add audio_wired 'Wired headset' "$v"
  api=$(bounded termux-volume)
  v=$(json_field 'arrays | [.[] | objects | select(.stream == "music") | select((.volume|type) == "number" and (.max_volume|type) == "number") | select(.volume >= 0 and .max_volume > 0 and .volume <= .max_volume) | ((.volume|tostring) + "/" + (.max_volume|tostring))][0] // empty' "$api")
  add audio_media_volume 'Media volume' "$v"
}
mm() { awk -v kb="$1" 'BEGIN {printf "%.2f GiB", kb/1048576}'; }

collect() {
  local no_api="$1" total='' avail='' disk disk_total disk_avail up api p status temp info size density hw brand cores v
  hw=$(prop ro.product.manufacturer)
  add manufacturer Manufacturer "$hw"
  brand=$(prop ro.product.brand)
  add brand Brand "$brand"
  add model Model "$(prop ro.product.model)"
  add android Android "$(prop ro.build.version.release)"
  collect_rom "${brand:-$hw}"
  add sdk 'API level' "$(prop ro.build.version.sdk)"
  add security_patch 'Security patch' "$(prop ro.build.version.security_patch)"
  add soc Chipset "$(prop ro.soc.model)"
  add device_codename 'Device codename' "$(prop ro.product.device)"
  add soc_vendor 'Chip vendor' "$(prop ro.soc.manufacturer)"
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
  v=$(prop ro.sf.lcd_density)
  [[ ! "$v" =~ ^[0-9]+$ || "$density" == "$v dpi (default)" ]] || add display_default_density 'Default density' "$v dpi"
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
    v=$(json_field 'objects | .plugged | strings | select(test("^(UNPLUGGED|PLUGGED_.*)$"))' "$api")
    add battery_power 'Power source' "$v"
    v=$(json_field 'objects | .health | strings | select(test("^(GOOD|OVERHEAT|DEAD|OVER_VOLTAGE|UNSPECIFIED_FAILURE|COLD)$"))' "$api")
    add battery_health 'Battery health' "$v"
  fi
  if [[ ! " ${keys[*]} " =~ " battery " ]]; then
    v=$(read_first /sys/class/power_supply/battery/capacity)
    [[ "$v" =~ ^([0-9]{1,2}|100)$ ]] && add battery 'Battery level' "$v%"
  fi
  if [[ ! " ${keys[*]} " =~ " battery_status " ]]; then
    v=$(read_first /sys/class/power_supply/battery/status)
    case "$v" in Charging|Discharging|Full|'Not charging') add battery_status 'Battery status' "$v";; esac
  fi
  if [[ ! " ${keys[*]} " =~ " battery_temperature " ]]; then
    v=$(read_first /sys/class/power_supply/battery/temp)
    if [[ "$v" =~ ^-?[0-9]{1,4}$ ]]; then
      v=$(awk -v n="$v" 'BEGIN { if(n>=-400 && n<=1000) printf "%g", n/10 }')
      [[ -z "$v" ]] || add battery_temperature 'Battery temp' "$v °C"
    fi
  fi
  if [[ "$no_api" != 1 ]] && have jq; then collect_media; fi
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

section() {
  local title="$1" item i found=0 field_found
  shift
  rows+=("[ $title ]"); kinds+=(heading)
  for item in "$@"; do
    field_found=0
    for i in "${!keys[@]}"; do
      if [[ "${keys[i]}" == "$item" ]]; then
        rows+=("${labels[i]}:  ${values[i]}"); kinds+=(data)
        found=1; field_found=1
        break
      fi
    done
    if [[ "$item" == vendor_os ]] && (( ! field_found )); then
      rows+=('Brand OS:  Not exposed'); kinds+=(muted)
      found=1
    fi
  done
  if (( ! found )); then rows+=('Not available'); kinds+=(muted); fi
  rows+=(''); kinds+=(muted)
}

# Draw two square-ish pixels per terminal cell, with no image protocol required.
android_art() {
  local color="$1" y x top bottom fg bg cell
  local -a sprite=(
    '...hh......hh...'
    '...hh......hh...'
    '....m......m....'
    '.....h....h.....'
    '....hhhhhhhh....'
    '..hhmmmmmmmmhh..'
    '.hmmmmmmmmmmmmh.'
    '.hmmmmmmmmmmmmh.'
    '.hmddddddddddmh.'
    '.hmdeeddddeedmh.'
    '.mmdeeddddeedmm.'
    '.mbddddddddddbm.'
    '..bbbbbbbbbbbb..'
    '...ssssssssss...'
    '................'
    '.......ss.......'
    '.hb.hmmmmmmh.bh.'
    '.hb.hmmmmmmh.bh.'
    '.mb.mmbhhbmm.bm.'
    '.mb.mmbhhbmm.bm.'
    '.bb.mmmmmmmm.bb.'
    '.bs.mmmmmmmm.sb.'
    '....bbbbbbbb....'
    '....bssssssb....'
    '....mbb..bbm....'
    '....mbb..bbm....'
    '....bbs..sbb....'
    '....sss..sss....'
  )
  local -A palette=([s]=22 [b]=29 [m]=36 [h]=79 [d]=23 [e]=158)
  for ((y=0; y<${#sprite[@]}; y+=2)); do
    for ((x=0; x<16; x++)); do
      top=${sprite[y]:x:1}
      bottom=${sprite[y+1]:x:1}
      if [[ "$color" != 1 ]]; then
        [[ "$top" != d ]] || top='.'
        [[ "$bottom" != d ]] || bottom='.'
      fi
      fg='' bg=''
      case "$top$bottom" in
        '..') cell=' ';;
        .?) cell='▄'; fg=${palette[$bottom]};;
        ?.) cell='▀'; fg=${palette[$top]};;
        *)
          fg=${palette[$top]}
          if [[ "$color" == 1 && "$top" != "$bottom" ]]; then
            cell='▀'; bg=${palette[$bottom]}
          else cell='█'
          fi;;
      esac
      if [[ "$color" == 1 && -n "$fg" ]]; then
        if [[ -n "$bg" ]]; then printf '\033[38;5;%s;48;5;%sm%s\033[0m' "$fg" "$bg" "$cell"
        elif [[ "$cell" == '█' ]]; then
          # A background fill reaches the cell edges even if the font leaves glyph gaps.
          printf '\033[48;5;%sm \033[0m' "$fg"
        else printf '\033[38;5;%sm%s\033[0m' "$fg" "$cell"
        fi
      else printf '%s' "$cell"
      fi
    done
    printf '\n'
  done
  if [[ "$color" == 1 ]]; then printf '    \033[38;5;79mANDROID\033[0m     \n'
  else printf '    ANDROID     \n'
  fi
}

terminal_report() {
  local want_color="$1" i=0 j=0 art_color=0 cyan='' reset='' columns='' cols=0 gutter=0 width color part tail remain
  local LC_ALL=C.UTF-8
  local -a art=() rows=() kinds=()
  if [[ -t 1 ]]; then
    read -r _ columns < <(stty size 2>/dev/null < /dev/tty) || :
  fi
  if [[ ! "$columns" =~ ^[1-9][0-9]{0,3}$ ]]; then columns=$(tput cols 2>/dev/null || :); fi
  [[ "$columns" =~ ^[1-9][0-9]{0,3}$ ]] || columns=80
  cols="$columns"
  if [[ "$want_color" == 1 && -t 1 && "${TERM:-dumb}" != dumb && -z "${NO_COLOR:-}" ]]; then
    art_color=1; cyan=$'\033[1;36m'; reset=$'\033[0m'
  fi
  mapfile -t art < <(android_art "$art_color")
  section 'DEVICE & SYSTEM' manufacturer brand model device_codename vendor_os vendor_os_version android sdk security_patch kernel uptime termux_version session
  section 'PROCESSOR' soc soc_vendor platform online_cpus arch abi gpu_driver
  section 'BATTERY' battery battery_status battery_power battery_temperature battery_health
  section 'DISPLAY' display_size display_density display_default_density brightness_setting refresh_rate_limit
  section 'MEMORY & STORAGE' ram_total ram_available storage_total storage_available
  section 'CAMERA' camera_rear camera_front camera_external
  section 'AUDIO' audio_sample_rate audio_bluetooth audio_wired audio_media_volume
  rows+=('Speaker count:  Not exposed'); kinds+=(muted)
  printf '%sTERMUX DEVICE CHECK%s\n\n' "$cyan" "$reset"
  if (( cols >= 43 )); then
    gutter=18
  else
    for part in "${art[@]}"; do printf '%s\n' "$part"; done
    printf '\n'
  fi
  width=$((cols - gutter - 1))
  ((width >= 10)) || width=10
  for ((i=0; i<${#rows[@]}; i++)); do
    color=''
    [[ "${kinds[i]}" != heading ]] || color="$cyan"
    remain=${rows[i]}
    while :; do
      part=${remain:0:width}
      # UTF-8 bytes are a conservative upper bound for display width.
      while (( $(LC_ALL=C; printf '%s' "${#part}") > width )); do
        part=${part%?}
      done
      tail=${remain:${#part}}
      if ((gutter)); then
        if ((j < ${#art[@]})); then printf '%s%*s' "${art[j]}" "$((gutter - 16))" ''
        else printf '%*s' "$gutter" ''
        fi
      fi
      printf '%s%s%s\n' "$color" "$part" "$reset"
      j=$((j+1))
      [[ -n "$tail" ]] || break
      remain="$tail"
    done
  done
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


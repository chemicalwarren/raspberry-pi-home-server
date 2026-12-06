#!/usr/bin/env bash
# On-box health check for Pi-hole, Homebridge, and Tailscale.
# Read-only: it never installs, restarts, holds, or upgrades anything.
# SPDX-License-Identifier: MIT

set -euo pipefail
export LC_ALL=C

script_path=$(readlink -f "${BASH_SOURCE[0]}")
script_dir=$(dirname "$script_path")
# shellcheck source=lib/common.sh
source "${script_dir}/lib/common.sh"

json=0
strict=0
quiet=0
skip_temp=0
skip_apt=0
ignore_hold=0
temp_warn=75
temp_fail=85
disk_warn=80
disk_fail=90
mount="/"
services=()
service_override=0

usage() {
  cat <<'EOF'
Usage: health-check.sh [options]

Report uptime, SoC temperature, disk use, service state, pending apt
upgrades, and whether the homebridge apt package is held. This script
does not change the system.

A hard failure exits 1. That includes a watched service that is not
active, a probe that cannot be run, temperature or disk use at the fail
threshold, an active throttle or undervoltage flag, and an installed
homebridge package that is not held. Warnings exit 0 unless --strict is
set. Pending apt upgrades are reported and do not fail the check.

Options:
  -h, --help                 show this help
  -V, --version              print the script version
      --json                 print one JSON object on stdout
      --strict               treat warnings as failures
      --quiet                print warnings, failures, and the summary
      --no-color             disable color
      --color                force color
      --service NAME         check NAME instead of the default services
                             (repeat to check more than one)
      --temp-warn C          warning threshold in degrees C (default 75)
      --temp-fail C          failure threshold in degrees C (default 85)
      --disk-warn PERCENT    warning threshold (default 80)
      --disk-fail PERCENT    failure threshold (default 90)
      --mount PATH           filesystem to check (default /)
      --skip-temp            do not query vcgencmd
      --skip-apt             do not simulate an apt upgrade
      --ignore-hold          do not fail when homebridge is unheld

Default services: pihole-FTL, homebridge, tailscaled.

Exit codes:
  0  hard checks passed (warnings are allowed)
  1  a hard check failed, or a warning was promoted by --strict
  2  usage error
EOF
}

pi_home_init_colors

while [[ $# -gt 0 ]]; do
  case "$1" in
    -h | --help)
      usage
      exit 0
      ;;
    -V | --version)
      printf '%s\n' "$PI_HOME_VERSION"
      exit 0
      ;;
    --json)
      json=1
      shift
      ;;
    --strict)
      strict=1
      shift
      ;;
    --quiet)
      quiet=1
      shift
      ;;
    --no-color)
      PI_HOME_COLOR=never
      pi_home_init_colors
      shift
      ;;
    --color)
      PI_HOME_COLOR=always
      pi_home_init_colors
      shift
      ;;
    --service)
      pi_home_need_value "$1" "${2-}"
      services+=("$2")
      service_override=1
      shift 2
      ;;
    --temp-warn)
      pi_home_need_value "$1" "${2-}"
      temp_warn=$2
      shift 2
      ;;
    --temp-fail)
      pi_home_need_value "$1" "${2-}"
      temp_fail=$2
      shift 2
      ;;
    --disk-warn)
      pi_home_need_value "$1" "${2-}"
      disk_warn=$2
      shift 2
      ;;
    --disk-fail)
      pi_home_need_value "$1" "${2-}"
      disk_fail=$2
      shift 2
      ;;
    --mount)
      pi_home_need_value "$1" "${2-}"
      mount=$2
      shift 2
      ;;
    --skip-temp)
      skip_temp=1
      shift
      ;;
    --skip-apt)
      skip_apt=1
      shift
      ;;
    --ignore-hold)
      ignore_hold=1
      shift
      ;;
    --)
      shift
      if [[ $# -gt 0 ]]; then
        pi_home_usage_error "unexpected argument: $1"
      fi
      break
      ;;
    -*)
      pi_home_usage_error "unknown option: $1"
      ;;
    *)
      pi_home_usage_error "unexpected argument: $1"
      ;;
  esac
done

if ! pi_home_is_uint "$temp_warn" || ! pi_home_is_uint "$temp_fail"; then
  pi_home_usage_error "temperature thresholds must be non-negative integers"
fi
if ! pi_home_is_uint "$disk_warn" || ! pi_home_is_uint "$disk_fail"; then
  pi_home_usage_error "disk thresholds must be non-negative integers"
fi
if ((temp_warn >= temp_fail)); then
  pi_home_usage_error "--temp-warn must be lower than --temp-fail"
fi
if ((disk_warn >= disk_fail)); then
  pi_home_usage_error "--disk-warn must be lower than --disk-fail"
fi
if ((disk_fail > 100)); then
  pi_home_usage_error "--disk-fail cannot be greater than 100"
fi
if [[ $service_override -eq 0 ]]; then
  services=(pihole-FTL homebridge tailscaled)
fi
for svc in "${services[@]}"; do
  if [[ ! $svc =~ ^[A-Za-z0-9@._:-]+$ ]]; then
    pi_home_usage_error "invalid service name: ${svc}"
  fi
done

checks=()
overall=ok

note_status() {
  case "$1" in
    fail) overall=fail ;;
    warn)
      if [[ $overall != fail ]]; then
        overall=warn
      fi
      ;;
  esac
}

print_row() {
  local status=$1
  local name=$2
  local detail=$3
  local color=$PI_RESET
  case "$status" in
    ok) color=$PI_GREEN ;;
    warn) color=$PI_YELLOW ;;
    fail) color=$PI_RED ;;
  esac
  printf '%s%-18s %-4s%s  %s\n' "$color" "$name" "$status" "$PI_RESET" "$detail"
}

record() {
  local name=$1
  local status=$2
  local detail=$3
  local extra=${4-}
  local obj
  note_status "$status"
  if [[ $json -eq 0 ]]; then
    if [[ $quiet -eq 0 || $status != ok ]]; then
      print_row "$status" "$name" "$detail"
    fi
  fi
  obj=$(printf '{"name":"%s","status":"%s","detail":"%s"%s}' \
    "$(pi_home_json_escape "$name")" \
    "$status" \
    "$(pi_home_json_escape "$detail")" \
    "$extra")
  checks+=("$obj")
}

# Turn 48.2 into 48200 so thresholds can be compared without bc or awk.
to_milli() {
  local value=$1
  local whole frac
  if [[ $value == *.* ]]; then
    whole=${value%%.*}
    frac=${value#*.}
    frac=${frac}000
    frac=${frac:0:3}
  else
    whole=$value
    frac=000
  fi
  if [[ -z $whole ]]; then
    whole=0
  fi
  if [[ ! $whole =~ ^[0-9]+$ || ! $frac =~ ^[0-9]{3}$ ]]; then
    return 1
  fi
  printf '%s\n' "$((10#$whole * 1000 + 10#$frac))"
}

check_uptime() {
  local detail
  if ! detail=$(uptime -p 2>/dev/null); then
    if ! detail=$(uptime 2>/dev/null); then
      record uptime fail "uptime could not be read"
      return
    fi
  fi
  record uptime ok "$detail"
}

check_temp() {
  local temp_line throttle_line celsius throttled status detail extra value milli fail_m warn_m
  if [[ $skip_temp -eq 1 ]]; then
    record temperature ok "skipped"
    return
  fi
  if ! command -v vcgencmd >/dev/null 2>&1; then
    record temperature fail "vcgencmd not found"
    return
  fi
  if ! temp_line=$(vcgencmd measure_temp 2>/dev/null); then
    record temperature fail "vcgencmd measure_temp failed"
    return
  fi
  if ! throttle_line=$(vcgencmd get_throttled 2>/dev/null); then
    record temperature fail "vcgencmd get_throttled failed"
    return
  fi
  celsius=${temp_line#temp=}
  celsius=${celsius%\'C}
  celsius=${celsius%C}
  throttled=${throttle_line#throttled=}
  if [[ ! $celsius =~ ^[0-9]+([.][0-9]+)?$ ]]; then
    record temperature fail "could not parse temperature: ${temp_line}"
    return
  fi
  if [[ ! $throttled =~ ^0x[0-9A-Fa-f]+$ ]]; then
    record temperature fail "could not parse throttled flag: ${throttle_line}"
    return
  fi
  if ! milli=$(to_milli "$celsius"); then
    record temperature fail "could not parse temperature: ${temp_line}"
    return
  fi
  fail_m=$((temp_fail * 1000))
  warn_m=$((temp_warn * 1000))
  status=ok
  detail="${celsius} C, throttled=${throttled}"
  if ((milli >= fail_m)); then
    status=fail
    detail="${celsius} C is at or above ${temp_fail} C, throttled=${throttled}"
  elif ((milli >= warn_m)); then
    status=warn
    detail="${celsius} C is at or above ${temp_warn} C, throttled=${throttled}"
  fi
  value=$((throttled))
  if ((value & 0xF)); then
    status=fail
    detail="${celsius} C, throttled=${throttled} (active throttle or undervoltage)"
  elif ((value & 0xF0000)) && [[ $status != fail ]]; then
    status=warn
    detail="${celsius} C, throttled=${throttled} (throttle or undervoltage has occurred)"
  fi
  extra=$(printf ',"celsius":%s,"throttled":"%s"' \
    "$celsius" \
    "$(pi_home_json_escape "$throttled")")
  record temperature "$status" "$detail" "$extra"
}

check_disk() {
  local df_out fs _blocks _used _avail cap _mnt status detail percent extra
  if ! df_out=$(df -P "$mount" 2>/dev/null); then
    record disk fail "df failed for ${mount}"
    return
  fi
  percent=""
  while read -r fs _blocks _used _avail cap _mnt; do
    if [[ $fs == Filesystem || -z $fs ]]; then
      continue
    fi
    percent=${cap%\%}
  done <<<"$df_out"
  if [[ ! $percent =~ ^[0-9]+$ ]]; then
    record disk fail "could not parse disk use for ${mount}"
    return
  fi
  status=ok
  detail="${mount} ${percent}% used"
  if ((percent >= disk_fail)); then
    status=fail
    detail="${mount} ${percent}% used is at or above ${disk_fail}%"
  elif ((percent >= disk_warn)); then
    status=warn
    detail="${mount} ${percent}% used is at or above ${disk_warn}%"
  fi
  extra=$(printf ',"used_percent":%s,"mount":"%s"' \
    "$percent" \
    "$(pi_home_json_escape "$mount")")
  record disk "$status" "$detail" "$extra"
}

check_services() {
  local svc state extra
  if ! command -v systemctl >/dev/null 2>&1; then
    record services fail "systemctl not found"
    return
  fi
  for svc in "${services[@]}"; do
    state=$(systemctl is-active "$svc" 2>/dev/null || true)
    if [[ -z $state ]]; then
      state=unknown
    fi
    extra=$(printf ',"state":"%s"' "$(pi_home_json_escape "$state")")
    if [[ $state == active ]]; then
      record "service:${svc}" ok "$state" "$extra"
    else
      record "service:${svc}" fail "$state" "$extra"
    fi
  done
}

holds_include_homebridge() {
  local holds=$1
  local line
  while IFS= read -r line; do
    if [[ $line == homebridge ]]; then
      return 0
    fi
  done <<<"$holds"
  return 1
}

check_homebridge_hold() {
  local installed holds detail
  if [[ $ignore_hold -eq 1 ]]; then
    record homebridge-hold ok "ignored"
    return
  fi
  if ! command -v dpkg-query >/dev/null 2>&1; then
    record homebridge-hold fail "dpkg-query not found; could not check the hold"
    return
  fi
  installed=$(dpkg-query -W -f "\${Status}" homebridge 2>/dev/null || true)
  if [[ $installed != "install ok installed" ]]; then
    record homebridge-hold ok "homebridge is not installed"
    return
  fi
  if ! command -v apt-mark >/dev/null 2>&1; then
    record homebridge-hold fail "apt-mark not found; could not check the hold"
    return
  fi
  if ! holds=$(pi_home_run_privileged apt-mark showhold 2>/dev/null); then
    if ! holds=$(apt-mark showhold 2>/dev/null); then
      record homebridge-hold fail "could not read apt holds"
      return
    fi
  fi
  if holds_include_homebridge "$holds"; then
    record homebridge-hold ok "homebridge is held"
    return
  fi
  detail="homebridge is installed and not held; an apt upgrade can replace the bundled Node and break homebridge-ring"
  record homebridge-hold fail "$detail"
}

check_apt() {
  local upgrade_out count
  if [[ $skip_apt -eq 1 ]]; then
    record apt ok "skipped"
    check_homebridge_hold
    return
  fi
  if ! command -v apt-get >/dev/null 2>&1; then
    record apt fail "apt-get not found"
    check_homebridge_hold
    return
  fi
  if ! upgrade_out=$(pi_home_run_privileged apt-get -s upgrade 2>/dev/null); then
    if ! upgrade_out=$(apt-get -s upgrade 2>/dev/null); then
      record apt fail "could not simulate apt upgrade"
      check_homebridge_hold
      return
    fi
  fi
  count=$(printf '%s\n' "$upgrade_out" | grep -c '^Inst ' || true)
  record apt ok "${count} packages can be upgraded" "$(printf ',"upgradable":%s' "$count")"
  check_homebridge_hold
}

timestamp=$(date -u +%Y-%m-%dT%H:%M:%SZ)
hostname_value=$(hostname 2>/dev/null || printf 'unknown')

if [[ $json -eq 0 ]]; then
  printf '%sPi home server health check%s\n' "$PI_BOLD" "$PI_RESET"
  printf 'host: %s    time: %s\n\n' "$hostname_value" "$timestamp"
fi

check_uptime
check_temp
check_disk
check_services
check_apt

result=$overall
code=0
if [[ $overall == fail ]]; then
  result=fail
  code=1
elif [[ $overall == warn && $strict -eq 1 ]]; then
  result=fail
  code=1
fi

if [[ $json -eq 1 ]]; then
  joined=$(
    IFS=,
    printf '%s' "${checks[*]}"
  )
  if [[ $code -eq 0 ]]; then
    ok_json=true
  else
    ok_json=false
  fi
  if [[ $strict -eq 1 ]]; then
    strict_json=true
  else
    strict_json=false
  fi
  printf '{"ok":%s,"status":"%s","strict":%s,"timestamp":"%s","hostname":"%s","checks":[%s]}\n' \
    "$ok_json" \
    "$result" \
    "$strict_json" \
    "$(pi_home_json_escape "$timestamp")" \
    "$(pi_home_json_escape "$hostname_value")" \
    "$joined"
else
  printf '\n'
  case "$result" in
    ok) printf '%sresult: OK%s\n' "$PI_GREEN" "$PI_RESET" ;;
    warn) printf '%sresult: WARN%s\n' "$PI_YELLOW" "$PI_RESET" ;;
    *) printf '%sresult: FAIL%s\n' "$PI_RED" "$PI_RESET" ;;
  esac
fi

exit "$code"

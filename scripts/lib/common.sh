#!/usr/bin/env bash
# Shared helpers for the Pi home server scripts.
# Scripts source this file. Running it directly does nothing useful.
# SPDX-License-Identifier: MIT

if [[ "${BASH_SOURCE[0]}" == "${0}" ]]; then
  printf '%s\n' "scripts/lib/common.sh is a library. Run a script in scripts/ instead." >&2
  exit 2
fi

# Printed by --version. Keep in sync with CHANGELOG.md.
# shellcheck disable=SC2034
PI_HOME_VERSION="1.0.0"

PI_RED=""
PI_GREEN=""
PI_YELLOW=""
PI_BOLD=""
PI_RESET=""

pi_home_color_enabled() {
  local mode=${PI_HOME_COLOR:-auto}
  case "$mode" in
    always) return 0 ;;
    never) return 1 ;;
    auto)
      [[ -t 1 && -z ${NO_COLOR:-} ]]
      ;;
    *) return 1 ;;
  esac
}

pi_home_init_colors() {
  if pi_home_color_enabled; then
    PI_RED=$'\033[31m'
    PI_GREEN=$'\033[32m'
    PI_YELLOW=$'\033[33m'
    PI_BOLD=$'\033[1m'
    PI_RESET=$'\033[0m'
  else
    PI_RED=""
    PI_GREEN=""
    PI_YELLOW=""
    PI_BOLD=""
    PI_RESET=""
  fi
  # Callers print with these. Exporting marks them as intentionally shared.
  export PI_RED PI_GREEN PI_YELLOW PI_BOLD PI_RESET
}

pi_home_log() {
  printf '%s\n' "$*"
}

pi_home_warn() {
  printf '%s\n' "${PI_YELLOW}warning:${PI_RESET} $*" >&2
}

pi_home_err() {
  printf '%s\n' "${PI_RED}error:${PI_RESET} $*" >&2
}

pi_home_die() {
  pi_home_err "$*"
  exit 1
}

pi_home_usage_error() {
  pi_home_err "$*"
  pi_home_err "Run with --help for usage."
  exit 2
}

pi_home_need_value() {
  local option=$1
  local value=${2-}
  if [[ -z $value || $value == -* ]]; then
    pi_home_usage_error "${option} requires a value"
  fi
}

pi_home_is_uint() {
  [[ ${1-} =~ ^[0-9]+$ ]]
}

# Escape a string for a JSON double-quoted value.
pi_home_json_escape() {
  local s=$1
  local -i i
  local c out=""
  for ((i = 0; i < ${#s}; i++)); do
    c=${s:i:1}
    case "$c" in
      \\) out+="\\\\" ;;
      \") out+="\\\"" ;;
      $'\n') out+='\n' ;;
      $'\r') out+='\r' ;;
      $'\t') out+='\t' ;;
      *) out+="$c" ;;
    esac
  done
  printf '%s' "$out"
}

# Run a command as root. Uses sudo -n when the caller is not root.
# Returns the command's status. Does not prompt.
pi_home_run_privileged() {
  if [[ ${EUID} -eq 0 ]]; then
    "$@"
  elif command -v sudo >/dev/null 2>&1; then
    sudo -n "$@"
  else
    return 127
  fi
}

#!/usr/bin/env bash
# Show pending apt upgrades, then upgrade only when asked.
# The default is a dry run. apt holds are never cleared.
# A pending homebridge upgrade aborts --apply unless it is explicitly allowed.
# SPDX-License-Identifier: MIT

set -euo pipefail
export LC_ALL=C

script_path=$(readlink -f "${BASH_SOURCE[0]}")
script_dir=$(dirname "$script_path")
# shellcheck source=lib/common.sh
source "${script_dir}/lib/common.sh"

apply=0
refresh=0
assume_yes=0
full=0
allow_homebridge=0

usage() {
  cat <<'EOF'
Usage: update.sh [options]

Simulate an apt upgrade and, only with --apply, perform it. The default
is a dry run that does not refresh package lists and does not install
anything. apt holds are respected. This script never runs `apt-mark unhold`
and never passes --allow-downgrades.

If the simulation would upgrade the homebridge package, --apply stops
before changing packages unless --allow-homebridge-upgrade is set. That
guard is here because homebridge apt package 2.0.28 replaced the bundled
Node with v26 and broke homebridge-ring. See docs/update-rollback.md.

Options:
  -h, --help                     show this help
  -V, --version                  print the script version
  -n, --dry-run                  simulate only (default)
      --apply                    upgrade installed packages
      --yes                      pass -y to apt (only with --apply)
      --refresh                  run apt-get update before the simulation
                                 (also implied by --apply)
      --full-upgrade             simulate or apply full-upgrade instead of
                                 upgrade; full-upgrade may remove packages
      --allow-homebridge-upgrade allow --apply when homebridge would upgrade
      --no-color                 disable color
      --color                    force color

Exit codes:
  0  dry run completed, or --apply finished
  1  apt failed, or --apply was refused because homebridge would upgrade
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
    -n | --dry-run)
      apply=0
      shift
      ;;
    --apply)
      apply=1
      shift
      ;;
    --yes)
      assume_yes=1
      shift
      ;;
    --refresh)
      refresh=1
      shift
      ;;
    --full-upgrade)
      full=1
      shift
      ;;
    --allow-homebridge-upgrade)
      allow_homebridge=1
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

if [[ $apply -eq 1 ]]; then
  refresh=1
fi
if [[ $assume_yes -eq 1 && $apply -eq 0 ]]; then
  pi_home_usage_error "--yes is only valid with --apply"
fi

read_apt_mark() {
  if [[ ${EUID} -eq 0 ]]; then
    apt-mark showhold
  elif command -v sudo >/dev/null 2>&1 && sudo -n true >/dev/null 2>&1; then
    sudo -n apt-mark showhold
  else
    apt-mark showhold
  fi
}

run_apt() {
  local privileged=$1
  shift
  if [[ $privileged -eq 1 ]]; then
    if [[ ${EUID} -eq 0 ]]; then
      apt-get "$@"
    else
      sudo -n apt-get "$@"
    fi
    return
  fi
  if [[ ${EUID} -eq 0 ]]; then
    apt-get "$@"
  elif command -v sudo >/dev/null 2>&1 && sudo -n true >/dev/null 2>&1; then
    sudo -n apt-get "$@"
  else
    apt-get "$@"
  fi
}

show_holds() {
  local holds installed line held=0
  if ! command -v apt-mark >/dev/null 2>&1; then
    pi_home_warn "apt-mark not found; cannot list holds"
    return 0
  fi
  if ! holds=$(read_apt_mark 2>/dev/null); then
    pi_home_warn "could not read apt holds"
    return 0
  fi
  pi_home_log "Held packages:"
  if [[ -z ${holds//[[:space:]]/} ]]; then
    pi_home_log "  (none)"
  else
    while IFS= read -r line; do
      [[ -z $line ]] && continue
      pi_home_log "  ${line}"
      if [[ $line == homebridge ]]; then
        held=1
      fi
    done <<<"$holds"
  fi
  if command -v dpkg-query >/dev/null 2>&1; then
    installed=$(dpkg-query -W -f "\${Status}" homebridge 2>/dev/null || true)
    if [[ $installed == "install ok installed" && $held -eq 0 ]]; then
      pi_home_warn "homebridge is installed and not held. Read docs/update-rollback.md before upgrading it."
    fi
  fi
}

homebridge_in_simulation() {
  local line
  while IFS= read -r line; do
    if [[ $line =~ ^Inst[[:space:]]+homebridge([[:space:]]|$) ]]; then
      return 0
    fi
  done <<<"$1"
  return 1
}

if ! command -v apt-get >/dev/null 2>&1; then
  pi_home_die "apt-get not found"
fi

show_holds

if [[ $refresh -eq 1 ]]; then
  pi_home_log "Refreshing package lists..."
  if ! run_apt 1 update; then
    pi_home_die "apt-get update failed"
  fi
fi

sim_cmd=(upgrade)
if [[ $full -eq 1 ]]; then
  sim_cmd=(full-upgrade)
  pi_home_warn "full-upgrade may remove packages. Holds are still respected."
fi

pi_home_log "Simulating: apt-get -s ${sim_cmd[*]}"
if ! simulation=$(run_apt 0 -s "${sim_cmd[@]}" 2>/dev/null); then
  if ! simulation=$(apt-get -s "${sim_cmd[@]}" 2>/dev/null); then
    pi_home_die "could not simulate apt ${sim_cmd[*]}"
  fi
fi

count=$(printf '%s\n' "$simulation" | grep -c '^Inst ' || true)
pi_home_log "Packages that would be upgraded: ${count}"
if [[ $count -eq 0 ]]; then
  pi_home_log "No packages are waiting to be upgraded."
else
  while IFS= read -r line; do
    [[ $line == Inst\ * ]] || continue
    pi_home_log "  ${line}"
  done <<<"$simulation"
fi

if homebridge_in_simulation "$simulation"; then
  pi_home_warn "this run would upgrade homebridge. Package 2.0.28 bundled Node v26.14.0 and broke homebridge-ring 14.3.0."
  if [[ $apply -eq 1 && $allow_homebridge -eq 0 ]]; then
    pi_home_die "refusing to apply because homebridge would be upgraded. Re-run with --allow-homebridge-upgrade only after checking the bundled Node version in docs/update-rollback.md."
  fi
fi

if [[ $apply -eq 0 ]]; then
  pi_home_log "dry run: no packages were changed"
  pi_home_log "To apply: sudo ${script_path} --apply --yes"
  exit 0
fi

if [[ $assume_yes -eq 0 && ! -t 0 ]]; then
  pi_home_die "refusing to apply without --yes when stdin is not a terminal"
fi

apply_cmd=("${sim_cmd[@]}")
if [[ $assume_yes -eq 1 ]]; then
  apply_cmd+=(-y)
  export DEBIAN_FRONTEND=noninteractive
fi

pi_home_log "Applying: apt-get ${apply_cmd[*]}"
if ! run_apt 1 "${apply_cmd[@]}"; then
  pi_home_die "apt-get ${sim_cmd[*]} failed"
fi
pi_home_log "upgrade finished"
pi_home_log "Next: run scripts/health-check.sh and confirm /opt/homebridge/bin/node -v is a major version homebridge-ring supports."

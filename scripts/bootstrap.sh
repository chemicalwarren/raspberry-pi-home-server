#!/usr/bin/env bash
# Install the scripts, systemd units, and backup directory.
# The default is a dry run. --apply is required before anything is written.
# This does not install Pi-hole, Homebridge, or Tailscale.
# SPDX-License-Identifier: MIT

set -euo pipefail
export LC_ALL=C

script_path=$(readlink -f "${BASH_SOURCE[0]}")
script_dir=$(dirname "$script_path")
repo_root=$(dirname "$script_dir")
# shellcheck source=lib/common.sh
source "${script_dir}/lib/common.sh"

apply=0
enable_timers=0
skip_systemd=0
prefix="/usr/local"
bindir=""
bindir_set=0
libdir=""
libdir_set=0
unit_dir="/etc/systemd/system"
backup_dir="/var/backups/pi-home-server"

usage() {
  cat <<'EOF'
Usage: bootstrap.sh [options]

Copy the scripts into place, install the example systemd units, and
create the backup directory. The default is a dry run. Re-running with
--apply is safe: files are replaced with the copies from this repository
and the symlinks are pointed at them again.

This script does not install Pi-hole, Homebridge, Tailscale, or a
firewall. Those steps are documented under docs/ because each one needs
a decision from the operator.

Options:
  -h, --help              show this help
  -V, --version           print the script version
  -n, --dry-run           print the plan and change nothing (default)
      --apply             install files
      --prefix DIR        install prefix (default: /usr/local)
      --bindir DIR        executable directory (default: <prefix>/sbin)
      --libdir DIR        script directory
                          (default: <prefix>/lib/pi-home-server)
      --unit-dir DIR      systemd unit directory
                          (default: /etc/systemd/system)
      --backup-dir DIR    backup directory
                          (default: /var/backups/pi-home-server)
      --enable-timers     enable and start the timers (requires --apply
                          and a system unit directory)
      --skip-systemd      do not install unit files
      --no-color          disable color
      --color             force color

Installed commands, via symlinks in the executable directory:

  pi-home-health-check
  pi-home-backup
  pi-home-restore
  pi-home-update

systemctl daemon-reload and timer enablement run only when the unit
directory is a system directory (/etc/systemd/system,
/lib/systemd/system, or /usr/lib/systemd/system). A custom --unit-dir is
copied and left for you to install.

Exit codes:
  0  dry run completed, or --apply finished
  1  a copy or systemctl step failed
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
    --prefix)
      pi_home_need_value "$1" "${2-}"
      prefix=$2
      shift 2
      ;;
    --bindir)
      pi_home_need_value "$1" "${2-}"
      bindir=$2
      bindir_set=1
      shift 2
      ;;
    --libdir)
      pi_home_need_value "$1" "${2-}"
      libdir=$2
      libdir_set=1
      shift 2
      ;;
    --unit-dir)
      pi_home_need_value "$1" "${2-}"
      unit_dir=$2
      shift 2
      ;;
    --backup-dir)
      pi_home_need_value "$1" "${2-}"
      backup_dir=$2
      shift 2
      ;;
    --enable-timers)
      enable_timers=1
      shift
      ;;
    --skip-systemd)
      skip_systemd=1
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

if [[ $bindir_set -eq 0 ]]; then
  bindir="${prefix}/sbin"
fi
if [[ $libdir_set -eq 0 ]]; then
  libdir="${prefix}/lib/pi-home-server"
fi
if [[ $enable_timers -eq 1 && $apply -eq 0 ]]; then
  pi_home_usage_error "--enable-timers requires --apply"
fi
if [[ $enable_timers -eq 1 && $skip_systemd -eq 1 ]]; then
  pi_home_usage_error "--enable-timers cannot be combined with --skip-systemd"
fi

safe_path() {
  local path=$1
  [[ $path =~ ^/[-A-Za-z0-9._+/]+$ ]] || return 1
  case "$path" in
    *..*) return 1 ;;
  esac
}

for path in "$prefix" "$bindir" "$libdir" "$unit_dir" "$backup_dir"; do
  if ! safe_path "$path"; then
    pi_home_usage_error "path must be absolute and contain only simple characters: ${path}"
  fi
done
if [[ $backup_dir == / || $prefix == / ]]; then
  pi_home_usage_error "refusing to use the filesystem root as an install path"
fi

if [[ -r /etc/os-release ]]; then
  # shellcheck disable=SC1091
  os_pretty=$(. /etc/os-release && printf '%s' "${PRETTY_NAME:-unknown}")
  os_id=$(. /etc/os-release && printf '%s' "${ID:-unknown}")
  pi_home_log "Detected OS: ${os_pretty}"
  case "$os_id" in
    debian | raspbian | ubuntu) ;;
    *) pi_home_warn "apt commands and these unit files assume a Debian-family system" ;;
  esac
fi

install_file() {
  local src=$1
  local dest=$2
  local mode=$3
  if [[ ! -f $src ]]; then
    pi_home_die "missing source file: ${src}"
  fi
  if [[ $apply -eq 0 ]]; then
    pi_home_log "would install ${src} -> ${dest} (mode ${mode})"
    return 0
  fi
  mkdir -p -- "$(dirname -- "$dest")"
  install -m "$mode" -- "$src" "$dest"
  pi_home_log "installed ${dest}"
}

install_link() {
  local target=$1
  local link=$2
  if [[ $apply -eq 0 ]]; then
    pi_home_log "would link ${link} -> ${target}"
    return 0
  fi
  mkdir -p -- "$(dirname -- "$link")"
  ln -sfn -- "$target" "$link"
  pi_home_log "linked ${link}"
}

is_system_unit_dir() {
  case "$unit_dir" in
    /etc/systemd/system | /lib/systemd/system | /usr/lib/systemd/system)
      return 0
      ;;
    *)
      return 1
      ;;
  esac
}

run_systemctl() {
  if [[ ${EUID} -eq 0 ]]; then
    systemctl "$@"
  else
    sudo -n systemctl "$@"
  fi
}

if [[ $apply -eq 0 ]]; then
  pi_home_log "dry run: no files will be written"
fi

install_file "${script_dir}/lib/common.sh" "${libdir}/lib/common.sh" 0644
install_file "${script_dir}/health-check.sh" "${libdir}/health-check.sh" 0755
install_file "${script_dir}/backup.sh" "${libdir}/backup.sh" 0755
install_file "${script_dir}/restore.sh" "${libdir}/restore.sh" 0755
install_file "${script_dir}/update.sh" "${libdir}/update.sh" 0755

install_link "${libdir}/health-check.sh" "${bindir}/pi-home-health-check"
install_link "${libdir}/backup.sh" "${bindir}/pi-home-backup"
install_link "${libdir}/restore.sh" "${bindir}/pi-home-restore"
install_link "${libdir}/update.sh" "${bindir}/pi-home-update"

if [[ $skip_systemd -eq 0 ]]; then
  unit_src="${repo_root}/systemd"
  if [[ ! -d $unit_src ]]; then
    pi_home_die "missing unit directory: ${unit_src}"
  fi
  shopt -s nullglob
  unit_files=("$unit_src"/*.service "$unit_src"/*.timer)
  shopt -u nullglob
  if [[ ${#unit_files[@]} -eq 0 ]]; then
    pi_home_die "no unit files found in ${unit_src}"
  fi
  for src in "${unit_files[@]}"; do
    dest="${unit_dir}/$(basename -- "$src")"
    if [[ $apply -eq 0 ]]; then
      pi_home_log "would install unit ${dest}"
      continue
    fi
    mkdir -p -- "$unit_dir"
    # Point ExecStart at the bindir chosen for this run.
    sed "s|/usr/local/sbin|${bindir}|g" "$src" >"${dest}.tmp"
    install -m 0644 -- "${dest}.tmp" "$dest"
    rm -f -- "${dest}.tmp"
    pi_home_log "installed ${dest}"
  done
  if [[ $apply -eq 1 ]] && is_system_unit_dir; then
    run_systemctl daemon-reload
    pi_home_log "reloaded systemd"
    if [[ $enable_timers -eq 1 ]]; then
      run_systemctl enable --now pi-home-healthcheck.timer
      run_systemctl enable --now pi-home-backup.timer
      pi_home_log "enabled weekly health-check and backup timers"
    else
      pi_home_log "timers were installed but not enabled. Enable them with: sudo systemctl enable --now pi-home-healthcheck.timer pi-home-backup.timer"
    fi
  elif [[ $apply -eq 1 ]]; then
    pi_home_log "unit directory is not a system directory; skipped systemctl"
  fi
fi

if [[ -d $backup_dir ]]; then
  mode=$(stat -c %a "$backup_dir")
  if [[ $mode != 700 ]]; then
    pi_home_warn "backup directory mode is ${mode}, not 700: ${backup_dir}"
  fi
  pi_home_log "backup directory already exists: ${backup_dir}"
elif [[ $apply -eq 0 ]]; then
  pi_home_log "would create ${backup_dir} with mode 700"
else
  mkdir -p -- "$backup_dir"
  chmod 700 -- "$backup_dir"
  pi_home_log "created ${backup_dir}"
fi

if [[ $apply -eq 0 ]]; then
  pi_home_log "dry run complete"
  pi_home_log "To install: sudo ${script_path} --apply"
else
  pi_home_log "bootstrap complete"
fi
pi_home_log "Pi-hole, Homebridge, and Tailscale are installed from the guides in docs/."

#!/usr/bin/env bash
# Back up the Homebridge config and a Pi-hole v6 Teleporter export.
# Creating an archive is the default. Deleting old archives requires --prune.
# Archives contain secrets. The script creates them mode 600.
# SPDX-License-Identifier: MIT

set -euo pipefail
export LC_ALL=C
umask 077

script_path=$(readlink -f "${BASH_SOURCE[0]}")
script_dir=$(dirname "$script_path")
# shellcheck source=lib/common.sh
source "${script_dir}/lib/common.sh"

dry_run=0
prune=0
skip_homebridge=0
skip_pihole=0
retention=14
output_dir="/var/backups/pi-home-server"
hb_config="/var/lib/homebridge/config.json"
pihole_bin="pihole-FTL"
label=""

usage() {
  cat <<'EOF'
Usage: backup.sh [options]

Write a dated tarball containing the Homebridge config and a Pi-hole v6
Teleporter export. The archive is created mode 600. Old archives are
left in place unless --prune is set.

Pi-hole export uses `pihole-FTL --teleporter`, which writes a zip in a
temporary directory. That command needs root or passwordless sudo.

Options:
  -h, --help                     show this help
  -V, --version                  print the script version
  -n, --dry-run                  print the plan and change nothing
  -o, --output-dir DIR           archive directory
                                 (default: /var/backups/pi-home-server)
      --retention DAYS           age cutoff used by --prune (default: 14)
      --prune                    delete our archives older than --retention
      --homebridge-config PATH   config to copy
                                 (default: /var/lib/homebridge/config.json)
      --skip-homebridge          do not include the Homebridge config
      --skip-pihole              do not export Pi-hole
      --pihole-bin PATH          Pi-hole FTL binary (default: pihole-FTL)
      --label TEXT               single-line note stored in the manifest
      --no-color                 disable color
      --color                    force color

The tarball is named pi-home-server-YYYYmmddTHHMMSSZ.tar.gz and contains:

  manifest.txt
  homebridge/config.json    (unless --skip-homebridge)
  pihole/teleporter.zip     (unless --skip-pihole)

--prune only deletes regular files in the output directory whose names
match that pattern. It does not follow symlinks and it does not delete
anything else.

Exit codes:
  0  archive created, or the dry run completed
  1  a required file or command failed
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
      dry_run=1
      shift
      ;;
    -o | --output-dir)
      pi_home_need_value "$1" "${2-}"
      output_dir=$2
      shift 2
      ;;
    --retention)
      pi_home_need_value "$1" "${2-}"
      retention=$2
      shift 2
      ;;
    --prune)
      prune=1
      shift
      ;;
    --homebridge-config)
      pi_home_need_value "$1" "${2-}"
      hb_config=$2
      shift 2
      ;;
    --skip-homebridge)
      skip_homebridge=1
      shift
      ;;
    --skip-pihole)
      skip_pihole=1
      shift
      ;;
    --pihole-bin)
      pi_home_need_value "$1" "${2-}"
      pihole_bin=$2
      shift 2
      ;;
    --label)
      pi_home_need_value "$1" "${2-}"
      label=$2
      shift 2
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

if ! pi_home_is_uint "$retention" || [[ $retention -lt 1 ]]; then
  pi_home_usage_error "--retention must be a positive integer"
fi
if [[ $skip_homebridge -eq 1 && $skip_pihole -eq 1 ]]; then
  pi_home_usage_error "nothing to back up; do not combine both --skip flags"
fi
if [[ -n $label && $label == *$'\n'* ]]; then
  pi_home_usage_error "--label must be a single line"
fi
if [[ -z $output_dir || $output_dir == / ]]; then
  pi_home_usage_error "refusing to use the filesystem root as the output directory"
fi

work=""
cleanup() {
  if [[ -n $work && -d $work ]]; then
    rm -rf -- "$work"
  fi
}
trap cleanup EXIT

warn_if_open() {
  local path=$1
  local kind=$2
  local mode
  if [[ ! -e $path ]]; then
    return 0
  fi
  mode=$(stat -c %a "$path")
  if [[ $mode =~ [1-7]$ ]]; then
    pi_home_warn "${kind} is readable by users other than the owner: ${path}"
  fi
}

ensure_output_dir() {
  if [[ -d $output_dir ]]; then
    warn_if_open "$output_dir" "backup directory"
    return 0
  fi
  if [[ $dry_run -eq 1 ]]; then
    pi_home_log "would create ${output_dir} with mode 700"
    return 0
  fi
  mkdir -p -- "$output_dir"
  chmod 700 -- "$output_dir"
}

export_pihole() {
  local dest_zip=$1
  local export_dir name output line
  export_dir="${work}/pihole-export"
  mkdir -p -- "$export_dir"
  if [[ $dry_run -eq 1 ]]; then
    pi_home_log "would run ${pihole_bin} --teleporter"
    return 0
  fi
  if [[ ${EUID} -eq 0 ]]; then
    if ! output=$(cd "$export_dir" && "$pihole_bin" --teleporter); then
      pi_home_die "pihole-FTL --teleporter failed"
    fi
  else
    if ! output=$(cd "$export_dir" && sudo -n "$pihole_bin" --teleporter); then
      pi_home_die "pihole-FTL --teleporter failed (need root or passwordless sudo)"
    fi
  fi
  name=""
  while IFS= read -r line || [[ -n $line ]]; do
    line=${line//$'\r'/}
    if [[ -n $line ]]; then
      name=$line
    fi
  done <<<"$output"
  if [[ -z $name ]]; then
    pi_home_die "pihole-FTL --teleporter did not print an archive name"
  fi
  if [[ $name != /* ]]; then
    name="${export_dir}/${name}"
  fi
  if [[ ! -f $name ]]; then
    pi_home_die "teleporter archive not found: ${name}"
  fi
  cp -f -- "$name" "$dest_zip"
}

prune_old() {
  local file base
  if [[ ! -d $output_dir ]]; then
    return 0
  fi
  while IFS= read -r -d '' file; do
    base=$(basename -- "$file")
    if [[ ! $base =~ ^pi-home-server-[0-9]{8}T[0-9]{6}Z\.tar\.gz$ ]]; then
      continue
    fi
    case "$file" in
      "$output_dir"/*) ;;
      *) continue ;;
    esac
    if [[ $dry_run -eq 1 ]]; then
      pi_home_log "would delete ${file}"
    else
      rm -f -- "$file"
      pi_home_log "deleted ${file}"
    fi
  done < <(find "$output_dir" -mindepth 1 -maxdepth 1 -type f \
    -name 'pi-home-server-*.tar.gz' -mtime "+${retention}" -print0)
}

stage_homebridge() {
  local stage=$1
  if [[ $skip_homebridge -eq 1 ]]; then
    pi_home_log "homebridge config: skipped"
    return 0
  fi
  if [[ ! -f $hb_config ]]; then
    pi_home_die "homebridge config not found: ${hb_config}"
  fi
  warn_if_open "$hb_config" "homebridge config"
  if [[ $dry_run -eq 1 ]]; then
    pi_home_log "would copy ${hb_config}"
    return 0
  fi
  mkdir -p -- "${stage}/homebridge"
  cp -f -- "$hb_config" "${stage}/homebridge/config.json"
  pi_home_log "homebridge config: included"
}

write_manifest() {
  local stage=$1
  local hb_state="present"
  local pi_state="present"
  if [[ $skip_homebridge -eq 1 ]]; then
    hb_state="skipped"
  fi
  if [[ $skip_pihole -eq 1 ]]; then
    pi_state="skipped"
  fi
  {
    printf 'format=1\n'
    printf 'created=%s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ)"
    printf 'hostname=%s\n' "$(hostname 2>/dev/null || printf 'unknown')"
    printf 'script_version=%s\n' "$PI_HOME_VERSION"
    printf 'homebridge_config=%s\n' "$hb_state"
    printf 'pihole_teleporter=%s\n' "$pi_state"
    if [[ -n $label ]]; then
      printf 'label=%s\n' "$label"
    fi
  } >"${stage}/manifest.txt"
}

ensure_output_dir

stamp=$(date -u +%Y%m%dT%H%M%SZ)
archive="${output_dir}/pi-home-server-${stamp}.tar.gz"

if [[ $dry_run -eq 1 ]]; then
  pi_home_log "dry run: no archive will be written"
  stage_homebridge "/dev/null"
  if [[ $skip_pihole -eq 0 ]]; then
    pi_home_log "would run ${pihole_bin} --teleporter"
    pi_home_log "pihole teleporter: would be included"
  else
    pi_home_log "pihole teleporter: skipped"
  fi
  pi_home_log "would write ${archive}"
  if [[ $prune -eq 1 ]]; then
    prune_old
  fi
  pi_home_log "dry run complete"
  exit 0
fi

work=$(mktemp -d)
stage="${work}/stage"
mkdir -p -- "$stage"
stage_homebridge "$stage"
if [[ $skip_pihole -eq 0 ]]; then
  mkdir -p -- "${stage}/pihole"
  export_pihole "${stage}/pihole/teleporter.zip"
  pi_home_log "pihole teleporter: included"
else
  pi_home_log "pihole teleporter: skipped"
fi
write_manifest "$stage"

members=(manifest.txt)
if [[ $skip_homebridge -eq 0 ]]; then
  members+=(homebridge)
fi
if [[ $skip_pihole -eq 0 ]]; then
  members+=(pihole)
fi
tar -C "$stage" -czf "$archive" "${members[@]}"
chmod 600 -- "$archive"
pi_home_log "wrote ${archive}"

if [[ $prune -eq 1 ]]; then
  prune_old
fi

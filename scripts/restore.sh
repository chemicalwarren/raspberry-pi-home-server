#!/usr/bin/env bash
# Restore a tarball written by backup.sh.
# The default is a dry run. --apply is required before any file is replaced
# or Pi-hole is imported.
# SPDX-License-Identifier: MIT

set -euo pipefail
export LC_ALL=C
umask 077

script_path=$(readlink -f "${BASH_SOURCE[0]}")
script_dir=$(dirname "$script_path")
# shellcheck source=lib/common.sh
source "${script_dir}/lib/common.sh"

apply=0
skip_homebridge=0
skip_pihole=0
restart=0
pre_backup=1
hb_config="/var/lib/homebridge/config.json"
pihole_bin="pihole-FTL"
archive=""
positionals=()

usage() {
  cat <<'EOF'
Usage: restore.sh ARCHIVE [options]

Check a backup tarball and, only with --apply, restore the Homebridge
config and import the Pi-hole Teleporter zip. Without --apply the script
validates the archive and prints the plan. It does not change the system.

The archive must be one written by backup.sh. Members with absolute
paths, ".." components, or unexpected names are rejected before extraction.

Options:
  -h, --help                     show this help
  -V, --version                  print the script version
  -n, --dry-run                  validate and print the plan (default)
      --apply                    replace the live config and import Pi-hole
      --homebridge-config PATH   destination config
                                 (default: /var/lib/homebridge/config.json)
      --skip-homebridge          do not restore the Homebridge config
      --skip-pihole              do not import the Teleporter archive
      --pihole-bin PATH          Pi-hole FTL binary (default: pihole-FTL)
      --restart                  restart restored services after --apply
      --no-pre-backup            do not keep a copy of the current config
      --no-color                 disable color
      --color                    force color

On --apply, an existing Homebridge config is copied beside itself as
config.json.bak.YYYYmmddTHHMMSSZ before it is replaced, unless
--no-pre-backup is set. The replacement keeps the destination owner and
mode when the file already exists. A new file is mode 600 and, when
running as root, owned by the homebridge user if that user exists.

Pi-hole import runs `pihole-FTL --teleporter <zip>` and needs root or
passwordless sudo. Import changes the live Pi-hole configuration.

Exit codes:
  0  dry run completed, or --apply finished
  1  the archive is invalid or a restore step failed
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
    --restart)
      restart=1
      shift
      ;;
    --no-pre-backup)
      pre_backup=0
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
      while [[ $# -gt 0 ]]; do
        positionals+=("$1")
        shift
      done
      ;;
    -*)
      pi_home_usage_error "unknown option: $1"
      ;;
    *)
      positionals+=("$1")
      shift
      ;;
  esac
done

if [[ ${#positionals[@]} -ne 1 ]]; then
  pi_home_usage_error "give exactly one archive path"
fi
archive=${positionals[0]}
if [[ $skip_homebridge -eq 1 && $skip_pihole -eq 1 ]]; then
  pi_home_usage_error "nothing to restore; do not combine both --skip flags"
fi
if [[ ! -f $archive ]]; then
  pi_home_die "archive not found: ${archive}"
fi

member_allowed() {
  case "$1" in
    manifest.txt | homebridge | homebridge/config.json | pihole | pihole/teleporter.zip)
      return 0
      ;;
    *)
      return 1
      ;;
  esac
}

reject_member() {
  local member=$1
  local bare=${member%/}
  case "$bare" in
    "" | .)
      pi_home_die "refusing empty archive member"
      ;;
    /* | ./* | ../* | */../* | .. | */..)
      pi_home_die "refusing unsafe archive member: ${member}"
      ;;
  esac
  case "$bare" in
    *..*)
      pi_home_die "refusing unsafe archive member: ${member}"
      ;;
  esac
  if ! member_allowed "$bare"; then
    pi_home_die "unexpected archive member: ${member}"
  fi
}

listing=""
if ! listing=$(tar -tzf "$archive" 2>/dev/null); then
  pi_home_die "could not read archive: ${archive}"
fi
if [[ -z $listing ]]; then
  pi_home_die "archive is empty: ${archive}"
fi

has_manifest=0
has_homebridge=0
has_pihole=0
while IFS= read -r member; do
  [[ -z $member ]] && continue
  reject_member "$member"
  bare=${member%/}
  case "$bare" in
    manifest.txt) has_manifest=1 ;;
    homebridge/config.json) has_homebridge=1 ;;
    pihole/teleporter.zip) has_pihole=1 ;;
  esac
done <<<"$listing"

if [[ $has_manifest -ne 1 ]]; then
  pi_home_die "archive has no manifest.txt"
fi
if [[ $skip_homebridge -eq 0 && $has_homebridge -ne 1 ]]; then
  pi_home_die "archive has no homebridge/config.json"
fi
if [[ $skip_pihole -eq 0 && $has_pihole -ne 1 ]]; then
  pi_home_die "archive has no pihole/teleporter.zip"
fi

tmp=""
cleanup() {
  if [[ -n $tmp && -d $tmp ]]; then
    rm -rf -- "$tmp"
  fi
}
trap cleanup EXIT

tmp=$(mktemp -d)
# GNU tar strips a leading slash unless --absolute-names is set. Member
# names were already rejected if they were absolute or contained "..".
tar -xzf "$archive" -C "$tmp" --no-same-owner

bytes_of() {
  wc -c <"$1" | tr -d ' '
}

write_homebridge() {
  local src=$1
  local dest=$2
  local dir mode owner stamp bak tmpfile contents first
  dir=$(dirname -- "$dest")
  if [[ ! -d $dir ]]; then
    pi_home_die "directory does not exist: ${dir}"
  fi
  if [[ ! -s $src ]]; then
    pi_home_die "homebridge config in the archive is empty"
  fi
  contents=$(<"$src")
  first=${contents#"${contents%%[![:space:]]*}"}
  first=${first:0:1}
  if [[ $first != "{" ]]; then
    pi_home_die "homebridge config in the archive does not look like JSON"
  fi
  if [[ $apply -eq 0 ]]; then
    pi_home_log "would restore homebridge config to ${dest} ($(bytes_of "$src") bytes)"
    if [[ -f $dest && $pre_backup -eq 1 ]]; then
      pi_home_log "would keep a copy of the current config beside ${dest}"
    fi
    return 0
  fi
  if [[ -f $dest && $pre_backup -eq 1 ]]; then
    stamp=$(date -u +%Y%m%dT%H%M%SZ)
    bak="${dest}.bak.${stamp}"
    cp -a -- "$dest" "$bak"
    chmod 600 -- "$bak"
    pi_home_log "saved current config to ${bak}"
  fi
  tmpfile=$(mktemp "${dir}/.pi-home-restore.XXXXXX")
  cp -f -- "$src" "$tmpfile"
  if [[ -e $dest ]]; then
    mode=$(stat -c %a "$dest")
    owner=$(stat -c %u:%g "$dest")
    chmod "$mode" "$tmpfile"
    if [[ ${EUID} -eq 0 ]]; then
      chown "$owner" "$tmpfile"
    fi
  else
    chmod 600 "$tmpfile"
    if [[ ${EUID} -eq 0 ]] && id homebridge >/dev/null 2>&1; then
      chown homebridge:homebridge "$tmpfile"
    fi
  fi
  if ! mv -f -- "$tmpfile" "$dest"; then
    rm -f -- "$tmpfile"
    pi_home_die "could not replace ${dest}"
  fi
  pi_home_log "restored homebridge config to ${dest}"
}

import_pihole() {
  local zip=$1
  if [[ ! -s $zip ]]; then
    pi_home_die "pihole teleporter archive in the backup is empty"
  fi
  if [[ $apply -eq 0 ]]; then
    pi_home_log "would import Pi-hole teleporter ($(bytes_of "$zip") bytes)"
    return 0
  fi
  if [[ ${EUID} -eq 0 ]]; then
    "$pihole_bin" --teleporter "$zip"
  else
    sudo -n "$pihole_bin" --teleporter "$zip"
  fi
  pi_home_log "imported Pi-hole teleporter"
}

restart_unit() {
  local unit=$1
  if [[ $apply -eq 0 ]]; then
    pi_home_log "would restart ${unit}"
    return 0
  fi
  if [[ ${EUID} -eq 0 ]]; then
    systemctl restart "$unit"
  else
    sudo -n systemctl restart "$unit"
  fi
  pi_home_log "restarted ${unit}"
}

if [[ $apply -eq 0 ]]; then
  pi_home_log "dry run: no files will be changed"
fi

if [[ $skip_homebridge -eq 0 ]]; then
  write_homebridge "${tmp}/homebridge/config.json" "$hb_config"
fi
if [[ $skip_pihole -eq 0 ]]; then
  import_pihole "${tmp}/pihole/teleporter.zip"
fi
if [[ $restart -eq 1 ]]; then
  if [[ $skip_homebridge -eq 0 ]]; then
    restart_unit homebridge
  fi
  if [[ $skip_pihole -eq 0 ]]; then
    restart_unit pihole-FTL
  fi
fi

if [[ $apply -eq 0 ]]; then
  pi_home_log "dry run complete"
else
  pi_home_log "restore complete"
fi

#!/usr/bin/env bash
# Shared bats fixtures. Loaded by the test files; not a standalone script.

write_exec() {
  local path=$1
  cat >"$path"
  chmod 755 "$path"
}

install_sudo_mock() {
  write_exec "$MOCK_BIN/sudo" <<'EOF'
#!/usr/bin/env bash
while [[ $# -gt 0 ]]; do
  case "$1" in
    -n | -E | -H) shift ;;
    *) break ;;
  esac
done
if [[ $# -eq 0 ]]; then
  exit 0
fi
exec "$@"
EOF
}

install_health_mocks() {
  install_sudo_mock
  write_exec "$MOCK_BIN/hostname" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "raspberrypi"
EOF
  write_exec "$MOCK_BIN/uptime" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "up 1 day, 2 hours"
EOF
  write_exec "$MOCK_BIN/vcgencmd" <<'EOF'
#!/usr/bin/env bash
case "${1:-}" in
  measure_temp)
    printf "temp=%s'C\n" "${MOCK_TEMP:-48.2}"
    ;;
  get_throttled)
    printf 'throttled=%s\n' "${MOCK_THROTTLED:-0x0}"
    ;;
  *)
    exit 1
    ;;
esac
EOF
  write_exec "$MOCK_BIN/df" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "Filesystem 1024-blocks Used Available Capacity Mounted"
printf '%s\n' "/dev/mmcblk0p2 100000 40000 60000 ${MOCK_DISK_PERCENT:-40}% /"
EOF
  write_exec "$MOCK_BIN/systemctl" <<'EOF'
#!/usr/bin/env bash
if [[ "${1:-}" != "is-active" ]]; then
  printf 'unexpected systemctl %s\n' "$*" >&2
  exit 1
fi
svc=$2
case "$svc" in
  tailscaled) state=${MOCK_TAILSCALE_STATE:-active} ;;
  *) state=active ;;
esac
printf '%s\n' "$state"
if [[ $state != active ]]; then
  exit 3
fi
EOF
  write_exec "$MOCK_BIN/apt-get" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"${APT_LOG}"
case "$*" in
  *-s*)
    printf '%s\n' "Inst curl [8]"
    printf '%s\n' "Inst jq [1]"
    exit 0
    ;;
esac
printf 'refusing real apt-get %s\n' "$*" >&2
exit 99
EOF
  write_exec "$MOCK_BIN/apt-mark" <<'EOF'
#!/usr/bin/env bash
if [[ "${1:-}" == "showhold" ]]; then
  printf '%s\n' "${MOCK_HOLDS-homebridge}"
  exit 0
fi
if [[ "${1:-}" == "unhold" ]]; then
  printf 'unhold\n' >>"${APT_LOG}"
  exit 99
fi
exit 0
EOF
  write_exec "$MOCK_BIN/dpkg-query" <<'EOF'
#!/usr/bin/env bash
if [[ "${MOCK_HOMEBRIDGE_INSTALLED:-yes}" == "yes" ]]; then
  printf '%s' "install ok installed"
  exit 0
fi
exit 1
EOF
}

install_update_mocks() {
  install_sudo_mock
  write_exec "$MOCK_BIN/dpkg-query" <<'EOF'
#!/usr/bin/env bash
printf '%s' "install ok installed"
EOF
  write_exec "$MOCK_BIN/apt-mark" <<'EOF'
#!/usr/bin/env bash
printf 'apt-mark %s\n' "$*" >>"${APT_LOG}"
if [[ "${1:-}" == "unhold" ]]; then
  printf 'unhold\n' >>"${APT_LOG}"
  exit 99
fi
if [[ "${1:-}" == "showhold" ]]; then
  if [[ -n ${MOCK_HOLDS+x} ]]; then
    printf '%s\n' "$MOCK_HOLDS"
  else
    printf '%s\n' "homebridge"
  fi
  exit 0
fi
exit 0
EOF
  write_exec "$MOCK_BIN/apt-get" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"${APT_LOG}"
if [[ "${1:-}" == "update" ]]; then
  exit 0
fi
sim=0
for arg in "$@"; do
  if [[ $arg == "-s" ]]; then
    sim=1
  fi
done
if [[ $sim -eq 1 ]]; then
  if [[ ${MOCK_UPGRADE_HOMEBRIDGE:-} == 1 ]]; then
    printf '%s\n' "Inst homebridge [2.0.23] (2.0.28 Example [arm64])"
  fi
  printf '%s\n' "Inst curl [8]"
  exit 0
fi
exit 0
EOF
}

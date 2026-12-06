#!/usr/bin/env bats

load helpers

setup() {
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  UPDATE="$REPO_ROOT/scripts/update.sh"
  BOOTSTRAP="$REPO_ROOT/scripts/bootstrap.sh"
  MOCK_BIN="$BATS_TEST_TMPDIR/bin"
  mkdir -p "$MOCK_BIN"
  export PATH="$MOCK_BIN:/usr/bin:/bin"
  export APT_LOG="$BATS_TEST_TMPDIR/apt.log"
  : >"$APT_LOG"
  install_update_mocks
}

@test "update and bootstrap help exits 0" {
  run "$UPDATE" --help
  [ "$status" -eq 0 ]
  [[ $output == *"apt-mark unhold"* ]]

  run "$BOOTSTRAP" --help
  [ "$status" -eq 0 ]
  [[ $output == *"--apply"* ]]
}

@test "update dry-run does not refresh lists or upgrade" {
  run "$UPDATE" --no-color
  [ "$status" -eq 0 ]
  [[ $output == *"dry run: no packages were changed"* ]]
  [[ $output == *"Held packages:"* ]]
  [[ $output == *"  homebridge"* ]]
  grep -q -- '-s upgrade' "$APT_LOG"
  ! grep -qx 'update' "$APT_LOG"
  ! grep -qx 'upgrade' "$APT_LOG"
  ! grep -qx 'upgrade -y' "$APT_LOG"
  ! grep -q 'unhold' "$APT_LOG"
}

@test "update --apply refuses to upgrade homebridge" {
  export MOCK_UPGRADE_HOMEBRIDGE=1
  run "$UPDATE" --no-color --apply --yes
  [ "$status" -eq 1 ]
  [[ $output == *"refusing to apply"* ]]
  grep -qx 'update' "$APT_LOG"
  grep -q -- '-s upgrade' "$APT_LOG"
  ! grep -qx 'upgrade -y' "$APT_LOG"
  ! grep -q 'unhold' "$APT_LOG"
}

@test "update --apply upgrades other packages when homebridge is held" {
  run "$UPDATE" --no-color --apply --yes
  [ "$status" -eq 0 ]
  grep -qx 'update' "$APT_LOG"
  grep -qx 'upgrade -y' "$APT_LOG"
  ! grep -q 'unhold' "$APT_LOG"
  [[ $output == *"upgrade finished"* ]]
}

@test "update --yes without --apply is a usage error" {
  run "$UPDATE" --yes
  [ "$status" -eq 2 ]
}

@test "bootstrap dry-run writes nothing" {
  root="$BATS_TEST_TMPDIR/root"
  run "$BOOTSTRAP" --no-color --dry-run \
    --prefix "$root/usr" \
    --unit-dir "$root/units" \
    --backup-dir "$root/backups"
  [ "$status" -eq 0 ]
  [[ $output == *"dry run complete"* ]]
  [ ! -d "$root" ]
}

@test "bootstrap --apply installs scripts and units, and can be re-run" {
  root="$BATS_TEST_TMPDIR/root"
  write_exec "$MOCK_BIN/systemctl" <<'EOF'
#!/usr/bin/env bash
printf 'systemctl should not run for a custom unit dir: %s\n' "$*" >&2
exit 99
EOF
  args=(
    --no-color --apply
    --prefix "$root/usr"
    --unit-dir "$root/units"
    --backup-dir "$root/backups"
  )
  run "$BOOTSTRAP" "${args[@]}"
  [ "$status" -eq 0 ]
  [ -x "$root/usr/sbin/pi-home-health-check" ]
  [ -f "$root/usr/lib/pi-home-server/lib/common.sh" ]
  [ "$(stat -c %a "$root/backups")" = "700" ]
  grep -F "ExecStart=$root/usr/sbin/pi-home-health-check" \
    "$root/units/pi-home-healthcheck.service"
  grep -F "$root/usr/sbin/pi-home-backup --prune --retention 14" \
    "$root/units/pi-home-backup.service"

  run "$BOOTSTRAP" "${args[@]}"
  [ "$status" -eq 0 ]

  run "$root/usr/sbin/pi-home-health-check" --version
  [ "$status" -eq 0 ]
  [ "$output" = "1.0.0" ]
}

@test "bootstrap rejects --enable-timers without --apply" {
  run "$BOOTSTRAP" --enable-timers
  [ "$status" -eq 2 ]
}

#!/usr/bin/env bats

load helpers

setup() {
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  BACKUP="$REPO_ROOT/scripts/backup.sh"
  RESTORE="$REPO_ROOT/scripts/restore.sh"
  export PATH="/usr/bin:/bin"
}

@test "backup and restore help exits 0" {
  run "$BACKUP" --help
  [ "$status" -eq 0 ]
  [[ $output == *"Usage:"* ]]
  [[ $output == *"--prune"* ]]

  run "$RESTORE" --help
  [ "$status" -eq 0 ]
  [[ $output == *"--apply"* ]]
}

@test "backup rejects unknown options and an empty selection" {
  run "$BACKUP" --nope
  [ "$status" -eq 2 ]

  run "$BACKUP" --skip-homebridge --skip-pihole
  [ "$status" -eq 2 ]
}

@test "backup dry-run creates nothing" {
  cfg="$BATS_TEST_TMPDIR/config.json"
  out="$BATS_TEST_TMPDIR/backups"
  printf '%s\n' '{"bridge":{"name":"Homebridge"}}' >"$cfg"
  run "$BACKUP" --no-color --dry-run --skip-pihole \
    --homebridge-config "$cfg" --output-dir "$out"
  [ "$status" -eq 0 ]
  [[ $output == *"dry run complete"* ]]
  [ ! -d "$out" ]
}

@test "backup writes a private archive and prunes only its own old files" {
  cfg="$BATS_TEST_TMPDIR/config.json"
  out="$BATS_TEST_TMPDIR/backups"
  printf '%s\n' '{"bridge":{"name":"Homebridge"}}' >"$cfg"
  mkdir -p "$out"
  old="$out/pi-home-server-20200101T000000Z.tar.gz"
  fresh="$out/pi-home-server-20990101T000000Z.tar.gz"
  other="$out/notes.tar.gz"
  printf 'old\n' >"$old"
  printf 'fresh\n' >"$fresh"
  printf 'notes\n' >"$other"
  touch -d "20 days ago" "$old" "$other"
  touch -d "1 hour ago" "$fresh"

  run "$BACKUP" --no-color --skip-pihole \
    --homebridge-config "$cfg" --output-dir "$out" \
    --prune --retention 14 --label "weekly"
  [ "$status" -eq 0 ]
  [ ! -e "$old" ]
  [ -f "$fresh" ]
  [ -f "$other" ]

  mapfile -t archives < <(find "$out" -maxdepth 1 -type f -name 'pi-home-server-*.tar.gz' | sort)
  [ "${#archives[@]}" -eq 2 ]
  new=""
  for archive in "${archives[@]}"; do
    if [[ $archive != "$fresh" ]]; then
      new=$archive
    fi
  done
  [ -n "$new" ]
  [ "$(stat -c %a "$new")" = "600" ]
  run tar -tzf "$new"
  [[ $output == *"manifest.txt"* ]]
  [[ $output == *"homebridge/config.json"* ]]
  [[ $output != *"pihole/"* ]]
  run tar -xOf "$new" manifest.txt
  [[ $output == *"label=weekly"* ]]
  [[ $output == *"homebridge_config=present"* ]]
  [[ $output == *"pihole_teleporter=skipped"* ]]
}

@test "backup creates the output directory with mode 700" {
  cfg="$BATS_TEST_TMPDIR/config.json"
  out="$BATS_TEST_TMPDIR/private-backups"
  printf '%s\n' '{"bridge":{"name":"Homebridge"}}' >"$cfg"
  run "$BACKUP" --no-color --skip-pihole \
    --homebridge-config "$cfg" --output-dir "$out"
  [ "$status" -eq 0 ]
  [ "$(stat -c %a "$out")" = "700" ]
}

@test "backup fails when the homebridge config is missing" {
  run "$BACKUP" --no-color --skip-pihole \
    --homebridge-config "$BATS_TEST_TMPDIR/missing.json" \
    --output-dir "$BATS_TEST_TMPDIR/backups"
  [ "$status" -eq 1 ]
  [[ $output == *"not found"* ]]
}

@test "backup prune dry-run does not delete" {
  cfg="$BATS_TEST_TMPDIR/config.json"
  out="$BATS_TEST_TMPDIR/backups"
  printf '%s\n' '{"bridge":{"name":"Homebridge"}}' >"$cfg"
  mkdir -p "$out"
  old="$out/pi-home-server-20200101T000000Z.tar.gz"
  printf 'old\n' >"$old"
  touch -d "30 days ago" "$old"
  run "$BACKUP" --no-color --dry-run --skip-pihole \
    --homebridge-config "$cfg" --output-dir "$out" \
    --prune --retention 14
  [ "$status" -eq 0 ]
  [ -f "$old" ]
  [[ $output == *"would delete ${old}"* ]]
}

@test "restore dry-run does not replace the live config" {
  cfg="$BATS_TEST_TMPDIR/config.json"
  out="$BATS_TEST_TMPDIR/backups"
  live="$BATS_TEST_TMPDIR/live/config.json"
  printf '%s\n' '{"bridge":{"name":"Homebridge"}}' >"$cfg"
  mkdir -p "$(dirname "$live")"
  printf '%s\n' '{"old":true}' >"$live"
  run "$BACKUP" --no-color --skip-pihole \
    --homebridge-config "$cfg" --output-dir "$out"
  [ "$status" -eq 0 ]
  archive=$(find "$out" -maxdepth 1 -type f -name 'pi-home-server-*.tar.gz' -print -quit)
  run "$RESTORE" "$archive" --no-color --skip-pihole --homebridge-config "$live"
  [ "$status" -eq 0 ]
  [[ $output == *"dry run complete"* ]]
  grep -q '"old":true' "$live"
  [ -z "$(find "$(dirname "$live")" -name 'config.json.bak.*' -print -quit)" ]
}

@test "restore --apply keeps a backup and the destination mode" {
  cfg="$BATS_TEST_TMPDIR/config.json"
  out="$BATS_TEST_TMPDIR/backups"
  live="$BATS_TEST_TMPDIR/live/config.json"
  printf '%s\n' '{"bridge":{"name":"Homebridge"}}' >"$cfg"
  mkdir -p "$(dirname "$live")"
  printf '%s\n' '{"old":true}' >"$live"
  chmod 640 "$live"
  run "$BACKUP" --no-color --skip-pihole \
    --homebridge-config "$cfg" --output-dir "$out"
  [ "$status" -eq 0 ]
  archive=$(find "$out" -maxdepth 1 -type f -name 'pi-home-server-*.tar.gz' -print -quit)
  run "$RESTORE" "$archive" --no-color --apply --skip-pihole --homebridge-config "$live"
  [ "$status" -eq 0 ]
  grep -q 'Homebridge' "$live"
  [ "$(stat -c %a "$live")" = "640" ]
  bak=$(find "$(dirname "$live")" -name 'config.json.bak.*' -print -quit)
  [ -n "$bak" ]
  grep -q '"old":true' "$bak"
  [ "$(stat -c %a "$bak")" = "600" ]
}

@test "restore rejects an archive member that escapes the tree" {
  work="$BATS_TEST_TMPDIR/evil-src"
  live="$BATS_TEST_TMPDIR/live/config.json"
  mkdir -p "$work" "$(dirname "$live")"
  printf 'format=1\n' >"$work/manifest.txt"
  printf '%s\n' '{"old":true}' >"$live"
  tar -C "$work" -czf "$BATS_TEST_TMPDIR/evil.tar.gz" \
    --transform 's|^manifest.txt$|../escaped.txt|' manifest.txt
  run "$RESTORE" "$BATS_TEST_TMPDIR/evil.tar.gz" --no-color --apply \
    --skip-pihole --homebridge-config "$live"
  [ "$status" -eq 1 ]
  [[ $output == *"refusing unsafe archive member"* ]]
  grep -q '"old":true' "$live"
}

@test "restore rejects an unexpected archive member" {
  work="$BATS_TEST_TMPDIR/weird-src"
  live="$BATS_TEST_TMPDIR/live/config.json"
  mkdir -p "$work" "$(dirname "$live")"
  printf 'format=1\n' >"$work/manifest.txt"
  printf 'nope\n' >"$work/extra.txt"
  printf '%s\n' '{"old":true}' >"$live"
  tar -C "$work" -czf "$BATS_TEST_TMPDIR/weird.tar.gz" manifest.txt extra.txt
  run "$RESTORE" "$BATS_TEST_TMPDIR/weird.tar.gz" --no-color --skip-pihole \
    --homebridge-config "$live"
  [ "$status" -eq 1 ]
  [[ $output == *"unexpected archive member"* ]]
  grep -q '"old":true' "$live"
}

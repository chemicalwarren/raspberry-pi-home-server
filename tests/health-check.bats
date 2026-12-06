#!/usr/bin/env bats

load helpers

setup() {
  REPO_ROOT="$(cd "$BATS_TEST_DIRNAME/.." && pwd)"
  SCRIPT="$REPO_ROOT/scripts/health-check.sh"
  MOCK_BIN="$BATS_TEST_TMPDIR/bin"
  mkdir -p "$MOCK_BIN"
  export PATH="$MOCK_BIN:/usr/bin:/bin"
  export APT_LOG="$BATS_TEST_TMPDIR/apt.log"
  : >"$APT_LOG"
  install_health_mocks
}

@test "health-check --help exits 0" {
  run "$SCRIPT" --help
  [ "$status" -eq 0 ]
  [[ $output == *"Usage:"* ]]
  [[ $output == *"Exit codes:"* ]]
}

@test "health-check --version prints the release" {
  run "$SCRIPT" --version
  [ "$status" -eq 0 ]
  [ "$output" = "1.0.0" ]
}

@test "health-check rejects an unknown option" {
  run "$SCRIPT" --not-a-flag
  [ "$status" -eq 2 ]
  [[ $output == *"unknown option"* ]]
}

@test "health-check rejects a warn threshold above the fail threshold" {
  run "$SCRIPT" --temp-warn 90 --temp-fail 80
  [ "$status" -eq 2 ]
}

@test "health-check json reports a healthy pi" {
  run "$SCRIPT" --json --no-color
  [ "$status" -eq 0 ]
  printf '%s\n' "$output" >"$BATS_TEST_TMPDIR/health.json"
  python3 - "$BATS_TEST_TMPDIR/health.json" <<'PY'
import json
import sys

data = json.load(open(sys.argv[1]))
assert data["ok"] is True
assert data["status"] == "ok"
assert data["hostname"] == "raspberrypi"
names = {item["name"]: item for item in data["checks"]}
assert names["service:pihole-FTL"]["status"] == "ok"
assert names["service:homebridge"]["status"] == "ok"
assert names["service:tailscaled"]["status"] == "ok"
assert names["homebridge-hold"]["detail"] == "homebridge is held"
assert names["apt"]["upgradable"] == 2
assert names["temperature"]["celsius"] == 48.2
assert "real apt-get" not in open(sys.argv[1]).read()
PY
}

@test "health-check fails when a watched service is inactive" {
  export MOCK_TAILSCALE_STATE=inactive
  run "$SCRIPT" --json --no-color
  [ "$status" -eq 1 ]
  printf '%s\n' "$output" >"$BATS_TEST_TMPDIR/health.json"
  python3 - "$BATS_TEST_TMPDIR/health.json" <<'PY'
import json
import sys

data = json.load(open(sys.argv[1]))
assert data["ok"] is False
assert data["status"] == "fail"
names = {item["name"]: item for item in data["checks"]}
assert names["service:tailscaled"]["state"] == "inactive"
PY
}

@test "health-check treats disk pressure as warn, then fail" {
  export MOCK_DISK_PERCENT=85
  run "$SCRIPT" --no-color
  [ "$status" -eq 0 ]
  [[ $output == *"result: WARN"* ]]

  run "$SCRIPT" --no-color --strict
  [ "$status" -eq 1 ]
  [[ $output == *"result: FAIL"* ]]

  export MOCK_DISK_PERCENT=95
  run "$SCRIPT" --no-color
  [ "$status" -eq 1 ]
  [[ $output == *"95% used"* ]]
}

@test "health-check fails on an active throttle and warns on history" {
  export MOCK_THROTTLED=0x4
  run "$SCRIPT" --no-color
  [ "$status" -eq 1 ]
  [[ $output == *"active throttle"* ]]

  export MOCK_THROTTLED=0x40000
  run "$SCRIPT" --no-color
  [ "$status" -eq 0 ]
  [[ $output == *"has occurred"* ]]
}

@test "health-check fails when homebridge is installed and not held" {
  export MOCK_HOLDS=""
  run "$SCRIPT" --no-color
  [ "$status" -eq 1 ]
  [[ $output == *"not held"* ]]

  run "$SCRIPT" --no-color --ignore-hold
  [ "$status" -eq 0 ]
}

@test "health-check fails when vcgencmd is missing" {
  rm -f "$MOCK_BIN/vcgencmd"
  run "$SCRIPT" --no-color
  [ "$status" -eq 1 ]
  [[ $output == *"vcgencmd not found"* ]]
}

@test "health-check json escapes the mount path" {
  run "$SCRIPT" --json --no-color --mount "/tmp/a b"
  [ "$status" -eq 0 ]
  printf '%s\n' "$output" >"$BATS_TEST_TMPDIR/health.json"
  python3 - "$BATS_TEST_TMPDIR/health.json" <<'PY'
import json
import sys

data = json.load(open(sys.argv[1]))
names = {item["name"]: item for item in data["checks"]}
assert names["disk"]["mount"] == "/tmp/a b"
PY
}

@test "the shared library is not an entry point" {
  run bash "$REPO_ROOT/scripts/lib/common.sh"
  [ "$status" -eq 2 ]
}

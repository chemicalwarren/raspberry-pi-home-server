#!/usr/bin/env bash
# On-box health check for a Raspberry Pi running Pi-hole, Homebridge, and Tailscale.
# Reports status and exits non-zero if a watched service is not active.
# Does not change the system: no installs, restarts, or upgrades.

set -u

fail=0

echo "=== uptime ==="
uptime
echo

echo "=== temperature ==="
if command -v vcgencmd >/dev/null 2>&1; then
  vcgencmd measure_temp
  echo "throttled=$(vcgencmd get_throttled)"
else
  echo "vcgencmd not found" >&2
  fail=1
fi
echo

echo "=== disk ==="
df -h /
echo

echo "=== services ==="
for svc in pihole-FTL homebridge tailscaled; do
  if state=$(systemctl is-active "$svc" 2>/dev/null); then
    echo "$svc: $state"
  else
    state="inactive"
    echo "$svc: $state"
  fi
  if [ "$state" != "active" ]; then
    fail=1
  fi
done
echo

echo "=== apt updates ==="
if command -v apt-get >/dev/null 2>&1; then
  # Simulation only. Prefer sudo -n so package lists can be read;
  # fall back to an unsudoded run, which still works if the lists are readable.
  if upgrade_out=$(sudo -n apt-get -s upgrade 2>/dev/null || apt-get -s upgrade 2>/dev/null); then
    count=$(printf '%s\n' "$upgrade_out" | grep -c '^Inst ' || true)
    echo "packages that can be upgraded: $count"
  else
    echo "could not simulate apt upgrade (need readable lists or sudo -n)" >&2
    fail=1
  fi
else
  echo "apt-get not found" >&2
  fail=1
fi

if [ "$fail" -ne 0 ]; then
  echo
  echo "health check: FAIL"
  exit 1
fi

echo
echo "health check: OK"
exit 0

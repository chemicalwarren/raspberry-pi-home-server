# Troubleshooting

Each section is a symptom, the check, and the change that fixes it. The
health check is the first command on almost all of them:

```bash
/usr/local/sbin/pi-home-health-check
```

Until bootstrap has installed it, that path is `scripts/health-check.sh`
in a checkout. Exit codes are in [operations](operations.md).

## DNS is not blocking

```bash
systemctl is-active pihole-FTL dnscrypt-proxy
dig +short example.com @192.168.1.2
```

Then look at the Pi-hole query log while a client loads a page.

- The query never appears. The client is not using the Pi. Check the
  router's advertised DNS server for IPv4 and IPv6, then renew the client's
  lease. A browser or phone using its own encrypted DNS never asks the Pi.
- The query appears and is forwarded. The name is not on a list you
  enabled, or gravity is stale. Run `pihole -g` and read which lists failed
  to download.
- `example.com` does not resolve. dnscrypt-proxy is down or the Quad9 server
  names in its config do not match the resolver list. `systemctl status
  dnscrypt-proxy` and the listen address `127.0.0.1:5053` are the two
  checks. Pi-hole's upstream should be `127.0.0.1#5053`.
- The Pi answers and other clients do not. The firewall is dropping UDP or
  TCP 53 on the LAN interface. See [security](security.md).

## Homebridge is up and Ring is dead

This is the December 2026 outage.

`systemctl is-active homebridge` was `active`. The accessories were still
listed in the Home app. Alarm changes and any scene that set the alarm did
nothing, because the plugin could not authenticate to Ring.

What had happened:

1. `apt` upgraded the `homebridge` package from 2.0.23 to 2.0.28.
2. Package 2.0.28 bundles Node.js v26.14.0 at `/opt/homebridge/bin/node`.
   Its manifest also moved Homebridge to 2.5.1 and Config UI X to 5.30.2.
3. homebridge-ring 14.3.0 declares `engines.node` as `^20 || ^22 || ^24`
   and warned that v26.14.0 does not satisfy it.
4. A new refresh token generated under Node 26 was only a host id. The
   plugin UI then failed with `EPIPE`.
5. The plugin could not talk to Ring. Homebridge itself kept answering
   HomeKit, which is why the accessories still looked present.

Confirm you are in this state:

```bash
/opt/homebridge/bin/node -v
apt-cache policy homebridge
apt-mark showhold
grep -A2 '"engines"' /var/lib/homebridge/node_modules/homebridge-ring/package.json
sudo hb-service logs
```

A Node version outside 20, 22, and 24, together with Ring authentication
errors in the log, is this bug. The fix is the rollback in
[update-rollback.md](update-rollback.md): install `homebridge=2.0.23`,
hold it, restart, and generate a new refresh token on Node v24.22.2.
After that token was saved, this stack connected 6 cameras and 17 Ring
devices, and alarm changes from the Home app worked again.

The updater plugin had been able to move Node on its own as well. Its
`autoUpdate*` settings stay false, and Config UI `nodeUpdatePolicy` stays
`"none"`, so the next surprise does not come from the UI. The apt hold is
what stops Debian from doing it.

## HomeKit cannot find the bridge

```bash
systemctl is-active homebridge avahi-daemon
sudo hb-service logs
```

The iPhone has to be on the same LAN as the Pi, on `192.168.1.0/24`, not
only on the tailnet. HAP is not opened on `tailscale0`.

- `avahi-daemon` inactive: install and start it. Discovery is mDNS.
- The firewall drops UDP 5353 or TCP 51826 and 51827 on the LAN interface.
  The child bridge uses its own port. Both ports are in the example config,
  51826 for the main bridge and 51827 for Ring.
- The bridge username and the child-bridge username are the same. They have
  to be two different `XX:XX:XX:XX:XX:XX` values.
- The UI is on port 8581 and answers, but the Home app still cannot add the
  accessory. That split means HTTP is fine and mDNS or HAP is not. Check
  avahi and those two TCP ports, not the UI password.

## Tailscale is connected and the UIs are not

```bash
systemctl is-active tailscaled
tailscale status
```

`tailscale status` shows the peer, and `http://192.168.1.2/admin` works on
the LAN, but the MagicDNS name does not.

- You are using the placeholder name from this repository. Use the name
  `tailscale status` prints for this machine.
- The firewall has no `tailscale0` rules, or nftables is running a ruleset
  from before Tailscale was installed. Reload after `tailscale0` exists.
- Pi-hole is bound to the LAN address only. In the Pi-hole UI the interface
  setting needs to answer on the address Tailscale is connecting to, or on
  all interfaces. The DNS port can stay limited to the LAN in the firewall
  while the web ports are allowed on `tailscale0`.

SSH has the same split. `tailscale status` being healthy does not open port
22 if nftables dropped it, and an open port 22 does not help if
`sshd_config` still wants a password you disabled.

## The health check is red

Run it without `--json` so the failing row is on the terminal.

| Row | Meaning |
| --- | --- |
| `service:*` fail | `systemctl is-active` did not print `active`. Start that unit and read `journalctl -u <name> -n 50`. |
| `temperature` fail | The SoC is at or above 85 C, or `vcgencmd get_throttled` has an active bit (undervoltage, capped, throttled, or soft temp limit). Check the power supply and the case airflow. |
| `temperature` warn | At or above 75 C, or a historical throttle bit. The default timer still exits 0. `--strict` turns the warning into a failure. |
| `disk` fail | The filesystem (default `/`) is at or above 90 percent. Backups, Homebridge instance backups, and the apt cache are the usual growth. |
| `apt` fail | The package lists could not be read. `sudo apt-get update` from a shell, then rerun. Pending upgrades do not fail this row. |
| `homebridge-hold` fail | The package is installed and `apt-mark showhold` does not list it. Hold it before the next upgrade. |
| `vcgencmd not found` | This script is on a machine that is not a Raspberry Pi, or `raspberrypi-utils` is not installed. |

`throttled=0x0` is healthy. A low nibble other than 0 means the condition
is happening now. Bits in `0xF0000` mean it happened since boot and has
cleared. The script fails on the first and warns on the second.

## The weekly timer failed

```bash
systemctl status pi-home-healthcheck.service
journalctl -u pi-home-healthcheck.service -n 80 --no-pager
```

The timer runs Sunday at 06:30 with up to 15 minutes of delay. `Persistent=`
runs a missed check after boot. The service fails when the script exits 1.
That is a hard check, not a warning, unless you added `--strict` yourself.

The backup timer is the same pattern at 05:00:

```bash
journalctl -u pi-home-backup.service -n 80 --no-pager
```

## Teleporter export fails

`pihole-FTL --teleporter` needs root and a readable FTL database. A broken
`/etc/pihole/pihole-FTL.db` shows up as a database error in the command
output. Move the file aside and let FTL create a new one. Query history in
the old file is then offline, which the Teleporter archive does not keep
anyway.

```bash
sudo systemctl stop pihole-FTL
sudo mv /etc/pihole/pihole-FTL.db /etc/pihole/pihole-FTL.db.aside
sudo systemctl start pihole-FTL
sudo pihole-FTL --teleporter
```

Keep the `.aside` file until the new database is logging queries. Deleting
it is optional and later.

## The microSD card is failing

`dmesg` and the journal show I/O or write errors on the card, or the
filesystem remounts read-only. A previous card in this role failed that way.
Stop writing to it. From another machine, copy the newest
`pi-home-server-*.tar.gz` off if you still can. Install onto a replacement
card from these guides, then restore with `scripts/restore.sh --apply`.
Gravity rebuilds from the list URLs on the next `pihole -g`. Query history
starts empty.

## Disk or temperature warnings every week

Raise the threshold if the baseline is genuinely higher, or fix the cause.
Defaults are 75 C warn, 85 C fail, 80 percent disk warn, 90 percent fail.
Changing them in the timer is an edit of `ExecStart` in the service unit,
then `systemctl daemon-reload`. The script's `--help` lists the flags.

# Install Homebridge

Homebridge bridges a Ring alarm and cameras into Apple Home. This stack uses
the official apt package, which bundles Node.js, runs as the `homebridge`
user, and installs a systemd unit named `homebridge`. It does not use Docker
and it does not use Home Assistant.

Read this page through the Node pin before you install homebridge-ring.
Package 2.0.28 bundled Node.js v26.14.0. homebridge-ring 14.3.0 accepts
`^20 || ^22 || ^24` and could not log in to Ring on v26. The working pin is
apt package 2.0.23, which bundles Node.js v24.22.2.

## Install the apt package

```bash
sudo apt-get update
sudo apt-get install -y curl gpg
curl -sSfL https://repo.homebridge.io/KEY.gpg | sudo gpg --dearmor | sudo tee /usr/share/keyrings/homebridge.gpg >/dev/null
echo "deb [signed-by=/usr/share/keyrings/homebridge.gpg] https://repo.homebridge.io stable main" | sudo tee /etc/apt/sources.list.d/homebridge.list >/dev/null
sudo apt-get update
sudo apt-get install -y homebridge
```

Those are the upstream steps from the
[Homebridge Debian install guide](https://github.com/homebridge/homebridge/wiki/Install-Homebridge-on-Debian-or-Ubuntu-Linux).
The package starts the service. Useful paths:

| Item | Location |
| --- | --- |
| Config | `/var/lib/homebridge/config.json` |
| Plugins | `/var/lib/homebridge/node_modules` |
| Bundled Node | `/opt/homebridge/bin/node` |
| Service | `homebridge.service` |
| Logs | `sudo hb-service logs` |
| Plugin install | `sudo hb-service add <name>` |
| Shell with that Node | `sudo hb-shell` |

`/opt/homebridge` is replaced when the apt package changes. `/var/lib/homebridge`
is kept. A downgrade restores the bundled Node and the bundled Homebridge
and Config UI, and leaves your plugins and config in place.

## Pin a Node release Ring accepts

Check the bundled runtime before you add homebridge-ring:

```bash
/opt/homebridge/bin/node -v
apt-cache policy homebridge
```

If the major version is 20, 22, or 24, continue. If it is 26 or newer, put
the known-good package in place before the Ring plugin is configured:

```bash
sudo apt-get install -y --allow-downgrades homebridge=2.0.23
sudo apt-mark hold homebridge
/opt/homebridge/bin/node -v
apt-mark showhold
```

`v24.22.2` is the Node version in the
[2.0.23 manifest](https://github.com/homebridge/homebridge-apt-pkg/releases/tag/v2.0.23).
That manifest also records Homebridge 2.5.0 and Config UI X 5.30.0. The
package that was rolled back, 2.0.28, records Node.js v26.14.0, Homebridge
2.5.1, and Config UI X 5.30.2.

If `homebridge=2.0.23` is no longer in the apt repository, download
`homebridge_v2.0.23_arm64.deb` from that release, install it with
`sudo apt-get install -y --allow-downgrades ./homebridge_v2.0.23_arm64.deb`,
and hold it the same way. Confirm `node -v` after the install. The hold is
what stops unattended-upgrades and a later `apt-get upgrade` from putting
Node 26 back.

`apt-mark showhold` should print `homebridge`. The health check fails when
the package is installed and that line is missing.

## Add the plugins

```bash
sudo hb-service add homebridge-ring
sudo hb-service add homebridge-dummy
sudo hb-service add @homebridge-plugins/homebridge-updater
```

Versions used on this stack: homebridge-ring 14.3.0, homebridge-dummy 2.1.6,
and homebridge-updater 3.1.15. `hb-service add` installs into
`/var/lib/homebridge/node_modules`, which is the only place this service
loads plugins from.

Confirm the Ring engine constraint:

```bash
grep -A2 '"engines"' /var/lib/homebridge/node_modules/homebridge-ring/package.json
```

The bundled `node -v` has to satisfy that constraint. Generate the Ring
refresh token only after it does. On Node 26 the plugin's token UI returned
a short value that was a host id and not a refresh token, and the UI hit
`EPIPE`. Homebridge itself stayed up, so the accessories still appeared in
the Home app and then failed when they tried to talk to Ring.

## Config

Open `http://192.168.1.2:8581` and create the UI account. That password stays
in your password manager.

The shape of the config is
[homebridge-config.example.json](../homebridge-config.example.json). Copy the
structure, not the placeholders. Every secret in the example is a
`REPLACE_WITH_*` string.

Settings that matter on this stack:

- Config UI listens on port 8581.
- `nodeUpdatePolicy` is `"none"`. The UI must not replace `/opt/homebridge`.
- Ring uses a child bridge so a Ring restart does not drop every accessory.
- Ring `debug` is false.
- `avoidSnapshotBatteryDrain` is true, so HomeKit snapshot polling is easier
  on battery cameras.
- `hideDoorbellSwitch` is true.
- The updater plugin may check for updates and send notices. It does not
  apply them: every `autoUpdate*` flag is false, `autoRestartAfterUpdates`
  is false, `allowDirectNpmUpdates` is false, and
  `autoUpdateSkipMajorVersions` is true.

The bridge username and the child-bridge username are two different values
of the form `XX:XX:XX:XX:XX:XX`. The PIN is the HomeKit setup code. Ring's
refresh token is pasted into the Ring platform block in the UI after Node
is on a supported major version.

Lock the file down:

```bash
sudo chown homebridge:homebridge /var/lib/homebridge/config.json
sudo chmod 600 /var/lib/homebridge/config.json
sudo hb-service restart
```

## mDNS

HomeKit finds the bridge through mDNS. The apt package expects avahi:

```bash
systemctl is-active avahi-daemon
```

If that is not `active`, install `avahi-daemon` and start it. The firewall
in the [security guide](security.md) allows UDP 5353 on the LAN interface
for this, plus TCP 51826 and 51827 for HAP.

## Verify

```bash
systemctl is-active homebridge
/opt/homebridge/bin/node -v
apt-mark showhold
sudo hb-service logs
```

In the Home app, add the bridge with the setup PIN. Ring should show the
cameras and the alarm. After the token was regenerated on Node 24, this
stack connected 6 cameras and 17 Ring devices. Alarm mode changes from the
Home app should reach Ring. A scene that sets the alarm is the check that
catches a token that looks installed but cannot authenticate.

Homebridge's own UI can keep daily instance backups for 7 days. Leave that
on. The tarball from `scripts/backup.sh` is the copy you can take off the
Pi, and it is the one [restore](operations.md) knows how to read.

## When a newer Node is actually safe

Remove the hold only after homebridge-ring's `engines.node` includes the
major version bundled with the apt package you are about to install. The
procedure, including how to roll back again, is
[update-rollback.md](update-rollback.md).

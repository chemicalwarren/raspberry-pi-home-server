# Update and rollback

Package upgrades on this Pi are routine except for one package. `homebridge`
bundles Node.js. homebridge-ring 14.3.0 accepts Node 20, 22, or 24. Apt
package 2.0.28 replaced that runtime with Node.js v26.14.0 on 2 December
2026, and Ring authentication broke while Homebridge kept running. The
package is held at 2.0.23 (Node.js v24.22.2) until the plugin's
`engines.node` covers the Node you are about to install.

`scripts/update.sh` exists so a normal upgrade cannot do that quietly. The
default is a dry run. `--apply` upgrades everything apt would upgrade,
skips held packages, and stops before changing anything if `homebridge`
itself would move.

## Before any apply

Take an archive first. Restore depends on it.

```bash
sudo ./scripts/backup.sh --prune --retention 14
./scripts/update.sh
```

Read the dry run. Held packages are listed. `homebridge` should be one of
them. The simulation then lists packages that would change. A line starting
with `Inst homebridge` means this run would upgrade it, which only happens
when the hold is missing.

Check the runtime and the plugin constraint:

```bash
/opt/homebridge/bin/node -v
apt-cache policy homebridge
apt-mark showhold
grep -A2 '"engines"' /var/lib/homebridge/node_modules/homebridge-ring/package.json
```

## Apply

When the dry run looks right and `homebridge` is held:

```bash
sudo ./scripts/update.sh --apply --yes
./scripts/health-check.sh
systemctl is-active pihole-FTL homebridge tailscaled
```

`--apply` refreshes the package lists and then simulates again. If that
second simulation includes `homebridge`, the script exits 1 and does not
install or remove packages. Lists may already have been refreshed. That is
the point where you put the hold back rather than the point where Node
changes.

`--yes` is required when stdin is not a terminal, so a timer or a pipe
cannot sit at an apt prompt. `--full-upgrade` is available and may remove
packages. The default action is `upgrade`, which does not. The script never
runs `apt-mark unhold` and never passes `--allow-downgrades`.

## Roll back Homebridge

Use this when Ring stops authenticating after a package change, or when
`node -v` under `/opt/homebridge` is outside 20, 22, and 24.

1. Archive the current config, if the Pi can still write:

   ```bash
   sudo ./scripts/backup.sh
   ```

2. Install the package that bundles Node v24.22.2 and hold it:

   ```bash
   sudo apt-get install -y --allow-downgrades homebridge=2.0.23
   sudo apt-mark hold homebridge
   /opt/homebridge/bin/node -v
   apt-mark showhold
   ```

   The version string has to be `v24.22.2`. If the apt repository no longer
   has 2.0.23, install `homebridge_v2.0.23_arm64.deb` from the
   [v2.0.23 release](https://github.com/homebridge/homebridge-apt-pkg/releases/tag/v2.0.23)
   and hold that.

3. Restart and confirm the service is active:

   ```bash
   sudo hb-service restart
   systemctl is-active homebridge
   ```

4. In the Homebridge UI on port 8581, generate a new Ring refresh token and
   save it. Do this only after `node -v` is a supported major. The token
   created under Node 26 was unusable.

5. Watch the log until Ring reports its devices, then change the alarm from
   the Home app and change it back:

   ```bash
   sudo hb-service logs
   ```

   On this stack the working token brought back 6 cameras and 17 devices.

The plugin directory is not replaced by the apt downgrade. homebridge-ring
14.3.0 stays installed. What comes back with 2.0.23 is Node v24.22.2,
Homebridge 2.5.0, and Config UI X 5.30.0. Package 2.0.28 had been Node
v26.14.0, Homebridge 2.5.1, and Config UI X 5.30.2.

## Keep the UI from undoing the pin

In the updater plugin, checks and notifications can stay on. Applying
updates cannot. The example config sets:

- `autoUpdateNode`, `autoUpdateNpm`, `autoUpdateHomebridge`,
  `autoUpdateHomebridgeUI`, and `autoUpdatePlugins` to false
- `autoUpdateSkipMajorVersions` to true
- `autoRestartAfterUpdates` and `allowDirectNpmUpdates` to false
- Config UI `nodeUpdatePolicy` to `"none"`

Ring debug logging stays off, and `avoidSnapshotBatteryDrain` stays on.
Those two are not part of the rollback. They were kept because they are the
right settings for battery cameras.

## When it is reasonable to remove the hold

Remove it when both of these are true:

- The `homebridge` apt package you would install bundles a Node major that
  appears in homebridge-ring's `engines.node`.
- You have a backup from the same day, and you can sit with the Home app
  long enough to test the alarm.

```bash
sudo ./scripts/backup.sh
sudo apt-mark unhold homebridge
sudo ./scripts/update.sh --allow-homebridge-upgrade --apply --yes
/opt/homebridge/bin/node -v
sudo hb-service restart
```

If Ring fails to authenticate, run the rollback above. Holding 2.0.23 again
is a complete recovery for this plugin version. If the new Node works,
decide whether to hold the package you just installed. A hold at a known
version is still the safer default. The cost is that you read `apt-cache
policy homebridge` yourself when you want the next one.

## OS packages other than Homebridge

Pi-hole, Tailscale, and Debian security updates are not covered by the hold.
Read the dry run anyway. Pi-hole v6 keeps configuration in `/etc/pihole`,
and a Teleporter archive from step 1 is the way back if an upgrade
misbehaves. Tailscale upgrades have not required a pin on this stack.

After any apply, the health check is the acceptance test: services active,
the hold still present, temperature and disk in range.

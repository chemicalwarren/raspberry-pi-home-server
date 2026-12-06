# Operations

The scripts in `scripts/` are what you run on the Pi. They share
`scripts/lib/common.sh`. Bootstrap copies them to
`/usr/local/lib/pi-home-server` and links the four commands into
`/usr/local/sbin`. Until you do that, call the files in the checkout.

Every script accepts `--help` and `--version`. A usage error exits 2. A
failed command exits 1. `--help` exits 0.

| Script | Default | What changes the system |
| --- | --- | --- |
| `health-check.sh` | Print a report | Nothing. The script is read-only. |
| `backup.sh` | Write a new tarball | `--prune` deletes old tarballs this script created. |
| `restore.sh` | Validate and print a plan | `--apply` replaces the config and imports Pi-hole. |
| `update.sh` | Simulate `apt-get upgrade` | `--apply` upgrades packages. Holds are kept. |
| `bootstrap.sh` | Print the install plan | `--apply` copies files and creates the backup directory. |

Color follows the terminal. `NO_COLOR` or `--no-color` turns it off.
`--color` forces it.

## Health check

```bash
./scripts/health-check.sh
./scripts/health-check.sh --json
./scripts/health-check.sh --strict
```

The text report has one row for uptime, temperature, disk, each service,
pending apt upgrades, and the `homebridge` hold. `--json` prints a single
object on stdout and leaves the human report off, so a pipe to `jq` works.
`--quiet` prints warnings, failures, and the summary line.

Default services are `pihole-FTL`, `homebridge`, and `tailscaled`. Repeat
`--service` to replace that list. `--skip-temp` and `--skip-apt` skip those
probes. `--ignore-hold` turns the hold check into an `ok` row, which you
want only on a machine that intentionally tracks newer Homebridge builds.

Thresholds default to 75 C warning, 85 C failure, 80 percent disk warning,
and 90 percent disk failure. The mount defaults to `/`. A warning exits 0.
`--strict` makes warnings exit 1. These are failures even without
`--strict`:

- A watched service is not `active`.
- `vcgencmd`, `df`, or the apt simulation could not be run.
- Temperature or disk use is at the fail threshold.
- `vcgencmd get_throttled` has an active undervoltage or throttle bit.
- `homebridge` is installed and is not held.

Pending apt upgrades are counted and do not fail the run. Historical
throttle bits (the high half of the flag, `0xF0000`) are a warning.

The JSON object has `ok`, `status` (`ok`, `warn`, or `fail`), `strict`,
`timestamp`, `hostname`, and `checks`. A check has `name`, `status`, and
`detail`. Temperature rows add `celsius` and `throttled`. Disk rows add
`used_percent` and `mount`. Service rows add `state`. The apt row adds
`upgradable`.

Exit 0 when `ok` is true. With `--strict`, a warning sets `ok` to false and
exits 1. The per-check `status` stays `warn` so you can see which row was
promoted.

## Backup

```bash
sudo ./scripts/backup.sh
sudo ./scripts/backup.sh --dry-run
sudo ./scripts/backup.sh --prune --retention 14
```

The default directory is `/var/backups/pi-home-server`. The file name is
`pi-home-server-YYYYmmddTHHMMSSZ.tar.gz`, mode `600`. Contents:

```text
manifest.txt
homebridge/config.json
pihole/teleporter.zip
```

`manifest.txt` records the UTC time, the hostname, the script version, and
whether each half was included. `--label` adds one single-line note.
`--skip-homebridge` and `--skip-pihole` drop that half. Passing both is a
usage error. The Homebridge path defaults to
`/var/lib/homebridge/config.json`.

Pi-hole export is `pihole-FTL --teleporter`, run in a temporary directory.
FTL prints the zip name. The script requires root, or `sudo -n`, for that
command. `--dry-run` does not call it.

`--prune` deletes regular files in the output directory whose names match
`pi-home-server-YYYYmmddTHHMMSSZ.tar.gz` and whose mtime is older than
`--retention` days. The default retention is 14, and it is used only with
`--prune`. Symlinks are not followed. A file named `notes.tar.gz` is not
deleted. `--retention` has to be 1 or more, so a typo cannot wipe the
directory. `--dry-run --prune` prints `would delete` and removes nothing.

The directory is created mode `700` when the script creates it. If you
point `--output-dir` at a directory that already exists and is readable by
other users, the script warns and still writes. Archives contain the Ring
token and the Pi-hole password hash. Copy them off the Pi over SSH or
Tailscale, and keep the copy private. They are gitignored so a checkout
does not pick them up by accident.

## Restore

```bash
./scripts/restore.sh /var/backups/pi-home-server/pi-home-server-20261206T050000Z.tar.gz
sudo ./scripts/restore.sh /var/backups/pi-home-server/pi-home-server-20261206T050000Z.tar.gz --apply
```

Without `--apply` the script checks the archive and prints the plan. It
rejects member names that are absolute, contain `..`, or are not one of
`manifest.txt`, `homebridge/config.json`, and `pihole/teleporter.zip`
(directory entries for those two folders are allowed). It then extracts
into a temporary directory. GNU tar's default is to strip a leading slash.
The member check is what rejects a crafted archive.

`--apply` does two things:

- Replaces the Homebridge config. An existing file is copied to
  `config.json.bak.YYYYmmddTHHMMSSZ`, mode `600`, unless `--no-pre-backup`
  is set. The new file keeps the destination owner and mode. A file that
  did not exist is created mode `600` and, as root, owned by `homebridge`
  when that user exists. The archived config has to be non-empty and look
  like JSON.
- Imports Pi-hole by running `pihole-FTL --teleporter` on the zip inside
  the archive. That changes the live Pi-hole configuration. It needs root
  or `sudo -n`.

`--restart` restarts `homebridge` and `pihole-FTL` after a successful
`--apply`, skipping a service you also skipped with `--skip-homebridge` or
`--skip-pihole`. The Pi-hole import may reload FTL on its own. The flag is
there when you want the systemd units restarted explicitly.

Run `pihole -g` after a Pi-hole import so gravity is rebuilt from the list
URLs in the restored configuration.

## Update

```bash
./scripts/update.sh
sudo ./scripts/update.sh --apply --yes
```

The dry run lists holds and the packages `apt-get -s upgrade` would
install. It does not refresh lists unless you pass `--refresh` or
`--apply`. `--apply` updates the lists, simulates, and then upgrades.

If the simulation contains an `Inst homebridge` line, `--apply` exits 1
before installing. `--allow-homebridge-upgrade` is the override, and it
belongs in the rollback document's "remove the hold" procedure, not in a
weekly habit. `--full-upgrade` switches both the simulation and the apply
to `full-upgrade`, which may remove packages. Holds are still honored.

The script does not clear holds. An unheld `homebridge` package produces a
warning even when it is already the newest version, because the next
publish would then be eligible.

## Bootstrap

```bash
sudo ./scripts/bootstrap.sh
sudo ./scripts/bootstrap.sh --apply
sudo ./scripts/bootstrap.sh --apply --enable-timers
```

The dry run prints every file. `--apply` installs:

| Source | Installed path |
| --- | --- |
| `scripts/lib/common.sh` | `/usr/local/lib/pi-home-server/lib/common.sh` |
| `scripts/health-check.sh` | `/usr/local/lib/pi-home-server/health-check.sh` |
| `scripts/backup.sh` | `/usr/local/lib/pi-home-server/backup.sh` |
| `scripts/restore.sh` | `/usr/local/lib/pi-home-server/restore.sh` |
| `scripts/update.sh` | `/usr/local/lib/pi-home-server/update.sh` |
| symlinks | `/usr/local/sbin/pi-home-health-check` and the backup, restore, and update names |
| `systemd/*.timer` and `*.service` | `/etc/systemd/system/` |

Running it again replaces those files with the copies from the checkout.
`--prefix`, `--bindir`, `--libdir`, `--unit-dir`, and `--backup-dir`
override the locations. Paths have to be absolute. `systemctl daemon-reload`
runs only when `--unit-dir` is `/etc/systemd/system`, `/lib/systemd/system`,
or `/usr/lib/systemd/system`. `--enable-timers` also requires `--apply`, and
it enables `pi-home-healthcheck.timer` and `pi-home-backup.timer`.

Bootstrap does not install Pi-hole, Homebridge, Tailscale, or the firewall.
Those are the guides under `docs/`.

The backup directory is created mode `700` when it is missing. An existing
directory with a different mode produces a warning.

## Timers

The example units are in `systemd/`.

| Unit | Schedule | Command |
| --- | --- | --- |
| `pi-home-backup.timer` | Sunday 05:00, plus up to 15 minutes | `pi-home-backup --prune --retention 14` |
| `pi-home-healthcheck.timer` | Sunday 06:30, plus up to 15 minutes | `pi-home-health-check` |

Both timers are `Persistent=`, so a Pi that was off at that hour runs the
job after boot. The backup runs first so the health check is looking at a
machine that already has this week's archive.

The health-check unit does not pass `--strict`. A temperature or disk
warning is in the journal and the service stays successful. A service that
is down, a real thermal or disk failure, an active throttle bit, or a
missing `homebridge` hold fails the service. Add `--strict` to `ExecStart`
when you want warnings to fail it too, then `sudo systemctl daemon-reload`.

```bash
systemctl list-timers pi-home-backup.timer pi-home-healthcheck.timer
sudo systemctl start pi-home-healthcheck.service
journalctl -u pi-home-healthcheck.service -n 40 --no-pager
```

The units run as root. They need to read `vcgencmd`, apt holds, the
Homebridge config, and the Pi-hole database. `ProtectHome=`, `PrivateTmp=`,
and the kernel-hardening settings are on. `ProtectSystem=strict` is not:
the backup has to create files under `/var`, and the health check has to
read the apt lists and the VideoCore device.

## Version

`./scripts/health-check.sh --version` prints the release in
[CHANGELOG.md](../CHANGELOG.md). The four commands and the library share
that version.

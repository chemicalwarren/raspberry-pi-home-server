# Security policy

## Reporting a vulnerability

Report a vulnerability in this repository through
[GitHub private security advisories](https://github.com/chemicalwarren/raspberry-pi-home-server/security/advisories/new).
That feature is available on this public repository at no cost.

Do not open a public issue for a security report, and do not send a live
Homebridge config, a Pi-hole Teleporter archive, or a Ring token as proof.
Describe the script, the flag, and the effect. A maintainer can reproduce
it from the placeholders in this tree.

There is no security email address for this project.

## What is in scope

- The shell scripts under `scripts/`.
- The example systemd units.
- The example Homebridge config, which must keep using `REPLACE_WITH_*`
  placeholders.
- Documentation that would cause a reader to weaken the firewall, drop the
  `homebridge` apt hold, or publish a secret.

This repository does not run the home server. A vulnerability in Pi-hole,
Homebridge, homebridge-ring, Debian, or Tailscale belongs to that project.

## Secrets the scripts handle

`scripts/backup.sh` writes an archive that contains the Homebridge config
and a Pi-hole Teleporter zip. Those files include the Ring refresh token,
the HomeKit PIN, and the Pi-hole web password hash. The script creates the
archive mode `600` and the backup directory mode `700`.

Do not commit those archives. `.gitignore` ignores `*.tar.gz` and `*.zip`
for that reason. Do not paste them into issues, pull requests, or chat.

## Supported versions

Security fixes land on the `main` branch. There are no maintained release
branches.

## Hardening the Pi itself

The threat model for the machine is documented in
[docs/security.md](docs/security.md): SSH keys, unattended upgrades, an
inbound-drop firewall, file permissions, and the apt hold that keeps
Homebridge on a Node release homebridge-ring accepts.

# Raspberry Pi Home Server

[![CI](https://github.com/chemicalwarren/raspberry-pi-home-server/actions/workflows/ci.yml/badge.svg)](https://github.com/chemicalwarren/raspberry-pi-home-server/actions/workflows/ci.yml)
[![License: MIT](https://img.shields.io/badge/license-MIT-blue.svg)](LICENSE)

A Raspberry Pi 5 on Debian 13 that does two jobs for a home network, plus
the scripts and runbooks that keep it that way.

Pi-hole blocks ads and trackers at DNS. Homebridge brings a Ring alarm and
cameras into Apple Home. Tailscale is how you reach the admin UIs and SSH
when you are away. A weekly health check and a weekly backup run from
systemd. Nothing here needs a paid service, an API key, or a secret stored
in the repository.

```mermaid
flowchart LR
  clients[LAN devices] --> router[Mesh router]
  router -->|DNS| pihole[Pi-hole]
  pihole --> proxy[dnscrypt-proxy]
  proxy -->|DoH| quad9[Quad9]
  home[Apple Home] -->|HAP and mDNS| hb[Homebridge]
  hb --> ring[Ring]
  remote[Remote admin] -->|Tailscale| pi[The Pi]
```

DNS and HomeKit stay on the LAN. Tailscale is only the remote admin path.
The longer version, with failure domains and the version table, is
[docs/architecture.md](docs/architecture.md).

## Features

- Pi-hole v6 with dnscrypt-proxy sending upstream queries to Quad9 over
  DNS-over-HTTPS. The router's DHCP server stays in charge and forwards DNS
  to the Pi.
- Homebridge from the official apt package, with homebridge-ring on a child
  bridge, not in Docker and not inside Home Assistant.
- An apt hold on `homebridge` so a package update cannot swap the bundled
  Node out from under homebridge-ring. That happened: package 2.0.28 shipped
  Node.js v26.14.0, Ring authentication broke, and the package was rolled
  back to 2.0.23 (Node.js v24.22.2) and held.
- Tailscale for SSH and the admin UIs, with a firewall that keeps HomeKit
  on the LAN.
- A read-only health check with text and JSON output, a backup and restore
  pair, and an update script that refuses to upgrade `homebridge` unless you
  ask for that by name.
- Shellcheck, shfmt, markdownlint, JSON validation, and bats tests on every
  push, using GitHub-hosted runners.

## Quick start

On a workstation:

```bash
git clone https://github.com/chemicalwarren/raspberry-pi-home-server.git
cd raspberry-pi-home-server
make test
```

On the Pi, after the install guides:

```bash
sudo ./scripts/health-check.sh
sudo ./scripts/backup.sh --dry-run
sudo ./scripts/update.sh
sudo ./scripts/bootstrap.sh --apply --enable-timers
```

The health check only reports. Backup writes an archive and deletes old
ones only with `--prune`. Update and bootstrap change the system only with
`--apply`. Restore changes the system only with `--apply`.

Install order:

1. [Pi-hole and Quad9](docs/install-pihole.md)
2. [Homebridge, Ring, and the Node pin](docs/install-homebridge.md)
3. [Tailscale](docs/install-tailscale.md)
4. [SSH, unattended upgrades, and the firewall](docs/security.md)
5. [Timers, backup, and restore](docs/operations.md)

## This stack

| Piece | What is pinned or recorded |
| --- | --- |
| OS | Raspberry Pi OS Lite, 64-bit, Debian 13, 32 GB card |
| Pi-hole | Core v6.6, Web v6.6.1, FTL v6.9, early December 2026 |
| Upstream DNS | dnscrypt-proxy to Quad9 over DoH |
| Homebridge apt | `2.0.23` held, Node.js v24.22.2, Homebridge 2.5.0, Config UI X 5.30.0 |
| Plugins | homebridge-ring 14.3.0, homebridge-dummy 2.1.6, homebridge-updater 3.1.15 |
| Rolled back | apt `2.0.28`, Node.js v26.14.0, Homebridge 2.5.1, Config UI X 5.30.2 |

The example addresses are `192.168.1.2` for the Pi and `192.168.1.1` for
the router. The example tailnet host is
`raspberrypi.example-tailnet.ts.net`. The sanitized Homebridge layout is
[homebridge-config.example.json](homebridge-config.example.json). Every
secret in it is a `REPLACE_WITH_*` placeholder.

Blocklists, the child-bridge layout, and the updater settings that must
stay off are in the install and rollback guides. The lesson, short version:
a package that bundles Node can break a plugin that was not upgraded. Pin
the runtime the plugin declares, and do not let an updater jump major Node
versions on its own.

## Repository layout

```text
.
├── docs/                  architecture, install, security, operations
├── scripts/               health check, backup, restore, update, bootstrap
├── systemd/               weekly health-check and backup units
├── tests/                 bats tests and command mocks
├── homebridge-config.example.json
├── Makefile               lint and test targets
└── .github/workflows/     shellcheck, shfmt, JSON, markdownlint, bats
```

## Documentation

| Page | Use it when |
| --- | --- |
| [Architecture](docs/architecture.md) | You want the data flow and the version table |
| [Install Pi-hole](docs/install-pihole.md) | You are building the DNS path |
| [Install Homebridge](docs/install-homebridge.md) | You are building the Ring bridge |
| [Install Tailscale](docs/install-tailscale.md) | You want remote admin |
| [Security](docs/security.md) | You are locking down SSH, upgrades, and inbound traffic |
| [Operations](docs/operations.md) | You are running the scripts and the timers |
| [Update and rollback](docs/update-rollback.md) | You are about to run apt, or Ring just broke |
| [Troubleshooting](docs/troubleshooting.md) | A service is up and the feature is not |

## Contributing

[CONTRIBUTING.md](CONTRIBUTING.md) covers the lint and test commands and the
privacy rules. [SECURITY.md](SECURITY.md) is the vulnerability report path.
The code of conduct is [CODE_OF_CONDUCT.md](CODE_OF_CONDUCT.md).

## License

[MIT](LICENSE). Copyright (c) 2026 the repository author.

# Documentation

These pages describe one Raspberry Pi 5 home server and the scripts in this
repository. Read them in order the first time. After that, use
[operations](operations.md) and [troubleshooting](troubleshooting.md) as the
day-to-day references.

| Guide | What it covers |
| --- | --- |
| [Architecture](architecture.md) | How DNS, HomeKit, and remote access fit together |
| [Install Pi-hole](install-pihole.md) | Pi-hole v6, dnscrypt-proxy, and Quad9 |
| [Install Homebridge](install-homebridge.md) | The apt package, Ring, and the Node pin |
| [Install Tailscale](install-tailscale.md) | Remote access to the admin UIs and SSH |
| [Security](security.md) | SSH keys, upgrades, firewall, permissions |
| [Operations](operations.md) | Health check, backup, restore, timers |
| [Update and rollback](update-rollback.md) | How to upgrade without repeating the Node 26 outage |
| [Troubleshooting](troubleshooting.md) | Symptoms, checks, and the Ring rollback |

Example addresses used everywhere:

| Role | Value |
| --- | --- |
| LAN | `192.168.1.0/24` |
| Router | `192.168.1.1` |
| Raspberry Pi | `192.168.1.2` |
| Hostname | `raspberrypi` |
| Tailscale name | `raspberrypi.example-tailnet.ts.net` |
| Login | `pi` |

Substitute your own interface name, IPv6 address, and tailnet name. Do not
publish the real ones back into this repository.

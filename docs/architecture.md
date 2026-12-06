# Architecture

The Pi is a DNS filter and a HomeKit bridge. Tailscale is a third path, used
only when an administrator is away from home. The three paths do not depend
on each other: DNS keeps working if Homebridge is down, HomeKit keeps working
if Tailscale is down, and Tailscale is not required for either job.

```mermaid
flowchart TB
  subgraph lan [Home LAN 192.168.1.0/24]
    clients[Phones, laptops, and other devices]
    router[Mesh router 192.168.1.1]
  end

  subgraph pi [Raspberry Pi 5 at 192.168.1.2]
    pihole[Pi-hole and pihole-FTL]
    proxy[dnscrypt-proxy on 127.0.0.1:5053]
    hb[Homebridge and homebridge-ring]
    ts[tailscaled]
    jobs[Weekly health check and backup]
  end

  clients --> router
  router -->|Forwards DNS| pihole
  pihole -->|Cache miss| proxy
  proxy -->|DNS-over-HTTPS| quad9[Quad9]
  apple[Apple Home on the LAN] -->|HAP and mDNS| hb
  hb -->|Ring API| ring[Ring]
  remote[Remote browser or SSH] -->|Tailscale| ts
  ts --> pihole
  ts --> hb
  jobs --> pihole
  jobs --> hb
  jobs --> ts
```

## DNS path

Clients use the mesh router as their DNS server. The router forwards those
queries to Pi-hole on `192.168.1.2`. Pi-hole answers from cache or from a
blocklist, and sends the rest to dnscrypt-proxy on `127.0.0.1:5053`.
dnscrypt-proxy asks Quad9 over DNS-over-HTTPS.

Pi-hole's DHCP server is off. The router keeps handing out addresses, with a
reservation so the Pi stays at `192.168.1.2`. Pi-hole listens on IPv4 and
IPv6, with blocking enabled. A client that receives a different DNS server
over IPv6, or that uses its own DNS-over-HTTPS resolver, bypasses the filter.

After the router started forwarding to the Pi, a public ad-block test moved
to about 96 percent blocked. In a later window of about 21 hours, about 21
percent of queries were blocked. Those figures are observations from this
stack in early December 2026, not a target the install has to hit.

Blocklists enabled on this stack:

- StevenBlack
- HaGeZi TIF medium
- HaGeZi Pro++
- OISD Big
- AdGuard DNS
- 1Hosts Lite
- HaGeZi native lists for Samsung, LG, Roku, Amazon, and Windows/Office

Links to the upstream projects are in the [Pi-hole guide](install-pihole.md).

## HomeKit path

Homebridge runs from the official apt package (`hb-service`, systemd unit
`homebridge`). It is not a Docker container and it is not Home Assistant.
mDNS is advertised by avahi, which is how the Apple Home app finds the bridge
on the LAN.

homebridge-ring runs on a child bridge. A Ring restart then takes down that
child bridge instead of the whole Homebridge HAP server. The Home app reaches
Homebridge on the local network. An Apple TV or HomePod, if you have one,
is what extends HomeKit off the LAN. Tailscale is not part of that path.

The apt package bundles its own Node.js under `/opt/homebridge`. That runtime
is not the system `node`. In December 2026, apt package `homebridge` 2.0.28
shipped Node.js v26.14.0. homebridge-ring 14.3.0 accepts Node `^20 || ^22 || ^24`
and could not authenticate to Ring on v26. The package was rolled back to
2.0.23, which bundles Node.js v24.22.2, and held. The
[update runbook](update-rollback.md) is the procedure. The version table
below is the state after that rollback.

Homebridge's own scheduler keeps instance backups for 7 days. The backup
script in this repository is a separate archive you can copy off the Pi.

## Remote access path

Tailscale reaches the Pi when you are off the LAN. It is how you open the
Pi-hole admin UI, the Homebridge UI on port 8581, and SSH. It does not carry
DNS for the house and it does not carry HomeKit.

The example MagicDNS name is `raspberrypi.example-tailnet.ts.net`. Use your
own tailnet name on the Pi and keep it out of this repository.

## What runs where

| Piece | Unit or path | Role on this stack |
| --- | --- | --- |
| Pi-hole FTL | `pihole-FTL.service` | DNS, blocking, admin UI |
| dnscrypt-proxy | `dnscrypt-proxy.service` | Quad9 over DoH on port 5053 |
| Homebridge | `homebridge.service` | HomeKit bridge, UI on port 8581 |
| avahi | `avahi-daemon.service` | mDNS for HomeKit discovery |
| Tailscale | `tailscaled.service` | Remote admin and SSH |
| Health check | `pi-home-healthcheck.timer` | Weekly read-only report |
| Backup | `pi-home-backup.timer` | Weekly archive, 14 day retention |
| OS updates | `unattended-upgrades` | Debian security updates |

Versions recorded for this stack:

| Component | Version | Where it comes from |
| --- | --- | --- |
| OS | Raspberry Pi OS Lite, 64-bit, Debian 13 Trixie | The Pi image |
| Pi-hole Core | v6.6 | Pi-hole installer, early December 2026 |
| Pi-hole Web | v6.6.1 | Pi-hole installer |
| Pi-hole FTL | v6.9 | Pi-hole installer |
| homebridge apt package | 2.0.23, held | [homebridge-apt-pkg v2.0.23](https://github.com/homebridge/homebridge-apt-pkg/releases/tag/v2.0.23) |
| Node.js bundled with that package | v24.22.2 | `/opt/homebridge/bin/node` |
| Homebridge | 2.5.0 | The 2.0.23 package manifest |
| homebridge-config-ui-x | 5.30.0 | The 2.0.23 package manifest |
| homebridge-ring | 14.3.0 | `hb-service add`, child bridge |
| homebridge-dummy | 2.1.6 | `hb-service add` |
| homebridge-updater | 3.1.15 | `@homebridge-plugins/homebridge-updater` |

Package 2.0.28, which was rolled back, bundles Node.js v26.14.0, Homebridge
2.5.1, and Config UI X 5.30.2. The 32-bit build of that package ships a
different Node. This server is 64-bit.

Plugins live in `/var/lib/homebridge/node_modules`. The apt package owns
`/opt/homebridge` and does not wipe the plugin directory on upgrade or
downgrade. That split is why rolling the apt package back restored a working
Node without reinstalling homebridge-ring.

## Failure domains

| If this stops | DNS ad blocking | HomeKit and Ring | Remote admin |
| --- | --- | --- | --- |
| `pihole-FTL` | Stops | Unaffected | UI is down, SSH can still work |
| `dnscrypt-proxy` | Upstream resolution fails | Unaffected | Unaffected |
| `homebridge` | Unaffected | Stops | Unaffected |
| `tailscaled` | Unaffected | Unaffected | Stops until you are on the LAN |
| The microSD card | Everything stops | Everything stops | Everything stops |

A card that starts logging write or I/O errors gets replaced. A 32 GB card
is large enough for this stack. Restore from the backup tarball onto the new
card after a fresh install. Query history is not in the Teleporter archive,
so a new card starts with an empty query log and rebuilds gravity from the
list URLs.

## Trust boundaries

- The LAN may query DNS and reach the admin UIs. The public internet may not.
  The router does not port-forward 22, 53, 80, 443, 8581, or the HAP ports.
- Tailscale is the remote admin path. HomeKit accessory traffic stays on the
  LAN.
- `/var/lib/homebridge/config.json` and the backup tarballs contain the Ring
  refresh token and the HomeKit PIN. They are root-readable secrets, not
  config samples.
- The example in [homebridge-config.example.json](../homebridge-config.example.json)
  is the shape of that file with every secret replaced.

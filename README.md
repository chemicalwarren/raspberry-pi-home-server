# Raspberry Pi Home Server

This is the always-on Raspberry Pi 5 that handles two jobs on my home network: blocking ads and trackers at DNS, and bringing a Ring alarm and cameras into Apple HomeKit. I reach the box remotely with Tailscale, and a weekly health check tells me whether the important services are still up.

The machine runs Raspberry Pi OS Lite (64-bit, Debian 13 Trixie) from a 32 GB microSD card. The previous card developed write errors, so this is a replacement install.

## What's running

- **Pi-hole** — network-wide DNS ad and tracker blocking. As of early December 2026: Core v6.6, Web v6.6.1, FTL v6.9. Upstream DNS is dnscrypt-proxy to Quad9 over DNS-over-HTTPS. Pi-hole's own DHCP server is off; the home mesh router forwards DNS to the Pi. It listens on IPv4 and IPv6, with blocking enabled.
- **Homebridge** — official Linux apt package (`hb-service`, systemd unit `homebridge`), not Docker and not Home Assistant. Homebridge 2.5.1 with homebridge-config-ui-x 5.30.2. Plugins: homebridge-ring 14.3.0 on a child bridge, homebridge-dummy 2.1.6, and @homebridge-plugins/homebridge-updater 3.1.15. mDNS is advertised with avahi. The config UI uses the default port 8581. Scheduled instance backups run daily and are kept for 7 days.
- **Tailscale** — remote access to the admin UIs and SSH when I am not on the home network.
- **unattended-upgrades** — automatic Debian package updates for the OS.

Enabled Pi-hole blocklists: StevenBlack, HaGeZi TIF medium, HaGeZi Pro++, OISD big, AdGuard DNS, 1Hosts Lite, and HaGeZi native lists for Samsung, LG, Roku, Amazon, and Windows/Office.

After the router started using the Pi for DNS, a public ad-block test went from very little blocked to about 96%. In a later window of about 21 hours, roughly 21% of queries were blocked.

## How it fits together

Phones, laptops, and other devices on the LAN use the router as their DNS server. The router forwards those queries to Pi-hole, which filters them and asks Quad9 (via dnscrypt-proxy) for what it does not already know.

Homebridge stays on the same Pi and talks to Ring, then exposes the alarm and cameras as HomeKit accessories. Apple Home talks to Homebridge on the local network; I do not run Home Assistant.

Tailscale is only for reaching the Pi when I am away. It is not part of the ad-blocking or HomeKit path.

## Health checks

`scripts/health-check.sh` is meant to be run on the Pi. It does not change anything. It prints:

- uptime
- SoC temperature and throttling flags (`vcgencmd`)
- disk use
- whether `pihole-FTL`, `homebridge`, and `tailscaled` are active
- how many apt updates are pending

I run that as a weekly check. The script exits non-zero if a watched service is down or a check cannot be completed.

## Lessons learned

In December 2026 an apt upgrade of the official `homebridge` package, from 2.0.23 to 2.0.28, shipped Node.js v26.14.0 under `/opt/homebridge`. homebridge-ring 14.3.0 declares `engines.node` as `^20 || ^22 || ^24` and warned that v26.14.0 does not satisfy that.

After the upgrade, the Ring plugin could not authenticate with Ring. Generating a new refresh token under Node 26 produced a bad short token (only a host id, no refresh token), and the plugin's token UI hit an EPIPE. Homebridge itself stayed up and still answered HomeKit, so the accessories looked present, but they could not talk to Ring's servers. Alarm mode changes from Apple Home stopped working, and any HomeKit scene that depends on the alarm failed too.

The fix was to roll the apt package back to `homebridge` 2.0.23, which bundles Node v24.22.2, then pin it:

```bash
sudo apt-get install -y --allow-downgrades homebridge=2.0.23
sudo apt-mark hold homebridge
```

I also turned off unattended auto-updates in the Homebridge updater plugin (`autoUpdateNode`, `autoUpdateNpm`, `autoUpdateHomebridge`, `autoUpdateHomebridgeUI`, `autoUpdatePlugins`), set `autoUpdateSkipMajorVersions` to true, and set Config UI `nodeUpdatePolicy` to `"none"`. Update checks and notifications can stay on; the risk was applying major upgrades unattended.

With Node 24 in place, a new Ring refresh token generated and saved correctly. Ring connected again (6 cameras and 17 devices). The apt hold stays until homebridge-ring supports Node 26.

Takeaway: a package that bundles a newer Node can break a plugin even when the plugin itself was not updated. Pin the runtime the plugin actually supports, and do not let an updater jump major Node versions on its own.

Related housekeeping I kept in place after the rollback: Ring debug logging stays off, and `avoidSnapshotBatteryDrain` is enabled so HomeKit snapshot polling is easier on battery cameras.

## What's in this repo

- `README.md` — this write-up
- `scripts/health-check.sh` — the on-box health check described above
- `homebridge-config.example.json` — a sanitized example of the Homebridge layout and the updater / Ring settings from the fix. Every secret is an obvious placeholder. Do not treat it as a live config.
- `LICENSE` — MIT

## License

MIT. See [LICENSE](LICENSE).

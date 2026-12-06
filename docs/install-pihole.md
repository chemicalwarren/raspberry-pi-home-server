# Install Pi-hole

Pi-hole is the DNS server for the house. The router keeps doing DHCP and
forwards DNS to the Pi. Upstream queries leave the Pi through dnscrypt-proxy
to Quad9 over DNS-over-HTTPS.

The versions this stack was running in early December 2026 were Core v6.6,
Web v6.6.1, and FTL v6.9. A later installer will be newer. The v6 command
for backups, `pihole-FTL --teleporter`, is the one the scripts use.

## Before you start

1. Install Raspberry Pi OS Lite, 64-bit, based on Debian 13. Set the hostname
   to `raspberrypi`, create the user `pi`, and confirm the filesystem was
   expanded to the whole card.
2. Give the Pi a DHCP reservation at `192.168.1.2` on the router
   `192.168.1.1`. A reservation survives reinstalls better than a static
   address typed into the Pi, as long as the MAC address stays the same.
3. Confirm the interface name:

   ```bash
   ip -br link
   ```

   On current Raspberry Pi OS the onboard Ethernet interface is often `end0`.
   Use whatever name that command prints. The rest of this page says `end0`.

4. From the Pi, confirm it can reach the internet:

   ```bash
   ping -c 2 192.168.1.1
   getent hosts debian.org
   ```

## Install Pi-hole

Download the installer and read it before you run it:

```bash
curl -fsSL -o /tmp/pihole-install.sh https://install.pi-hole.net
less /tmp/pihole-install.sh
bash /tmp/pihole-install.sh
```

During the installer:

- Select the LAN interface (`end0`).
- Accept the current address if it is already `192.168.1.2`.
- Pick any public upstream for now. The next section replaces it with
  dnscrypt-proxy.
- Install the web interface and the query log.
- Leave Pi-hole's DHCP server disabled. The router owns DHCP.

Set a web password when asked, and store it in a password manager. This
repository does not have a slot for it.

Confirm the service:

```bash
systemctl is-active pihole-FTL
pihole -v
```

The admin UI is `http://192.168.1.2/admin`.

## Point upstream at Quad9 through dnscrypt-proxy

Pi-hole and dnscrypt-proxy cannot both bind port 53. dnscrypt-proxy listens
on `127.0.0.1:5053` and `[::1]:5053`. Pi-hole keeps port 53 and uses that
local resolver as its only upstream.

```bash
sudo apt-get update
sudo apt-get install dnscrypt-proxy
```

Edit `/etc/dnscrypt-proxy/dnscrypt-proxy.toml`. Set the listen addresses and
the Quad9 server names:

```toml
listen_addresses = ['127.0.0.1:5053', '[::1]:5053']
server_names = ['quad9-doh-ip4-port443-filter-pri', 'quad9-doh-ip4-port443-filter-alt']
```

Confirm those server names still exist in the resolver list shipped with the
package before you rely on them. The list is linked from the example config
next to `dnscrypt-proxy.toml`, often as a file the service downloads into
its cache directory. If the names differ, use the current Quad9 DoH names
from that list.

```bash
sudo systemctl restart dnscrypt-proxy
systemctl is-active dnscrypt-proxy
```

In the Pi-hole UI, open Settings, then DNS. Remove the public upstreams and
set a custom upstream of:

```text
127.0.0.1#5053
```

The `#5053` is Pi-hole's port separator. Apply the change and restart FTL if
the UI asks you to. The same value lives in `/etc/pihole/pihole.toml` under
the DNS upstreams list. Prefer the UI so the file stays valid.

Also confirm DHCP is off. In the UI that is Settings, then DHCP. In
`pihole.toml` the `active` flag under the DHCP table is `false`.

## Teach the router to forward DNS

On the mesh router, set the DNS server advertised to clients to
`192.168.1.2`. Do this for IPv4 and for IPv6. An IPv6 advertisement that
still points at the router, or at the ISP, bypasses Pi-hole for every AAAA
lookup and for any client that prefers the IPv6 resolver.

Turn off any DNS-over-HTTPS or "secure DNS" feature on the router that
would answer queries itself. Clients that run their own encrypted resolver
(some browsers, some phone "private DNS" settings) also bypass Pi-hole.
That is a client setting, not a Pi-hole bug.

Renew a lease on a test client, or reboot it, so it picks up the new DNS
server.

## Blocklists

Add lists from the projects below. Use each project's current URL. List URLs
move, and a stale URL fails the gravity update.

| List | Project |
| --- | --- |
| StevenBlack | [StevenBlack/hosts](https://github.com/StevenBlack/hosts) |
| HaGeZi TIF medium, Pro++, and the device lists | [hagezi/dns-blocklists](https://github.com/hagezi/dns-blocklists) |
| OISD Big | [oisd.nl](https://oisd.nl/) |
| AdGuard DNS | [AdGuard filters](https://github.com/AdguardTeam/AdguardFilters) |
| 1Hosts Lite | [badmojr/1Hosts](https://github.com/badmojr/1Hosts) |

The device lists used here are the HaGeZi native lists for Samsung, LG,
Roku, Amazon, and Windows/Office. In the Pi-hole UI the lists are under
the adlist group. After adding them:

```bash
pihole -g
```

That rebuilds gravity. A list that fails to download is reported there.
Fix or remove that URL. One broken list does not disable the others.

## Verify

From the Pi:

```bash
dig +short example.com @127.0.0.1
dig +short example.com @192.168.1.2
```

Both should return addresses. Then query a name you can see in the Pi-hole
query log as blocked after the gravity build. From a client that got DNS
from the router:

```bash
dig +short example.com
```

The Pi-hole query log should show that client's address and the answer.
`systemctl is-active pihole-FTL` should print `active`.

## What the backup script saves

`pihole-FTL --teleporter` writes a zip with `pihole.toml`, the hosts file,
DHCP leases if any, dnsmasq snippets, and the list and group tables. It does
not keep the long-term query history. Restoring the zip and running
`pihole -g` rebuilds the blocklists from their URLs.

The command needs root and writes the zip in the current directory. The
backup script runs it in a temporary directory and stores the zip inside the
tarball. See [operations](operations.md).

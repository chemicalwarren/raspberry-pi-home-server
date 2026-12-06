# Security

The Pi is a DNS server and a HomeKit bridge on a home LAN. The controls
below assume the router does not port-forward to it. Tailscale is the path
in from outside. Defense on the Pi is there for the day the router is
reconfigured, a guest device is hostile, or a backup is copied somewhere
too open.

Do this from a session you can recover. Keep one SSH session open until a
second session has logged in with the new settings.

## SSH keys

On the machine you administer from, create a key if you do not already have
one, and install the public key for `pi`:

```bash
ssh-keygen -t ed25519
ssh-copy-id pi@192.168.1.2
```

In a second terminal, confirm `ssh pi@192.168.1.2` enters without a
password prompt. Then set `/etc/ssh/sshd_config.d/10-keys.conf`:

```text
PubkeyAuthentication yes
PasswordAuthentication no
KbdInteractiveAuthentication no
PermitRootLogin no
```

Apply it and test again in the second terminal before you close the first:

```bash
sudo sshd -t
sudo systemctl reload ssh
```

The unit name on Debian 13 is `ssh`. If `reload ssh` reports that the unit
is missing, the name on that image is `sshd`. Use the one `systemctl status`
shows.

Root has no password login and no key of its own. Administration is `sudo`
from `pi`.

## Unattended upgrades

Debian security updates install themselves. The Homebridge apt package does
not, because it is held and because it is listed in the blacklist below.
Either control is enough. Both are cheap.

```bash
sudo apt-get install -y unattended-upgrades apt-listchanges
sudo dpkg-reconfigure -plow unattended-upgrades
sudo apt-mark hold homebridge
```

In `/etc/apt/apt.conf.d/50unattended-upgrades`, keep the Debian security
origin and add the blacklist:

```text
Unattended-Upgrade::Origins-Pattern {
    "origin=Debian,codename=${distro_codename},label=Debian-Security";
    "origin=Debian,codename=${distro_codename}-security,label=Debian-Security";
};

Unattended-Upgrade::Package-Blacklist {
    "homebridge";
};

Unattended-Upgrade::Automatic-Reboot "false";
```

Automatic reboot stays off so a camera bridge does not restart in the middle
of the evening without a decision. When you want a reboot, do it after a
backup and check Homebridge came back.

Confirm the timer:

```bash
systemctl is-active unattended-upgrades.service apt-daily.timer apt-daily-upgrade.timer
apt-mark showhold
```

`scripts/update.sh` is the manual path. It will not clear the hold. See
[update-rollback.md](update-rollback.md).

## Firewall

Install nftables and confirm the interface name with `ip -br link`. The
rules use `end0` for the LAN port. Replace that name if yours differs. If
the Pi also uses Wi-Fi, duplicate the `end0` rules for `wlan0`.

The policy drops inbound traffic. It allows:

- Return traffic for connections the Pi started, including apt, Quad9, Ring,
  and Tailscale's UDP.
- DHCP replies, so the reservation at `192.168.1.2` can renew.
- IPv6 neighbor discovery and echo requests.
- DNS (TCP and UDP 53) and mDNS (UDP 5353) on the LAN port.
- SSH, Pi-hole's web ports, the Homebridge UI, and the two HAP ports on the
  LAN port.
- SSH, Pi-hole's web ports, and the Homebridge UI on `tailscale0`.

HAP is not open on `tailscale0`. HomeKit stays on the LAN. Outbound traffic
is accepted so package installs and Ring's API keep working.

Save this as `/etc/nftables.conf`:

```nft
#!/usr/sbin/nft -f
flush ruleset

table inet filter {
  chain input {
    type filter hook input priority filter; policy drop;

    ct state established,related accept
    iif "lo" accept

    iifname "end0" udp sport 67 udp dport 68 accept
    iifname "end0" udp sport 547 udp dport 546 accept

    icmp type echo-request accept
    icmpv6 type {
      echo-request,
      nd-router-solicit,
      nd-router-advert,
      nd-neighbor-solicit,
      nd-neighbor-advert
    } accept

    iifname "end0" udp dport { 53, 5353 } accept
    iifname "end0" tcp dport 53 accept
    iifname "end0" tcp dport { 22, 80, 443, 8581, 51826, 51827 } accept

    iifname "tailscale0" tcp dport { 22, 80, 443, 8581 } accept
  }

  chain forward {
    type filter hook forward priority filter; policy drop;
  }

  chain output {
    type filter hook output priority filter; policy accept;
  }
}
```

Check the syntax, then load it. Do this from a session that is already
established. The `established,related` rule keeps that session alive.

```bash
sudo apt-get install -y nftables
sudo nft -c -f /etc/nftables.conf
sudo systemctl enable --now nftables
sudo nft list ruleset
```

From a second terminal, confirm SSH, a DNS query to `192.168.1.2`, the
Pi-hole UI, and the Homebridge UI. From a tailnet device, confirm SSH and
both UIs, and confirm port 51826 is not open there.

If `nft -c` rejects a rule, fix the file before `enable`. A ruleset that
does not load leaves the previous policy in place.

Pi-hole's web ports are 80 and 443 unless `webserver.port` in
`/etc/pihole/pihole.toml` says otherwise. Match the firewall to that file.

## File permissions

| Path | Owner | Mode | Why |
| --- | --- | --- | --- |
| `/var/lib/homebridge/config.json` | `homebridge:homebridge` | `600` | Ring token, PIN, bridge username |
| `/etc/pihole` | `pihole` | as the package set it | `pihole.toml` holds the web password hash |
| `/var/backups/pi-home-server` | root | `700` | Backup tarballs contain both of the above |
| `pi-home-server-*.tar.gz` | root | `600` | One archive |
| `/usr/local/sbin/pi-home-*` | root | `755` | The installed scripts |

```bash
sudo chown homebridge:homebridge /var/lib/homebridge/config.json
sudo chmod 600 /var/lib/homebridge/config.json
sudo install -d -m 700 /var/backups/pi-home-server
```

`scripts/backup.sh` creates the directory at mode 700 when it creates it,
and it warns when the config or the directory is readable by users other
than the owner. It does not chmod a directory you already had, so a warning
there is yours to fix.

The example config in the repository uses `REPLACE_WITH_*` placeholders.
A real `config.json` stays on the Pi.

## What stays off the public internet

The router does not port-forward 22, 53, 80, 443, 8581, 51826, or 51827.
Guests who should not administer the Pi do not get the Pi-hole or
Homebridge passwords. Tailscale ACLs, edited in the Tailscale admin
console, are the list of tailnet users who can open those ports. The
default tailnet policy is a reasonable start for a single-person tailnet.
Tighten it when more than one user exists.

The health check, the backup, and the update script do not open ports and
do not print tokens. The backup's job is to write them into a mode `600`
file. Treat that file as a secret.

# Install Tailscale

Tailscale is how you reach the Pi when you are not on the home LAN. It
carries SSH and the two admin UIs. It is not the DNS path and it is not the
HomeKit path.

The example MagicDNS name in this repository is
`raspberrypi.example-tailnet.ts.net`. On the Pi, use the name Tailscale
assigns in your tailnet. Do not commit that name.

## Install from the Debian 13 repository

The package repository below is the one Tailscale publishes for Debian
Trixie. Installing from apt keeps later upgrades on the normal
`apt-get upgrade` path.

```bash
sudo mkdir -p --mode=0755 /usr/share/keyrings
curl -fsSL https://pkgs.tailscale.com/stable/debian/trixie.noarmor.gpg | sudo tee /usr/share/keyrings/tailscale-archive-keyring.gpg >/dev/null
curl -fsSL https://pkgs.tailscale.com/stable/debian/trixie.tailscale-keyring.list | sudo tee /etc/apt/sources.list.d/tailscale.list
sudo apt-get update
sudo apt-get install -y tailscale
sudo tailscale up
```

`tailscale up` prints a URL. Open it in a browser, sign the Pi into your
tailnet, and stop. Do not pass `--advertise-routes` unless you have decided
to route the whole LAN through this node. This stack does not. Devices at
home talk to the Pi directly. Devices away talk to the Pi over Tailscale.

Confirm:

```bash
systemctl is-active tailscaled
tailscale status
```

The status list should show this machine and the other machines you expect.
The health check treats anything other than `active` for `tailscaled` as a
failure.

## What you open from outside the house

Replace the host with your MagicDNS name.

| Service | URL or command |
| --- | --- |
| Pi-hole admin | `http://raspberrypi.example-tailnet.ts.net/admin` |
| Homebridge UI | `http://raspberrypi.example-tailnet.ts.net:8581` |
| SSH | `ssh pi@raspberrypi.example-tailnet.ts.net` |

The [firewall](security.md) allows TCP 22, 80, 443, and 8581 on the
`tailscale0` interface. It does not allow the HomeKit HAP ports on that
interface. Apple Home reaches Homebridge on the LAN. Remote control of
accessories, if you want it, goes through an Apple home hub on that LAN.

## SSH over the tailnet

Tailscale SSH, the feature that terminates SSH inside `tailscaled`, is off
in this setup. The Pi runs normal `sshd`. Being on the tailnet is what makes
port 22 reachable from outside the house, and the SSH configuration in the
security guide is what decides how logins work.

Bring up Tailscale before you tighten SSH, and confirm a tailnet login in a
second terminal before you close the one you are using.

## When Tailscale is down

DNS and HomeKit keep working for devices on the LAN. You lose remote admin
until `tailscaled` is back or you are at home. The weekly health check
reports the unit. It does not restart it.

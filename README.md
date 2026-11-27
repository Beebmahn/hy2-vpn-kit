# Happie VPN

**A self-hosted VPN that keeps working on throttled, filtered networks.**
One script sets up your own server; one script sets up Windows. Phones just scan a QR code.

Built for everyday use from places like mainland China, where ordinary VPNs get slowed to a crawl or
blocked. It uses [Hysteria2](https://v2.hysteria.network/) with **Brutal** congestion control,
**port hopping** and **Salamander** obfuscation, with a **WireGuard** backup, an **IPv6 backup
address**, a private **live stats page**, and one-click **Windows** icons that can even share the VPN
through the laptop's **Wi-Fi hotspot**.

> ⚠️ Use this according to the laws of the places you live in and connect from. It comes with no
> warranty (see [LICENSE](LICENSE)). You are responsible for your server and for who you share it with.

---

## Contents
- [What you get](#what-you-get)
- [How it works](#how-it-works)
- [Quick start](#quick-start)
  - [1. Server](#1-server-5-minutes)
  - [2. Phones](#2-phones)
  - [3. Windows](#3-windows)
- [Day-to-day use](#day-to-day-use)
- [Tuning Brutal](#tuning-brutal-speed)
- [If your IP gets blocked](#if-your-ip-gets-blocked)
- [Troubleshooting](#troubleshooting)
- [Security](#security)
- [What is where](#what-is-where)

---

## What you get

| | |
|---|---|
| **Hysteria2 (main VPN)** | QUIC-based, fast on lossy long-distance routes. Traffic is scrambled (Salamander) so it looks like random noise, and the certificate is pinned so nobody can impersonate your server. |
| **Brutal mode** | Each device tells the server its download speed; the server keeps sending at that rate even when the route drops packets. This is what turns ~1 Mbit/s into several Mbit/s on throttled links. |
| **Port hopping** | Clients keep jumping across UDP 20000–50000, so throttling one connection doesn't stick. |
| **IPv6 backup** (`--ipv6`) | A random, separate IPv6 address from your server's /64, served by its own Hysteria2 instance. If the IPv4 address is blocked, switch profiles and keep going. |
| **WireGuard backup** (`--wireguard`) | A plain WireGuard VPN on UDP 443, for when you need something simple or Hysteria2 is unavailable. |
| **Stats page** (`--stats`) | Data used per day/month/device, live speed, devices online, server CPU/RAM/disk, health. Only reachable privately (SSH tunnel or WireGuard). **Never records the sites you visit.** |
| **Windows one-click** | Desktop icons: Connect, Disconnect, Hotspot, Connect (IPv6 backup), Stats. Full-device VPN ("TUN mode"), DNS through the tunnel, and sharing the VPN to other devices through Windows Mobile Hotspot. |

## How it works

```
 Phone (NekoBox / Hiddify / Shadowrocket) ─┐
 Windows PC (TUN mode, card "hytun") ──────┼──► your server ──► the internet
 Devices on the PC's hotspot ──────────────┘     ├─ Hysteria2 IPv4        0.0.0.0:8443 + hopping 20000-50000
                                                  ├─ Hysteria2 IPv6 backup [random IPv6]:8443 + hopping
                                                  ├─ WireGuard backup      UDP 443
                                                  └─ stats collector + private page (127.0.0.1:8088)
```

Some details that matter:

- **Why Brutal?** On congested international links, normal congestion control sees packet loss and
  slows down, so you get a fraction of your line speed. Brutal holds a fixed rate you choose and
  re-sends what's lost. Set it near your real speed; too high just wastes data.
- **Why a separate IPv6 instance?** A server answers from "some" address unless the program is bound
  to the exact address the client called. With an extra IPv6 address, replies would otherwise leave
  from the main one and the client would ignore them. Binding a second instance to the VPN address
  fixes that; the firewall forwards the hopping ports to it.
- **TUN vs proxy (Windows).** Proxy mode only covers apps that follow Windows' proxy setting. TUN mode
  adds a virtual network card so *every* app (games, updaters, CLI tools) goes through the VPN, and DNS
  goes to Cloudflare/Google through the tunnel instead of the local, possibly filtered resolver.
- **Hotspot sharing.** Windows' old "Internet Connection Sharing" refuses VPN cards like this one, but
  Mobile Hotspot can be started *from* the VPN card through its own API, which is what the Hotspot icon does.

## Quick start

### 1. Server (5 minutes)

You need a VPS with a public IPv4 address (and ideally an IPv6 /64), running **Ubuntu 22.04 or 24.04**,
and root access. For use from China, a server in Hong Kong/Japan/Singapore with a China-optimised
route (CN2 GIA / CMIN2) is fastest; Europe works too, just slower in the evening.

```bash
# on the server, as root
curl -fsSLO https://github.com/Beebmahn/happie-vpn/releases/latest/download/happie-vpn-server.zip
apt-get install -y unzip && unzip happie-vpn-server.zip && cd happie-vpn-server
bash install.sh --all            # or pick: --ipv6 --wireguard --stats ; --down 10 sets Brutal
```

The installer:
- downloads Hysteria2 from its official release and **checks the checksum** (stops if it doesn't match),
- creates random passwords and a self-signed certificate (pinned by clients),
- sets up the services, port hopping, bigger UDP buffers (important on lossy routes),
- optionally the IPv6 backup address, WireGuard and the stats page,
- prints a **QR code** and writes everything clients need to `/root/happie-vpn-clients/`.

It does not touch anything else on the server (existing websites/containers keep running).
Open these in your provider's firewall if it has one: **UDP 8443, UDP 20000–50000, UDP 443** (WireGuard).

### 2. Phones

| Phone | App | How |
|---|---|---|
| Android | **NekoBox** (supports Brutal speed + port hopping) or **Hiddify** | `+` → *Scan QR code* → scan `hysteria2-qr.png` |
| iPhone | **Shadowrocket** (needs a non-China App Store account) | scan icon (top left) → scan the QR |

Then set the profile's **Download (Mbps)** (Brutal) if the app shows it — see [Tuning](#tuning-brutal-speed).
Add the **IPv6** QR (`hysteria2-ipv6-qr.png`) as a second profile for emergencies.
WireGuard: scan `wireguard-phone-qr.png` in the official WireGuard app.

### 3. Windows

1. Download **`happie-vpn-windows.zip`** from [Releases](../../releases/latest) and unzip it somewhere permanent
   (for example `Documents\happie-vpn`).
2. Copy `hysteria2-link.txt` (and `hysteria2-ipv6-link.txt`) from the server to that folder.
3. Right-click **Start** → *Terminal*, then:
   ```powershell
   cd $HOME\Documents\happie-vpn
   powershell -ExecutionPolicy Bypass -File setup.ps1 -Link (Get-Content hysteria2-link.txt) -Ipv6Link (Get-Content hysteria2-ipv6-link.txt)
   ```
   Add `-SshHost root@YOUR_SERVER_IP` if you installed the stats page and log in to the server with an SSH key.
4. Use the new desktop icons.

`setup.ps1` downloads Hysteria2 and the Wintun driver (both **checksum-verified**), writes
`config.yaml`, and creates the icons. Delete the link files afterwards; they contain your passwords.

## Day-to-day use

**Windows icons**

| Icon | What it does |
|---|---|
| **Happie VPN - Connect** | Connects in TUN mode (Windows asks *Yes* — admin rights are needed for the virtual card). If the hotspot is on, moves it onto the VPN. Refuses to run while another VPN (TAP adapter) is connected. |
| **Happie VPN - Hotspot** | Turns Mobile Hotspot on *through the VPN* (connects first if needed). Devices need no settings. |
| **Happie VPN - Disconnect** | Moves the hotspot back to normal Wi-Fi, then stops the VPN. |
| **Happie VPN - Connect (IPv6 backup)** | Same as Connect, through the IPv6 backup address. |
| **Happie VPN - Stats** | Opens the stats page through an SSH tunnel. |

What to expect:
- The VPN does **not** start by itself after a reboot — click Connect.
- Hotspot devices drop for a few seconds whenever the hotspot switches between VPN and normal Wi-Fi.
  Turn **mobile data off** on hotspot devices, or phones may quietly skip the hotspot.
- Everything — local websites too — goes through your server while connected. Disconnect when you
  mainly need local services.

**Stats page** (`--stats`): on Windows click *Stats*; from anywhere else run
`ssh -L 8088:127.0.0.1:8088 root@YOUR_SERVER_IP` and open <http://localhost:8088>. Phones on the
WireGuard profile can open <http://10.8.0.1:8088>. It refreshes every second while a device is
connected and stops refreshing when none is (⟳ refreshes manually).

## Tuning Brutal speed

- **Windows:** edit `bandwidth: down:` in `config.yaml` (and `config-ipv6.yaml`), then Disconnect → Connect.
- **Phones:** the profile's *Download (Mbps)* field (NekoBox, Shadowrocket). Hiddify ignores it.
- **New links:** `bash install.sh ... --down 10`, or edit `downmbps=` in the link.

Start a little **below** your real download speed (measure it with the VPN off), e.g. 10. If it gets
faster but unstable, lower it; if stable, try higher. Evenings on congested routes usually need lower values.
You can check it's active in the server log: `journalctl -u hysteria-server | grep "client connected"`
shows `"tx": 1250000` for 10 Mbit/s (0 means the app didn't send a speed).

## If your IP gets blocked

Signs: Hysteria2 *and* WireGuard stop at the same time while the server works from outside the country.

1. **Switch to the IPv6 backup profile** (phone) or the *Connect (IPv6 backup)* icon (Windows).
2. If the IPv6 backup gets blocked too, pick a new address from your /64 on the server:
   ```bash
   NEW=$(python3 -c "import ipaddress,secrets; n=ipaddress.ip_interface('$(ip -6 addr show scope global | awk '/inet6/{print $2; exit}')').network; print(n[secrets.randbits(64)|1])")
   ip -6 addr del "$(cat /etc/vpnstats/vpn-ipv6)/64" dev eth0; ip -6 addr add "$NEW/64" dev eth0
   echo "$NEW" > /etc/vpnstats/vpn-ipv6
   sed -i "s|- \".*/64\"|- \"$NEW/64\"|" /etc/netplan/60-vpn-ipv6.yaml
   systemctl restart hysteria-server-v6
   ```
   Then make a new IPv6 link (replace the address in your old one) and update the clients.
3. Longer term: ask your provider for an extra IPv4 address, or put the VPN on its own small VPS so a
   block never affects anything else you host.

## Troubleshooting

| Problem | Fix |
|---|---|
| Slow downloads, fast uploads | Classic throttling of incoming UDP. Use an app that supports Brutal (NekoBox/Shadowrocket) and set a download speed. Check `net.core.rmem_max` is 16777216 on the server. |
| Hiddify shows `"tx": 0` in the server log | Hiddify doesn't send Brutal speed. Use NekoBox (Android) or Shadowrocket (iPhone). |
| IPv6 backup fails on Windows with *"unreachable network"* | Another VPN app switched IPv6 off on your Wi-Fi card (commercial "accelerators" do this to stop leaks). Quit it completely; *Connect* turns IPv6 back on automatically. |
| Two VPNs at once | Don't. They split your traffic (one takes `0.0.0.0/1`, the other `128.0.0.0/1`). *Connect* refuses while a TAP-based VPN is up. |
| Hotspot devices show your local IP | Their mobile data is on, or the hotspot was started before Connect — click *Hotspot*. |
| Blocked sites resolve to strange addresses | That's DNS poisoning outside the tunnel. In TUN mode DNS goes through the VPN; on phones set the app's *Remote DNS* (e.g. `https://1.1.1.1/dns-query`). |
| *Connect* says "Could not connect" | Read `hysteria.log` in the Windows folder. Check the server: `systemctl status hysteria-server` and that UDP 8443/20000-50000 are open. |

## Security

- **Links, QR codes, `config.yaml` and WireGuard profiles contain your passwords.** Anyone holding them can
  use your server. Don't send them through chat apps; delete them from PCs after importing.
- The certificate is self-signed but **pinned** (`pinSHA256`), and Salamander needs its own password,
  so `insecure=1` in the link does not let someone impersonate your server.
- The Hysteria2 services run as an unprivileged `hysteria` user; the stats page runs as `vpnstats` and
  only listens on private addresses.
- Recommended for any VPS: **disable SSH password login** (keys only) and install **fail2ban** —
  servers get thousands of password guesses a day.
- WireGuard clients can only reach the internet, not other private networks on the server. Hysteria2
  forwards from the server itself; if you host databases on the same machine, keep them off public ports.

## What is where

**Server**

| Path | What |
|---|---|
| `/usr/local/bin/hysteria` | Hysteria2 |
| `/etc/hysteria/config.yaml` | IPv4 settings (passwords) — `config-v6.yaml` is generated from it at start |
| `/etc/hysteria/server.crt`, `server.key` | certificate (10 years) |
| `/etc/vpnstats/env`, `vpn-ipv6`, `hysteria-secret` | installer settings, IPv6 backup address, stats key |
| `/usr/local/sbin/hysteria-hop4`, `hysteria-hop6`, `hysteria-v6-config` | port hopping and IPv6 helpers |
| `/etc/systemd/system/hysteria-server*.service`, `vpn-ipv6-src.service`, `vpnstats-*.service` | services |
| `/etc/netplan/60-vpn-ipv6.yaml` | keeps the IPv6 backup address after reboots |
| `/etc/wireguard/wg0.conf` | WireGuard |
| `/usr/local/lib/vpnstats/`, `/var/lib/vpnstats/` | stats code and data |
| `/root/happie-vpn-clients/` | client links, QR codes, WireGuard profiles (**private**) |

**This repository**

| Folder | What |
|---|---|
| `server/install.sh` | the installer |
| `server/hysteria`, `server/sbin`, `server/network`, `server/wireguard` | service files, helpers and examples |
| `server/vpnstats` | stats collector (`collect.py`), page server (`serve.py`), page (`index.html`) |
| `windows/` | `setup.ps1` and the Connect / Disconnect / Hotspot / Stats scripts |

Uninstall (server): `systemctl disable --now hysteria-server hysteria-server-v6 vpn-ipv6-src wg-quick@wg0 vpnstats-collect vpnstats-web`,
then delete the paths above. Windows: click Disconnect, delete the folder and the desktop icons.

## Credits

[Hysteria2](https://github.com/apernet/hysteria) (MIT) · [WireGuard](https://www.wireguard.com/) ·
[Wintun](https://www.wintun.net/) · [vnStat](https://humdi.net/vnstat/)

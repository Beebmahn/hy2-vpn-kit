# hy2-vpn-kit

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
- [Getting the QR code onto your phone](#getting-the-qr-code-onto-your-phone)
- [Day-to-day use](#day-to-day-use)
- [Sharing the VPN through your laptop's hotspot](#sharing-the-vpn-through-your-laptops-hotspot)
- [Tuning Brutal](#tuning-brutal-speed)
- [If your IP gets blocked](#if-your-ip-gets-blocked)
- [Troubleshooting](#troubleshooting)
- [Security](#security)
- [What is where](#what-is-where)
- [Contact](#contact)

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
curl -fsSLO https://github.com/Beebmahn/hy2-vpn-kit/releases/latest/download/hy2-vpn-kit-server.zip
apt-get install -y unzip && unzip hy2-vpn-kit-server.zip && cd hy2-vpn-kit-server
bash install.sh --all            # or pick: --ipv6 --wireguard --stats ; --down 10 sets Brutal
```

The installer:
- downloads Hysteria2 from its official release and **checks the checksum** (stops if it doesn't match),
- creates random passwords and a self-signed certificate (pinned by clients),
- sets up the services, port hopping, bigger UDP buffers (important on lossy routes),
- optionally the IPv6 backup address, WireGuard and the stats page,
- prints a **QR code** and writes everything clients need to `/root/vpn-clients/`.

It does not touch anything else on the server (existing websites/containers keep running).
Open these in your provider's firewall if it has one: **UDP 8443, UDP 20000–50000, UDP 443** (WireGuard).

### 2. Phones

| Phone | App | How |
|---|---|---|
| Android | **NekoBox** (supports Brutal speed + port hopping) or **Hiddify** | `+` → *Scan QR code* |
| iPhone | **Shadowrocket** (needs a non-China App Store account) | scan icon (top left) |

Scan the QR code the installer printed (or show it again with `vpn-qr` — see
[Getting the QR code onto your phone](#getting-the-qr-code-onto-your-phone)).
Then set the profile's **Download (Mbps)** (Brutal) if the app shows it — see [Tuning](#tuning-brutal-speed).
Add the **IPv6** profile (`vpn-qr ipv6`) as a second profile for emergencies.
WireGuard: `vpn-qr wireguard`, scanned in the official WireGuard app.

### 3. Windows

1. Download **`hy2-vpn-kit-windows.zip`** from [Releases](../../releases/latest) and unzip it somewhere permanent
   (for example `Documents\hy2-vpn-kit`).
2. Copy `hysteria2-link.txt` (and `hysteria2-ipv6-link.txt`) from the server to that folder.
3. Right-click **Start** → *Terminal*, then:
   ```powershell
   cd $HOME\Documents\hy2-vpn-kit
   powershell -ExecutionPolicy Bypass -File setup.ps1 -Link (Get-Content hysteria2-link.txt) -Ipv6Link (Get-Content hysteria2-ipv6-link.txt)
   ```
   Add `-SshHost root@YOUR_SERVER_IP` if you log in to the server with an SSH key — that adds the
   *Stats* and *New IPv6* icons. Add `-SshHostV6 root@YOUR_SERVER_MAIN_IPV6` too, so *New IPv6*
   still reaches the server if the IPv4 address is blocked.
4. Use the new desktop icons.

`setup.ps1` downloads Hysteria2 and the Wintun driver (both **checksum-verified**), writes
`config.yaml`, and creates the icons. Delete the link files afterwards; they contain your passwords.

## Getting the QR code onto your phone

Every profile is a QR code (and a text link). Three ways to get it onto a phone:

1. **Straight from the screen (easiest).** The installer prints the main QR code in your SSH window at
   the end. Open the phone app's scanner and point it at the computer screen.
2. **Any time later: `vpn-qr`.** Log in to the server over SSH and run:

   | Command | Shows |
   |---|---|
   | `vpn-qr` | main Hysteria2 profile |
   | `vpn-qr ipv6` | Hysteria2 IPv6 backup |
   | `vpn-qr wireguard` | WireGuard phone profile (`vpn-qr wireguard ipv6` for its IPv6 version) |
   | `vpn-qr list` | what's available |
   | `vpn-qr --text` | the link as text instead of a QR (to copy/paste) |

   If the QR code looks squashed, make the terminal window wider or the font smaller.
3. **As image files.** Everything is also saved in `/root/vpn-clients/` (`*-qr.png`, `*-link.txt`,
   WireGuard `.conf`). Copy them to your PC and open the PNG full-screen:
   ```powershell
   mkdir $HOME\Downloads\vpn-clients
   scp "root@YOUR_SERVER_IP:/root/vpn-clients/*" $HOME\Downloads\vpn-clients\
   ```

> 🔒 A QR code is a password. Don't send it through chat apps (some scan or store what you send),
> don't post screenshots, and delete the copies once your devices are set up. To give a friend
> access, it's safer to install a second server than to share yours.

## Day-to-day use

**Windows icons**

| Icon | What it does |
|---|---|
| **VPN - Connect** | Connects in TUN mode (Windows asks *Yes* — admin rights are needed for the virtual card). If the hotspot is on, moves it onto the VPN. Refuses to run while another VPN (TAP adapter) is connected. |
| **VPN - Hotspot** | Turns Mobile Hotspot on *through the VPN* (connects first if needed). Devices need no settings. |
| **VPN - Disconnect** | Moves the hotspot back to normal Wi-Fi, then stops the VPN. |
| **VPN - Connect (IPv6 backup)** | Same as Connect, through the IPv6 backup address. |
| **VPN - Stats** | Opens the stats page through an SSH tunnel. |
| **VPN - Brutal speed** | Asks for a number, saves it as the Brutal download speed in both configs, and reconnects whichever profile is connected. |
| **VPN - New IPv6** | Gives the IPv6 backup a fresh address when it's blocked (see [If your IP gets blocked](#if-your-ip-gets-blocked)). |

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

## Sharing the VPN through your laptop's hotspot

Want your phone, a tablet or a TV to use the VPN without installing anything? Let them join your
Windows laptop's **Mobile hotspot** while the laptop is connected. This took some figuring out, so
here is what happens and why.

**The problem.** A normal Windows hotspot shares your *normal* internet connection. Devices on it go
straight out through your local provider — even while the laptop itself is on the VPN — so they show a
local IP address and blocked sites stay blocked.

**What doesn't work: Internet Connection Sharing.** The classic fix for other VPNs is to "share" the
VPN network card (adapter properties → *Sharing*). Windows refuses to do that for this kind of virtual
card (error `0x80040201`), and a half-applied attempt can leave the hotspot handing out dead
`169.254.x.x` addresses — devices join but get no internet. If that ever happens to you, turn Mobile
hotspot **off and on** once; it rebuilds its own sharing. These scripts never use that method.

**What works: starting the hotspot *from* the VPN card.** Windows' Mobile hotspot can share any
connection that has internet access, and while you're connected the VPN card (`hytun`) counts as one.
The scripts call Windows' own hotspot API (the *tethering manager*) for the `hytun` connection
instead of for your Wi-Fi:

| You click | What happens |
|---|---|
| **VPN - Hotspot** | Connects the VPN if needed, then starts (or restarts) the hotspot **from `hytun`**. |
| **VPN - Connect** | If the hotspot is already on, restarts it from `hytun` — the card is new after every Connect, so this is needed each time. |
| **VPN - Disconnect** | First moves the hotspot back to your **normal Wi-Fi** (devices keep internet, now without the VPN), then stops the VPN. |

If sharing from `hytun` ever fails, the scripts fall back to normal Wi-Fi and say so, so devices
never end up with no internet at all.

**Things to know**
- **Turn mobile data off on hotspot devices.** Phones quietly use mobile data when they think the Wi-Fi
  is slow (iPhone: *Wi-Fi Assist*). If whatismyip.com shows a local mobile address instead of your
  server, that's what happened.
- **Check it:** on a hotspot device open whatismyip.com — it should show your **server's** address.
- Devices drop for a few seconds whenever the hotspot is moved between VPN and Wi-Fi; they rejoin by themselves.
- All hotspot devices share the laptop's **one** VPN connection, including its Brutal speed — raise
  `down:` in `config.yaml` if several devices are busy at once.
- Every app on the devices goes through the VPN (games included) — no proxy settings needed.
- **Packet size (MTU) must be 1400, not 1500.** At 1500, full-size packets from hotspot devices are
  silently dropped on their extra trip through the VPN card: connections hang ("did not properly respond")
  or get reset, and video crawls at a few Mbit/s while the laptop itself is fine. `setup.ps1` writes
  `mtu: 1400`; older configs should change `tun: mtu:` to 1400 and reconnect.
- **Use the 5 GHz band** for the hotspot if your laptop is on 5 GHz Wi-Fi (*Settings → Mobile hotspot →
  Edit → Network band*). With the router on 5 GHz and the hotspot on 2.4 GHz, the single Wi-Fi radio keeps
  switching bands and hotspot devices crawl.
- Your laptop's Wi-Fi card must support Mobile hotspot while connected to Wi-Fi (most do; *Settings →
  Network & internet → Mobile hotspot* shows whether it's available).

## Tuning Brutal speed

- **Windows:** click **VPN - Brutal speed**, type a number, Enter. It updates `config.yaml` and
  `config-ipv6.yaml` and reconnects for you (or edit `bandwidth: down:` by hand, then Disconnect → Connect).
- **Phones:** the profile's *Download (Mbps)* field (NekoBox, Shadowrocket). Hiddify ignores it.
- **New links:** `bash install.sh ... --down 10`, or edit `downmbps=` in the link.

Start a little **below** your real download speed (measure it with the VPN off), e.g. 10. If it gets
faster but unstable, lower it; if stable, try higher. Evenings on congested routes usually need lower values.
You can check it's active in the server log: `journalctl -u hysteria-server | grep "client connected"`
shows `"tx": 1250000` for 10 Mbit/s (0 means the app didn't send a speed).

## If your IP gets blocked

Signs: Hysteria2 *and* WireGuard stop at the same time while the server works from outside the country.

1. **Switch to the IPv6 backup profile** (phone) or the *Connect (IPv6 backup)* icon (Windows).
2. If the IPv6 backup gets blocked too, give it a **new address** — one click on Windows
   (**VPN - New IPv6**) or one command on the server:
   ```bash
   vpn-new-ipv6
   ```
   It picks a fresh random address from your IPv6 network, adds it live, saves it for reboots,
   restarts only the IPv6 instance (IPv4 users keep going), removes the old address and remakes every
   IPv6 link and QR code (Hysteria2 and WireGuard). If the IPv6 instance doesn't come back up, it puts
   the old address back. Then rescan `vpn-qr ipv6` on your phones. The Windows icon also updates
   `config-ipv6.yaml`, downloads the new QR codes, reconnects if you were on the IPv6 backup and opens
   the new QR code for you.
   *If your IPv4 is blocked, the icon can't reach the server over SSH on it* — set `sshHostV6` in
   `settings.json` (or `setup.ps1 -SshHostV6 root@YOUR_SERVER_MAIN_IPV6`) so it logs in over the
   server's main IPv6 address instead.
3. Longer term: ask your provider for an extra IPv4 address, or put the VPN on its own small VPS so a
   block never affects anything else you host.

## Troubleshooting

| Problem | Fix |
|---|---|
| Slow downloads, fast uploads | Classic throttling of incoming UDP. Use an app that supports Brutal (NekoBox/Shadowrocket) and set a download speed. Check `net.core.rmem_max` is 16777216 on the server. |
| Hiddify shows `"tx": 0` in the server log | Hiddify doesn't send Brutal speed. Use NekoBox (Android) or Shadowrocket (iPhone). |
| IPv6 backup fails on Windows with *"unreachable network"* | Another VPN app switched IPv6 off on your Wi-Fi card (commercial "accelerators" do this to stop leaks). Quit it completely; *Connect* turns IPv6 back on automatically. |
| Two VPNs at once | Don't. They split your traffic (one takes `0.0.0.0/1`, the other `128.0.0.0/1`). *Connect* refuses while a TAP-based VPN is up. |
| Hotspot devices are slow (laptop is fine) | Set `tun: mtu: 1400` (not 1500) and the hotspot band to 5 GHz — see [hotspot sharing](#sharing-the-vpn-through-your-laptops-hotspot). |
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
| `/usr/local/sbin/vpn-qr` | shows a client profile as a QR code (`vpn-qr list`) |
| `/usr/local/sbin/vpn-new-ipv6` | gives the IPv6 backup a fresh address and remakes its links/QR codes |
| `/etc/systemd/system/hysteria-server*.service`, `vpn-ipv6-src.service`, `vpnstats-*.service` | services |
| `/etc/netplan/60-vpn-ipv6.yaml` | keeps the IPv6 backup address after reboots |
| `/etc/wireguard/wg0.conf` | WireGuard |
| `/usr/local/lib/vpnstats/`, `/var/lib/vpnstats/` | stats code and data |
| `/root/vpn-clients/` | client links, QR codes, WireGuard profiles (**private**) |

**This repository**

| Folder | What |
|---|---|
| `server/install.sh` | the installer |
| `server/hysteria`, `server/sbin`, `server/network`, `server/wireguard` | service files, helpers and examples |
| `server/vpnstats` | stats collector (`collect.py`), page server (`serve.py`), page (`index.html`) |
| `windows/` | `setup.ps1` and the Connect / Disconnect / Hotspot / Stats scripts |

Uninstall (server): `systemctl disable --now hysteria-server hysteria-server-v6 vpn-ipv6-src wg-quick@wg0 vpnstats-collect vpnstats-web`,
then delete the paths above. Windows: click Disconnect, delete the folder and the desktop icons.

## Contact

| For | Where |
|---|---|
| Questions, help, tips | [Discussions](../../discussions) |
| Bugs (something doesn't work) | [Issues](../../issues) — say which OS, which command, and paste the error |
| Private matters, e.g. reporting a security problem | email `braunbrandt06 [at] gmail [dot] com` |

> 🔒 Never post or send your `hysteria2://` links, QR codes, `config.yaml`, WireGuard profiles or
> server passwords — not in issues, not by email. They are the keys to your server. Replace them with
> `***` before pasting logs.

## Credits

[Hysteria2](https://github.com/apernet/hysteria) (MIT) · [WireGuard](https://www.wireguard.com/) ·
[Wintun](https://www.wintun.net/) · [vnStat](https://humdi.net/vnstat/)

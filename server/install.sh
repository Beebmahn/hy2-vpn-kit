#!/usr/bin/env bash
# VPN - server installer (Ubuntu 22.04 / 24.04, run as root).
#
#   sudo bash install.sh --all            # Hysteria2 + IPv6 backup + WireGuard + stats page
#   sudo bash install.sh                  # Hysteria2 only
#   sudo bash install.sh --ipv6 --stats   # pick what you want
#
# Options
#   --ipv6        IPv6 backup: a random extra IPv6 address from the server's /64, served by a
#                 second Hysteria2 instance (use it if your IPv4 address gets blocked)
#   --wireguard   WireGuard backup VPN on UDP 443 (profiles for a phone and a laptop)
#   --stats       private live stats page (data used, speed, devices, server health)
#   --all         all of the above
#   --down N      Brutal download speed written into the client links, in Mbit/s (default 10)
#   --port N      Hysteria2 port (default 8443); port hopping uses UDP 20000-50000
#   --force       install even if /etc/hysteria/config.yaml already exists (overwrites it)
#
# At the end, client links, QR codes and a ready Windows config are in /root/vpn-clients/.
# Nothing in that folder should ever be shared: anyone with a link can use your server.
set -euo pipefail

HY_VERSION="app/v2.13.0"            # pinned; checked against the release's hashes.txt
HY_REPO="apernet/hysteria"          # official Hysteria2 repository (GitHub redirects if renamed)
PORT=8443; HOP_FROM=20000; HOP_TO=50000; DOWN=10
WITH_IPV6=0; WITH_WG=0; WITH_STATS=0; FORCE=0
HERE="$(cd "$(dirname "$0")" && pwd)"
OUT=/root/vpn-clients

say()  { printf '\033[1;35m==>\033[0m %s\n' "$*"; }
warn() { printf '\033[1;33m!!\033[0m %s\n' "$*" >&2; }
die()  { printf '\033[1;31mxx\033[0m %s\n' "$*" >&2; exit 1; }

while [ $# -gt 0 ]; do
  case "$1" in
    --ipv6) WITH_IPV6=1 ;;
    --wireguard) WITH_WG=1 ;;
    --stats) WITH_STATS=1 ;;
    --all) WITH_IPV6=1; WITH_WG=1; WITH_STATS=1 ;;
    --down) DOWN="${2:?}"; shift ;;
    --port) PORT="${2:?}"; shift ;;
    --force) FORCE=1 ;;
    -h|--help) sed -n '2,22p' "$0"; exit 0 ;;
    *) die "unknown option: $1 (see --help)" ;;
  esac
  shift
done
[[ "$DOWN" =~ ^[0-9]+$ ]] || die "--down needs a number of Mbit/s"
[[ "$PORT" =~ ^[0-9]+$ ]] || die "--port needs a number"

[ "$(id -u)" = 0 ] || die "run as root (sudo bash install.sh ...)"
. /etc/os-release
[ "${ID:-}" = ubuntu ] || warn "tested on Ubuntu only; continuing on ${PRETTY_NAME:-unknown}"
[ -e /etc/hysteria/config.yaml ] && [ $FORCE = 0 ] && die "Hysteria2 is already set up here (/etc/hysteria/config.yaml). Use --force to overwrite."
for f in sbin/hysteria-hop4 sbin/hysteria-hop6 sbin/hysteria-v6-config sbin/vpn-qr sbin/vpn-new-ipv6 hysteria/hysteria-server.service; do
  [ -f "$HERE/$f" ] || die "missing $HERE/$f - run install.sh from inside the unzipped server folder"
done

# ---------------------------------------------------------------- network facts
WAN=$(ip -4 route show default | awk '{print $5; exit}')
[ -n "$WAN" ] || die "no IPv4 default route found"
IPV4=$(ip -4 addr show dev "$WAN" scope global | awk '/inet /{print $2; exit}' | cut -d/ -f1)
case "$IPV4" in
  10.*|172.1[6-9].*|172.2[0-9].*|172.3[01].*|192.168.*|100.6[4-9].*|100.[7-9][0-9].*|100.1[01][0-9].*|100.12[0-7].*|"")
    IPV4=$(curl -4 -s --max-time 10 https://ifconfig.me || true)
    [ -n "$IPV4" ] || die "could not find the server's public IPv4 address"
    warn "the server is behind NAT; clients will use $IPV4 - make sure UDP $PORT and $HOP_FROM-$HOP_TO reach it" ;;
esac
say "internet card: $WAN, public IPv4: $IPV4"

# ---------------------------------------------------------------- packages
say "installing packages"
export DEBIAN_FRONTEND=noninteractive
PKGS="curl openssl qrencode iptables python3"
[ $WITH_WG = 1 ] && PKGS="$PKGS wireguard-tools"
[ $WITH_STATS = 1 ] && PKGS="$PKGS vnstat"
apt-get update -qq
# shellcheck disable=SC2086
apt-get install -y -qq --no-install-recommends $PKGS >/dev/null

# ---------------------------------------------------------------- Hysteria2 binary
case "$(uname -m)" in
  x86_64) HY_ASSET=hysteria-linux-amd64 ;;
  aarch64) HY_ASSET=hysteria-linux-arm64 ;;
  *) die "unsupported CPU: $(uname -m)" ;;
esac
say "downloading Hysteria2 ${HY_VERSION#app/} and checking its checksum"
TMP=$(mktemp -d); trap 'rm -rf "$TMP"' EXIT
BASE="https://github.com/$HY_REPO/releases/download/${HY_VERSION/\//%2F}"
curl -fsSL --max-time 300 -o "$TMP/$HY_ASSET" "$BASE/$HY_ASSET"
curl -fsSL --max-time 60 -o "$TMP/hashes.txt" "$BASE/hashes.txt"
WANT=$(grep -E "[ /]$HY_ASSET\$" "$TMP/hashes.txt" | awk '{print $1}')
GOT=$(sha256sum "$TMP/$HY_ASSET" | awk '{print $1}')
[ -n "$WANT" ] && [ "$WANT" = "$GOT" ] || die "checksum mismatch for $HY_ASSET - not installing"
install -m 755 "$TMP/$HY_ASSET" /usr/local/bin/hysteria

# ---------------------------------------------------------------- users, folders, settings
id hysteria >/dev/null 2>&1 || useradd --system --no-create-home --shell /usr/sbin/nologin hysteria
install -d -m 750 -o root -g hysteria /etc/hysteria
install -d -m 700 /etc/vpnstats "$OUT"
cat > /etc/vpnstats/env <<EOF
# hy2-vpn-kit settings used by the helper scripts (written by install.sh)
WAN=$WAN
PORT=$PORT
HOP_FROM=$HOP_FROM
HOP_TO=$HOP_TO
EOF
install -m 755 "$HERE/sbin/hysteria-hop4" "$HERE/sbin/hysteria-hop6" "$HERE/sbin/hysteria-v6-config" "$HERE/sbin/vpn-qr" "$HERE/sbin/vpn-new-ipv6" /usr/local/sbin/
install -m 644 "$HERE/network/99-hysteria.conf" /etc/sysctl.d/
sysctl -q -p /etc/sysctl.d/99-hysteria.conf

# ---------------------------------------------------------------- Hysteria2 config
say "creating certificate and passwords"
umask 027
openssl req -x509 -newkey ec -pkeyopt ec_paramgen_curve:prime256v1 -nodes -days 3650 \
  -keyout /etc/hysteria/server.key -out /etc/hysteria/server.crt \
  -subj "/CN=vpn" -addext "subjectAltName=DNS:vpn" 2>/dev/null
AUTH=$(openssl rand -hex 16); OBFS=$(openssl rand -hex 16); SECRET=$(openssl rand -hex 16)
PIN=$(openssl x509 -in /etc/hysteria/server.crt -noout -fingerprint -sha256 | cut -d= -f2)
cat > /etc/hysteria/config.yaml <<EOF
# VPN - Hysteria2 server (IPv4). Written by install.sh.
listen: 0.0.0.0:$PORT

tls:
  cert: /etc/hysteria/server.crt
  key: /etc/hysteria/server.key

auth:
  type: password
  password: $AUTH

obfs:
  type: salamander
  salamander:
    password: $OBFS

trafficStats:
  listen: 127.0.0.1:25413
  secret: $SECRET
EOF
chown root:hysteria /etc/hysteria/config.yaml /etc/hysteria/server.crt /etc/hysteria/server.key
chmod 640 /etc/hysteria/config.yaml /etc/hysteria/server.crt /etc/hysteria/server.key
(umask 077; echo "$SECRET" > /etc/vpnstats/hysteria-secret)
install -m 644 "$HERE/hysteria/hysteria-server.service" /etc/systemd/system/
umask 022

# ---------------------------------------------------------------- IPv6 backup
VPN6=""
if [ $WITH_IPV6 = 1 ]; then
  MAIN6=$(ip -6 addr show dev "$WAN" scope global | awk '/inet6/ && !/deprecated/{print $2; exit}')
  GW6=$(ip -6 route show default | awk '/via/{print $3; exit}')
  if [ -z "$MAIN6" ] || [ -z "$GW6" ]; then
    warn "no global IPv6 address or IPv6 gateway on $WAN - skipping the IPv6 backup"; WITH_IPV6=0
  else
    VPN6=$(python3 -c "import ipaddress,secrets,sys; n=ipaddress.ip_interface(sys.argv[1]).network; assert n.prefixlen<=64, 'need at least a /64'; print(n[secrets.randbits(n.max_prefixlen-n.prefixlen) | 1])" "$MAIN6") \
      || die "the server's IPv6 network is smaller than a /64 - run without --ipv6"
    PLEN=${MAIN6#*/}; MAIN6=${MAIN6%/*}
    say "IPv6 backup address: $VPN6 (main IPv6 $MAIN6 stays the server's own)"
    ip -6 addr add "$VPN6/$PLEN" dev "$WAN"
    echo "$VPN6" > /etc/vpnstats/vpn-ipv6
    if [ -d /etc/netplan ]; then
      MAC=$(cat "/sys/class/net/$WAN/address")
      cat > /etc/netplan/60-vpn-ipv6.yaml <<EOF
# Extra IPv6 address used only by the VPN (written by install.sh).
network:
  version: 2
  ethernets:
    $WAN:
      match:
        macaddress: "$MAC"
      addresses:
      - "$VPN6/$PLEN"
EOF
      chmod 600 /etc/netplan/60-vpn-ipv6.yaml
      netplan generate || warn "netplan generate failed - the IPv6 backup address may not survive a reboot"
    else
      warn "no netplan: add $VPN6/$PLEN to $WAN in your network settings so it survives a reboot"
    fi
    sed -e "s|__GW6__|$GW6|" -e "s|__WAN__|$WAN|" -e "s|__MAIN6__|$MAIN6|" \
      "$HERE/network/vpn-ipv6-src.service" > /etc/systemd/system/vpn-ipv6-src.service
    install -m 644 "$HERE/hysteria/hysteria-server-v6.service" /etc/systemd/system/
  fi
fi

# ---------------------------------------------------------------- WireGuard backup
if [ $WITH_WG = 1 ]; then
  if [ -e /etc/wireguard/wg0.conf ] && [ $FORCE = 0 ]; then
    warn "/etc/wireguard/wg0.conf exists - leaving WireGuard as it is"; WITH_WG=0
  else
    say "setting up WireGuard on UDP 443"
    install -d -m 700 /etc/wireguard
    umask 077
    SKEY=$(wg genkey); SPUB=$(echo "$SKEY" | wg pubkey)
    cat > /etc/wireguard/wg0.conf <<EOF
[Interface]
# Devices get 10.8.0.x and reach the internet through this server only.
Address = 10.8.0.1/24
ListenPort = 443
PrivateKey = $SKEY
PostUp = iptables -I FORWARD 1 -i wg0 -o $WAN -j ACCEPT; iptables -I FORWARD 1 -i $WAN -o wg0 -m conntrack --ctstate RELATED,ESTABLISHED -j ACCEPT; iptables -t nat -A POSTROUTING -s 10.8.0.0/24 -o $WAN -j MASQUERADE
PostDown = iptables -D FORWARD -i wg0 -o $WAN -j ACCEPT; iptables -D FORWARD -i $WAN -o wg0 -m conntrack --ctstate RELATED,ESTABLISHED -j ACCEPT; iptables -t nat -D POSTROUTING -s 10.8.0.0/24 -o $WAN -j MASQUERADE
EOF
    n=2
    for dev in phone laptop; do
      K=$(wg genkey); P=$(echo "$K" | wg pubkey); PSK=$(wg genpsk)
      printf '\n[Peer]\n# %s\nPublicKey = %s\nPresharedKey = %s\nAllowedIPs = 10.8.0.%s/32\n' "$dev" "$P" "$PSK" "$n" >> /etc/wireguard/wg0.conf
      for fam in 4 6; do
        if [ $fam = 4 ]; then EP="$IPV4:443"; SUF=""; else [ -n "$VPN6" ] || continue; EP="[$VPN6]:443"; SUF="-ipv6"; fi
        cat > "$OUT/wireguard-$dev$SUF.conf" <<EOF
[Interface]
PrivateKey = $K
Address = 10.8.0.$n/32
DNS = 1.1.1.1

[Peer]
PublicKey = $SPUB
PresharedKey = $PSK
Endpoint = $EP
AllowedIPs = 0.0.0.0/0, ::/0
PersistentKeepalive = 25
EOF
        qrencode -t png -s 8 -m 2 -o "$OUT/wireguard-$dev$SUF-qr.png" < "$OUT/wireguard-$dev$SUF.conf"
      done
      n=$((n+1))
    done
    umask 022
    install -m 644 "$HERE/network/99-wireguard.conf" /etc/sysctl.d/
    sysctl -q -p /etc/sysctl.d/99-wireguard.conf
  fi
fi

# ---------------------------------------------------------------- stats page
if [ $WITH_STATS = 1 ]; then
  say "installing the stats page"
  id vpnstats >/dev/null 2>&1 || useradd --system --no-create-home --shell /usr/sbin/nologin vpnstats
  install -d -m 755 /usr/local/lib/vpnstats /var/lib/vpnstats
  install -m 755 "$HERE/vpnstats/collect.py" "$HERE/vpnstats/serve.py" /usr/local/lib/vpnstats/
  install -m 644 "$HERE/vpnstats/index.html" /usr/local/lib/vpnstats/
  install -m 644 "$HERE/vpnstats/vpnstats-collect.service" "$HERE/vpnstats/vpnstats-web.service" /etc/systemd/system/
  systemctl enable --now vnstat >/dev/null 2>&1 || true
fi

# ---------------------------------------------------------------- start everything
say "starting services"
systemctl daemon-reload
systemctl enable --now hysteria-server >/dev/null 2>&1
if [ $WITH_IPV6 = 1 ]; then
  systemctl enable --now vpn-ipv6-src >/dev/null 2>&1 || warn "vpn-ipv6-src failed: the server's own IPv6 may now leave from the VPN address"
  systemctl enable --now hysteria-server-v6 >/dev/null 2>&1
fi
[ $WITH_WG = 1 ] && systemctl enable --now wg-quick@wg0 >/dev/null 2>&1
[ $WITH_STATS = 1 ] && systemctl enable --now vpnstats-collect vpnstats-web >/dev/null 2>&1
sleep 2

# ---------------------------------------------------------------- client links
link() {  # link HOST NAME
  printf 'hysteria2://%s@%s:%s/?mport=%s-%s&obfs=salamander&obfs-password=%s&sni=vpn&insecure=1&pinSHA256=%s&downmbps=%s#%s' \
    "$AUTH" "$1" "$PORT" "$HOP_FROM" "$HOP_TO" "$OBFS" "$PIN" "$DOWN" "$2"
}
umask 077
link "$IPV4" "Hysteria2" > "$OUT/hysteria2-link.txt"
qrencode -t png -s 8 -m 2 -o "$OUT/hysteria2-qr.png" "$(cat "$OUT/hysteria2-link.txt")"
if [ -n "$VPN6" ] && [ $WITH_IPV6 = 1 ]; then
  link "[$VPN6]" "Hysteria2-IPv6" > "$OUT/hysteria2-ipv6-link.txt"
  qrencode -t png -s 8 -m 2 -o "$OUT/hysteria2-ipv6-qr.png" "$(cat "$OUT/hysteria2-ipv6-link.txt")"
fi
echo "Created by install.sh on $(date -u '+%Y-%m-%d %H:%M UTC'). Keep these files private." > "$OUT/README.txt"
umask 022

# ---------------------------------------------------------------- report
echo
for s in hysteria-server hysteria-server-v6 wg-quick@wg0 vpnstats-collect vpnstats-web; do
  systemctl list-unit-files "$s.service" >/dev/null 2>&1 && systemctl is-enabled --quiet "$s" 2>/dev/null \
    && printf '  %-22s %s\n' "$s" "$(systemctl is-active "$s")"
done
echo
say "done. Your client files are in $OUT:"
ls -1 "$OUT" | sed 's/^/     /'
echo
echo "Scan this QR code in NekoBox / Hiddify (Android) or Shadowrocket (iPhone):"
qrencode -t ansiutf8 -m 1 "$(cat "$OUT/hysteria2-link.txt")"
echo "Show any QR code again later with:  vpn-qr   (vpn-qr list shows all profiles, e.g. vpn-qr ipv6, vpn-qr wireguard)"
[ $WITH_IPV6 = 1 ] && echo "IPv6 backup address blocked? Get a fresh one with:  vpn-new-ipv6   (then rescan: vpn-qr ipv6)"
echo "Windows: copy $OUT/hysteria2-link.txt to the PC and run setup.ps1 from the Windows package."
[ $WITH_STATS = 1 ] && echo "Stats page: open an SSH tunnel (ssh -L 8088:127.0.0.1:8088 root@$IPV4) and browse http://localhost:8088"
echo
warn "Security: anyone with these links can use your server. Also consider disabling SSH password login and installing fail2ban."

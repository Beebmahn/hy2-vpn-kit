#!/usr/bin/env python3
"""hy2-vpn-kit analytics collector: one always-running program (vpnstats-collect.service).

While a device is online it measures every second; with nothing online, every 30 seconds.
Counts data per VPN/device into hourly buckets (UTC hours, kept 45 days) plus all-time
totals. Writes /var/lib/vpnstats/live.json (small, every measurement) and stats.json
(full history, once a minute). It only counts bytes; it never records which sites are visited.
"""
import json
import os
import re
import shutil
import signal
import subprocess
import sys
import time
import urllib.request

DIR = "/var/lib/vpnstats"
STATE, FULL, LIVE = DIR + "/state.json", DIR + "/stats.json", DIR + "/live.json"
SECRET_FILE = "/etc/vpnstats/hysteria-secret"
HY_APIS = (("Hysteria2", "http://127.0.0.1:25413"), ("Hysteria2 (IPv6)", "http://127.0.0.1:25414"))
WAN = "eth0"
try:  # install.sh records the internet-facing network card here
    for _l in open("/etc/vpnstats/env"):
        if _l.startswith("WAN="):
            WAN = _l.split("=", 1)[1].strip()
except OSError:
    pass
KEEP_HOURS = 45 * 24
FAST, IDLE = 1, 30          # seconds between measurements: device online / nobody online
SLOW_EVERY = 60             # log scan, monthly counter, service status
SAVE_EVERY = 60             # history + state to disk
WG_NAMES = {"10.8.0.2/32": "WireGuard phone", "10.8.0.3/32": "WireGuard laptop"}


def run(*cmd):
    try:
        return subprocess.run(cmd, capture_output=True, text=True, timeout=20).stdout
    except Exception:
        return ""


def hy_get(api, path):
    try:
        req = urllib.request.Request(api + path, headers={"Authorization": SECRET})
        with urllib.request.urlopen(req, timeout=3) as r:
            return json.loads(r.read() or b"{}")
    except Exception:
        return None


def save_json(path, data, mode):
    tmp = path + ".tmp"
    with open(tmp, "w") as f:
        json.dump(data, f, separators=(",", ":"))
    os.chmod(tmp, mode)
    os.replace(tmp, path)


def delta(last, key, now):
    """Growth of a counter since the last reading; a counter that went down was reset."""
    before = last.get(key)
    last[key] = now
    if before is None:
        return 0
    return now - before if now >= before else now


def add(bucket, name, down, up):
    d, u = bucket.get(name, [0, 0])
    bucket[name] = [d + down, u + up]


def slow_checks(now):
    services = {}
    for unit, label in (("hysteria-server", "Hysteria2"), ("hysteria-server-v6", "Hysteria2 (IPv6)"),
                        ("wg-quick@wg0", "WireGuard"), ("vnstat", "Traffic counter")):
        out = run("systemctl", "show", unit, "-p", "ActiveState", "-p", "ActiveEnterTimestamp", "--timestamp=unix")
        info = dict(l.split("=", 1) for l in out.splitlines() if "=" in l)
        since = info.get("ActiveEnterTimestamp", "").lstrip("@")
        services[label] = {"state": info.get("ActiveState", "unknown"), "since": int(since) if since.isdigit() else None}
    connects, disconnects = [], 0
    for line in run("journalctl", "-u", "hysteria-server", "-u", "hysteria-server-v6", "--since", "-24h",
                    "--no-pager", "-o", "short-unix").splitlines():
        if '"addr": "127.0.0.1:' in line:
            continue  # tests run on the server itself, not a device
        if "client connected" in line:
            m = re.search(r'"tx": (\d+)', line)
            connects.append([int(float(line.split()[0])), int(m.group(1)) if m else 0])
        elif "client disconnected" in line:
            disconnects += 1
    month = None
    try:
        m = json.loads(run("vnstat", "-i", WAN, "--json", "m", "1"))["interfaces"][0]["traffic"]["month"][-1]
        month = {"year": m["date"]["year"], "month": m["date"]["month"], "in": m["rx"], "out": m["tx"]}
    except Exception:
        pass
    disk = shutil.disk_usage("/")
    return {"at": now, "services": services, "connects": connects, "disconnects": disconnects,
            "month": month, "disk_total": disk.total, "disk_used": disk.used}


def measure(st):
    """One measurement. Returns (live snapshot, devices online)."""
    now = time.time()
    last = st["last"]
    interval = max(0.5, now - last.get("time", now - 1))
    last["time"] = now
    hour = str(int(now) // 3600 * 3600)
    bucket = st["hours"].setdefault(hour, {})
    vpn_down = vpn_up = 0

    # Hysteria2 hands out bytes since the last read and clears them (one counter per instance:
    # IPv4 on 25413, IPv6 backup on 25414).
    # rx = sent to the device (its download), tx = received from it (its upload).
    online_hy = 0
    for name, api in HY_APIS:
        hy = hy_get(api, "/traffic?clear=1")
        if hy:
            down = sum(v.get("rx", 0) for v in hy.values())
            up = sum(v.get("tx", 0) for v in hy.values())
            add(bucket, name, down, up)
            add(st["total"], name, down, up)
            vpn_down, vpn_up = vpn_down + down, vpn_up + up
        on = hy_get(api, "/online")
        online_hy += sum(on.values()) if isinstance(on, dict) else 0

    # WireGuard, one call: peer lines are key, psk, endpoint, allowed-ips, handshake, rx, tx, keepalive.
    online_wg = 0
    for line in run("wg", "show", "wg0", "dump").splitlines()[1:]:
        p = line.split("\t")
        if len(p) < 8:
            continue
        key, allowed, handshake, rx, tx = p[0], p[3], int(p[4]), int(p[5]), int(p[6])
        name = WG_NAMES.get(allowed, "WireGuard " + allowed)
        down, up = delta(last, "wg_tx_" + key, tx), delta(last, "wg_rx_" + key, rx)
        add(bucket, name, down, up)
        add(st["total"], name, down, up)
        vpn_down, vpn_up = vpn_down + down, vpn_up + up
        if handshake and now - handshake < 180:
            online_wg += 1

    # Whole server (eth0): received = in, sent = out (what Contabo's fair use looks at).
    with open("/proc/net/dev") as f:
        for line in f:
            if line.strip().startswith(WAN + ":"):
                fields = line.split(":", 1)[1].split()
                srv_in, srv_out = delta(last, "eth_rx", int(fields[0])), delta(last, "eth_tx", int(fields[8]))
    add(bucket, "_server", srv_in, srv_out)
    add(st["total"], "_server", srv_in, srv_out)

    udp = [l.split()[1:] for l in open("/proc/net/snmp").read().splitlines() if l.startswith("Udp:")]
    drops_now = int(dict(zip(udp[0], udp[1])).get("RcvbufErrors", 0)) if len(udp) == 2 else 0
    bucket["_drops"] = bucket.get("_drops", 0) + delta(last, "udp_drops", drops_now)

    cpu = [int(x) for x in open("/proc/stat").readline().split()[1:8]]
    d_total = delta(last, "cpu_total", sum(cpu))
    d_idle = delta(last, "cpu_idle", cpu[3] + cpu[4])
    mem = {}
    for line in open("/proc/meminfo"):
        k, v = line.split(":")
        mem[k] = int(v.split()[0]) * 1024

    if now - st.get("slow", {}).get("at", 0) >= SLOW_EVERY:
        st["slow"] = slow_checks(now)
    slow = st["slow"]
    online = online_hy + online_wg
    live = {
        "generated": now,
        "since": st["since"],
        "interval": FAST if online else IDLE,
        "online": {"Hysteria2": online_hy, "WireGuard": online_wg},
        "live": {"vpn_down_bps": round(vpn_down * 8 / interval), "vpn_up_bps": round(vpn_up * 8 / interval),
                 "srv_out_bps": round(srv_out * 8 / interval), "srv_in_bps": round(srv_in * 8 / interval)},
        "total": st["total"],
        "hour": {hour: bucket},
        "brutal": slow["connects"][-1][1] * 8 if slow["connects"] else None,
        "connects": slow["connects"][-10:],
        "connects_24h": len(slow["connects"]),
        "disconnects_24h": slow["disconnects"],
        "services": slow["services"],
        "contabo_month": slow["month"],
        "server": {
            "cpu_pct": round(100 * (d_total - d_idle) / d_total) if d_total else None,
            "cores": os.cpu_count(), "load": os.getloadavg(),
            "mem_total": mem.get("MemTotal"), "mem_used": mem.get("MemTotal", 0) - mem.get("MemAvailable", 0),
            "disk_total": slow["disk_total"], "disk_used": slow["disk_used"],
            "uptime": int(float(open("/proc/uptime").read().split()[0])),
        },
    }
    return live, online


def save_all(st, live):
    cutoff = time.time() - KEEP_HOURS * 3600
    st["hours"] = {h: v for h, v in st["hours"].items() if int(h) >= cutoff}
    save_json(STATE, st, 0o600)
    full = dict(live, hours=st["hours"])
    full.pop("hour", None)
    save_json(FULL, full, 0o644)


def main():
    global SECRET
    SECRET = open(SECRET_FILE).read().strip()
    try:
        with open(STATE) as f:
            st = json.load(f)
    except Exception:
        st = {"since": int(time.time()), "hours": {}, "total": {}, "last": {}}
    st.pop("slow", None)
    st.setdefault("last", {}).pop("time", None)  # first speed reading starts fresh

    live = None

    def stop(*_):
        if live:
            save_all(st, live)
        sys.exit(0)
    signal.signal(signal.SIGTERM, stop)
    signal.signal(signal.SIGINT, stop)

    last_save = 0
    while True:
        started = time.time()
        try:
            live, online = measure(st)
            save_json(LIVE, live, 0o644)
            if started - last_save >= SAVE_EVERY:
                save_all(st, live)
                last_save = started
        except Exception as e:
            print("measurement failed:", e, file=sys.stderr, flush=True)
            online = 0
        wait = (FAST if online else IDLE) - (time.time() - started)
        time.sleep(max(0.05, wait))


if __name__ == "__main__":
    main()

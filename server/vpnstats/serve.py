#!/usr/bin/env python3
"""hy2-vpn-kit analytics page. Serves only the page and its data file, on private
addresses only: 127.0.0.1 (reached from the PC through SSH) and 10.8.0.1 (WireGuard)."""
import http.server
import sys
import threading
import time

PAGE = "/usr/local/lib/vpnstats/index.html"
DATA = "/var/lib/vpnstats/stats.json"
LIVE = "/var/lib/vpnstats/live.json"
PORT = 8088
ADDRESSES = ("127.0.0.1", "10.8.0.1")


class Handler(http.server.BaseHTTPRequestHandler):
    server_version = "vpnstats"
    sys_version = ""

    def do_GET(self):
        path = self.path.split("?", 1)[0]
        if path in ("/", "/index.html"):
            self.send_file(PAGE, "text/html; charset=utf-8")
        elif path == "/stats.json":
            self.send_file(DATA, "application/json")
        elif path == "/live.json":
            self.send_file(LIVE, "application/json")
        else:
            self.send_error(404)

    def send_file(self, path, ctype):
        try:
            with open(path, "rb") as f:
                body = f.read()
        except OSError:
            self.send_error(503, "No data yet")
            return
        self.send_response(200)
        self.send_header("Content-Type", ctype)
        self.send_header("Content-Length", str(len(body)))
        self.send_header("Cache-Control", "no-store")
        self.send_header("X-Content-Type-Options", "nosniff")
        self.end_headers()
        self.wfile.write(body)

    def log_message(self, *args):
        pass  # no access log


def serve(address):
    # 10.8.0.1 exists only while WireGuard is up: keep retrying until it does.
    while True:
        try:
            httpd = http.server.ThreadingHTTPServer((address, PORT), Handler)
            print(f"listening on {address}:{PORT}", flush=True)
            httpd.serve_forever()
        except OSError as e:
            print(f"{address}: {e}; retrying in 30 s", file=sys.stderr, flush=True)
            time.sleep(30)


if __name__ == "__main__":
    threads = [threading.Thread(target=serve, args=(a,), daemon=True) for a in ADDRESSES]
    for t in threads:
        t.start()
    for t in threads:
        t.join()

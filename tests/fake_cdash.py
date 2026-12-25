#!/usr/bin/env python3
"""Accepts CTest submissions like CDash does.

Usage: fake_cdash.py <port> [capture_dir]

/submit.php replies 200 with a build ID; any other path replies 200 without one,
like a wrong project or URL does. /reject.php replies 500.
When capture_dir is given, logs requests to capture_dir/requests.log and saves
submitted payloads under capture_dir/files/.
"""
import http.server
import os
import sys
import urllib.parse

CAPTURE_DIR = sys.argv[2] if len(sys.argv) > 2 else None
if CAPTURE_DIR:
    os.makedirs(os.path.join(CAPTURE_DIR, "files"), exist_ok=True)


class Handler(http.server.BaseHTTPRequestHandler):
    def do_PUT(self):
        length = int(self.headers.get("Content-Length", 0))
        payload = self.rfile.read(length) if length > 0 else b""
        if CAPTURE_DIR:
            with open(os.path.join(CAPTURE_DIR, "requests.log"), "a", encoding="utf-8") as f:
                f.write(f"{self.command} {self.path} {len(payload)}\n")
            parsed = urllib.parse.urlparse(self.path)
            qs = urllib.parse.parse_qs(parsed.query)
            fname = qs.get("FileName", [""])[0]
            if fname:
                safe = os.path.basename(fname)
                with open(os.path.join(CAPTURE_DIR, "files", safe), "wb") as f:
                    f.write(payload)
        build = "<buildId>7</buildId>" if self.path.startswith("/submit.php") else ""
        body = ('<cdash version="4.0"><status>OK</status><message></message>%s</cdash>' % build).encode()
        self.send_response(500 if self.path.startswith("/reject.php") else 200)
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    do_POST = do_PUT

    def log_message(self, *args):
        pass


class Server(http.server.ThreadingHTTPServer):
    allow_reuse_address = True


Server(("127.0.0.1", int(sys.argv[1])), Handler).serve_forever()

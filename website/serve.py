#!/usr/bin/env python3
"""Preview website/dist locally with the same response headers as production (read from deploy/headers.conf).

    python3 website/build.py && python3 website/serve.py [--port 8790]

Binds to 127.0.0.1 only. Mirrors nginx's `try_files $uri $uri/ =404` and its 404 page.
"""
import argparse
import functools
import http.server
import os
import re

HERE = os.path.dirname(os.path.abspath(__file__))
DIST = os.path.join(HERE, "dist")


def production_headers():
    text = open(os.path.join(HERE, "deploy", "headers.conf"), encoding="utf-8").read()
    return re.findall(r'^add_header\s+(\S+)\s+"([^"]*)"\s+always;', text, re.M)


class Handler(http.server.SimpleHTTPRequestHandler):
    headers_out = production_headers()

    def end_headers(self):
        for name, value in self.headers_out:
            self.send_header(name, value)
        super().end_headers()

    def send_error(self, code, message=None, explain=None):
        page = os.path.join(DIST, "404.html")
        if code == 404 and os.path.exists(page):
            body = open(page, "rb").read()
            self.send_response(404)
            self.send_header("Content-Type", "text/html; charset=utf-8")
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)
            return
        super().send_error(code, message, explain)


def main():
    ap = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    ap.add_argument("--port", type=int, default=8790)
    args = ap.parse_args()
    if not os.path.isdir(DIST):
        raise SystemExit("website/dist is missing: run python3 website/build.py first")
    server = http.server.ThreadingHTTPServer(("127.0.0.1", args.port), functools.partial(Handler, directory=DIST))
    print(f"AeroDeck website on http://127.0.0.1:{args.port}/ with {len(Handler.headers_out)} production headers")
    server.serve_forever()


if __name__ == "__main__":
    main()

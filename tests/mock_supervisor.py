"""Minimal stand-in for the Supervisor API used by bashio during s6 boot.

Serves the add-on options from /data/options.json and harmless defaults for
everything else, so the base image's init services and bashio::config work
outside Home Assistant.
"""

import json
from http.server import BaseHTTPRequestHandler, HTTPServer

OPTIONS = "/data/options.json"


class Handler(BaseHTTPRequestHandler):
    def _reply(self, data):
        body = json.dumps({"result": "ok", "data": data}).encode()
        self.send_response(200)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_GET(self):
        path = self.path.split("?")[0]
        if path == "/addons/self/options/config":
            with open(OPTIONS) as fp:
                return self._reply(json.load(fp))
        if path == "/addons/self/info":
            return self._reply(
                {"name": "Telegraf", "version": "test", "protected": False}
            )
        if path in ("/info", "/supervisor/info", "/core/info", "/os/info"):
            return self._reply({"timezone": "UTC", "version": "test"})
        return self._reply({})

    do_POST = do_GET

    def log_message(self, *args):
        pass


HTTPServer(("0.0.0.0", 80), Handler).serve_forever()

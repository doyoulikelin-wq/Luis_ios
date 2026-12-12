"""Hold a touch across XCTest's Home press on one explicitly selected iOS Simulator.

Run with --simulator, --axe and --port, and set GUIGUI_SIMULATOR_CONTACT_PORT
to that port in the UI test runner's environment. The normal API fixture is separate.
"""
import argparse
from http.server import BaseHTTPRequestHandler, HTTPServer
import json
import subprocess
from urllib.parse import urlsplit


class Contact:
    def __init__(self, simulator, axe):
        devices = json.loads(subprocess.check_output(["xcrun", "simctl", "list", "devices", "booted", "-j"]))
        if not any(d["udid"] == simulator for group in devices["devices"].values() for d in group):
            raise ValueError("Choose a booted simulator UDID")
        self.simulator = simulator
        self.axe = axe
        self.token = None
        self.point = None

    def touch(self, *args):
        output = subprocess.check_output([self.axe, "--output", "json", "touch", *args,
                                          "--udid", self.simulator, "--input-mode", "selected"], timeout=6)
        return json.loads(output)["data"]["result"]

    def hold(self, x, y):
        if self.token:
            raise ValueError("A contact is already down")
        self.point = (str(x), str(y))
        result = self.touch("--down", "-x", self.point[0], "-y", self.point[1])
        self.token = result["token"]
        self.point = (str(x + 16), str(y - 12))
        try:
            self.touch("--down", "--contact-token", self.token, "-x", self.point[0], "-y", self.point[1])
        except Exception:
            self.release()
            raise
        print("Touch down and moved; waiting for the system interruption", flush=True)

    def release(self):
        if self.token:
            self.touch("--up", "--contact-token", self.token, "-x", self.point[0], "-y", self.point[1])
            self.token = None
            print("Touch released after background transition", flush=True)


class Handler(BaseHTTPRequestHandler):
    def do_POST(self):
        parts = urlsplit(self.path).path.strip("/").split("/")
        try:
            if len(parts) == 3 and parts[0] == "hold":
                self.server.contact.hold(int(parts[1]), int(parts[2]))
            elif parts == ["release"]:
                self.server.contact.release()
            else:
                self.send_error(404)
                return
        except (ValueError, KeyError, subprocess.SubprocessError) as issue:
            self.send_error(409, str(issue))
            return
        self.send_response(200)
        self.end_headers()


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--simulator", required=True)
    parser.add_argument("--axe", required=True)
    parser.add_argument("--port", required=True, type=int)
    args = parser.parse_args()
    with HTTPServer(("127.0.0.1", args.port), Handler) as server:
        server.contact = Contact(args.simulator, args.axe)
        try:
            server.serve_forever()
        finally:
            server.contact.release()

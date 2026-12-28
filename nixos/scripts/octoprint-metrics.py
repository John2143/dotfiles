#!/usr/bin/env python3
"""Publish OctoPrint status as a node_exporter textfile.

Runs from octoprint-metrics.service on term. Login is OctoPrint's passive
autologin (accessControl.autologinLocal), so no API key is needed. OctoPrint
logs every login, so the session cookie is kept in $RUNTIME_DIRECTORY and a new
login happens only when OctoPrint answers 403 (first run, OctoPrint restart).

Any failure is reported as `octoprint_up 0` with exit status 0; a sampler that
does not run at all shows up as a stale textfile mtime.
"""

import http.cookiejar
import json
import os
import sys
import tempfile
import urllib.error
import urllib.request

BASE = "http://127.0.0.1:5000"
TIMEOUT = 5
OUTPUT = "/var/lib/node_exporter/textfile/octoprint.prom"
COOKIES = os.path.join(os.environ["RUNTIME_DIRECTORY"], "cookies.txt")
ERROR_STATES = {"Error", "Offline after error"}

HELP = {
    "octoprint_up": "1 if the OctoPrint API answered this sample.",
    "octoprint_connection_state": "Current printer connection state (label), always 1.",
    "octoprint_printer_connected": "1 if OctoPrint reports the printer operational.",
    "octoprint_printer_error": "1 if the printer or its connection is in an error state.",
    "octoprint_temperature_actual_celsius": "Measured heater temperature.",
    "octoprint_temperature_target_celsius": "Heater target temperature.",
    "octoprint_job_progress_percent": "Completion of the current job, 0-100.",
    "octoprint_job_print_time_seconds": "Elapsed print time of the current job.",
    "octoprint_job_print_time_left_seconds": "Estimated print time left.",
}


class Client:
    def __init__(self):
        self.jar = http.cookiejar.LWPCookieJar(COOKIES)
        try:
            self.jar.load(ignore_discard=True)
        except OSError:  # missing, or a LoadError from a half-written file
            pass
        self.opener = urllib.request.build_opener(
            urllib.request.ProxyHandler({}),
            urllib.request.HTTPCookieProcessor(self.jar),
        )

    def request(self, path, body=None, headers=None):
        req = urllib.request.Request(BASE + path, data=body, headers=headers or {})
        with self.opener.open(req, timeout=TIMEOUT) as response:
            return response.read()

    def get(self, path):
        return json.loads(self.request(path))

    def login(self):
        self.jar.clear()
        self.request("/")
        csrf = next(c.value for c in self.jar if c.name.startswith("csrf_token"))
        self.request(
            "/api/login",
            body=json.dumps({"passive": True}).encode(),
            headers={"Content-Type": "application/json", "X-CSRF-Token": csrf},
        )
        self.jar.save(ignore_discard=True)

    def connection(self):
        try:
            return self.get("/api/connection")
        except urllib.error.HTTPError as error:
            if error.code != 403:
                raise
        self.login()
        return self.get("/api/connection")

    def printer(self):
        """The printer resource, or None when the printer is not operational."""
        try:
            return self.get("/api/printer")
        except urllib.error.HTTPError as error:
            if error.code != 409:
                raise
        return None


def sample():
    """Return [(metric, labels, value)] for one successful sample."""
    client = Client()
    state = client.connection()["current"]["state"]
    printer = client.printer()
    progress = client.get("/api/job").get("progress") or {}

    error = state in ERROR_STATES
    temperatures = {}
    if printer is not None:
        temperatures = printer.get("temperature") or {}
        printer_state = printer.get("state") or {}
        flags = printer_state.get("flags") or {}
        error = error or bool(printer_state.get("error") or flags.get("error"))

    samples = [
        ("octoprint_up", {}, 1),
        ("octoprint_connection_state", {"state": state}, 1),
        ("octoprint_printer_connected", {}, int(printer is not None)),
        ("octoprint_printer_error", {}, int(error)),
    ]
    for kind in ("actual", "target"):
        for heater, values in temperatures.items():
            if heater != "history":
                samples.append(
                    (f"octoprint_temperature_{kind}_celsius", {"heater": heater}, values.get(kind))
                )
    samples += [
        ("octoprint_job_progress_percent", {}, progress.get("completion")),
        ("octoprint_job_print_time_seconds", {}, progress.get("printTime")),
        ("octoprint_job_print_time_left_seconds", {}, progress.get("printTimeLeft")),
    ]
    return [s for s in samples if isinstance(s[2], (int, float))]


def escape(value):
    return value.replace("\\", "\\\\").replace('"', '\\"').replace("\n", "\\n")


def render(samples):
    lines = []
    seen = set()
    for name, labels, value in samples:
        if name not in seen:
            seen.add(name)
            lines += [f"# HELP {name} {HELP[name]}", f"# TYPE {name} gauge"]
        text = ",".join(f'{key}="{escape(val)}"' for key, val in labels.items())
        lines.append(f"{name}{{{text}}} {value}" if text else f"{name} {value}")
    return "\n".join(lines) + "\n"


def publish(text):
    directory = os.path.dirname(OUTPUT)
    os.makedirs(directory, exist_ok=True)
    fd, tmp = tempfile.mkstemp(dir=directory, prefix=".octoprint.")
    try:
        with os.fdopen(fd, "w") as handle:
            handle.write(text)
        os.chmod(tmp, 0o644)
        os.replace(tmp, OUTPUT)
    except BaseException:
        os.unlink(tmp)
        raise


def main():
    try:
        samples = sample()
    except Exception as error:  # any failure means "OctoPrint is not usable"
        # "<4>" is the journal's warning-priority prefix.
        print(f"<4>octoprint-metrics: {type(error).__name__}: {error}", file=sys.stderr)
        samples = [("octoprint_up", {}, 0)]
    publish(render(samples))


if __name__ == "__main__":
    main()

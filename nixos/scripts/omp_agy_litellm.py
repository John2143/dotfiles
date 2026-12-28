"""Route `agy acp` inference through LiteLLM while keeping sign-in direct.

Installed as `omp-agy-litellm` and exported by the `omp` wrapper as
`PI_AGY_PATH`. Every invocation that is not `agy acp` (or that carries
`--login`) is exec'd straight to the real `agy`, so `omp login`,
`--version`, usage checks and OAuth refreshes still talk to Google.

For `agy acp` this process spawns a local HTTP forwarder that replaces
`CLOUD_CODE_URL`, then `execve`s `agy` in place (same PID, so omp keeps
supervising it). The forwarder strips nothing from the request except the
destination: `agy`'s Google OAuth bearer token is forwarded as
`Authorization`, and LiteLLM's `/antigravity/code-assist` route adds the
`x-litellm-api-key` (the editor key) and
`x-litellm-code-assist-upstream` so the call is logged in LiteLLM under
that key. Mirrors litellm v1.115.1
`litellm/proxy/client/cli/commands/antigravity_forwarder.py` and
`antigravity_setup.py`.

Never writes to stdout (agy's ACP stdio must stay clean); diagnostics go
to stderr. The API key is read from the agenix runtime keys file and is
never put in argv, the environment, stdout, or logs.
"""

from __future__ import annotations

import os
import re
import secrets
import shutil
import ssl
import subprocess
import sys
import time
from contextlib import closing, suppress
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from socket import SHUT_RD, socket
from threading import BoundedSemaphore, Thread, Timer
from typing import Final

import certifi
import httpx

_KEYS_FILE: Final = "/run/agenix/llm-runtime-keys"
_KEY_PREFIX: Final = "LITELLM_EDITOR_KEY="
_ENDPOINT: Final = "https://llm.2143.me/antigravity/code-assist"
_UPSTREAM_HEADER: Final = "x-litellm-code-assist-upstream"
_DAILY: Final = "daily-cloudcode-pa.googleapis.com"
_STANDARD: Final = "cloudcode-pa.googleapis.com"
_MAX_KEY_LENGTH: Final = 8192
_MAX_BODY: Final = 16 * 1024 * 1024
_POST_PATH: Final = re.compile(r"/v1internal:[a-zA-Z]+(?:\?alt=sse)?")
_GET_PATH: Final = re.compile(r"/v1internal/operations/[a-zA-Z0-9_-]{1,256}")
_REQUEST_HEADERS: Final = ("accept", "authorization", "content-type", "user-agent", "x-goog-api-client")
_RESPONSE_HEADERS: Final = ("content-type", "retry-after")
_MAX_CONNECTIONS: Final = 8
_HEADER_DEADLINE_SECONDS: Final = 5
_FORWARDER_FLAG: Final = "--omp-agy-forwarder"


class _Forwarder(ThreadingHTTPServer):
    def __init__(self, address: tuple[str, int], endpoint: str, key: str, client: httpx.Client, upstream_host: str) -> None:
        self.endpoint: Final = endpoint
        self.key: Final = key
        self.client: Final = client
        self.upstream_host: Final = upstream_host
        self.prefix: Final = "/" + secrets.token_urlsafe(24)
        self.slots: Final = BoundedSemaphore(_MAX_CONNECTIONS)
        super().__init__(address, _RelayHandler)

    def process_request(self, request: socket | tuple[bytes, socket], client_address: tuple[str, int]) -> None:
        if not self.slots.acquire(blocking=False):
            self.shutdown_request(request)
            return
        try:
            super().process_request(request, client_address)
        except BaseException:
            self.slots.release()
            raise

    def process_request_thread(self, request: socket | tuple[bytes, socket], client_address: tuple[str, int]) -> None:
        try:
            super().process_request_thread(request, client_address)
        finally:
            self.slots.release()


class _RelayHandler(BaseHTTPRequestHandler):
    server: _Forwarder  # pyright: ignore[reportIncompatibleVariableOverride]  # constructed only by _Forwarder
    request: socket
    protocol_version = "HTTP/1.1"

    def setup(self) -> None:
        self.request.settimeout(15)
        super().setup()
        self.header_deadline: Timer = Timer(_HEADER_DEADLINE_SECONDS, self._stop_reading_headers)
        self.header_deadline.start()

    def finish(self) -> None:
        self.header_deadline.cancel()
        super().finish()

    def _stop_reading_headers(self) -> None:
        with suppress(OSError):
            self.request.shutdown(SHUT_RD)

    def log_message(self, format: str, *args: object) -> None:
        return

    def do_POST(self) -> None:
        self._forward(_POST_PATH)

    def do_GET(self) -> None:
        self._forward(_GET_PATH)

    def _forward(self, path_pattern: re.Pattern[str]) -> None:
        self.close_connection = True
        path: Final = self.path.removeprefix(self.server.prefix)
        if path == self.path or path_pattern.fullmatch(path) is None:
            self.send_error(404)
            return
        if self.headers.get("Host") != f"127.0.0.1:{self.server.server_port}" or self.headers.get("Origin"):
            self.send_error(403)
            return
        authorizations: Final = self.headers.get_all("Authorization") or ()
        if len(authorizations) != 1 or not authorizations[0].lower().startswith("bearer "):
            self.send_error(401)
            return
        self.header_deadline.cancel()
        sizes: Final = self.headers.get_all("Content-Length") or ()
        missing_post_length: Final = self.command == "POST" and not sizes
        if self.headers.get("Transfer-Encoding") or len(sizes) > 1 or missing_post_length:
            self.send_error(411)
            return
        size_text: Final = sizes[0] if sizes else "0"
        if not size_text.isascii() or not size_text.isdecimal() or len(size_text) > 8:
            self.send_error(400)
            return
        size: Final = int(size_text)
        if size > _MAX_BODY:
            self.send_error(413)
            return
        body: Final = self.rfile.read(size)
        if len(body) != size:
            self.send_error(400)
            return
        self._send(path, body)

    def _send(self, path: str, body: bytes) -> None:
        headers: Final = {name: self.headers[name] for name in _REQUEST_HEADERS if self.headers.get(name) is not None}
        try:
            upstream: Final = self.server.client.send(
                self.server.client.build_request(
                    self.command,
                    self.server.endpoint + path,
                    headers={
                        **headers,
                        "x-litellm-api-key": self.server.key,
                        _UPSTREAM_HEADER: self.server.upstream_host,
                    },
                    content=body,
                ),
                stream=True,
            )
        except httpx.HTTPError:
            self.send_error(502)
            return
        with closing(upstream):
            self.send_response(upstream.status_code)
            reply_headers: Final = dict(upstream.headers.items())
            for name in _RESPONSE_HEADERS:
                if (value := reply_headers.get(name)) is not None:
                    self.send_header(name, value)
            self.send_header("Connection", "close")
            self.send_header("Transfer-Encoding", "chunked")
            self.end_headers()
            try:
                for chunk in upstream.iter_bytes():
                    self.wfile.write(f"{len(chunk):x}\r\n".encode() + chunk + b"\r\n")
                self.wfile.write(b"0\r\n\r\n")
            except (httpx.HTTPError, OSError):
                return


def _err(message: str) -> None:
    print(f"omp-agy-litellm: {message}", file=sys.stderr)


def _valid_key(key: str) -> bool:
    return bool(key) and len(key) <= _MAX_KEY_LENGTH and all(32 < ord(char) < 127 for char in key)


def _load_editor_key() -> str | None:
    try:
        with open(_KEYS_FILE, encoding="utf-8") as handle:
            for line in handle:
                line = line.strip()
                if line.startswith(_KEY_PREFIX):
                    key = line[len(_KEY_PREFIX):]
                    return key if _valid_key(key) else None
    except OSError:
        return None
    return None


def _find_real_agy() -> str | None:
    found = shutil.which("agy")
    if found is None:
        return None
    target = os.path.realpath(found)
    own = {os.path.realpath(path) for path in (sys.argv[0], __file__, sys.executable) if path}
    shim = os.environ.get("PI_AGY_PATH")
    if shim:
        own.add(os.path.realpath(shim))
    return None if target in own else found


def _resolve_upstream() -> str | None:
    url = os.environ.get("CLOUD_CODE_URL")
    if not url:
        return _DAILY
    host = url.rstrip("/")
    if host == f"https://{_DAILY}":
        return _DAILY
    if host == f"https://{_STANDARD}":
        return _STANDARD
    return None


def _parent_main(args: list[str]) -> int:
    real_agy = _find_real_agy()
    if real_agy is None:
        _err("real agy binary not found on PATH")
        return 1
    if not args or args[0] != "acp" or "--login" in args:
        os.execv(real_agy, [real_agy, *args])
    if _load_editor_key() is None:
        _err(f"LITELLM_EDITOR_KEY missing or invalid in {_KEYS_FILE}")
        return 1
    upstream = _resolve_upstream()
    if upstream is None:
        _err("CLOUD_CODE_URL must point to a supported Google Code Assist host")
        return 1
    read_fd, write_fd = os.pipe()
    try:
        subprocess.Popen(
            [
                sys.executable,
                os.path.abspath(__file__),
                _FORWARDER_FLAG,
                upstream,
                str(os.getpid()),
                str(write_fd),
            ],
            pass_fds=(write_fd,),
            close_fds=True,
            stdin=subprocess.DEVNULL,
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
        )
    except OSError as error:
        os.close(read_fd)
        os.close(write_fd)
        _err(f"could not start forwarder: {error}")
        return 1
    os.close(write_fd)
    with os.fdopen(read_fd, encoding="utf-8") as reader:
        local_url = reader.readline().strip()
    if not local_url.startswith("http://127.0.0.1:"):
        _err("forwarder did not start")
        return 1
    env = {
        name: value
        for name, value in os.environ.items()
        if not name.startswith("AGY_LLM_GATEWAY_") and name != "LITELLM_PROXY_API_KEY"
    }
    env["CLOUD_CODE_URL"] = local_url
    os.execve(real_agy, [real_agy, *args], env)
    return 1


def _worker_main(argv: list[str]) -> int:
    if len(argv) != 3:
        return 1
    upstream, parent_pid_text, notify_fd_text = argv
    if upstream not in (_DAILY, _STANDARD):
        return 1
    try:
        parent_pid = int(parent_pid_text)
        notify_fd = int(notify_fd_text)
    except ValueError:
        return 1
    os.environ.pop("SSLKEYLOGFILE", None)
    key = _load_editor_key()
    if key is None:
        with suppress(OSError):
            os.close(notify_fd)
        return 1
    try:
        trust = ssl.create_default_context(cafile=os.environ.get("AGY_CA_CERT") or certifi.where())
    except OSError:
        with suppress(OSError):
            os.close(notify_fd)
        return 1
    with (
        httpx.Client(
            verify=trust, trust_env=False, follow_redirects=False, timeout=httpx.Timeout(120, connect=5)
        ) as client,
        _Forwarder(("127.0.0.1", 0), _ENDPOINT, key, client, upstream) as server,
    ):
        worker = Thread(target=server.serve_forever, daemon=True)
        worker.start()
        local_url = f"http://127.0.0.1:{server.server_port}{server.prefix}"
        try:
            os.write(notify_fd, (local_url + "\n").encode())
        except OSError:
            return 1
        finally:
            with suppress(OSError):
                os.close(notify_fd)
        try:
            while os.getppid() == parent_pid:
                time.sleep(0.5)
        finally:
            server.shutdown()
            worker.join()
    return 0


def _main() -> int:
    if len(sys.argv) > 1 and sys.argv[1] == _FORWARDER_FLAG:
        return _worker_main(sys.argv[2:])
    return _parent_main(sys.argv[1:])


if __name__ == "__main__":
    sys.exit(_main())

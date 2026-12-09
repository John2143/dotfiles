#!/usr/bin/env python3
"""Noctalia pixel-stream producer for Home Assistant cameras.

The shell never sees a video codec: this process pulls the camera's HLS stream
from Home Assistant, decodes it with ffmpeg, and publishes RGBA frames over the
Noctalia pixel-stream protocol (SOCK_SEQPACKET + memfd buffers).

Protocol (little-endian uint32 fields):
  shell  -> companion  HELLO   (1, 1)
  shell  -> companion  REQUEST (2, 0)
  companion -> shell   BUFFER  (1, id, width, height) + one SCM_RIGHTS fd
  companion -> shell   FRAME   (2, id)

The companion starts no shell and writes nothing outside its socket directory.
"""

import argparse
import array
import fcntl
import mmap
import os
from pathlib import Path
import signal
import socket
import struct
import subprocess
import sys
import tempfile
import threading
import time

MAX_PIXELS = 4_194_304


def log(message):
    print(message, file=sys.stderr, flush=True)


class Child:
    """An ffmpeg decode pipeline whose stdout is raw RGBA frames."""

    def __init__(self, argv):
        self.log = tempfile.TemporaryFile()
        self.process = subprocess.Popen(
            argv,
            stdin=subprocess.DEVNULL,
            stdout=subprocess.PIPE,
            stderr=self.log,
        )

    def error(self):
        size = os.fstat(self.log.fileno()).st_size
        return os.pread(self.log.fileno(), 4096, max(0, size - 4096)).decode("utf-8", "replace").strip()

    def stop(self):
        if self.process.poll() is None:
            self.process.send_signal(signal.SIGTERM)
            try:
                self.process.wait(timeout=2)
            except subprocess.TimeoutExpired:
                self.process.kill()
                self.process.wait()
        if self.process.stdout is not None:
            self.process.stdout.close()
        self.log.close()


class FrameServer:
    def __init__(self, path, url, width, height, fps, logfile):
        if not (0 < width <= 4096 and 0 < height <= 4096 and width * height <= MAX_PIXELS):
            raise ValueError("invalid frame size")
        self.path = Path(path)
        self.width = width
        self.height = height
        self.logfile = Path(logfile)
        self.fps = fps
        self.stopped = threading.Event()
        self.started = time.monotonic()
        self.condition = threading.Condition()
        self.latest = None
        self.version = 0
        self.child = None
        self.client = None
        self.command = [
            "ffmpeg",
            "-hide_banner",
            "-loglevel", "error",
            "-nostdin",
            "-fflags", "nobuffer",
            "-flags", "low_delay",
            # Start from the newest HLS segment instead of ffmpeg's default
            # three-segments-back, and read at native rate so frames arrive
            # paced rather than in one burst per segment.
            "-live_start_index", "0",
            "-re",
            "-i", url,
            "-an",
            "-vf", f"scale={width}:{height}:flags=bilinear",
            "-pix_fmt", "rgba",
            "-f", "rawvideo",
            "-",
        ]

        self.path.parent.mkdir(parents=True, exist_ok=True)
        self.server = socket.socket(socket.AF_UNIX, socket.SOCK_SEQPACKET)
        try:
            self.bind()
            os.chmod(self.path, 0o600)
            self.identity = self.path.lstat()
            self.server.listen(1)
            self.server.settimeout(0.25)
        except Exception:
            self.server.close()
            raise

        Path(f"{self.path}.pid").write_text(f"{os.getpid()}\n")
        self.capture_thread = threading.Thread(target=self.capture, daemon=True)
        self.server_thread = threading.Thread(target=self.serve, daemon=True)
        self.capture_thread.start()
        self.server_thread.start()

    def bind(self):
        # A previous companion that died without cleaning up leaves a socket file
        # nobody listens on; replace it. A live one refuses our test connection.
        if self.path.exists():
            probe = socket.socket(socket.AF_UNIX, socket.SOCK_SEQPACKET)
            try:
                probe.connect(str(self.path))
            except OSError:
                self.path.unlink(missing_ok=True)
            else:
                probe.close()
                raise RuntimeError(f"another companion already serves {self.path}")
        self.server.bind(str(self.path))

    def capture(self):
        size = self.width * self.height * 4
        while not self.stopped.is_set():
            child = None
            try:
                child = Child(self.command)
                self.child = child
                if self.logfile:
                    self.logfile.write_text(f"started {' '.join(self.command)}\n")
                while not self.stopped.is_set():
                    pixels = child.process.stdout.read(size)
                    if len(pixels) != size:
                        break
                    with self.condition:
                        first = self.latest is None
                        self.latest = pixels
                        self.version += 1
                        self.condition.notify_all()
                    if first:
                        log("first frame decoded")
                detail = child.error()
                child.stop()
                self.child = None
            except (OSError, ValueError) as error:
                if child is not None:
                    child.stop()
                    self.child = None
                detail = str(error)
            if self.stopped.is_set():
                return
            if self.logfile:
                self.logfile.write_text(f"decode ended: {detail or 'no output'}\n")
            log(detail or "video capture stopped")
            # A dead decoder is fatal: the panel's watchdog notices the missing
            # socket and restarts the feed with a fresh stream URL.
            self.stopped.set()
            with self.condition:
                self.condition.notify_all()
            return

    def receive(self, client):
        while not self.stopped.is_set():
            try:
                data, ancillary, flags, _ = client.recvmsg(8, socket.CMSG_SPACE(16), socket.MSG_CMSG_CLOEXEC)
            except socket.timeout:
                continue
            for level, kind, value in ancillary:
                if level == socket.SOL_SOCKET and kind == socket.SCM_RIGHTS:
                    descriptors = array.array("i")
                    descriptors.frombytes(value[: len(value) // descriptors.itemsize * descriptors.itemsize])
                    for descriptor in descriptors:
                        os.close(descriptor)
            if len(data) != 8 or ancillary or flags & (socket.MSG_TRUNC | socket.MSG_CTRUNC):
                return None
            return struct.unpack("<II", data)
        return None

    def stream(self, client):
        if self.receive(client) != (1, 1):
            return
        size = self.width * self.height * 4
        descriptor = os.memfd_create("noctalia-camera", os.MFD_CLOEXEC | os.MFD_ALLOW_SEALING)
        try:
            os.ftruncate(descriptor, size)
            fcntl.fcntl(descriptor, fcntl.F_ADD_SEALS, fcntl.F_SEAL_SHRINK | fcntl.F_SEAL_GROW | fcntl.F_SEAL_SEAL)
            interval = 1.0 / max(1, self.fps)
            last_sent = 0.0
            with mmap.mmap(descriptor, size, access=mmap.ACCESS_WRITE) as buffer:
                sent, attached = -1, False
                while self.receive(client) == (2, 0):
                    with self.condition:
                        self.condition.wait_for(
                            lambda: self.stopped.is_set() or (self.latest is not None and sent != self.version)
                        )
                        if self.stopped.is_set():
                            return
                        pixels, sent = self.latest, self.version
                    # The decoder can deliver a segment's frames in one burst; keep
                    # the display near the target rate and always show the newest.
                    delay = interval - (time.monotonic() - last_sent)
                    if delay > 0 and self.stopped.wait(delay):
                        return
                    with self.condition:
                        pixels = self.latest
                        sent = self.version
                    last_sent = time.monotonic()
                    buffer[:] = pixels
                    if not attached:
                        message = struct.pack("<IIII", 1, 0, self.width, self.height)
                        rights = [(socket.SOL_SOCKET, socket.SCM_RIGHTS, array.array("i", [descriptor]))]
                        if client.sendmsg([message], rights) != len(message):
                            return
                        attached = True
                    if client.send(struct.pack("<II", 2, 0)) != 8:
                        return
        finally:
            os.close(descriptor)

    def serve(self):
        while not self.stopped.is_set():
            try:
                client, _ = self.server.accept()
            except socket.timeout:
                continue
            except OSError:
                return
            with client:
                credentials = client.getsockopt(socket.SOL_SOCKET, socket.SO_PEERCRED, struct.calcsize("3i"))
                if struct.unpack("3i", credentials)[1] != os.geteuid():
                    continue
                self.client = client
                client.settimeout(0.25)
                try:
                    self.stream(client)
                except (OSError, ValueError):
                    pass
                finally:
                    self.client = None

    def stop(self):
        self.stopped.set()
        with self.condition:
            self.condition.notify_all()
        client = self.client
        if client is not None:
            try:
                client.shutdown(socket.SHUT_RDWR)
            except OSError:
                pass
        self.server.close()
        child = self.child
        if child is not None and child.process.poll() is None:
            child.process.terminate()
        self.capture_thread.join(timeout=3)
        self.server_thread.join(timeout=2)
        Path(f"{self.path}.pid").unlink(missing_ok=True)
        try:
            current = self.path.lstat()
            if (current.st_dev, current.st_ino) == (self.identity.st_dev, self.identity.st_ino):
                self.path.unlink()
        except FileNotFoundError:
            pass


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--path", required=True, help="pixel-stream socket path")
    parser.add_argument("--url", required=True, help="HLS playlist URL from Home Assistant")
    parser.add_argument("--width", type=int, required=True)
    parser.add_argument("--height", type=int, required=True)
    parser.add_argument("--fps", type=int, default=12)
    parser.add_argument("--log", default="", help="optional log file path")
    args = parser.parse_args(argv)

    try:
        server = FrameServer(args.path, args.url, args.width, args.height, max(1, args.fps), args.log)
    except Exception as error:
        log(f"cannot start: {error}")
        return 1

    def shutdown(signum, _frame):
        # Only flag it here: the main loop runs the joinable cleanup, because a
        # signal handler that blocks in join() leaves the shell waiting on it.
        log(f"signal {signum}, stopping")
        server.stopped.set()
        with server.condition:
            server.condition.notify_all()

    signal.signal(signal.SIGTERM, shutdown)
    signal.signal(signal.SIGINT, shutdown)
    # A stream that never produces a frame is as dead as one that stops: give
    # the decoder 15 s, then let the panel's watchdog restart with a fresh URL.
    first_frame_deadline = server.started + 15
    while not server.stopped.is_set():
        if server.latest is None and time.monotonic() > first_frame_deadline:
            log("no frame decoded in 15 s, stopping")
            server.stopped.set()
            with server.condition:
                server.condition.notify_all()
            break
        time.sleep(0.25)
    server.stop()
    return 0


if __name__ == "__main__":
    sys.exit(main())

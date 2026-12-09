#!/usr/bin/env python3
"""Noctalia pixel-stream producer for Home Assistant cameras.

The shell never sees a video codec: this process asks Home Assistant for a
WebRTC session on the camera (``camera/webrtc/offer`` over the authenticated
websocket, served by the go2rtc instance Home Assistant embeds), receives the
H264 track, and republishes its frames over the Noctalia pixel-stream protocol
(SOCK_SEQPACKET + memfd buffers).

HLS is deliberately not used. Home Assistant serves low-latency HLS with 8 s
segments, and ffmpeg waits for a whole segment before it can start, so the
picture runs 10-15 s behind live. That is unworkable for pan/tilt, where the
drag has to be judged against what the camera sees now.

Protocol (little-endian uint32 fields):
  shell  -> companion  HELLO   (1, 1)
  shell  -> companion  REQUEST (2, 0)
  companion -> shell   BUFFER  (1, id, width, height) + one SCM_RIGHTS fd
  companion -> shell   FRAME   (2, id)

Frames are published at their native size; the shell scales them into the
control's box with its ``fit`` option.

The token comes in through NOCTALIA_HA_TOKEN (environment; /proc/PID/environ is
readable only by the owning user, unlike world-readable cmdline).
"""

import argparse
import array
import asyncio
import fcntl
import json
import mmap
import os
from pathlib import Path
import signal
import socket
import struct
import sys
import threading
import time

MAX_PIXELS = 4_194_304


def log(message):
    print(message, file=sys.stderr, flush=True)


class FrameServer:
    """Serves the newest RGBA frame to Noctalia over a unix socket."""

    def __init__(self, path, fps, logfile):
        self.path = Path(path)
        self.fps = max(1, fps)
        self.logfile = Path(logfile) if logfile else None
        self.stopped = threading.Event()
        self.condition = threading.Condition()
        self.latest = None
        self.version = 0
        self.client = None
        self.started = time.monotonic()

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
        if self.logfile:
            self.logfile.write_text("waiting for the first frame\n")
        self.server_thread = threading.Thread(target=self.serve, daemon=True)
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

    def publish(self, pixels, width, height):
        """Hand a decoded frame to the serving thread (call from any thread)."""
        if width <= 0 or height <= 0 or width * height > MAX_PIXELS:
            return
        with self.condition:
            self.latest = (pixels, width, height)
            self.version += 1
            self.condition.notify_all()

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

    def attach(self, client, width, height):
        """Allocate the shared buffer and send BUFFER for it."""
        size = width * height * 4
        descriptor = os.memfd_create("noctalia-camera", os.MFD_CLOEXEC | os.MFD_ALLOW_SEALING)
        os.ftruncate(descriptor, size)
        fcntl.fcntl(descriptor, fcntl.F_ADD_SEALS, fcntl.F_SEAL_SHRINK | fcntl.F_SEAL_GROW | fcntl.F_SEAL_SEAL)
        message = struct.pack("<IIII", 1, 0, width, height)
        rights = [(socket.SOL_SOCKET, socket.SCM_RIGHTS, array.array("i", [descriptor]))]
        if client.sendmsg([message], rights) != len(message):
            os.close(descriptor)
            return None, None
        return descriptor, mmap.mmap(descriptor, size, access=mmap.ACCESS_WRITE)

    def stream(self, client):
        if self.receive(client) != (1, 1):
            return
        descriptor, buffer, size = None, None, None
        interval = 1.0 / self.fps
        last_sent = 0.0
        sent = -1
        try:
            while self.receive(client) == (2, 0):
                with self.condition:
                    self.condition.wait_for(
                        lambda: self.stopped.is_set() or (self.latest is not None and sent != self.version)
                    )
                    if self.stopped.is_set():
                        return
                    pixels, width, height = self.latest
                    sent = self.version
                # Hold the display near the target rate and always show the
                # newest frame, even when the camera bursts several at once.
                delay = interval - (time.monotonic() - last_sent)
                if delay > 0 and self.stopped.wait(delay):
                    return
                with self.condition:
                    if self.latest is None:
                        continue
                    pixels, width, height = self.latest
                    sent = self.version
                last_sent = time.monotonic()
                if (width, height) != size:
                    if buffer is not None:
                        buffer.close()
                    if descriptor is not None:
                        os.close(descriptor)
                    descriptor, buffer = self.attach(client, width, height)
                    if buffer is None:
                        return
                    size = (width, height)
                buffer[:] = pixels
                if client.send(struct.pack("<II", 2, 0)) != 8:
                    return
        finally:
            if buffer is not None:
                buffer.close()
            if descriptor is not None:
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
        self.server_thread.join(timeout=2)
        Path(f"{self.path}.ready").unlink(missing_ok=True)
        Path(f"{self.path}.pid").unlink(missing_ok=True)
        try:
            current = self.path.lstat()
            if (current.st_dev, current.st_ino) == (self.identity.st_dev, self.identity.st_ino):
                self.path.unlink()
        except FileNotFoundError:
            pass


class Feed:
    """One Home Assistant WebRTC session for one camera."""

    def __init__(self, entity, ws_url, token, server, fps):
        self.entity = entity
        self.ws_url = ws_url
        self.token = token
        self.server = server
        self.fps = max(1, fps)
        self.stopped = asyncio.Event()
        self.failed = threading.Event()
        self.pc = None
        self.session = None
        self.reader = None
        self.first_frame_logged = False
        self.last_frame = time.monotonic()

    async def run(self):
        import websockets
        from aiortc import RTCPeerConnection, RTCConfiguration, RTCSessionDescription

        async with websockets.connect(
            self.ws_url, max_size=None, ping_interval=20, ping_timeout=20, close_timeout=5
        ) as ws:
            await ws.recv()
            await ws.send(json.dumps({"type": "auth", "access_token": self.token}))
            auth = json.loads(await ws.recv())
            if auth.get("type") != "auth_ok":
                raise RuntimeError("Home Assistant rejected the token")

            pc = RTCPeerConnection(RTCConfiguration(iceServers=[]))
            self.pc = pc
            pc.addTransceiver("video", direction="recvonly")

            @pc.on("track")
            def on_track(track):
                if track.kind == "video":
                    self.reader = asyncio.ensure_future(self.read(track))

            @pc.on("connectionstatechange")
            def on_state():
                if pc.connectionState in ("failed", "closed"):
                    log(f"connection {pc.connectionState}")
                    self.failed.set()

            offer = await pc.createOffer()
            await pc.setLocalDescription(offer)
            await ws.send(
                json.dumps(
                    {
                        "id": 1,
                        "type": "camera/webrtc/offer",
                        "entity_id": self.entity,
                        "offer": pc.localDescription.sdp,
                    }
                )
            )
            async for raw in ws:
                if self.stopped.is_set():
                    break
                message = json.loads(raw)
                event = message.get("event")
                if not isinstance(event, dict):
                    continue
                kind = event.get("type")
                if kind == "answer":
                    await pc.setRemoteDescription(RTCSessionDescription(sdp=event["answer"], type="answer"))
                elif kind == "session":
                    self.session = event.get("session_id")
                elif kind == "candidate":
                    # go2rtc connects to the candidates in our offer, so its
                    # trickled candidates are normally not needed; add them when
                    # they parse and ignore them otherwise.
                    self.add_candidate(event.get("candidate") or {})
                elif kind == "error":
                    raise RuntimeError(event.get("message") or event.get("code") or "webrtc error")

    def add_candidate(self, candidate):
        from aiortc.rtcicetransport import RTCIceCandidate

        sdp = candidate.get("candidate")
        if not sdp:
            return
        parts = sdp.split()
        if parts and parts[0].startswith("candidate:"):
            parts[0] = parts[0].split(":", 1)[1]
        if len(parts) < 8 or parts[6] != "typ":
            return
        try:
            parsed = RTCIceCandidate(
                component=int(parts[1]),
                foundation=parts[0],
                ip=parts[4],
                port=int(parts[5]),
                priority=int(parts[3]),
                protocol=parts[2],
                type=parts[7],
                sdpMid=candidate.get("sdpMid"),
                sdpMLineIndex=candidate.get("sdpMLineIndex"),
            )
            asyncio.ensure_future(self.pc.addIceCandidate(parsed))
        except (ValueError, IndexError):
            pass

    async def read(self, track):
        interval = 1.0 / self.fps
        last_sent = 0.0
        try:
            while not self.stopped.is_set():
                frame = await track.recv()
                now = time.monotonic()
                self.last_frame = now
                if now - last_sent < interval:
                    continue
                last_sent = now
                pixels = frame.to_ndarray(format="rgba")
                self.server.publish(pixels.tobytes(), pixels.shape[1], pixels.shape[0])
                if not self.first_frame_logged:
                    self.first_frame_logged = True
                    log(f"first frame {pixels.shape[1]}x{pixels.shape[0]}")
                    # The panel shows "Connecting" until this marker appears, so
                    # a blank frame box is never mistaken for a dead camera.
                    try:
                        Path(f"{self.server.path}.ready").write_text("1\n")
                    except OSError:
                        pass
        except Exception as error:  # noqa: BLE001 - any track failure ends the feed
            if not self.stopped.is_set():
                log(f"track ended: {error}")
                self.failed.set()

    async def close(self):
        if self.pc is not None:
            try:
                await self.pc.close()
            except Exception:  # noqa: BLE001
                pass


async def monitor(feed, session, startup_timeout):
    """Watch the feed until it stops on purpose, fails, or goes quiet.

    Returns True when a signal asked us to stop, False for every other ending
    (the caller turns that into a non-zero exit for the panel's watchdog).
    """
    deadline = time.monotonic() + startup_timeout
    while not feed.stopped.is_set():
        if session.done():
            # The signalling loop raised (auth, a WebRTC error event) or ended;
            # there is nothing left to wait for.
            error = None if session.cancelled() else session.exception()
            log(f"webrtc session ended: {error or 'closed'}")
            return False
        if feed.failed.is_set():
            log("webrtc session failed")
            return False
        if feed.first_frame_logged:
            if time.monotonic() - feed.last_frame > 20:
                log("no frame for 20 s, stopping")
                return False
        elif time.monotonic() > deadline:
            log(f"no frame within {startup_timeout:.0f} s, stopping")
            return False
        try:
            await asyncio.wait_for(feed.stopped.wait(), timeout=0.25)
        except asyncio.TimeoutError:
            pass
    return True


async def amain(args):
    token = os.environ.get("NOCTALIA_HA_TOKEN", "")
    if not token:
        log("NOCTALIA_HA_TOKEN is not set")
        return 2
    ws_url = os.environ.get("NOCTALIA_HA_WS", "")
    if not ws_url:
        log("NOCTALIA_HA_WS is not set")
        return 2

    server = FrameServer(args.path, args.fps, args.log)
    feed = Feed(args.entity, ws_url, token, server, args.fps)
    loop = asyncio.get_running_loop()
    for signum in (signal.SIGTERM, signal.SIGINT):
        loop.add_signal_handler(signum, lambda s=signum: (log(f"signal {s}, stopping"), feed.stopped.set()))

    session = asyncio.ensure_future(feed.run())
    healthy = False
    try:
        healthy = await monitor(feed, session, args.startup_timeout)
    finally:
        feed.stopped.set()
        session.cancel()
        await asyncio.gather(session, return_exceptions=True)
        await feed.close()
        server.stop()
    return 0 if healthy else 1


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--path", required=True, help="pixel-stream socket path")
    parser.add_argument("--entity", required=True, help="camera entity id")
    parser.add_argument("--fps", type=int, default=15)
    parser.add_argument("--startup-timeout", type=float, default=25.0)
    parser.add_argument("--log", default="", help="optional log file path")
    args = parser.parse_args(argv)
    return asyncio.run(amain(args))


if __name__ == "__main__":
    sys.exit(main())

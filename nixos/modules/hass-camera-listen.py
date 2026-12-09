#!/usr/bin/env python3
"""Plays a Home Assistant camera's audio track over PulseAudio.

The companion opens an audio-only WebRTC session (`hass_webrtc.CameraCall`), and
forwards the decoded PCM to `paplay --raw` on stdin. The process is the player:
it calls setsid() so the wrapper's `kill -TERM -<pid>` reaches paplay as well,
writes <playing> once the first frame reached paplay, and removes both markers
when it exits. Killing it is therefore an instant stop.

The token comes in through NOCTALIA_HA_TOKEN and NOCTALIA_HA_WS (environment),
never argv, so it does not appear in ps.
"""

import argparse
import asyncio
import os
from pathlib import Path
import signal
import subprocess
import sys

from hass_webrtc import CameraCall

FRAME_TIMEOUT = 25.0


class Player:
    """Feeds interleaved s16 PCM to one paplay process."""

    def __init__(self, playing):
        self.playing = Path(playing)
        self.process = None
        self.resampler = None
        self.rate_key = None

    def write(self, frame):
        # aiortc's Opus decoder already emits packed s16/48 kHz, but PCMU/PCMA
        # fallbacks and any future codec must reach paplay as interleaved s16.
        # PyAV audio has no frame.reformat(), so AudioResampler is the converter;
        # it passes an already-s16 packed frame through unchanged.
        key = (frame.sample_rate, frame.layout.name)
        if self.resampler is None or self.rate_key != key:
            from av import AudioResampler

            self.resampler = AudioResampler(
                format="s16", layout=frame.layout.name, rate=frame.sample_rate
            )
            self.rate_key = key
        for converted in self.resampler.resample(frame):
            self.write_pcm(converted)

    def write_pcm(self, frame):
        if self.process is None:
            self.process = subprocess.Popen(
                [
                    "paplay",
                    "--raw",
                    "--format", "s16le",
                    "--rate", str(frame.sample_rate),
                    "--channels", str(frame.layout.nb_channels),
                    "--latency-msec", "150",
                ],
                stdin=subprocess.PIPE,
                bufsize=0,
            )
            self.playing.write_text("1\n")
        if self.process.poll() is not None:
            raise RuntimeError(f"paplay exited with {self.process.returncode}")
        # Packed s16 `to_ndarray()` is (1, samples * channels), so tobytes() is
        # exactly the interleaved PCM paplay expects.
        self.process.stdin.write(frame.to_ndarray().tobytes())

    def stop(self):
        if self.process is not None and self.process.poll() is None:
            try:
                self.process.stdin.close()
            except OSError:
                pass
            self.process.terminate()
            try:
                self.process.wait(timeout=2)
            except subprocess.TimeoutExpired:
                self.process.kill()
        self.playing.unlink(missing_ok=True)


async def amain(args):
    token = os.environ.get("NOCTALIA_HA_TOKEN", "")
    ws_url = os.environ.get("NOCTALIA_HA_WS", "")
    if not token or not ws_url:
        print("NOCTALIA_HA_TOKEN/NOCTALIA_HA_WS are not set", file=sys.stderr)
        return 2
    try:
        os.setsid()
    except OSError:
        # Already a process-group leader: the wrapper's group kill still works.
        pass

    player = Player(args.playing)
    started = asyncio.Event()
    stop = asyncio.Event()
    track_failed = asyncio.Event()
    loop = asyncio.get_running_loop()
    for signum in (signal.SIGTERM, signal.SIGINT):
        loop.add_signal_handler(signum, stop.set)

    async def pump(track):
        try:
            while not stop.is_set():
                player.write(await track.recv())
                started.set()
        except Exception as error:  # noqa: BLE001 - any track error ends playback
            # A stop signal tears the session down under the writer; that is not
            # a failure and must not poison the exit code or the log.
            if not stop.is_set():
                print(f"audio ended: {error or type(error).__name__}", file=sys.stderr)
                track_failed.set()
            stop.set()

    call = CameraCall(
        args.entity,
        ws_url,
        token,
        ("audio",),
        on_track=lambda track: asyncio.ensure_future(pump(track)),
    )

    async def watch_session():
        await call.closed.wait()
        stop.set()

    healthy = False
    watcher = None
    try:
        try:
            await call.connect()
        except Exception as error:  # noqa: BLE001 - auth or offer failure
            print(f"cannot start: {error or type(error).__name__}", file=sys.stderr)
            return 1
        watcher = asyncio.ensure_future(watch_session())
        try:
            await asyncio.wait_for(started.wait(), FRAME_TIMEOUT)
        except asyncio.TimeoutError:
            print(f"no audio within {FRAME_TIMEOUT:.0f} s, stopping", file=sys.stderr)
            return 1
        await stop.wait()
        healthy = not track_failed.is_set() and not call.closed.is_set()
    finally:
        if watcher is not None:
            watcher.cancel()
            await asyncio.gather(watcher, return_exceptions=True)
        await call.close()
        player.stop()
        Path(args.pidfile).unlink(missing_ok=True)
    return 0 if healthy else 1


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--entity", required=True)
    parser.add_argument("--pidfile", required=True)
    parser.add_argument("--playing", required=True)
    args = parser.parse_args(argv)
    return asyncio.run(amain(args))


if __name__ == "__main__":
    sys.exit(main())

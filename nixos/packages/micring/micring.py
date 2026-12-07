"""micring: a rolling mic + app-audio buffer, holds, and voxtype transcription.

The daemon runs `pw-record` with autoconnect off and links ports into it with
`pw-link`: the chosen microphone into input_FL, the selected application
playback streams into input_FR (PipeWire sums links into one port). It writes
raw s16 stereo 48 kHz into 10-second segments in tmpfs, keeping about five
minutes, so a transcription can reach into the past.

Nothing here creates a sink or source, and nothing changes a default device:
the recorder is an ordinary recording stream that is linked by hand.

Stdlib only. Everything else it shells out to is on the PATH prefixed below.
"""

import argparse
import datetime
import json
import os
import shutil
import signal
import sqlite3
import subprocess
import sys
import threading
import time
import wave
from pathlib import Path

os.environ["PATH"] = "@RUNTIME_PATH@:" + os.environ.get("PATH", "")

RATE = 48000
CHANNELS = 2
FRAME = 4  # s16 stereo
BPS = RATE * FRAME  # 192000 bytes per second
CHUNK = 19200  # 100 ms

SEG_SECONDS = 10
SEG_BYTES = SEG_SECONDS * BPS
MAX_CLIP = 300
RING_KEEP_MS = (MAX_CLIP + SEG_SECONDS) * 1000
GAP_MS = 1000
JOIN_TOL_MS = 250
STALL_MS = 5000
HOLD_MAX_S = 10800
LOCK_WAIT_S = 1800
HOLD_MIN_FREE = 3 * 1024**3

RUNTIME = Path(os.environ.get("XDG_RUNTIME_DIR") or f"/run/user/{os.getuid()}")
RUN = RUNTIME / "micring"
RING = RUN / "ring"
STATE = RUN / "state.json"
HOLD_STATE = RUN / "hold.json"
LOCK = RUN / "transcribing"
CONF = (
    Path(os.environ.get("XDG_STATE_HOME") or Path.home() / ".local" / "state")
    / "micring"
    / "sources.json"
)
CACHE = Path(os.environ.get("XDG_CACHE_HOME") or Path.home() / ".cache") / "micring"
HOLDROOT = CACHE / "hold"
CLIPDIR = Path.home() / "Recordings" / "micring"
INDEX = CLIPDIR / "index.jsonl"
VIEWER_DIR = Path("@VIEWER_DIR@")
MEETINGS = Path.home() / ".local" / "share" / "voxtype" / "meetings"

DEFAULT_SOURCES = {"mic": "default", "apps": ["discord", "TeamSpeak"]}
APP_COLORS = ["teal", "peach", "blue", "green", "pink", "yellow", "sky", "red"]
SOURCE_TITLE = {"microphone": "You", "loopback": "Remote", "unknown": "Unknown"}
RECORD_PROPS = {
    "node.name": "micring",
    "node.description": "micring recorder",
    "media.name": "micring",
    "node.autoconnect": False,
    "node.always-process": True,
}


def now_ms():
    return int(time.time() * 1000)


def die(msg):
    raise SystemExit(f"micring: {msg}")


def write_json(path, obj):
    path.parent.mkdir(parents=True, exist_ok=True)
    tmp = path.with_name(f"{path.name}.tmp{os.getpid()}")
    tmp.write_text(json.dumps(obj))
    os.replace(tmp, path)


def read_json(path, default=None):
    try:
        return json.loads(Path(path).read_text())
    except (OSError, ValueError):
        return default


def copy_to_clipboard(data):
    """wl-copy, bounded and detached from our stdio.

    wl-copy forks a daemon that keeps serving the selection; it inherits our
    stdout, so a caller piping this command's output would wait forever for an
    EOF that never comes. Its output goes to /dev/null for that reason.
    """
    if isinstance(data, str):
        data = data.encode()
    try:
        subprocess.run(
            ["wl-copy"],
            input=data,
            check=False,
            timeout=5,
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
        )
    except (OSError, subprocess.TimeoutExpired):
        pass


def notify(msg, urgency="normal"):
    try:
        subprocess.run(
            ["notify-send", "-a", "micring", "-u", urgency, "micring", msg],
            check=False,
            capture_output=True,
            timeout=5,
        )
    except OSError:
        pass


def fmt_secs(seconds):
    seconds = max(0, int(seconds))
    hours, rem = divmod(seconds, 3600)
    minutes, secs = divmod(rem, 60)
    if hours:
        return f"{hours}:{minutes:02d}:{secs:02d}"
    return f"{minutes}:{secs:02d}"


def clock(ms):
    return datetime.datetime.fromtimestamp(ms / 1000).strftime("%H:%M:%S")


def load_sources():
    conf = read_json(CONF, None)
    if not isinstance(conf, dict):
        if CONF.exists():
            print(f"micring: unreadable {CONF}, using defaults", file=sys.stderr)
        conf = dict(DEFAULT_SOURCES)
    conf.setdefault("mic", "default")
    if not isinstance(conf.get("apps"), list):
        conf["apps"] = list(DEFAULT_SOURCES["apps"])
    return conf


def voxtype_bin():
    path = shutil.which("voxtype")
    if not path:
        die("voxtype not found on PATH")
    return path


# --- segments -----------------------------------------------------------------


def list_segments(directory):
    """[(start_ms, path, length_ms)] for seg-<start>.raw files, oldest first."""
    out = []
    try:
        names = os.listdir(directory)
    except OSError:
        return out
    for name in names:
        if not name.startswith("seg-") or not name.endswith(".raw"):
            continue
        try:
            start = int(name[4:-4])
        except ValueError:
            continue
        path = Path(directory) / name
        try:
            size = path.stat().st_size
        except OSError:
            continue
        out.append((start, path, size // FRAME * 1000 // RATE))
    out.sort()
    return out


def assemble_wav(segments, from_ms, to_ms, out_path):
    """Stream the range into a 2ch/16bit/48k WAV, padding gaps with silence."""
    total = round((to_ms - from_ms) * RATE / 1000)
    tol = JOIN_TOL_MS * RATE // 1000
    written = 0
    out_path.parent.mkdir(parents=True, exist_ok=True)
    with wave.open(str(out_path), "wb") as wav:
        wav.setnchannels(CHANNELS)
        wav.setsampwidth(2)
        wav.setframerate(RATE)
        for start, path, length in segments:
            if written >= total:
                break
            if start + length <= from_ms or start >= to_ms:
                continue
            want = round((start - from_ms) * RATE / 1000)
            if want - written > tol:
                # Written in one-second blocks: a long hole (a suspend, a
                # stalled recorder) must not allocate its whole width at once.
                silence = want - written
                while silence > 0:
                    block = min(silence, RATE)
                    wav.writeframes(b"\0" * block * FRAME)
                    silence -= block
                written = want
            skip = 0
            if written - want > tol:
                skip = written - want
            if want < 0:
                skip = max(skip, -want)
            try:
                size = path.stat().st_size
                remaining = min(size // FRAME - skip, total - written)
            except OSError:
                continue
            if remaining <= 0:
                continue
            with open(path, "rb") as f:
                f.seek(skip * FRAME)
                while remaining > 0:
                    block = f.read(min(remaining, RATE) * FRAME)
                    if not block:
                        break
                    wav.writeframes(block)
                    frames = len(block) // FRAME
                    remaining -= frames
                    written += frames
    return from_ms, round(written * 1000 / RATE)


def ring_window(seconds):
    segments = list_segments(RING)
    if not segments:
        die("Nothing buffered yet")
    to_ms = segments[-1][0] + segments[-1][2]
    from_ms = max(to_ms - int(seconds) * 1000, segments[0][0])
    if to_ms - from_ms < 2000:
        die("Nothing buffered yet")
    return segments, from_ms, to_ms


# --- PipeWire -----------------------------------------------------------------


def pw_snapshot():
    out = subprocess.run(
        ["pw-dump"], capture_output=True, text=True, check=True
    ).stdout
    nodes, ports, links = {}, {}, {}
    for obj in json.loads(out):
        kind = obj.get("type")
        info = obj.get("info") or {}
        # Keys are strings: the port ids handed to pw-link are strings, so
        # mixing int and str keys made every port lookup miss.
        if kind == "PipeWire:Interface:Node":
            nodes[str(obj["id"])] = info.get("props") or {}
        elif kind == "PipeWire:Interface:Port":
            ports[str(obj["id"])] = {
                "dir": info.get("direction"),
                "props": info.get("props") or {},
            }
        elif kind == "PipeWire:Interface:Link":
            links[str(obj["id"])] = {
                "out": str(info.get("output-port-id")),
                "in": str(info.get("input-port-id")),
            }
    return {"nodes": nodes, "ports": ports, "links": links}


def default_source_name():
    try:
        out = subprocess.run(
            ["pw-metadata", "-n", "default"], capture_output=True, text=True
        ).stdout
    except OSError:
        return None
    # The line looks like
    #   update: id:0 key:'default.audio.source' value:'{"name":"..."}' type:'...'
    # so the JSON is decoded from its opening brace rather than up to the next
    # quote, which would land on the type field's quote.
    for line in out.splitlines():
        if "default.audio.source" not in line:
            continue
        at = line.find("value:'")
        if at < 0:
            continue
        rest = line[at + len("value:'"):]
        brace = rest.find("{")
        if brace < 0:
            continue
        try:
            value, _ = json.JSONDecoder().raw_decode(rest[brace:])
        except ValueError:
            continue
        if isinstance(value, dict) and value.get("name"):
            return value["name"]
    return None


def prop(snap, port, key):
    return snap["ports"][port]["props"].get(key)


# --- transcription lock -------------------------------------------------------


def pid_alive(pid):
    try:
        os.kill(int(pid), 0)
        return True
    except ProcessLookupError:
        return False
    except (PermissionError, ValueError, TypeError):
        return True


def acquire_lock(label, wait):
    deadline = time.monotonic() + LOCK_WAIT_S
    while True:
        try:
            fd = os.open(str(LOCK), os.O_CREAT | os.O_EXCL | os.O_WRONLY, 0o600)
        except FileExistsError:
            current = read_json(LOCK, None)
            pid = current.get("pid") if isinstance(current, dict) else None
            if not pid or not pid_alive(pid):
                LOCK.unlink(missing_ok=True)
                continue
            if not wait:
                die("Already transcribing")
            if time.monotonic() > deadline:
                die("Already transcribing (timed out waiting)")
            time.sleep(2)
            continue
        with os.fdopen(fd, "w") as handle:
            json.dump(
                {
                    "pid": os.getpid(),
                    "label": label,
                    "chunks_done": 0,
                    "chunks_total": 0,
                    "position_ms": 0,
                    "duration_ms": 0,
                },
                handle,
            )
        return


def release_lock():
    LOCK.unlink(missing_ok=True)


def update_progress(event):
    current = read_json(LOCK, None)
    if not isinstance(current, dict):
        return
    for key in ("chunks_done", "chunks_total", "position_ms", "duration_ms"):
        if event.get(key) is not None:
            current[key] = event[key]
    try:
        write_json(LOCK, current)
    except OSError:
        pass


def run_import(wav_path, from_ms, title, kind):
    """Import a WAV as a voxtype meeting; returns the outcome or None."""
    vox = voxtype_bin()
    RUN.mkdir(parents=True, exist_ok=True)
    err = RUN / f"import-{os.getpid()}.err"
    started = datetime.datetime.fromtimestamp(from_ms / 1000).astimezone()
    cmd = [
        vox,
        "meeting",
        "import",
        str(wav_path),
        "--channels",
        "mic,loopback",
        "--diarization",
        "hybrid",
        "--title",
        title,
        "--date",
        started.isoformat(timespec="seconds"),
        "--json",
    ]
    outcome = None
    with open(err, "w") as errfh:
        proc = subprocess.Popen(
            cmd, stdout=subprocess.PIPE, stderr=errfh, text=True, bufsize=1
        )
        assert proc.stdout is not None
        for line in proc.stdout:
            line = line.strip()
            if not line:
                continue
            try:
                event = json.loads(line)
            except ValueError:
                continue
            if event.get("event") == "progress":
                update_progress(event)
            elif event.get("event") == "imported":
                outcome = event
        code = proc.wait()
    try:
        tail = err.read_text()[-300:]
    except OSError:
        tail = ""
    err.unlink(missing_ok=True)
    if code != 0 or outcome is None:
        notify(f"Transcription failed: {tail}", urgency="critical")
        die(f"transcription failed: {tail}")
    if int(outcome.get("segments") or 0) == 0:
        subprocess.run(
            [vox, "meeting", "delete", str(outcome["meeting_id"]), "--force"],
            capture_output=True,
        )
        notify("No speech found")
        return None
    CLIPDIR.mkdir(parents=True, exist_ok=True)
    row = {
        "meeting_id": outcome.get("meeting_id"),
        "title": outcome.get("title") or title,
        "folder": outcome.get("folder"),
        "started_at": outcome.get("started_at") or started.isoformat(),
        "duration_ms": outcome.get("duration_ms"),
        "segments": outcome.get("segments"),
        "kind": kind,
    }
    with open(INDEX, "a") as handle:
        handle.write(json.dumps(row) + "\n")
    return outcome


def index_rows():
    try:
        text = INDEX.read_text()
    except OSError:
        return []
    rows = []
    for line in text.splitlines():
        line = line.strip()
        if not line:
            continue
        try:
            row = json.loads(line)
        except ValueError:
            continue
        if isinstance(row, dict) and row.get("meeting_id"):
            rows.append(row)
    return rows


def find_meeting_folder(meeting_id):
    for row in index_rows():
        if str(row.get("meeting_id")) == str(meeting_id) and row.get("folder"):
            return Path(row["folder"])
    try:
        folders = sorted(MEETINGS.iterdir())
    except OSError:
        return None
    for folder in folders:
        meta = read_json(folder / "meeting.json", None)
        if isinstance(meta, dict) and str(meta.get("id")) == str(meeting_id):
            return folder
    return None


# --- daemon -------------------------------------------------------------------


class Daemon:
    def __init__(self):
        self.seg = None
        self.seg_path = None
        self.seg_start = 0
        self.seg_bytes = 0
        self.last_data_ms = now_ms()
        self.hold = None
        self.proc = None
        self.running = True
        self.signalled = False
        self.lock = threading.Lock()
        self.mic_info = None
        self.apps_linked = []

    def open_segment(self, start_ms):
        self.seg_start = int(start_ms)
        self.seg_path = RING / f"seg-{self.seg_start}.raw"
        self.seg = open(self.seg_path, "wb")
        self.seg_bytes = 0

    def close_segment(self):
        if self.seg is None:
            return
        try:
            self.seg.flush()
            self.seg.close()
        except OSError:
            pass
        path = self.seg_path
        self.seg = None
        self.seg_path = None
        self.seg_bytes = 0
        if self.hold:
            try:
                shutil.copyfile(path, Path(self.hold["dir"]) / path.name)
            except OSError:
                pass
        cutoff = now_ms() - RING_KEEP_MS
        for seg_start, seg_path, seg_len in list_segments(RING):
            if seg_start + seg_len < cutoff:
                try:
                    seg_path.unlink()
                except OSError:
                    pass

    def handle(self, data):
        size = len(data)
        stamp = now_ms()
        with self.lock:
            if self.seg is None:
                self.open_segment(stamp - size * 1000 // BPS)
            expected = self.seg_start + (self.seg_bytes + size) * 1000 // BPS
            if stamp - expected > GAP_MS:
                self.close_segment()
                self.open_segment(stamp - size * 1000 // BPS)
            offset = 0
            while offset < size:
                room = SEG_BYTES - self.seg_bytes
                take = min(room, size - offset)
                self.seg.write(data[offset:offset + take])
                self.seg_bytes += take
                self.last_data_ms = stamp
                offset += take
                if self.seg_bytes >= SEG_BYTES:
                    following = self.seg_start + SEG_SECONDS * 1000
                    self.close_segment()
                    self.open_segment(following)

    def reader(self):
        assert self.proc is not None and self.proc.stdout is not None
        while self.running:
            data = self.proc.stdout.read(CHUNK)
            if not data:
                break
            try:
                self.handle(data)
            except OSError:
                break

    def ring_bytes(self):
        total = 0
        for _, path, _ in list_segments(RING):
            try:
                total += path.stat().st_size
            except OSError:
                pass
        return total

    def hold_step(self):
        current = read_json(HOLD_STATE, None)
        if not isinstance(current, dict) or not current.get("id"):
            self.hold = None
            return
        directory = Path(current["dir"])
        if current.get("state") == "stopping":
            self.finalize_hold(current, directory)
            return
        if self.hold and self.hold.get("id") == current["id"]:
            if now_ms() - int(current["since_ms"]) > HOLD_MAX_S * 1000:
                current["state"] = "stopping"
                write_json(HOLD_STATE, current)
                subprocess.Popen(
                    [sys.argv[0], "hold", "stop"],
                    start_new_session=True,
                    stdout=subprocess.DEVNULL,
                    stderr=subprocess.DEVNULL,
                )
            return
        directory.mkdir(parents=True, exist_ok=True)
        try:
            shutil.copyfile(HOLD_STATE, directory / "hold.json")
        except OSError:
            pass
        for start, path, length in list_segments(RING):
            if start + length > int(current["since_ms"]):
                try:
                    shutil.copyfile(path, directory / path.name)
                except OSError:
                    pass
        self.hold = dict(current)

    def finalize_hold(self, current, directory):
        directory.mkdir(parents=True, exist_ok=True)
        try:
            shutil.copyfile(HOLD_STATE, directory / "hold.json")
        except OSError:
            pass
        if self.seg is not None:
            following = self.seg_start + SEG_SECONDS * 1000
            self.close_segment()
            self.open_segment(following)
        for start, path, length in list_segments(RING):
            if start + length > int(current["since_ms"]):
                target = directory / path.name
                if not target.exists():
                    try:
                        shutil.copyfile(path, target)
                    except OSError:
                        pass
        (directory / "complete").touch()
        HOLD_STATE.unlink(missing_ok=True)
        self.hold = None

    def sync_links(self, conf, snap):
        recorder = None
        for nid, props in snap["nodes"].items():
            if props.get("media.class") != "Stream/Input/Audio":
                continue
            if str(props.get("application.process.id")) == str(self.proc.pid):
                recorder = str(nid)
                break
        if recorder is None:
            for nid, props in snap["nodes"].items():
                if (
                    props.get("media.class") == "Stream/Input/Audio"
                    and props.get("node.name") == "micring"
                ):
                    recorder = str(nid)
                    break
        if recorder is None:
            return
        inputs = {}
        for pid, info in snap["ports"].items():
            if str(info["props"].get("node.id")) != recorder:
                continue
            if info["dir"] == "input":
                inputs[info["props"].get("audio.channel")] = str(pid)
        front_left = inputs.get("FL")
        front_right = inputs.get("FR")
        if front_left is None or front_right is None:
            return
        desired = set()

        mic_name = conf.get("mic") or "default"
        if mic_name == "default":
            mic_name = default_source_name()
        for nid, props in snap["nodes"].items():
            if mic_name and props.get("node.name") == mic_name:
                self.mic_info = {
                    "name": mic_name,
                    "description": props.get("node.description") or mic_name,
                }
                captures = [
                    str(pid)
                    for pid, info in snap["ports"].items()
                    if str(info["props"].get("node.id")) == str(nid)
                    and info["dir"] == "output"
                    and str(info["props"].get("port.name", "")).startswith("capture_")
                    and not info["props"].get("port.monitor")
                ]
                pick = None
                for pid in captures:
                    if prop(snap, pid, "audio.channel") in ("FL", "MONO"):
                        pick = pid
                        break
                if pick is None and captures:
                    pick = captures[0]
                if pick:
                    desired.add((pick, front_left))
                break

        selected = {str(name).lower() for name in conf.get("apps") or []}
        for nid, props in snap["nodes"].items():
            if props.get("media.class") != "Stream/Output/Audio":
                continue
            names = {
                str(props.get("application.name", "")).lower(),
                str(props.get("application.process.binary", "")).lower(),
            }
            if not (names & selected):
                continue
            label = props.get("application.name") or props.get("node.name")
            if label:
                self.apps_linked.append(str(label))
            for pid, info in snap["ports"].items():
                if str(info["props"].get("node.id")) != str(nid):
                    continue
                if info["dir"] != "output":
                    continue
                if not str(info["props"].get("port.name", "")).startswith("output_"):
                    continue
                desired.add((str(pid), front_right))

        existing = set()
        for link_id, link in snap["links"].items():
            if link["in"] not in (front_left, front_right):
                continue
            pair = (str(link["out"]), str(link["in"]))
            existing.add(pair)
            if pair not in desired:
                subprocess.run(
                    ["pw-link", "-d", str(link_id)], capture_output=True, check=False
                )
        for output, sink in sorted(desired - existing):
            subprocess.run(
                ["pw-link", output, sink], capture_output=True, check=False
            )

    def write_state(self, conf):
        buffered = min(round(self.ring_bytes() / BPS, 1), MAX_CLIP)
        state = {
            "pid": self.proc.pid,
            "mic": self.mic_info,
            "apps_selected": list(conf.get("apps") or []),
            "apps_linked": sorted(set(self.apps_linked)),
            "buffered_s": buffered,
            "last_data_ms": self.last_data_ms,
            "hold": (self.hold or {}).get("id"),
            "updated": int(time.time()),
        }
        try:
            write_json(STATE, state)
        except OSError:
            pass

    def tick(self):
        conf = load_sources()
        self.mic_info = None
        self.apps_linked = []
        try:
            snap = pw_snapshot()
        except (OSError, subprocess.CalledProcessError, ValueError):
            snap = None
        if snap:
            self.sync_links(conf, snap)
        with self.lock:
            self.hold_step()
        self.write_state(conf)

    def reconciler(self):
        while self.running:
            try:
                self.tick()
            except Exception as exc:  # keep the recorder alive whatever happens
                print(f"micring: reconcile: {exc}", file=sys.stderr)
            time.sleep(2)

    def run(self):
        RUN.mkdir(parents=True, exist_ok=True)
        RING.mkdir(parents=True, exist_ok=True)
        for path in RING.glob("seg-*.raw"):
            path.unlink(missing_ok=True)
        pending = read_json(HOLD_STATE, None)
        if not (isinstance(pending, dict) and pending.get("id")) and HOLDROOT.exists():
            leftovers = [
                d
                for d in sorted(HOLDROOT.iterdir())
                if d.is_dir() and not (d / "complete").exists()
            ]
            if leftovers:
                notify(
                    f"Unfinished hold {leftovers[-1].name}: "
                    f"run micring hold transcribe {leftovers[-1].name}"
                )
        cmd = [
            "pw-record",
            "-a",
            "--format",
            "s16",
            "--rate",
            str(RATE),
            "--channels",
            str(CHANNELS),
            "--channel-map",
            "FL,FR",
            "-P",
            json.dumps(RECORD_PROPS),
            "-",
        ]
        self.proc = subprocess.Popen(cmd, stdout=subprocess.PIPE)

        def stop(signum, frame):
            self.signalled = True
            self.running = False
            try:
                self.proc.terminate()
            except OSError:
                pass

        signal.signal(signal.SIGTERM, stop)
        signal.signal(signal.SIGINT, stop)
        threading.Thread(target=self.reader, daemon=True).start()
        threading.Thread(target=self.reconciler, daemon=True).start()
        code = self.proc.wait()
        self.running = False
        with self.lock:
            if self.seg is not None:
                try:
                    self.seg.close()
                except OSError:
                    pass
                self.seg = None
        STATE.unlink(missing_ok=True)
        if self.signalled:
            return 0
        print(f"micring: pw-record exited with {code}", file=sys.stderr)
        return 1


# --- status -------------------------------------------------------------------


def service_active():
    try:
        if (
            subprocess.run(
                ["systemctl", "--user", "is-active", "--quiet", "micring.service"],
                check=False,
            ).returncode
            == 0
        ):
            return True
    except OSError:
        pass
    # A daemon started by hand (no unit, as in the pre-switch checks) still
    # counts as running while its pid lives.
    state = read_json(STATE, None)
    return isinstance(state, dict) and pid_alive(state.get("pid"))


def status_dict():
    state = read_json(STATE, None)
    if not isinstance(state, dict):
        state = {}
    hold_state = read_json(HOLD_STATE, None)
    active = service_active()
    holding = isinstance(hold_state, dict) and bool(hold_state.get("id")) and active
    lock_state = read_json(LOCK, None)
    transcribing = isinstance(lock_state, dict) and pid_alive(lock_state.get("pid"))

    if transcribing:
        cls = "transcribing"
    elif not active:
        cls = "stopped"
    elif state and now_ms() - int(state.get("last_data_ms") or 0) > STALL_MS:
        cls = "stalled"
    elif holding:
        cls = "holding"
    else:
        cls = "recording"

    text = ""
    if holding:
        text = fmt_secs((now_ms() - int(hold_state["since_ms"])) / 1000)

    lines = []
    buffered = float(state.get("buffered_s") or 0)
    if cls == "transcribing":
        label = lock_state.get("label") or "clip"
        total = int(lock_state.get("chunks_total") or 0)
        if total:
            lines.append(
                f"micring: transcribing {label} — chunk {lock_state.get('chunks_done', 0)}"
                f" of ~{total} ({fmt_secs(int(lock_state.get('position_ms') or 0) / 1000)}"
                f" of {fmt_secs(int(lock_state.get('duration_ms') or 0) / 1000)})"
            )
        else:
            lines.append(f"micring: transcribing {label} — starting")
    elif cls == "stopped":
        lines.append("micring: off")
    elif cls == "stalled":
        silence = (now_ms() - int(state.get("last_data_ms") or 0)) / 1000
        lines.append(f"micring: no audio for {int(silence)}s — recorder stalled")
    elif cls == "holding":
        since = clock(int(hold_state["since_ms"]))
        lines.append(f"micring: holding since {since} (right-click: stop & transcribe)")
    else:
        lines.append(f"micring: recording ({fmt_secs(buffered)} buffered)")

    if active:
        mic = state.get("mic") or {}
        lines.append(f"mic: {mic.get('description') or 'none'}")
        selected = ", ".join(state.get("apps_selected") or []) or "none"
        linked = ", ".join(state.get("apps_linked") or []) or "none"
        lines.append(f"apps: {selected} (live: {linked})")
        if holding and cls != "holding":
            lines.append(f"hold: since {clock(int(hold_state['since_ms']))}")

    return {
        "class": cls,
        "text": text,
        "tooltip": "\n".join(lines),
        "holding": holding,
    }


# --- subcommands --------------------------------------------------------------


def cmd_daemon(args):
    return Daemon().run()


def cmd_toggle(args):
    if service_active():
        if HOLD_STATE.exists():
            die("Holding: stop or discard the hold first")
        subprocess.run(["systemctl", "--user", "stop", "micring.service"], check=False)
    else:
        subprocess.run(["systemctl", "--user", "start", "micring.service"], check=False)
    return 0


def cmd_start(args):
    subprocess.run(["systemctl", "--user", "start", "micring.service"], check=False)
    return 0


def cmd_stop(args):
    if HOLD_STATE.exists():
        die("Holding: stop or discard the hold first")
    subprocess.run(["systemctl", "--user", "stop", "micring.service"], check=False)
    return 0


def cmd_status(args):
    if args.follow:
        last = None
        while True:
            payload = json.dumps(status_dict())
            if payload != last:
                print(payload, flush=True)
                last = payload
            time.sleep(1)
    print(json.dumps(status_dict()))
    return 0


def cmd_sources(args):
    conf = load_sources()
    try:
        snap = pw_snapshot()
    except (OSError, subprocess.CalledProcessError, ValueError):
        snap = {"nodes": {}, "ports": {}, "links": {}}
    current_default = default_source_name()
    options = [{"name": "default", "description": "Default"}]
    if current_default:
        options[0]["description"] = f"Default ({current_default})"
    for _, props in snap["nodes"].items():
        if props.get("media.class") not in ("Audio/Source", "Audio/Source/Virtual"):
            continue
        name = props.get("node.name")
        if not name or name == "micring":
            continue
        options.append(
            {"name": name, "description": props.get("node.description") or name}
        )
    live = {}
    for props in snap["nodes"].values():
        if props.get("media.class") != "Stream/Output/Audio":
            continue
        app = props.get("application.name") or props.get("node.name")
        if not app:
            continue
        live.setdefault(
            str(app), str(props.get("application.process.binary") or "")
        )
    chosen = {str(a).lower() for a in conf.get("apps") or []}
    apps = []
    for name, binary in live.items():
        apps.append(
            {
                "name": name,
                "binary": binary,
                "live": True,
                "selected": name.lower() in chosen,
            }
        )
    for name in conf.get("apps") or []:
        if str(name).lower() not in {a["name"].lower() for a in apps}:
            apps.append(
                {"name": name, "binary": "", "live": False, "selected": True}
            )
    apps.sort(key=lambda a: (not a["selected"], a["name"].lower()))
    print(
        json.dumps(
            {
                "mic": {"selected": conf.get("mic"), "options": options},
                "apps": apps,
            }
        )
    )
    return 0


def cmd_mic(args):
    conf = load_sources()
    conf["mic"] = args.name
    write_json(CONF, conf)
    print(args.name)
    return 0


def cmd_app(args):
    conf = load_sources()
    apps = [str(a) for a in conf.get("apps") or []]
    if args.state == "on":
        if args.name.lower() not in {a.lower() for a in apps}:
            apps.append(args.name)
    else:
        apps = [a for a in apps if a.lower() != args.name.lower()]
    conf["apps"] = apps
    write_json(CONF, conf)
    print(json.dumps(conf["apps"]))
    return 0


def cmd_clip(args):
    seconds = max(1, min(int(args.seconds), MAX_CLIP))
    segments, from_ms, to_ms = ring_window(seconds)
    RUN.mkdir(parents=True, exist_ok=True)
    wav = RUN / f"clip-{now_ms()}.wav"
    try:
        assemble_wav(segments, from_ms, to_ms, wav)
        CLIPDIR.mkdir(parents=True, exist_ok=True)
        stamp = datetime.datetime.fromtimestamp(from_ms / 1000).strftime("%Y%m%d-%H%M%S")
        target = CLIPDIR / f"micring-{stamp}.opus"
        subprocess.run(
            [
                "ffmpeg",
                "-loglevel",
                "error",
                "-y",
                "-i",
                str(wav),
                "-c:a",
                "libopus",
                "-b:a",
                "96k",
                str(target),
            ],
            check=True,
        )
    finally:
        wav.unlink(missing_ok=True)
    print(target)
    notify(f"Clip saved: {target.name}")
    copy_to_clipboard(str(target))
    return 0


def cmd_transcribe(args):
    seconds = max(1, min(int(args.seconds), MAX_CLIP))
    acquire_lock(f"last {fmt_secs(seconds)}", wait=False)
    wav = None
    try:
        segments, from_ms, to_ms = ring_window(seconds)
        RUN.mkdir(parents=True, exist_ok=True)
        wav = RUN / f"clip-{now_ms()}.wav"
        assemble_wav(segments, from_ms, to_ms, wav)
        notify(f"Transcribing last {fmt_secs(seconds)}…")
        started = datetime.datetime.fromtimestamp(from_ms / 1000)
        outcome = run_import(
            wav, from_ms, f"micring {started.strftime('%Y-%m-%d %H:%M:%S')}", "ring"
        )
    finally:
        if wav is not None:
            wav.unlink(missing_ok=True)
        release_lock()
    if outcome:
        open_viewer(str(outcome["meeting_id"]))
    return 0


def hold_state():
    state = read_json(HOLD_STATE, None)
    return state if isinstance(state, dict) else None


def cmd_hold_start(args):
    since = max(0, min(int(args.since), MAX_CLIP))
    if not service_active():
        die("Recorder is off")
    if HOLD_STATE.exists():
        die("Already holding")
    CACHE.mkdir(parents=True, exist_ok=True)
    free = shutil.disk_usage(CACHE).free
    if free < HOLD_MIN_FREE:
        die(f"Not enough disk space for a hold (need 3 GB free in {CACHE})")
    hold_id = time.strftime("%Y%m%d-%H%M%S")
    write_json(
        HOLD_STATE,
        {
            "id": hold_id,
            "since_ms": now_ms() - since * 1000,
            "dir": str(HOLDROOT / hold_id),
            "state": "active",
        },
    )
    notify(f"Recording from {fmt_secs(since)} ago" if since else "Recording from now")
    print(hold_id)
    return 0


def cli_finalize(state):
    directory = Path(state["dir"])
    directory.mkdir(parents=True, exist_ok=True)
    try:
        shutil.copyfile(HOLD_STATE, directory / "hold.json")
    except OSError:
        pass
    for start, path, length in list_segments(RING):
        if start + length > int(state["since_ms"]):
            target = directory / path.name
            if not target.exists():
                try:
                    shutil.copyfile(path, target)
                except OSError:
                    pass
    (directory / "complete").touch()
    HOLD_STATE.unlink(missing_ok=True)


def finalize_wait(state):
    if not service_active():
        cli_finalize(state)
        return
    state["state"] = "stopping"
    write_json(HOLD_STATE, state)
    directory = Path(state["dir"])
    deadline = time.monotonic() + 10
    while time.monotonic() < deadline:
        if (directory / "complete").exists():
            return
        time.sleep(0.25)
    die(
        "Recorder did not finalize the hold; run: "
        f"micring hold transcribe {state['id']}"
    )


def cmd_hold_stop(args):
    state = hold_state()
    if not state:
        die("Not holding")
    finalize_wait(state)
    return cmd_hold_transcribe(argparse.Namespace(hold_id=state["id"]))


def cmd_hold_discard(args):
    state = hold_state()
    if not state:
        die("Not holding")
    finalize_wait(state)
    shutil.rmtree(state["dir"], ignore_errors=True)
    notify("Hold discarded")
    return 0


def cmd_hold_toggle(args):
    if HOLD_STATE.exists():
        return cmd_hold_stop(args)
    return cmd_hold_start(args)


def cmd_hold_transcribe(args):
    hold_id = args.hold_id
    if hold_id:
        directory = HOLDROOT / hold_id
    else:
        active = hold_state()
        candidates = []
        if HOLDROOT.exists():
            for entry in sorted(HOLDROOT.iterdir()):
                if not entry.is_dir():
                    continue
                if active and entry.name == active.get("id"):
                    continue
                if not (entry / "hold.json").exists():
                    continue
                candidates.append(entry)
        if not candidates:
            die("No unfinished holds")
        directory = candidates[-1]
        hold_id = directory.name
    describe = read_json(directory / "hold.json", None)
    if not isinstance(describe, dict):
        die(f"No such hold: {hold_id}")
    acquire_lock("hold", wait=True)
    wav = directory / "clip.wav"
    try:
        segments = list_segments(directory)
        if not segments:
            die("Hold has no audio")
        to_ms = segments[-1][0] + segments[-1][2]
        from_ms = max(int(describe.get("since_ms") or segments[0][0]), segments[0][0])
        assemble_wav(segments, from_ms, to_ms, wav)
        notify(f"Transcribing hold ({fmt_secs((to_ms - from_ms) / 1000)})…")
        started = datetime.datetime.fromtimestamp(from_ms / 1000)
        try:
            outcome = run_import(
                wav,
                from_ms,
                f"micring hold {started.strftime('%Y-%m-%d %H:%M')}",
                "hold",
            )
        except SystemExit:
            wav.unlink(missing_ok=True)
            notify(
                f"Hold kept at {directory}; retry: micring hold transcribe {hold_id}",
                urgency="critical",
            )
            raise
    finally:
        release_lock()
    wav.unlink(missing_ok=True)
    shutil.rmtree(directory, ignore_errors=True)
    if outcome:
        open_viewer(str(outcome["meeting_id"]))
    return 0


def cmd_recordings(args):
    rows = index_rows()
    print(json.dumps(list(reversed(rows[-int(args.limit):]))))
    return 0


def cmd_search(args):
    vox = voxtype_bin()
    result = subprocess.run(
        [vox, "meeting", "search", *args.query, "--limit", "200", "--json"],
        capture_output=True,
        text=True,
    )
    if result.returncode != 0:
        die(result.stderr.strip() or "search failed")
    try:
        payload = json.loads(result.stdout)
    except ValueError:
        die("search returned no JSON")
    known = {str(row.get("meeting_id")) for row in index_rows()}
    hits = []
    for hit in payload.get("results") or []:
        if str(hit.get("meeting_id")) not in known:
            continue
        hits.append(
            {
                "meeting_id": hit.get("meeting_id"),
                "title": hit.get("title"),
                "date": hit.get("date"),
                "start_ms": hit.get("start_ms"),
                "speaker": hit.get("speaker"),
                "snippet_plain": hit.get("snippet_plain"),
            }
        )
    print(json.dumps(hits[: int(args.limit)]))
    return 0


def open_viewer(meeting_id, at_ms=-1):
    qs = shutil.which("qs") or shutil.which("quickshell")
    if not qs:
        die("quickshell not found on PATH")
    attempt = subprocess.run(
        [
            qs,
            "-p",
            str(VIEWER_DIR),
            "ipc",
            "call",
            "micring",
            "open",
            meeting_id,
            str(int(at_ms)),
        ],
        capture_output=True,
        text=True,
    )
    # Only a live viewer answers "ok"; anything else means start a fresh one.
    if attempt.returncode == 0 and attempt.stdout.strip() == "ok":
        return
    RUN.mkdir(parents=True, exist_ok=True)
    # The viewer shells out to micring itself; hand it this exact binary rather
    # than relying on the service's PATH.
    me = shutil.which("micring") or os.path.abspath(sys.argv[0])
    # Launched from a keybind or the history panel there is no terminal to
    # read a traceback in, so say it on the desktop too.
    try:
        with open(RUN / "viewer.log", "a") as log:
            subprocess.Popen(
                [qs, "-n", "-p", str(VIEWER_DIR)],
                env={
                    **os.environ,
                    "MICRING_OPEN": meeting_id,
                    "MICRING_AT": str(int(at_ms)),
                    "MICRING_BIN": me,
                },
                start_new_session=True,
                stdout=log,
                stderr=log,
            )
    except OSError as exc:
        notify("Could not open the viewer: %s" % exc, "critical")
        raise


def cmd_view(args):
    meeting_id = args.meeting_id
    if meeting_id == "latest":
        rows = index_rows()
        if not rows:
            die("No recordings yet")
        meeting_id = str(rows[-1]["meeting_id"])
    open_viewer(meeting_id, args.at)
    return 0


def segment_marks(meeting_id):
    """Which segments carry a text edit, read from voxtype's index.db.

    The JSON export shows annotations ({"text", "highlight"} under
    "annotation") but has no marker for edited text, so edits come from the
    database, read-only. Any failure means "no edits known".
    """
    try:
        db = sqlite3.connect("file:" + str(MEETINGS / "index.db") + "?mode=ro", uri=True)
        try:
            rows = db.execute(
                "SELECT segment_id FROM segment_text_edits WHERE meeting_id=?",
                (meeting_id,),
            ).fetchall()
        finally:
            db.close()
    except sqlite3.Error:
        return set()
    return {row[0] for row in rows}


def cmd_view_data(args):
    meeting_id = args.meeting_id
    vox = voxtype_bin()
    result = subprocess.run(
        [vox, "meeting", "export", meeting_id, "-f", "json"],
        capture_output=True,
        text=True,
    )
    if result.returncode != 0:
        die(result.stderr.strip() or "export failed")
    try:
        exported = json.loads(result.stdout)
    except ValueError:
        die("export returned no JSON")
    meta = exported.get("metadata") or {}
    resolved = meta.get("id") or meeting_id
    edited_ids = segment_marks(resolved)
    transcript = exported.get("transcript") or {}
    segments = [
        seg for seg in transcript.get("segments") or [] if not seg.get("deleted")
    ]
    segments.sort(key=lambda seg: seg.get("startMs") or 0)

    blocks = []
    for seg in segments:
        source = seg.get("source") or "unknown"
        speaker = seg.get("speaker") or SOURCE_TITLE.get(source, "Unknown")
        start = int(seg.get("startMs") or 0)
        end = int(seg.get("endMs") or start)
        note = seg.get("annotation") or {}
        entry = {
            "id": seg.get("id"),
            "text": (seg.get("text") or "").strip(),
            "edited": seg.get("id") in edited_ids,
            "annotation": note.get("text") or "",
            "highlight": bool(note.get("highlight")),
        }
        if (
            blocks
            and blocks[-1]["speaker_id"] == speaker
            and start - blocks[-1]["end_ms"] < 10000
        ):
            blocks[-1]["end_ms"] = max(blocks[-1]["end_ms"], end)
            blocks[-1]["text"] += " " + entry["text"]
            blocks[-1]["segment_ids"].append(seg.get("id"))
            blocks[-1]["segments"].append(entry)
        else:
            blocks.append(
                {
                    "speaker_id": speaker,
                    "start_ms": start,
                    "end_ms": end,
                    "first_segment_id": seg.get("id"),
                    "segment_ids": [seg.get("id")],
                    "segments": [entry],
                    "source": source,
                    "text": entry["text"],
                }
            )

    for block in blocks:
        segs = block["segments"]
        block["edited"] = any(s["edited"] for s in segs)
        block["highlight"] = any(s["highlight"] for s in segs)
        noted = next((s for s in segs if s["annotation"]), None)
        block["annotation"] = noted["annotation"] if noted else ""
        block["annotation_segment"] = (
            noted["id"] if noted else block["first_segment_id"]
        )

    speakers = []
    mic_colour = None
    for block in blocks:
        key = block["speaker_id"]
        known = next((s for s in speakers if s["id"] == key), None)
        if known is None:
            if block["source"] == "microphone" and mic_colour is None:
                colour = "mauve"
                mic_colour = colour
            elif block["source"] == "microphone":
                colour = mic_colour
            elif block["source"] == "unknown":
                colour = "overlay0"
            else:
                used = {s["color"] for s in speakers if s["color"] != "mauve"}
                colour = next(
                    (c for c in APP_COLORS if c not in used), APP_COLORS[0]
                )
            speakers.append({"id": key, "name": key, "color": colour})

    duration_ms = int(
        transcript.get("durationMs")
        or (int(meta.get("durationSecs") or 0) * 1000)
        or (blocks[-1]["end_ms"] if blocks else 0)
    )
    buckets = max(1, min(-(-duration_ms // 100), 100000))
    waveform = None
    wave_result = subprocess.run(
        [vox, "meeting", "waveform", meeting_id, "--buckets", str(buckets), "--json"],
        capture_output=True,
        text=True,
    )
    if wave_result.returncode == 0:
        try:
            waveform = json.loads(wave_result.stdout)
        except ValueError:
            waveform = None

    folder = find_meeting_folder(meeting_id)
    # The tracks voxtype can play for this meeting. A meeting whose audio was
    # pruned still offers mixed, so pressing Play fails visibly instead of the
    # transport being dead with no explanation.
    present = set()
    if folder and folder.is_dir():
        present = {p.stem for p in folder.iterdir() if p.suffix in (".opus", ".wav")}
    tracks = [t for t in ("mixed", "mic", "loopback") if t in present] or ["mixed"]

    notes = ""
    notes_result = subprocess.run(
        [vox, "meeting", "notes", meeting_id, "--json"],
        capture_output=True,
        text=True,
    )
    if notes_result.returncode == 0:
        try:
            notes = json.loads(notes_result.stdout).get("notes") or ""
        except (ValueError, AttributeError):
            notes = ""

    # Older and newer neighbours in micring's own (chronological) index.
    prev_id = None
    next_id = None
    rows = index_rows()
    ids = [str(row["meeting_id"]) for row in rows]
    here = next(
        (i for i, mid in enumerate(ids) if mid in (str(meeting_id), str(resolved))),
        None,
    )
    if here is not None:
        if here > 0:
            prev_id = ids[here - 1]
        if here + 1 < len(ids):
            next_id = ids[here + 1]
    print(
        json.dumps(
            {
                # The resolved id, as `voxtype meeting play --status` reports it.
                "meeting_id": resolved,
                "title": meta.get("title") or "",
                "folder": str(folder) if folder else "",
                "started_at": meta.get("startedAt") or "",
                "duration_ms": duration_ms,
                "speakers": speakers,
                "blocks": blocks,
                "waveform": waveform,
                "tracks": tracks,
                "notes": notes,
                "prev_id": prev_id,
                "next_id": next_id,
            }
        )
    )
    return 0


def cmd_label(args):
    vox = voxtype_bin()
    result = subprocess.run(
        [vox, "meeting", "label", args.meeting_id, args.speaker, args.name],
        capture_output=True,
        text=True,
    )
    if result.stdout.strip():
        print(result.stdout.strip())
    if result.returncode != 0:
        die(result.stderr.strip() or "label failed")
    return 0


def cmd_reassign(args):
    vox = voxtype_bin()
    for segment in args.segments:
        result = subprocess.run(
            [vox, "meeting", "reassign", args.meeting_id, segment, args.speaker],
            capture_output=True,
            text=True,
        )
        if result.returncode != 0:
            die(result.stderr.strip() or "reassign failed")
    return 0


COPY_FORMATS = {
    "text": ["-f", "text", "--timestamps", "--speakers"],
    "plain": ["-f", "text", "--speakers"],
    "markdown": ["-f", "markdown", "--timestamps", "--speakers"],
    "srt": ["-f", "srt"],
    "vtt": ["-f", "vtt"],
}


def cmd_copy_text(args):
    vox = voxtype_bin()
    result = subprocess.run(
        [vox, "meeting", "export", args.meeting_id, *COPY_FORMATS[args.format]],
        capture_output=True,
    )
    if result.returncode != 0:
        die("export failed")
    copy_to_clipboard(result.stdout)
    return 0


def cmd_notes(args):
    # The viewer cannot feed stdin to a detached process, so the text comes in
    # on argv and goes to voxtype on stdin.
    vox = voxtype_bin()
    result = subprocess.run(
        [vox, "meeting", "notes", args.meeting_id, "--set-file", "-"],
        input=args.text,
        capture_output=True,
        text=True,
    )
    if result.returncode != 0:
        die(result.stderr.strip() or "notes failed")
    return 0


def cmd_title(args):
    vox = voxtype_bin()
    result = subprocess.run(
        [vox, "meeting", "title", args.meeting_id, "--", args.title],
        capture_output=True,
        text=True,
    )
    if result.returncode != 0:
        die(result.stderr.strip() or "title failed")
    # Keep micring's own list in step; only rows for this meeting change.
    rows = index_rows()
    matched = False
    for row in rows:
        if str(row["meeting_id"]) == str(args.meeting_id):
            row["title"] = args.title
            matched = True
    if matched:
        tmp = INDEX.with_name(f"index.jsonl.tmp{os.getpid()}")
        tmp.write_text("".join(json.dumps(row) + "\n" for row in rows))
        os.replace(tmp, INDEX)
    return 0


def cmd_prune(args):
    days = int(args.days)
    cutoff = datetime.datetime.now(datetime.timezone.utc) - datetime.timedelta(days=days)
    vox = voxtype_bin()
    active = hold_state()
    kept = []
    removed = 0
    for row in index_rows():
        stamp = row.get("started_at") or ""
        try:
            when = datetime.datetime.fromisoformat(stamp.replace("Z", "+00:00"))
            if when.tzinfo is None:
                when = when.replace(tzinfo=datetime.timezone.utc)
        except ValueError:
            kept.append(row)
            continue
        if when >= cutoff:
            kept.append(row)
            continue
        result = subprocess.run(
            [vox, "meeting", "delete", str(row["meeting_id"]), "--force"],
            capture_output=True,
        )
        folder = Path(row["folder"]) if row.get("folder") else None
        if result.returncode != 0 and folder and folder.exists():
            print(f"micring: keeping {row['meeting_id']}: delete failed", file=sys.stderr)
            kept.append(row)
        else:
            removed += 1
    if removed:
        CLIPDIR.mkdir(parents=True, exist_ok=True)
        tmp = INDEX.with_name(f"index.jsonl.tmp{os.getpid()}")
        tmp.write_text("".join(json.dumps(row) + "\n" for row in kept))
        os.replace(tmp, INDEX)
    clips = 0
    cutoff_ms = cutoff.timestamp()
    try:
        for path in CLIPDIR.glob("micring-*.opus"):
            if path.stat().st_mtime < cutoff_ms:
                path.unlink(missing_ok=True)
                clips += 1
    except OSError:
        pass
    holds = 0
    if HOLDROOT.exists():
        for entry in HOLDROOT.iterdir():
            if not entry.is_dir():
                continue
            if active and entry.name == active.get("id"):
                continue
            try:
                if entry.stat().st_mtime < cutoff_ms:
                    shutil.rmtree(entry, ignore_errors=True)
                    holds += 1
            except OSError:
                pass
    print(f"pruned {removed} meetings, {clips} clips, {holds} holds")
    return 0


def build_parser():
    parser = argparse.ArgumentParser(prog="micring", description=__doc__)
    sub = parser.add_subparsers(dest="command", required=True)

    sub.add_parser("daemon", help="run the recorder (systemd unit)").set_defaults(
        func=cmd_daemon
    )
    sub.add_parser("start", help="start the recorder").set_defaults(func=cmd_start)
    sub.add_parser("stop", help="stop the recorder").set_defaults(func=cmd_stop)
    sub.add_parser("toggle", help="start or stop the recorder").set_defaults(
        func=cmd_toggle
    )

    status = sub.add_parser("status", help="print recorder state as JSON")
    status.add_argument("--follow", action="store_true", help="print changes only")
    status.set_defaults(func=cmd_status)

    sub.add_parser("sources", help="list the mic and apps as JSON").set_defaults(
        func=cmd_sources
    )

    mic = sub.add_parser("mic", help="choose the microphone")
    mic.add_argument("name")
    mic.set_defaults(func=cmd_mic)

    app = sub.add_parser("app", help="include or exclude an app's audio")
    app.add_argument("name")
    app.add_argument("state", choices=["on", "off"])
    app.set_defaults(func=cmd_app)

    clip = sub.add_parser("clip", help="save the last N seconds to an opus file")
    clip.add_argument("seconds", nargs="?", type=int, default=MAX_CLIP)
    clip.set_defaults(func=cmd_clip)

    transcribe = sub.add_parser("transcribe", help="transcribe the last N seconds")
    transcribe.add_argument("seconds", nargs="?", type=int, default=MAX_CLIP)
    transcribe.set_defaults(func=cmd_transcribe)

    hold = sub.add_parser("hold", help="record from the past or from now")
    hold_sub = hold.add_subparsers(dest="hold_command", required=True)
    hold_start = hold_sub.add_parser("start", help="start a hold")
    hold_start.add_argument("--since", type=int, default=300)
    hold_start.set_defaults(func=cmd_hold_start)
    hold_stop = hold_sub.add_parser("stop", help="stop and transcribe a hold")
    hold_stop.set_defaults(func=cmd_hold_stop)
    hold_discard = hold_sub.add_parser("discard", help="stop and throw a hold away")
    hold_discard.set_defaults(func=cmd_hold_discard)
    hold_toggle = hold_sub.add_parser("toggle", help="stop a hold, or start one")
    hold_toggle.add_argument("--since", type=int, default=300)
    hold_toggle.set_defaults(func=cmd_hold_toggle)
    hold_transcribe = hold_sub.add_parser(
        "transcribe", help="transcribe a finished hold by hand"
    )
    hold_transcribe.add_argument("hold_id", nargs="?")
    hold_transcribe.set_defaults(func=cmd_hold_transcribe)

    recordings = sub.add_parser("recordings", help="list micring transcripts as JSON")
    recordings.add_argument("-n", "--limit", type=int, default=50)
    recordings.set_defaults(func=cmd_recordings)

    search = sub.add_parser("search", help="search micring transcripts")
    search.add_argument("query", nargs="+")
    search.add_argument("-n", "--limit", type=int, default=30)
    search.set_defaults(func=cmd_search)

    view = sub.add_parser("view", help="open the transcript viewer")
    view.add_argument("meeting_id", nargs="?", default="latest")
    view.add_argument("--at", type=int, default=-1, help="scroll to this offset in ms")
    view.set_defaults(func=cmd_view)

    view_data = sub.add_parser("view-data", help="emit the viewer's JSON")
    view_data.add_argument("meeting_id")
    view_data.set_defaults(func=cmd_view_data)

    label = sub.add_parser("label", help="name a speaker")
    label.add_argument("meeting_id")
    label.add_argument("speaker")
    label.add_argument("name")
    label.set_defaults(func=cmd_label)

    reassign = sub.add_parser("reassign", help="move lines to another speaker")
    reassign.add_argument("meeting_id")
    reassign.add_argument("speaker")
    reassign.add_argument("segments", nargs="+")
    reassign.set_defaults(func=cmd_reassign)

    copy_text = sub.add_parser("copy-text", help="copy a transcript as text")
    copy_text.add_argument("meeting_id")
    copy_text.add_argument(
        "--format", choices=list(COPY_FORMATS), default="text"
    )
    copy_text.set_defaults(func=cmd_copy_text)

    notes = sub.add_parser("notes", help="replace a recording's notes")
    notes.add_argument("meeting_id")
    notes.add_argument("--text", required=True)
    notes.set_defaults(func=cmd_notes)

    title = sub.add_parser("title", help="rename a recording")
    title.add_argument("meeting_id")
    title.add_argument("title")
    title.set_defaults(func=cmd_title)

    prune = sub.add_parser("prune", help="delete old transcripts, clips and holds")
    prune.add_argument("--days", type=int, default=30)
    prune.set_defaults(func=cmd_prune)

    return parser


def main(argv=None):
    args = build_parser().parse_args(argv)
    return args.func(args) or 0


if __name__ == "__main__":
    sys.exit(main())

# micring

An always-on five-minute ring buffer of the microphone plus chosen app playback, on demand
transcription, and holds that start in the past. Code lives in
`nixos/packages/micring/micring.py` (the daemon and the CLI) and
`nixos/packages/micring/viewer/` (the Quickshell transcript window), the service and the
prune timer in `nixos/modules/micring.nix`, the bar widget and source panel in
`noctalia-plugins/micring/`, and the dictation history panel in
`noctalia-plugins/voxtype/history_panel.luau`.

| Action | Result |
|---|---|
| left-click the bar glyph | stop ↔ start the recorder |
| right-click the bar glyph | transcribe the last 300 s, or stop a running hold |
| middle-click the bar glyph | the source panel (recorder, hold, mic, app audio) |
| `SUPER+SHIFT+A` | transcribe the last 5 minutes |
| `SUPER+SHIFT+R` | hold from 5 minutes ago; again to stop and transcribe |
| `SUPER+CTRL+SHIFT+R` | hold from now; again to stop and transcribe |
| `SUPER+SHIFT+V` | dictation history (and micring's transcripts, searchable) |
| `micring status` | the state as one JSON line |

Every transcript is an ordinary voxtype meeting, so `voxtype meeting` (search, reassign,
export, view) works on it, and the viewer is only a nicer front end for that.

## How it works

One `pw-record` process records two channels at 48 kHz/16-bit: `input_FL` is the selected
microphone, `input_FR` is the mix of the selected app playback streams. The stream is created
with `node.autoconnect = false`, so WirePlumber never links it; a reconciler in the daemon
re-reads `pw-dump` every two seconds, works out the desired links, adds missing ones with
`pw-link <out> <in>` and removes stale ones with `pw-link -d <link>`. PipeWire sums several
links into one port, which is how several apps share one channel. **Nothing here creates a
sink or a source, and no default device is ever changed** — the recorder is an ordinary
recording stream that only this reconciler links.

The audio goes to 10-second raw segments in tmpfs, named `seg-<start-epoch-ms>.raw`: the
name is the timeline. Contiguous rotation names the next segment `previous + 10000`, and a
gap longer than a second names the next one `now - chunk/BPS`, so a suspend, a stall or a
dropped chunk leaves a hole in the file names rather than a lie about the clock. Assembly
pads gaps with silence and trims overlaps within 250 ms, so a clip's timestamps match wall
clock. About five minutes are kept; older segments are deleted as new ones close.

A hold copies overlapping closed segments into a directory under `~/.cache/micring/hold/`
as they close, and the daemon closes and copies the open segment when it sees the hold
`stopping`, so a hold never reads a file the recorder is still writing. When the directory
has a `complete` marker, `hold stop` assembles the whole span into one WAV and imports it as
one meeting.

Every transcription is `voxtype meeting import <wav> --channels mic,loopback --diarization
hybrid`: the microphone is always "You" (named by `[meeting] my_name`), and ECAPA clusters
the app side into speakers. The import keeps `mic.opus`, `loopback.opus` and `mixed.opus` in
the meeting folder, which is why only `micring clip` writes an extra file.

| Path | Contents |
|---|---|
| `$XDG_RUNTIME_DIR/micring/ring/` | the raw segments (tmpfs, about 5 minutes) |
| `$XDG_RUNTIME_DIR/micring/state.json` | recorder state for `micring status` |
| `$XDG_RUNTIME_DIR/micring/hold.json` | the active hold, while one runs |
| `$XDG_RUNTIME_DIR/micring/transcribing` | the transcription lock and its progress |
| `$XDG_RUNTIME_DIR/micring/viewer.log` | the viewer's stderr |
| `~/.local/state/micring/sources.json` | the microphone and the app allowlist |
| `~/.cache/micring/hold/<id>/` | a hold's segments, its `hold.json`, `complete` |
| `~/Recordings/micring/micring-*.opus` | clips from `micring clip` |
| `~/Recordings/micring/index.jsonl` | one line per micring transcription |
| `~/.local/share/voxtype/meetings/` | the meetings themselves (transcript, audio, notes) |

## Playback

The viewer (`micring view <id>`, or a row in the voxtype history panel's **Recordings** tab)
has a transport bar under the speaker chips:

- **Play / Pause** starts and stops the audio. voxtype's player has no pause, so Pause stops
  it and Play restarts from the last position the viewer saw (within about half a second).
- **Both / Mic / Other** pick the `mixed`, `mic` or `loopback` track. Switching while playing
  restarts at the same position. A track the meeting has no file for is dimmed and ignored.
- The **position bar** shows where playback is; click it to seek. Clicking a line's
  timestamp, or a point in a line's waveform, plays from there too.

While audio plays, the current line is tinted and scrolled into view, and its waveform shows
a playhead. Scrolling while it plays stops the view following; **Follow** brings it back. The
viewer drives `voxtype meeting play <id> --at <s> --track <t>` and polls
`voxtype meeting play --status --json` twice a second; the position is wall clock since the
player started, so it can drift slightly if the player stalls.

Closing the viewer in any way (**Close**, Esc, or the compositor's close) stops the audio and
ends the viewer process; the next `micring view` starts a fresh one.

### Viewer keys

| Key | Action |
|---|---|
| Space | play / pause |
| `j` / `k`, Down / Up | select the next / previous line (Shift extends the selection) |
| Return | play from the selected line |
| PageDown / PageUp | scroll a page |
| Home / `g`, End / `G` | first / last line |
| Left / Right | 5 s back / forward |
| Ctrl+F or `/` | find in the transcript; `n` / `N` step through matches |
| `[` / `]` | older / newer recording |
| `c` or Ctrl+C | copy the selected lines as `[hh:mm:ss] Speaker: text` |
| `e` | edit the selected line |
| `h` | highlight / unhighlight the selected line |
| `a` | add or edit a note on the selected line |
| Esc | close find, else clear the selection, else close the viewer |

Right-click a line for its menu: play, copy (the line, with its time, or from there to the
end), edit, reset edits, highlight, note, and move to another speaker. Ctrl+click selects one
line and Shift+click extends; dragging inside a line still selects text. **Copy ▾** copies the
whole transcript as text with times and speakers, plain text, Markdown, SRT or VTT. Editing
(`e`, double-click, or the menu) shows one box per transcript segment; Ctrl+Enter saves through
`voxtype meeting edit`, Esc cancels, and **Reset edits** brings back the transcribed text.
Highlights and line notes are voxtype annotations; **Notes** edits the recording's notes
(Ctrl+S saves), and clicking the title renames the recording. A search hit in the history
panel opens at the matching line (`micring view <id> --at <ms>`).

## Invariants

**micring never creates a sink or source and never changes a default.** The recorder is a
`Stream/Input/Audio` node linked by hand. A virtual sink or source would appear in application
device pickers and in `wpctl`, and one `wpctl set-default` would then route the desktop through
it; this design cannot do that.

**The ring lives only in tmpfs.** Nothing is written to disk until a clip or a transcription
is asked for, or a hold starts.

**`micring stop` is refused while holding.** `stop` and `toggle` fail with
`Holding: stop or discard the hold first`, so the recordings a hold is collecting cannot be
orphaned by a stray click. `systemctl --user stop micring` still works, and the CLI finalizes
the hold itself when the daemon is gone.

**Prune touches only meetings in the index.** `micring prune` deletes only meeting ids listed
in `~/Recordings/micring/index.jsonl`, `micring-*.opus` clips, and hold directories without an
active hold. voxtype meetings that micring did not import, and the whole dictation history,
are never deleted by it.

**The lock serializes transcriptions.** `transcribe` fails fast with `Already transcribing`;
`hold transcribe` queues for up to 30 minutes. A lock whose pid is gone is treated as stale
and replaced.

## Reading the tooltip

The bar glyph and its tooltip come from `micring status --follow`. The classes:

| class | glyph | meaning |
|---|---|---|
| `recording` | `player-record`, error colour | capturing; the tooltip shows the buffered time |
| `holding` | `player-record`, error colour | a hold runs; the label is its elapsed time |
| `transcribing` | `sparkles`, secondary colour | importing; the tooltip shows chunk *n* of *m* |
| `stalled` | `alert-triangle`, error colour | `pw-record` has produced no audio for 5 s |
| `stopped` | `player-stop`, dim | the service is not running |

The first tooltip line reads `micring: recording (M:SS buffered)`,
`micring: holding since HH:MM:SS (right-click: stop & transcribe)`,
`micring: no audio for Ns — recorder stalled`,
`micring: transcribing last 5:00 — chunk 3 of ~12 (0:52 of 5:00)`, or `micring: off`.
Below it come the microphone, the selected apps and the apps that are actually linked.

## Testing

The recorder and its links:

```
micring daemon &
sleep 5
pw-link -l | grep -A3 micring          # Scarlett capture_MONO -> input_FL
jq .buffered_s,.last_data_ms $XDG_RUNTIME_DIR/micring/state.json
micring status                          # "class": "recording"
```

A stall and a gap (the pause must appear in the segment names, and the clip must still be
exactly as long as asked):

```
kill -STOP $(pgrep -f 'pw-record.*micring'); sleep 8
micring status                          # "class": "stalled"
kill -CONT $(pgrep -f 'pw-record.*micring'); sleep 3
micring status                          # "class": "recording"
ls $XDG_RUNTIME_DIR/micring/ring
micring clip 30 && ffprobe -v error -show_entries format=duration -of csv=p=0 <path>
```

The app channel, with two synthetic voices on the loopback:

```
micring app micring-test on
pw-play --properties '{"application.name":"micring-test"}' /tmp/remote.wav
micring transcribe 40
ID=$(micring recordings -n 1 | jq -r '.[0].meeting_id')
micring view-data $ID | jq '[.blocks[]|select(.source=="loopback")|.speaker_id]|unique'
micring app micring-test off
```

A temporary virtual microphone (the default sink must be unchanged afterwards):

```
wpctl inspect @DEFAULT_AUDIO_SINK@ | grep node.name > /tmp/sink.before
pw-loopback -n micring-testmic \
  --capture-props='media.class=Audio/Sink node.name=micring-testmic-in audio.position=[MONO] priority.session=0 priority.driver=0' \
  --playback-props='media.class=Audio/Source node.name=micring-testmic audio.position=[MONO] priority.session=0 priority.driver=0' &
micring mic micring-testmic; sleep 3
pw-play --target micring-testmic-in /tmp/mic.wav
micring transcribe 15
micring mic default
wpctl inspect @DEFAULT_AUDIO_SINK@ | grep node.name | diff - /tmp/sink.before
```

Holds:

```
micring hold start --since 60      # prints an id; the bar shows 1:00 and counts
micring stop                       # exits 1: Holding: stop or discard the hold first
micring hold stop                  # transcribes the span, removes the hold directory
micring hold start --since 0; sleep 3; micring hold discard
```

Clean up the tests afterwards with `micring prune --days 0` only if every entry in
`micring recordings` is a test entry.

## Recovery

Turn it off now (the hold blocks `stop`: `micring hold discard` first, or
`micring hold stop` to transcribe it):

```
micring stop
systemctl --user stop micring
systemctl --user disable micring     # until the next switch
```

A hold whose transcription failed keeps its directory, because the audio is the only copy:

```
micring hold transcribe              # the newest unfinished hold
micring hold transcribe 20261201-201500
```

A transcription that died leaves a stale lock, which the next run replaces by itself; if
`micring transcribe` says `Already transcribing` and nothing is running, delete
`$XDG_RUNTIME_DIR/micring/transcribing`.

Full rollback, without the switch: `sudo nixos-rebuild switch --rollback` returns to voxtype
1.1.1 and drops the service, the widget and the keybinds at once, or revert the micring
commits in the flake and switch. voxtype 1.3's `~/.local/share/voxtype/meetings/` and
`history/` directories and the models stay on disk after a rollback; 1.1.1 has no meeting
import or history command, so it simply does not read them. Delete them by hand if wanted.

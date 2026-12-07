import QtQuick
import QtQuick.Controls.Basic as C
import Quickshell
import Quickshell.Io

// Three columns per transcript block: the text (selectable, in the speaker's
// colour), the wall-clock time plus its offset (click to play from that
// line), and the block's slice of the waveform (click to play from there).
// Under the speaker chips sits the transport: play/pause, the track, and a
// position bar. Speaker names can be changed by clicking a chip, and a line
// can be moved to another speaker from its context menu.
Item {
  id: root
  // Holds keyboard focus so the viewer's keys work without clicking first.
  focus: true
  Keys.onPressed: function (e) { root.handleKey(e) }

  property string meetingId: ""
  property var theme: null
  property var payload: null
  // The binary that launched the viewer, so its PATH for voxtype and ffmpeg
  // applies here too.
  readonly property string bin: Quickshell.env("MICRING_BIN") || "micring"
  property string errorText: ""
  // Offset (ms) to select and centre once the next payload loads; -1 = none.
  property int jumpMs: -1
  // Offset (ms) of the block at the top of the view, kept across a reload
  // that an action triggered; -1 = none.
  property real restoreMs: -1
  property int restoreCount: -1
  // Commands run one after another through actionProc.
  property var actionQueue: []
  // A short message at the end of the speaker-chip row ("Copied", errors).
  property string status: ""
  // Selected lines: from selAnchor to selEnd, either way round; empty when
  // selEnd < 0.
  property int selAnchor: -1
  property int selEnd: -1
  // Find in transcript: matching block indices and the one shown.
  property bool findOpen: false
  property var matches: []
  property int matchCursor: -1
  // During playback the view follows the playing line until the user
  // scrolls; autoScrolling marks the view's own moves so they don't count.
  property bool follow: true
  property bool autoScrolling: false
  // The block whose segments are open for editing; -1 = none.
  property int editingIndex: -1
  property bool notesOpen: false

  // Playback runs in voxtype's own player process (this Quickshell has no
  // QtMultimedia); the viewer starts and stops it through the CLI and polls
  // `voxtype meeting play --status --json` for the position.
  readonly property string vox: "voxtype"
  property string playState: "stopped"   // "playing" | "stopped"
  property real playPosition: 0          // ms into the meeting
  property real seekFloorMs: 0           // where the last seek asked to be
  property string playTrack: "mixed"     // mixed | mic | loopback
  property string playMeeting: ""        // the meeting this window's playback belongs to
  property real playStartedAt: 0         // Date.now() of the last start, to ignore stale polls
  readonly property real durationMs: payload ? payload.duration_ms : 0
  // voxtype reports the resolved id; view-data echoes it as payload.meeting_id.
  readonly property string resolvedId: payload && payload.meeting_id ? payload.meeting_id : meetingId
  readonly property bool playing: playState === "playing" && playMeeting === meetingId

  readonly property int currentBlock: {
    if (!playing || !payload) return -1
    var blocks = payload.blocks || []
    for (var i = 0; i < blocks.length; i++)
      if (playPosition >= blocks[i].start_ms && playPosition < blocks[i].end_ms) return i
    return -1
  }

  signal closeRequested()
  signal openRequested(string id)

  readonly property color fg: theme ? theme.text : "#cdd6f4"
  readonly property color dim: theme ? theme.subtext0 : "#a6adc8"
  readonly property color faint: theme ? theme.overlay0 : "#6c7086"
  readonly property color panelColour: theme ? theme.surface0 : "#313244"
  readonly property color hoverColour: theme ? theme.surface1 : "#45475a"
  readonly property color background: theme ? theme.mantle : "#181825"

  function reload(keepPlace) {
    if (meetingId === "") return
    if (keepPlace && payload && payload.blocks) {
      var top = transcript.indexAt(10, transcript.contentY + 10)
      if (top >= 0) {
        restoreMs = payload.blocks[top].start_ms
        restoreCount = payload.blocks.length
      }
    }
    dataProc.command = [bin, "view-data", meetingId]
    dataProc.running = false
    dataProc.running = true
  }

  function runActions(commands) {
    actionQueue = actionQueue.concat(commands)
    if (!actionProc.running) nextAction()
  }

  function nextAction() {
    if (actionQueue.length === 0) {
      reload(true)
      return
    }
    actionProc.err = ""
    actionProc.command = actionQueue[0]
    actionQueue = actionQueue.slice(1)
    actionProc.running = false
    actionProc.running = true
  }

  function flashStatus(text) {
    status = text
    statusClear.restart()
  }

  // Index of the last block starting at or before ms, else 0.
  function blockAtMs(ms) {
    var blocks = payload && payload.blocks ? payload.blocks : []
    var found = 0
    for (var i = 0; i < blocks.length; i++) {
      if (blocks[i].start_ms <= ms) found = i
      else break
    }
    return found
  }

  function applyPosition() {
    var blocks = payload && payload.blocks ? payload.blocks : []
    if (blocks.length === 0) {
      jumpMs = -1
      restoreMs = -1
      return
    }
    if (jumpMs >= 0) {
      var idx = blockAtMs(jumpMs)
      selAnchor = idx
      selEnd = idx
      transcript.positionViewAtIndex(idx, ListView.Center)
      jumpMs = -1
    } else if (restoreMs >= 0) {
      // Block indices shift when lines merge or split, so a selection only
      // survives a reload that kept the same number of blocks.
      if (blocks.length !== restoreCount) {
        selAnchor = -1
        selEnd = -1
      }
      transcript.positionViewAtIndex(blockAtMs(restoreMs), ListView.Beginning)
      restoreMs = -1
    }
  }

  function selFrom() { return Math.min(selAnchor, selEnd) }
  function selTo() { return Math.max(selAnchor, selEnd) }
  function isSelected(i) { return selEnd >= 0 && i >= selFrom() && i <= selTo() }

  function lastIndex() {
    return payload && payload.blocks ? payload.blocks.length - 1 : -1
  }

  // Moves the selection's end by delta; extend keeps the anchor.
  function moveSel(delta, extend) {
    var last = lastIndex()
    if (last < 0) return
    var next = selEnd < 0 ? 0 : Math.max(0, Math.min(last, selEnd + delta))
    selEnd = next
    if (!extend || selAnchor < 0) selAnchor = next
    transcript.positionViewAtIndex(next, ListView.Contain)
  }

  function pageBy(direction) {
    var top = transcript.originY
    var bottom = Math.max(top, transcript.originY + transcript.contentHeight - transcript.height)
    transcript.contentY = Math.max(top, Math.min(bottom, transcript.contentY + direction * 0.9 * transcript.height))
  }

  function nudgePlayback(deltaMs) {
    if (playing) playAt(playPosition + deltaMs)
    else playPosition = Math.max(0, Math.min(durationMs, playPosition + deltaMs))
  }

  function handleKey(e) {
    // The editor's text areas own the keys while it is open.
    if (editingIndex >= 0) return
    var ctrl = (e.modifiers & Qt.ControlModifier) !== 0
    var shift = (e.modifiers & Qt.ShiftModifier) !== 0
    var last = lastIndex()
    var handled = true
    if (ctrl) {
      if (e.key === Qt.Key_C) copySelection()
      else if (e.key === Qt.Key_F) openFind()
      else handled = false
    } else if (e.text === "/") {
      openFind()
    } else if (e.text === "n" && findBar.query.trim() !== "") {
      stepMatch(1)
    } else if (e.text === "N" && findBar.query.trim() !== "") {
      stepMatch(-1)
    } else if (e.key === Qt.Key_Space) {
      togglePlayback()
    } else if (e.key === Qt.Key_J || e.key === Qt.Key_Down) {
      moveSel(1, shift)
    } else if (e.key === Qt.Key_K || e.key === Qt.Key_Up) {
      moveSel(-1, shift)
    } else if (e.key === Qt.Key_Return || e.key === Qt.Key_Enter) {
      if (selEnd >= 0 && selEnd <= last) playBlock(selEnd)
    } else if (e.key === Qt.Key_PageDown) {
      pageBy(1)
    } else if (e.key === Qt.Key_PageUp) {
      pageBy(-1)
    } else if (e.key === Qt.Key_Home || e.text === "g") {
      transcript.positionViewAtBeginning()
      if (last >= 0) { selAnchor = 0; selEnd = 0 }
    } else if (e.key === Qt.Key_End || e.text === "G") {
      transcript.positionViewAtEnd()
      if (last >= 0) { selAnchor = last; selEnd = last }
    } else if (e.key === Qt.Key_Left) {
      nudgePlayback(-5000)
    } else if (e.key === Qt.Key_Right) {
      nudgePlayback(5000)
    } else if (e.text === "[") {
      openNeighbour(payload ? payload.prev_id : null)
    } else if (e.text === "]") {
      openNeighbour(payload ? payload.next_id : null)
    } else if (e.text === "e") {
      startEdit(selEnd)
    } else if (e.text === "h") {
      toggleHighlight(blockAt(selEnd))
    } else if (e.text === "a") {
      openNote(selEnd)
    } else if (e.text === "c") {
      copySelection()
    } else if (e.key === Qt.Key_Escape) {
      if (findOpen) {
        closeFind()
      } else if (selEnd >= 0) {
        selAnchor = -1
        selEnd = -1
      } else {
        stopPlayback()
        closeRequested()
      }
    } else {
      handled = false
    }
    if (handled) e.accepted = true
  }

  function openFind() {
    findOpen = true
    Qt.callLater(findBar.focusField)
  }

  function closeFind() {
    findBar.query = ""
    findOpen = false
    forceActiveFocus()
  }

  // jump: also show the first match (on a new query, not on a reload, which
  // would yank the view away from an edit).
  function findMatches(jump) {
    var q = findBar.query.trim().toLowerCase()
    var found = []
    var blocks = payload && payload.blocks ? payload.blocks : []
    if (q !== "") {
      for (var i = 0; i < blocks.length; i++)
        if (blocks[i].text.toLowerCase().indexOf(q) >= 0) found.push(i)
    }
    matches = found
    if (jump || matchCursor >= found.length) matchCursor = found.length ? 0 : -1
    if (jump && matchCursor >= 0) transcript.positionViewAtIndex(found[0], ListView.Center)
  }

  function stepMatch(delta) {
    if (matches.length === 0) return
    matchCursor = (matchCursor + delta + matches.length) % matches.length
    transcript.positionViewAtIndex(matches[matchCursor], ListView.Center)
  }

  onPayloadChanged: {
    findMatches(false)
    if (payload) notesPanel.load(payload.notes || "")
  }

  function saveNotes(text) {
    if (text.length > 100000) {
      flashStatus("Notes too long to save here")
      return
    }
    runActions([[bin, "notes", meetingId, "--text=" + text]])
  }

  function openTitle() {
    titleField.text = payload && payload.title ? payload.title : ""
    var p = titleLabel.mapToItem(root, 0, titleLabel.height + 4)
    titlePopup.anchorX = p.x
    titlePopup.anchorY = p.y
    titlePopup.open()
  }

  function openCopyMenu(button) {
    var p = button.mapToItem(root, 0, button.height + 4)
    copyMenu.anchorX = p.x + button.width - 260
    copyMenu.anchorY = p.y
    copyMenu.open()
  }

  function commitTitle() {
    var title = titleField.text.trim()
    titlePopup.close()
    if (title === "" || !payload || title === payload.title) return
    runActions([[bin, "title", meetingId, "--", title]])
  }

  function lineWithTime(b) {
    return "[" + clockOf(b.start_ms) + "] " + b.speaker_id + ": " + b.text
  }

  // One argv string is capped at 128 KiB (MAX_ARG_STRLEN); longer copies go
  // through `micring copy-text` from the Copy menu instead.
  function copyText(s) {
    if (s.length > 100000) {
      flashStatus("Too long to copy here; use Copy ▾")
      return
    }
    Quickshell.execDetached(["wl-copy", "--", s])
    flashStatus("Copied")
  }

  function copyRange(from, to) {
    var lines = []
    for (var i = from; i <= to; i++) lines.push(lineWithTime(payload.blocks[i]))
    copyText(lines.join("\n"))
  }

  function copySelection() {
    if (selEnd < 0 || !payload) {
      flashStatus("Nothing selected")
      return
    }
    copyRange(selFrom(), selTo())
  }

  function blockAt(i) {
    return payload && payload.blocks && i >= 0 && i < payload.blocks.length ? payload.blocks[i] : null
  }

  function segmentOf(b, id) {
    for (var i = 0; i < b.segments.length; i++)
      if (b.segments[i].id === id) return b.segments[i]
    return null
  }

  // User text always follows "--", so a line or note starting with "-" is
  // not taken for an option.
  function annotateCommand(segId, text, highlight) {
    var command = [vox, "meeting", "annotate", resolvedId, String(segId)]
    if (highlight) command.push("--highlight")
    if (text !== "") command.push("--", text)
    return command
  }

  function removeAnnotationCommand(segId) {
    return [vox, "meeting", "annotate", resolvedId, String(segId), "--remove"]
  }

  function startEdit(i) {
    if (!blockAt(i)) return
    editingIndex = i
  }

  function finishEdit() {
    editingIndex = -1
    forceActiveFocus()
  }

  // texts lines up with b.segments; only changed, non-empty ones are saved.
  function saveEdit(b, texts) {
    var commands = []
    var skipped = false
    for (var i = 0; i < b.segments.length; i++) {
      var t = String(texts[i]).trim()
      if (t === "") {
        skipped = true
        continue
      }
      if (t !== b.segments[i].text)
        commands.push([vox, "meeting", "edit", resolvedId, String(b.segments[i].id), "--", t])
    }
    finishEdit()
    if (skipped) flashStatus("Empty lines are not saved")
    if (commands.length) runActions(commands)
  }

  function resetEdits(b) {
    var commands = []
    for (var i = 0; i < b.segments.length; i++) {
      if (b.segments[i].edited)
        commands.push([vox, "meeting", "edit", resolvedId, String(b.segments[i].id), "--reset"])
    }
    if (commands.length) runActions(commands)
  }

  function toggleHighlight(b) {
    if (!b) return
    var commands = []
    if (b.highlight) {
      // Clear every highlighted segment, keeping any note it carries.
      for (var i = 0; i < b.segments.length; i++) {
        var s = b.segments[i]
        if (!s.highlight) continue
        commands.push(s.annotation !== "" ? annotateCommand(s.id, s.annotation, false)
          : removeAnnotationCommand(s.id))
      }
    } else {
      commands.push(annotateCommand(b.annotation_segment, b.annotation, true))
    }
    runActions(commands)
  }

  function openNote(i) {
    var b = blockAt(i)
    if (!b) return
    notePopup.block = b
    noteField.text = b.annotation
    var row = transcript.itemAtIndex(i)
    if (row) {
      var p = row.mapToItem(root, 20, row.height + 4)
      notePopup.anchorX = p.x
      notePopup.anchorY = p.y
    }
    notePopup.open()
  }

  function commitNote() {
    var b = notePopup.block
    var text = noteField.text.trim()
    notePopup.close()
    if (!b) return
    if (text === "") {
      if (b.annotation !== "") removeNote(b)
      return
    }
    if (text === b.annotation) return
    var s = segmentOf(b, b.annotation_segment)
    runActions([annotateCommand(b.annotation_segment, text, !!(s && s.highlight))])
  }

  function removeNote(b) {
    var s = segmentOf(b, b.annotation_segment)
    if (s && s.highlight) runActions([annotateCommand(b.annotation_segment, "", true)])
    else runActions([removeAnnotationCommand(b.annotation_segment)])
  }

  function lineMenuItems(b) {
    var items = [
      { key: "play", label: "Play from here" },
      { key: "copy", label: "Copy line" },
      { key: "copytime", label: "Copy line with time" },
      { key: "copyrest", label: "Copy from here to end" },
      { key: "edit", label: "Edit text…" }
    ]
    if (b.edited) items.push({ key: "reset", label: "Reset edits" })
    items.push({ key: "highlight", label: b.highlight ? "Remove highlight" : "Highlight" })
    items.push({ key: "note", label: b.annotation !== "" ? "Edit note…" : "Add note…" })
    if (b.annotation !== "") items.push({ key: "unnote", label: "Remove note" })
    items.push({ key: "speaker", label: "Move to speaker…" })
    return items
  }

  function lineAction(key, row) {
    var b = blockAt(row)
    lineMenu.close()
    if (!b) return
    if (key === "play") playBlock(row)
    else if (key === "copy") copyText(b.text)
    else if (key === "copytime") copyText(lineWithTime(b))
    else if (key === "copyrest") copyRange(row, lastIndex())
    else if (key === "edit") startEdit(row)
    else if (key === "reset") resetEdits(b)
    else if (key === "highlight") toggleHighlight(b)
    else if (key === "note") openNote(row)
    else if (key === "unnote") removeNote(b)
    else if (key === "speaker") {
      speakerMenu.block = b
      speakerMenu.newField = ""
      speakerMenu.anchorX = lineMenu.anchorX
      speakerMenu.anchorY = lineMenu.anchorY
      speakerMenu.open()
    }
  }

  function copyAs(format) {
    copyMenu.close()
    Quickshell.execDetached([bin, "copy-text", meetingId, "--format", format])
    flashStatus("Copied")
  }

  function startedBase() {
    if (!payload || !payload.started_at) return 0
    return Date.parse(payload.started_at) || 0
  }

  function clockOf(milliseconds) {
    var when = new Date(startedBase() + milliseconds)
    return Qt.formatTime(when, "hh:mm:ss")
  }

  function offsetOf(milliseconds) {
    var seconds = Math.max(0, Math.floor(milliseconds / 1000))
    var minutes = Math.floor(seconds / 60)
    var rest = seconds % 60
    return minutes + ":" + (rest < 10 ? "0" + rest : rest)
  }

  function colourOf(speakerId) {
    if (!payload) return fg
    var speakers = payload.speakers || []
    for (var i = 0; i < speakers.length; i++) {
      if (speakers[i].id === speakerId && theme) return theme.c(speakers[i].color)
    }
    return faint
  }

  function openRename(speaker, item) {
    renamePopup.speaker = speaker
    renameField.text = speaker.name
    if (item) {
      var p = item.mapToItem(root, 0, item.height + 4)
      renamePopup.anchorX = p.x
      renamePopup.anchorY = p.y
    }
    renamePopup.open()
  }

  function commitRename() {
    var speaker = renamePopup.speaker
    var name = renameField.text.trim()
    renamePopup.close()
    if (!speaker || name === "") return
    runActions([[bin, "label", meetingId, speaker.id, name]])
  }

  function commitReassign(speakerId) {
    var block = speakerMenu.block
    speakerMenu.close()
    if (!block) return
    var command = [bin, "reassign", meetingId, speakerId]
    for (var i = 0; i < block.segment_ids.length; i++) command.push(String(block.segment_ids[i]))
    runActions([command])
  }

  function commitNewSpeaker() {
    var name = speakerMenu.newField.trim()
    if (name === "") return
    commitReassign(name)
  }

  function playAt(atMs) {
    if (meetingId === "" || durationMs <= 0) return
    var ms = Math.max(0, Math.min(durationMs, atMs))
    playMeeting = meetingId
    follow = true
    playState = "playing"
    playPosition = ms
    seekFloorMs = ms
    playStartedAt = Date.now()
    Quickshell.execDetached([vox, "meeting", "play", meetingId,
      "--at", (ms / 1000).toFixed(2), "--track", playTrack])
    statusTimer.restart()
  }

  // Clicking a line seeks by its first segment id, so playback starts on that
  // line rather than at the audio frame nearest its timestamp.
  function playBlock(i) {
    var b = blockAt(i)
    if (!b || meetingId === "" || durationMs <= 0) return
    playMeeting = meetingId
    follow = true
    playState = "playing"
    playPosition = b.start_ms
    seekFloorMs = b.start_ms
    playStartedAt = Date.now()
    Quickshell.execDetached([vox, "meeting", "play", meetingId,
      "--segment", String(b.first_segment_id), "--track", playTrack])
    statusTimer.restart()
  }

  function stopPlayback() {
    Quickshell.execDetached([vox, "meeting", "play", "--stop"])
    playState = "stopped"
  }

  function togglePlayback() {
    if (playing) stopPlayback()
    else playAt(playPosition)
  }

  function hasTrack(t) {
    return !!(payload && (payload.tracks || []).indexOf(t) >= 0)
  }

  function pickTrack(t) {
    if (!hasTrack(t) || t === playTrack) return
    playTrack = t
    // The CLI has no in-flight track change: restart at the same spot.
    if (playing) playAt(playPosition)
  }

  // Scrolls only when the playing line is off screen, so a line clicked to
  // play stays under the pointer instead of jumping to the centre.
  function showPlaying() {
    if (currentBlock < 0) return
    autoScrolling = true
    transcript.positionViewAtIndex(currentBlock, ListView.Contain)
    autoScrolling = false
  }

  onCurrentBlockChanged: {
    if (follow) showPlaying()
  }

  function openNeighbour(id) {
    if (id) openRequested(id)
  }

  onMeetingIdChanged: {
    if (playMeeting !== "" && playMeeting !== meetingId) stopPlayback()
    playPosition = 0
    // Per-recording view state does not carry over.
    selAnchor = -1
    selEnd = -1
    restoreMs = -1
    if (findOpen) closeFind()
    editingIndex = -1
    // Unsaved notes belong to the recording being left; drop them.
    notesPanel.clear()
    reload()
  }
  Component.onCompleted: reload()

  Process {
    id: dataProc
    command: []
    property string out: ""
    property string err: ""

    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: dataProc.out = String(text || "")
    }
    stderr: StdioCollector {
      waitForEnd: true
      onStreamFinished: dataProc.err = String(text || "")
    }

    onExited: function (code) {
      if (code !== 0) {
        root.payload = null
        root.errorText = dataProc.err.trim() || "micring view-data failed"
        return
      }
      try {
        root.payload = JSON.parse(dataProc.out)
        root.errorText = ""
        Qt.callLater(root.applyPosition)
      } catch (e) {
        root.payload = null
        root.errorText = "micring view-data returned bad JSON"
      }
    }
  }

  Process {
    id: actionProc
    command: []
    running: false
    property string err: ""
    stderr: StdioCollector {
      waitForEnd: true
      onStreamFinished: actionProc.err = String(text || "")
    }
    onExited: function (code) {
      if (code !== 0) {
        root.flashStatus(actionProc.err.trim() || "Action failed")
        root.actionQueue = []
        root.reload(true)
        return
      }
      root.nextAction()
    }
  }

  Timer {
    id: statusClear
    interval: 2500
    onTriggered: root.status = ""
  }

  Timer {
    id: statusTimer
    interval: 500
    repeat: true
    running: root.playing
    onTriggered: statusProc.running = true
  }

  Process {
    id: statusProc
    property string out: ""
    command: [root.vox, "meeting", "play", "--status", "--json"]
    stdout: StdioCollector {
      waitForEnd: true
      onStreamFinished: statusProc.out = String(text || "")
    }
    onExited: function () {
      if (!root.playing) return
      // A poll that began before the new player registered still reports the
      // old player — stopped, or playing from the place before a seek; give a
      // fresh start a second before believing it.
      if (Date.now() - root.playStartedAt < 1000) return
      var s = null
      try { s = JSON.parse(statusProc.out) } catch (e) { return }
      if (!s || s.state !== "playing" || s.meeting_id !== root.resolvedId) {
        // A playback that ended on its own leaves the position at the end;
        // rewind so the next Play starts from the top instead of stopping at once.
        if (root.playPosition >= root.durationMs - 1500) root.playPosition = 0
        root.playState = "stopped"
        return
      }
      if (typeof s.position_ms === "number") {
        var pos = s.position_ms
        // ffmpeg may land on a frame before the requested time; for the first
        // seconds after a seek keep the line that was asked for tinted.
        if (Date.now() - root.playStartedAt < 3000) pos = Math.max(pos, root.seekFloorMs)
        root.playPosition = Math.min(root.durationMs, pos)
      }
      if (s.track) root.playTrack = s.track
    }
  }

  // Positioned from the root's size rather than with anchors on `parent`: a
  // child's `parent` is still null while its bindings first evaluate, and Qt
  // warns about every anchor that reads it.
  Column {
    id: header
    x: 12
    y: 12
    width: root.width - 24
    spacing: 8

    Row {
      id: titleRow
      width: header.width
      spacing: 8

      Text {
        id: titleLabel
        width: titleRow.width - actions.width - 8
        text: root.payload && root.payload.title ? root.payload.title : "micring"
        color: root.fg
        font.pixelSize: 18
        font.bold: true
        elide: Text.ElideRight

        // Click the title to rename the recording.
        MouseArea {
          anchors.fill: parent
          cursorShape: Qt.PointingHandCursor
          onClicked: root.openTitle()
        }
      }

      // Wraps onto a second line in a narrow window instead of running past
      // the right edge; the title keeps at least 200 px.
      Flow {
        id: actions
        spacing: 6
        width: Math.min(fullWidth, titleRow.width - 208)
        readonly property real fullWidth: {
          var w = 0
          for (var i = 0; i < children.length; i++) w += children[i].implicitWidth
          return w + spacing * Math.max(0, children.length - 1)
        }

        FlatButton {
          label: "‹ Older"
          opacity: root.payload && root.payload.prev_id ? 1 : 0.4
          textColour: root.fg
          normal: root.panelColour
          hovered: root.hoverColour
          onClicked: root.openNeighbour(root.payload ? root.payload.prev_id : null)
        }
        FlatButton {
          label: "Newer ›"
          opacity: root.payload && root.payload.next_id ? 1 : 0.4
          textColour: root.fg
          normal: root.panelColour
          hovered: root.hoverColour
          onClicked: root.openNeighbour(root.payload ? root.payload.next_id : null)
        }
        FlatButton {
          id: copyButton
          label: "Copy ▾"
          textColour: root.fg
          normal: root.panelColour
          hovered: root.hoverColour
          onClicked: root.openCopyMenu(copyButton)
        }
        FlatButton {
          label: root.payload && root.payload.notes ? "Notes •" : "Notes"
          textColour: root.fg
          normal: root.notesOpen ? root.hoverColour : root.panelColour
          hovered: root.hoverColour
          onClicked: root.notesOpen = !root.notesOpen
        }
        FlatButton {
          label: "Stop audio"
          textColour: root.fg
          normal: root.panelColour
          hovered: root.hoverColour
          onClicked: root.stopPlayback()
        }
        FlatButton {
          label: "voxtype view"
          textColour: root.fg
          normal: root.panelColour
          hovered: root.hoverColour
          onClicked: Quickshell.execDetached(["voxtype", "meeting", "view", root.meetingId])
        }
        FlatButton {
          label: "Folder"
          textColour: root.fg
          normal: root.panelColour
          hovered: root.hoverColour
          onClicked: Quickshell.execDetached(["xdg-open", root.payload ? root.payload.folder : ""])
        }
        FlatButton {
          label: "Reload"
          textColour: root.fg
          normal: root.panelColour
          hovered: root.hoverColour
          onClicked: root.reload()
        }
        FlatButton {
          label: "Close"
          textColour: root.fg
          normal: root.panelColour
          hovered: root.hoverColour
          onClicked: {
            root.stopPlayback()
            root.closeRequested()
          }
        }
      }
    }

    Row {
      id: chips
      spacing: 8

      Text {
        text: root.payload ? root.clockOf(0) + " · " + root.offsetOf(root.payload.duration_ms) : ""
        color: root.dim
        font.pixelSize: 12
      }

      Repeater {
        model: root.payload && root.payload.speakers ? root.payload.speakers : []

        Rectangle {
          required property var modelData
          height: 24
          radius: 12
          width: chipLabel.implicitWidth + 30
          color: chipPointer.containsMouse ? root.hoverColour : root.panelColour

          Rectangle {
            width: 8
            height: 8
            radius: 4
            x: 9
            anchors.verticalCenter: parent.verticalCenter
            color: root.theme ? root.theme.c(modelData.color) : "#cba6f7"
          }

          Text {
            id: chipLabel
            x: 23
            anchors.verticalCenter: parent.verticalCenter
            text: modelData.name
            color: root.fg
            font.pixelSize: 12
          }

          MouseArea {
            id: chipPointer
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: root.openRename(modelData, chipPointer)
          }
        }
      }
    }

    Row {
      id: transport
      width: header.width
      spacing: 8

      Row {
        id: transportStart
        spacing: 6

        FlatButton {
          width: 64
          label: root.playing ? "Pause" : "Play"
          textColour: root.fg
          normal: root.panelColour
          hovered: root.hoverColour
          onClicked: root.togglePlayback()
        }

        FlatButton {
          visible: root.playing && !root.follow
          label: "Follow"
          textColour: root.fg
          normal: root.panelColour
          hovered: root.hoverColour
          onClicked: {
            root.follow = true
            root.showPlaying()
          }
        }

        Repeater {
          model: [
            { track: "mixed", label: "Both" },
            { track: "mic", label: "Mic" },
            { track: "loopback", label: "Other" }
          ]

          FlatButton {
            required property var modelData
            label: modelData.label
            opacity: root.hasTrack(modelData.track) ? 1 : 0.4
            textColour: root.fg
            normal: root.playTrack === modelData.track ? root.hoverColour : root.panelColour
            hovered: root.hoverColour
            onClicked: root.pickTrack(modelData.track)
          }
        }
      }

      Item {
        id: playhead
        width: Math.max(120, transport.width - transportStart.width - positionLabel.width - transport.spacing * 2)
        height: 26

        Rectangle {
          anchors.verticalCenter: parent.verticalCenter
          width: parent.width
          height: 4
          radius: 2
          color: root.panelColour
        }
        Rectangle {
          anchors.verticalCenter: parent.verticalCenter
          height: 4
          radius: 2
          width: root.durationMs > 0 ? parent.width * (root.playPosition / root.durationMs) : 0
          color: root.theme ? root.theme.c("mauve") : "#cba6f7"
        }
        Rectangle {
          anchors.verticalCenter: parent.verticalCenter
          width: 2
          height: 14
          x: root.durationMs > 0 ? (parent.width - width) * (root.playPosition / root.durationMs) : 0
          color: root.fg
        }

        MouseArea {
          anchors.fill: parent
          cursorShape: Qt.PointingHandCursor
          onClicked: function (mouse) {
            if (root.durationMs <= 0) return
            root.playAt(root.durationMs * (mouse.x / width))
          }
        }
      }

      Text {
        id: positionLabel
        anchors.verticalCenter: parent.verticalCenter
        text: root.offsetOf(root.playPosition) + " / " + root.offsetOf(root.durationMs)
        color: root.dim
        font.pixelSize: 12
      }
    }

    FindBar {
      id: findBar
      visible: root.findOpen
      count: root.matches.length
      current: root.matchCursor
      fg: root.fg
      dim: root.dim
      faint: root.faint
      normal: root.panelColour
      hovered: root.hoverColour
      onQueryChanged: root.findMatches(true)
      onNext: root.stepMatch(1)
      onPrev: root.stepMatch(-1)
      onDismissed: root.closeFind()
    }

    NotesPanel {
      id: notesPanel
      width: header.width
      visible: root.notesOpen
      fg: root.fg
      dim: root.dim
      normal: root.panelColour
      hovered: root.hoverColour
      onSave: function (text) { root.saveNotes(text) }
      onDismissed: root.forceActiveFocus()
    }
  }

  // At the right end of the speaker-chip row; outside the Row so it can
  // sit flush right without measuring the chips.
  Text {
    id: statusText
    x: header.x + header.width - width
    y: header.y + chips.y + (chips.height - height) / 2
    text: root.status
    color: root.dim
    font.pixelSize: 12
  }

  Item {
    id: body
    x: 12
    y: header.y + header.height + 10
    width: root.width - 24
    height: Math.max(0, root.height - y - 12)

    Text {
      x: (body.width - width) / 2
      y: (body.height - height) / 2
      visible: root.payload === null
      text: root.errorText !== "" ? root.errorText : "Loading…"
      color: root.dim
      font.pixelSize: 14
    }

    Text {
      x: (body.width - width) / 2
      y: (body.height - height) / 2
      visible: !!(root.payload && (!root.payload.blocks || root.payload.blocks.length === 0))
      text: "No transcript lines"
      color: root.dim
      font.pixelSize: 14
    }

    ListView {
      id: transcript
      width: body.width
      height: body.height
      clip: true
      spacing: 1
      model: root.payload ? root.payload.blocks : []
      visible: !!(root.payload && root.payload.blocks && root.payload.blocks.length > 0)
      boundsBehavior: Flickable.StopAtBounds
      onContentYChanged: if (root.playing && !root.autoScrolling) root.follow = false

      C.ScrollBar.vertical: C.ScrollBar {
        policy: C.ScrollBar.AlwaysOn
      }

      delegate: Item {
        id: rowItem
        required property var modelData
        required property int index
        width: transcript.width
        height: leftColumn.height + 18

        Rectangle {
          anchors.fill: parent
          color: root.isSelected(rowItem.index) ? root.hoverColour
            : rowItem.index === root.currentBlock ? root.panelColour : "transparent"
        }

        // Find matches: a yellow wash, and a yellow outline on the current one.
        Rectangle {
          anchors.fill: parent
          visible: root.matches.indexOf(rowItem.index) >= 0
          color: root.theme ? root.theme.c("yellow") : "#f9e2af"
          opacity: 0.18
        }
        Rectangle {
          anchors.fill: parent
          visible: root.matchCursor >= 0 && root.matches[root.matchCursor] === rowItem.index
          color: "transparent"
          border.width: 1
          border.color: root.theme ? root.theme.c("yellow") : "#f9e2af"
        }

        // A highlighted line gets a yellow bar down its left edge.
        Rectangle {
          width: 3
          height: parent.height
          visible: rowItem.modelData.highlight
          color: root.theme ? root.theme.c("yellow") : "#f9e2af"
        }

        Row {
          id: columns
          anchors.top: parent.top
          anchors.left: parent.left
          anchors.right: parent.right
          anchors.topMargin: 8
          anchors.leftMargin: 6
          anchors.rightMargin: 6
          spacing: 8

          Column {
            id: leftColumn
            width: columns.width * 0.62
            spacing: 3

            Row {
              spacing: 0

              Text {
                text: rowItem.modelData.speaker_id
                color: root.colourOf(rowItem.modelData.speaker_id)
                font.pixelSize: 12
                font.bold: true
              }

              Text {
                anchors.verticalCenter: parent.verticalCenter
                visible: rowItem.modelData.edited
                text: " · edited"
                color: root.faint
                font.pixelSize: 11
              }
            }

            TextEdit {
              id: lineText
              width: leftColumn.width
              height: contentHeight
              visible: rowItem.index !== root.editingIndex
              text: rowItem.modelData.text
              readOnly: true
              selectByMouse: true
              persistentSelection: true
              wrapMode: TextEdit.Wrap
              textFormat: TextEdit.PlainText
              color: root.fg
              selectionColor: root.theme ? root.theme.c("mauve") : "#cba6f7"
              selectedTextColor: root.theme ? root.theme.base : "#1e1e2e"
              font.pixelSize: 14

              Keys.onPressed: function (event) {
                var ctrl = (event.modifiers & Qt.ControlModifier) !== 0
                if (ctrl && event.key === Qt.Key_C) {
                  if (lineText.selectedText !== "") lineText.copy()
                  else root.copySelection()
                  event.accepted = true
                } else if (ctrl && event.key === Qt.Key_A) {
                  root.selAnchor = 0
                  root.selEnd = root.lastIndex()
                  event.accepted = true
                } else {
                  root.handleKey(event)
                }
              }

              // A click on the text plays from the start of the line, like a
              // click on its timestamp; a drag still selects text. The
              // double-click opens the editor and delays the single tap past
              // the double-tap interval, so editing is not also a seek.
              TapHandler {
                acceptedButtons: Qt.LeftButton
                onSingleTapped: root.playBlock(rowItem.index)
                onDoubleTapped: root.startEdit(rowItem.index)
              }
            }

            // One text box per transcript segment of this line.
            Loader {
              width: leftColumn.width
              active: rowItem.index === root.editingIndex
              visible: active
              onLoaded: item.focusFirst()

              sourceComponent: Column {
                id: editColumn
                spacing: 4

                function texts() {
                  var out = []
                  for (var i = 0; i < areas.count; i++) out.push(areas.itemAt(i).text)
                  return out
                }
                function save() { root.saveEdit(rowItem.modelData, texts()) }
                function focusFirst() { if (areas.count > 0) areas.itemAt(0).forceActiveFocus() }

                Repeater {
                  id: areas
                  model: rowItem.modelData.segments

                  C.TextArea {
                    required property var modelData
                    width: editColumn.width
                    text: modelData.text
                    wrapMode: TextEdit.Wrap
                    selectByMouse: true
                    color: root.fg
                    font.pixelSize: 14
                    background: Rectangle {
                      color: root.panelColour
                      radius: 4
                    }

                    Keys.onPressed: function (event) {
                      var enter = event.key === Qt.Key_Return || event.key === Qt.Key_Enter
                      if (enter && (event.modifiers & Qt.ControlModifier)) {
                        editColumn.save()
                        event.accepted = true
                      } else if (event.key === Qt.Key_Escape) {
                        root.finishEdit()
                        event.accepted = true
                      }
                    }
                  }
                }

                Row {
                  spacing: 6

                  FlatButton {
                    label: "Save (Ctrl+Enter)"
                    textColour: root.fg
                    normal: root.panelColour
                    hovered: root.hoverColour
                    onClicked: editColumn.save()
                  }
                  FlatButton {
                    label: "Cancel (Esc)"
                    textColour: root.fg
                    normal: root.panelColour
                    hovered: root.hoverColour
                    onClicked: root.finishEdit()
                  }
                }
              }
            }

            Text {
              width: leftColumn.width
              visible: rowItem.modelData.annotation !== ""
              text: "Note: " + rowItem.modelData.annotation
              color: root.dim
              font.italic: true
              font.pixelSize: 12
              wrapMode: Text.Wrap
            }
          }

          Item {
            id: timeColumn
            width: 96
            height: leftColumn.height

            Text {
              anchors.top: parent.top
              text: root.clockOf(rowItem.modelData.start_ms)
              color: root.dim
              font.pixelSize: 12
            }

            Text {
              anchors.top: parent.top
              anchors.topMargin: 15
              text: "+" + root.offsetOf(rowItem.modelData.start_ms)
              color: root.faint
              font.pixelSize: 11
            }

            MouseArea {
              anchors.fill: parent
              cursorShape: Qt.PointingHandCursor
              onClicked: root.playBlock(rowItem.index)
            }
          }

          Waveform {
            width: Math.max(60, columns.width - leftColumn.width - timeColumn.width - columns.spacing * 2)
            height: leftColumn.height
            waveform: root.payload ? root.payload.waveform : null
            startMs: rowItem.modelData.start_ms
            endMs: rowItem.modelData.end_ms
            track: rowItem.modelData.source === "microphone" ? "mic" : "loopback"
            barColor: root.colourOf(rowItem.modelData.speaker_id)
            playheadColor: root.fg
            positionMs: root.currentBlock === rowItem.index ? root.playPosition : -1
            onClickedAt: function (ms) { root.playAt(ms) }
          }
        }

        // Right press opens the menu; Ctrl/Shift+left select lines. A plain
        // left press is passed on, so drag-to-select in the text, the time
        // column and the waveform still get it.
        MouseArea {
          anchors.fill: parent
          acceptedButtons: Qt.LeftButton | Qt.RightButton
          onPressed: function (mouse) {
            var i = rowItem.index
            if (mouse.button === Qt.RightButton) {
              lineMenu.row = i
              var p = mapToItem(root, mouse.x, mouse.y)
              lineMenu.anchorX = p.x + 4
              lineMenu.anchorY = p.y + 4
              lineMenu.open()
            } else if (mouse.modifiers & Qt.ControlModifier) {
              if (root.selAnchor === i && root.selEnd === i) {
                root.selAnchor = -1
                root.selEnd = -1
              } else {
                root.selAnchor = i
                root.selEnd = i
              }
              root.forceActiveFocus()
            } else if (mouse.modifiers & Qt.ShiftModifier) {
              if (root.selAnchor < 0) root.selAnchor = i
              root.selEnd = i
              root.forceActiveFocus()
            } else {
              mouse.accepted = false
            }
          }
        }
      }
    }
  }

  C.Popup {
    id: lineMenu
    parent: root
    // Opens next to whatever opened it, kept inside the window; centred
    // only when nothing gave it a place.
    property real anchorX: -1
    property real anchorY: -1
    x: anchorX < 0 ? (root.width - width) / 2 : Math.max(4, Math.min(root.width - width - 4, anchorX))
    y: anchorY < 0 ? (root.height - height) / 2 : Math.max(4, Math.min(root.height - height - 4, anchorY))
    padding: 10
    modal: true
    focus: true
    background: Rectangle {
      color: root.background
      radius: 8
      border.color: root.faint
    }
    property int row: -1
    readonly property var block: root.blockAt(row)

    Column {
      width: 240
      spacing: 4

      Text {
        text: lineMenu.block ? root.clockOf(lineMenu.block.start_ms) + " · " + lineMenu.block.speaker_id : ""
        color: root.dim
        font.pixelSize: 11
      }

      Repeater {
        model: lineMenu.block ? root.lineMenuItems(lineMenu.block) : []

        FlatButton {
          required property var modelData
          width: 240
          label: modelData.label
          textColour: root.fg
          normal: root.panelColour
          hovered: root.hoverColour
          onClicked: root.lineAction(modelData.key, lineMenu.row)
        }
      }
    }
    onClosed: root.forceActiveFocus()
  }

  C.Popup {
    id: notePopup
    parent: root
    width: 360
    height: 92
    // Opens next to whatever opened it, kept inside the window; centred
    // only when nothing gave it a place.
    property real anchorX: -1
    property real anchorY: -1
    x: anchorX < 0 ? (root.width - width) / 2 : Math.max(4, Math.min(root.width - width - 4, anchorX))
    y: anchorY < 0 ? (root.height - height) / 2 : Math.max(4, Math.min(root.height - height - 4, anchorY))
    modal: true
    focus: true
    background: Rectangle {
      color: root.background
      radius: 8
      border.color: root.faint
    }
    property var block: null

    Column {
      anchors.fill: parent
      anchors.margins: 10
      spacing: 6

      Text {
        text: "Note on this line"
        color: root.dim
        font.pixelSize: 11
      }

      C.TextField {
        id: noteField
        width: parent.width
        height: 28
        color: root.fg
        font.pixelSize: 13
        onAccepted: root.commitNote()
      }
    }

    onOpened: noteField.forceActiveFocus()
    onClosed: root.forceActiveFocus()
  }

  C.Popup {
    id: speakerMenu
    parent: root
    width: 300
    height: 60 + (root.payload && root.payload.speakers ? (root.payload.speakers.length + 1) * 30 : 0)
    // Opens next to whatever opened it, kept inside the window; centred
    // only when nothing gave it a place.
    property real anchorX: -1
    property real anchorY: -1
    x: anchorX < 0 ? (root.width - width) / 2 : Math.max(4, Math.min(root.width - width - 4, anchorX))
    y: anchorY < 0 ? (root.height - height) / 2 : Math.max(4, Math.min(root.height - height - 4, anchorY))
    modal: true
    focus: true
    background: Rectangle {
      color: root.background
      radius: 8
      border.color: root.faint
    }
    property var block: null
    property string newField: ""

    Column {
      anchors.fill: parent
      anchors.margins: 10
      spacing: 4

      Text {
        text: "Move to speaker"
        color: root.dim
        font.pixelSize: 11
      }

      Repeater {
        model: root.payload && root.payload.speakers ? root.payload.speakers : []

        FlatButton {
          required property var modelData
          label: modelData.name
          width: parent.width
          textColour: root.theme ? root.theme.c(modelData.color) : root.fg
          normal: root.panelColour
          hovered: root.hoverColour
          onClicked: root.commitReassign(modelData.id)
        }
      }

      C.TextField {
        id: newSpeakerField
        width: parent.width
        height: 26
        placeholderText: "New speaker…"
        color: root.fg
        placeholderTextColor: root.faint
        font.pixelSize: 12
        onTextChanged: speakerMenu.newField = text
        onAccepted: root.commitNewSpeaker()
        onVisibleChanged: if (visible) forceActiveFocus()
      }
    }
    onClosed: root.forceActiveFocus()
  }

  C.Popup {
    id: renamePopup
    parent: root
    width: 320
    height: 92
    // Opens next to whatever opened it, kept inside the window; centred
    // only when nothing gave it a place.
    property real anchorX: -1
    property real anchorY: -1
    x: anchorX < 0 ? (root.width - width) / 2 : Math.max(4, Math.min(root.width - width - 4, anchorX))
    y: anchorY < 0 ? (root.height - height) / 2 : Math.max(4, Math.min(root.height - height - 4, anchorY))
    modal: true
    focus: true
    background: Rectangle {
      color: root.background
      radius: 8
      border.color: root.faint
    }
    property var speaker: null

    Column {
      anchors.fill: parent
      anchors.margins: 10
      spacing: 6

      Text {
        text: "Speaker name"
        color: root.dim
        font.pixelSize: 11
      }

      C.TextField {
        id: renameField
        width: parent.width
        height: 28
        color: root.fg
        font.pixelSize: 13
        onAccepted: root.commitRename()
      }
    }

    onOpened: renameField.forceActiveFocus()
    onClosed: root.forceActiveFocus()
  }

  C.Popup {
    id: titlePopup
    parent: root
    width: 420
    height: 92
    // Opens next to whatever opened it, kept inside the window; centred
    // only when nothing gave it a place.
    property real anchorX: -1
    property real anchorY: -1
    x: anchorX < 0 ? (root.width - width) / 2 : Math.max(4, Math.min(root.width - width - 4, anchorX))
    y: anchorY < 0 ? (root.height - height) / 2 : Math.max(4, Math.min(root.height - height - 4, anchorY))
    modal: true
    focus: true
    background: Rectangle {
      color: root.background
      radius: 8
      border.color: root.faint
    }

    Column {
      anchors.fill: parent
      anchors.margins: 10
      spacing: 6

      Text {
        text: "Recording title"
        color: root.dim
        font.pixelSize: 11
      }

      C.TextField {
        id: titleField
        width: parent.width
        height: 28
        color: root.fg
        font.pixelSize: 13
        onAccepted: root.commitTitle()
      }
    }

    onOpened: titleField.forceActiveFocus()
    onClosed: root.forceActiveFocus()
  }

  C.Popup {
    id: copyMenu
    parent: root
    // Opens next to whatever opened it, kept inside the window; centred
    // only when nothing gave it a place.
    property real anchorX: -1
    property real anchorY: -1
    x: anchorX < 0 ? (root.width - width) / 2 : Math.max(4, Math.min(root.width - width - 4, anchorX))
    y: anchorY < 0 ? (root.height - height) / 2 : Math.max(4, Math.min(root.height - height - 4, anchorY))
    padding: 10
    modal: true
    focus: true
    background: Rectangle {
      color: root.background
      radius: 8
      border.color: root.faint
    }

    Column {
      width: 240
      spacing: 4

      Text {
        text: "Copy the whole transcript as"
        color: root.dim
        font.pixelSize: 11
      }

      Repeater {
        model: [
          { format: "text", label: "Text (times + speakers)" },
          { format: "plain", label: "Plain" },
          { format: "markdown", label: "Markdown" },
          { format: "srt", label: "SRT" },
          { format: "vtt", label: "VTT" }
        ]

        FlatButton {
          required property var modelData
          width: 240
          label: modelData.label
          textColour: root.fg
          normal: root.panelColour
          hovered: root.hoverColour
          onClicked: root.copyAs(modelData.format)
        }
      }
    }
    onClosed: root.forceActiveFocus()
  }
}

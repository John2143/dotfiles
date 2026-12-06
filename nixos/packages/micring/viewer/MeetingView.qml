import QtQuick
import QtQuick.Controls.Basic as C
import Quickshell
import Quickshell.Io

// Three columns per transcript block: the text (selectable, in the speaker's
// colour), the wall-clock time plus its offset (click to play that line), and
// the block's slice of the waveform. Speaker names can be changed by clicking
// a chip, and a line can be moved to another speaker from its context menu.
Item {
  id: root

  property string meetingId: ""
  property var theme: null
  property var payload: null
  // The binary that launched the viewer, so its PATH for voxtype and ffmpeg
  // applies here too.
  readonly property string bin: Quickshell.env("MICRING_BIN") || "micring"
  property string errorText: ""

  signal closeRequested()

  readonly property color fg: theme ? theme.text : "#cdd6f4"
  readonly property color dim: theme ? theme.subtext0 : "#a6adc8"
  readonly property color faint: theme ? theme.overlay0 : "#6c7086"
  readonly property color panelColour: theme ? theme.surface0 : "#313244"
  readonly property color hoverColour: theme ? theme.surface1 : "#45475a"
  readonly property color background: theme ? theme.mantle : "#181825"

  function reload() {
    if (meetingId === "") return
    dataProc.command = [bin, "view-data", meetingId]
    dataProc.running = false
    dataProc.running = true
  }

  function runAction(command) {
    actionProc.command = command
    actionProc.running = false
    actionProc.running = true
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

  function openRename(speaker) {
    renamePopup.speaker = speaker
    renameField.text = speaker.name
    renamePopup.open()
  }

  function commitRename() {
    var speaker = renamePopup.speaker
    var name = renameField.text.trim()
    renamePopup.close()
    if (!speaker || name === "") return
    runAction([bin, "label", meetingId, speaker.id, name])
  }

  function commitReassign(speakerId) {
    var block = speakerMenu.block
    speakerMenu.close()
    if (!block) return
    var command = [bin, "reassign", meetingId, speakerId]
    for (var i = 0; i < block.segment_ids.length; i++) command.push(String(block.segment_ids[i]))
    runAction(command)
  }

  function commitNewSpeaker() {
    var name = speakerMenu.newField.trim()
    if (name === "") return
    commitReassign(name)
  }

  onMeetingIdChanged: reload()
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
    onExited: function (code) {
      if (code === 0) root.reload()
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
        width: Math.max(120, titleRow.width - actions.width - 8)
        text: root.payload && root.payload.title ? root.payload.title : "micring"
        color: root.fg
        font.pixelSize: 18
        font.bold: true
        elide: Text.ElideRight
      }

      Row {
        id: actions
        spacing: 6

        FlatButton {
          label: "Copy all"
          textColour: root.fg
          normal: root.panelColour
          hovered: root.hoverColour
          onClicked: Quickshell.execDetached([root.bin, "copy-text", root.meetingId])
        }
        FlatButton {
          label: "Stop audio"
          textColour: root.fg
          normal: root.panelColour
          hovered: root.hoverColour
          onClicked: Quickshell.execDetached(["voxtype", "meeting", "play", root.meetingId, "--stop"])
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
          onClicked: root.closeRequested()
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
            onClicked: root.openRename(modelData)
          }
        }
      }
    }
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

      delegate: Item {
        id: rowItem
        required property var modelData
        width: transcript.width
        height: leftColumn.height + 18

        Rectangle {
          anchors.fill: parent
          color: "transparent"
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

            Text {
              text: rowItem.modelData.speaker_id
              color: root.colourOf(rowItem.modelData.speaker_id)
              font.pixelSize: 12
              font.bold: true
            }

            TextEdit {
              id: lineText
              width: leftColumn.width
              height: contentHeight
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
                if ((event.modifiers & Qt.ControlModifier) && event.key === Qt.Key_C) {
                  lineText.copy()
                  event.accepted = true
                }
              }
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
              onClicked: Quickshell.execDetached([
                "voxtype", "meeting", "play", root.meetingId,
                "--segment", String(rowItem.modelData.first_segment_id)
              ])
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
          }
        }

        // Only the right button: a left press is ignored here and reaches the
        // TextEdit below, so drag-to-select still works.
        MouseArea {
          anchors.fill: parent
          acceptedButtons: Qt.RightButton
          onClicked: {
            speakerMenu.block = rowItem.modelData
            speakerMenu.newField = ""
            speakerMenu.open()
          }
        }
      }
    }
  }

  C.Popup {
    id: speakerMenu
    parent: root
    width: 300
    height: 60 + (root.payload && root.payload.speakers ? (root.payload.speakers.length + 1) * 30 : 0)
    x: (root.width - width) / 2
    y: (root.height - height) / 2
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
  }

  C.Popup {
    id: renamePopup
    parent: root
    width: 320
    height: 92
    x: (root.width - width) / 2
    y: (root.height - height) / 2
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
  }
}

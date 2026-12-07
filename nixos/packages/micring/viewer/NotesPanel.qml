import QtQuick
import QtQuick.Controls.Basic as C

// The recording's free-text notes (voxtype keeps them in notes.md). Edits
// stay local until Save or Ctrl+S; a reload never overwrites unsaved text.
Column {
  id: panel
  // The notes as last loaded from voxtype.
  property string text: ""
  // Compared trimmed, so a trailing newline voxtype adds on save does not
  // leave the panel looking unsaved.
  readonly property bool dirty: area.text.trim() !== panel.text.trim()
  property color fg: "#cdd6f4"
  property color dim: "#a6adc8"
  property color normal: "#313244"
  property color hovered: "#45475a"

  signal save(string text)
  // Escape in the text area: hand focus back to the transcript.
  signal dismissed()

  spacing: 6

  function load(notes) {
    if (!dirty) area.text = notes
    panel.text = notes
  }

  // Drops unsaved text, as when switching recordings.
  function clear() {
    panel.text = ""
    area.text = ""
  }

  C.ScrollView {
    width: panel.width
    height: 140

    C.TextArea {
      id: area
      wrapMode: TextEdit.Wrap
      selectByMouse: true
      placeholderText: "Notes for this recording"
      color: panel.fg
      font.pixelSize: 13
      background: Rectangle {
        color: panel.normal
        radius: 4
      }

      Keys.onPressed: function (event) {
        if ((event.modifiers & Qt.ControlModifier) && event.key === Qt.Key_S) {
          panel.save(area.text)
          event.accepted = true
        } else if (event.key === Qt.Key_Escape) {
          panel.dismissed()
          event.accepted = true
        }
      }
    }
  }

  Row {
    spacing: 8

    FlatButton {
      label: panel.dirty ? "Save notes •" : "Save notes"
      textColour: panel.fg
      normal: panel.normal
      hovered: panel.hovered
      onClicked: panel.save(area.text)
    }

    Text {
      anchors.verticalCenter: parent.verticalCenter
      text: "Ctrl+S"
      color: panel.dim
      font.pixelSize: 12
    }
  }
}

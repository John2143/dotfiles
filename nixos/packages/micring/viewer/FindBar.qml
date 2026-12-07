import QtQuick
import QtQuick.Controls.Basic as C

// Find in transcript: a field, a "current/total" counter, and previous,
// next and close buttons. Return steps forward, Shift+Return back, and
// Escape closes.
Row {
  id: bar
  property alias query: field.text
  property int count: 0
  property int current: -1
  property color fg: "#cdd6f4"
  property color dim: "#a6adc8"
  property color faint: "#6c7086"
  property color normal: "#313244"
  property color hovered: "#45475a"

  signal next()
  signal prev()
  signal dismissed()

  spacing: 6

  function focusField() {
    field.forceActiveFocus()
    field.selectAll()
  }

  C.TextField {
    id: field
    width: 280
    height: 26
    placeholderText: "Find in transcript"
    color: bar.fg
    placeholderTextColor: bar.faint
    font.pixelSize: 12

    Keys.onPressed: function (event) {
      if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
        if (event.modifiers & Qt.ShiftModifier) bar.prev()
        else bar.next()
        event.accepted = true
      } else if (event.key === Qt.Key_Escape) {
        bar.dismissed()
        event.accepted = true
      }
    }
  }

  Text {
    anchors.verticalCenter: parent.verticalCenter
    text: bar.count > 0 ? (bar.current + 1) + "/" + bar.count : "0/0"
    color: bar.dim
    font.pixelSize: 12
  }

  FlatButton {
    label: "‹"
    textColour: bar.fg
    normal: bar.normal
    hovered: bar.hovered
    onClicked: bar.prev()
  }
  FlatButton {
    label: "›"
    textColour: bar.fg
    normal: bar.normal
    hovered: bar.hovered
    onClicked: bar.next()
  }
  FlatButton {
    label: "×"
    textColour: bar.fg
    normal: bar.normal
    hovered: bar.hovered
    onClicked: bar.dismissed()
  }
}

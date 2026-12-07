import QtQuick

// A flat, quiet button: the viewer's header and popups only need labels.
Rectangle {
  id: button
  property string label: ""
  property color textColour: "#cdd6f4"
  property color normal: "#313244"
  property color hovered: "#45475a"
  signal clicked()

  implicitWidth: labelItem.implicitWidth + 22
  implicitHeight: 26
  radius: 6
  color: pointer.containsMouse ? hovered : normal

  Text {
    id: labelItem
    anchors.centerIn: parent
    text: button.label
    color: button.textColour
    font.pixelSize: 12
  }

  MouseArea {
    id: pointer
    anchors.fill: parent
    hoverEnabled: true
    cursorShape: Qt.PointingHandCursor
    onClicked: button.clicked()
  }
}

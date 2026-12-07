import QtQuick

// One block's slice of the meeting waveform, drawn as vertical bars: the rows
// stand for time inside the block, and each bar's length is the peak level of
// that slice. Peaks are dBFS, -100 at silence, so (db + 60) / 60 fills a bar
// from quiet room to clipping.
Item {
  id: root

  property var waveform: null
  property real startMs: 0
  property real endMs: 0
  property string track: "mic"
  property color barColor: "#cdd6f4"
  property real positionMs: -1        // -1 hides the playhead
  property color playheadColor: "#cdd6f4"

  // A left click anywhere on the slice, as a time in the meeting.
  signal clickedAt(real ms)

  readonly property var values: {
    if (!waveform) return null
    if (track === "loopback" && waveform.loopback) return waveform.loopback
    return waveform.mic
  }
  readonly property real bucketMs: waveform && waveform.bucket_ms > 0 ? waveform.bucket_ms : 100
  readonly property int rows: Math.max(1, Math.floor(height / 3))

  function peak(row) {
    if (!values || values.length === 0) return -100
    var span = Math.max(1, endMs - startMs)
    var from = startMs + row * span / rows
    var to = startMs + (row + 1) * span / rows
    var first = Math.max(0, Math.floor(from / bucketMs))
    var last = Math.min(values.length - 1, Math.max(first, Math.floor((to - 1) / bucketMs)))
    if (first > values.length - 1) return -100
    var best = -100
    for (var i = first; i <= last; i++) best = Math.max(best, values[i])
    return best
  }

  function barLength(db) {
    return width * Math.min(1, Math.max(0, (db + 60) / 60))
  }

  Column {
    anchors.fill: parent
    spacing: 1

    Repeater {
      model: root.rows

      Rectangle {
        required property int index
        height: 2
        width: root.barLength(root.peak(index))
        color: root.barColor
        radius: 1
      }
    }
  }

  Rectangle {
    visible: root.positionMs >= root.startMs && root.positionMs <= root.endMs && root.endMs > root.startMs
    y: (root.height - height) * ((root.positionMs - root.startMs) / Math.max(1, root.endMs - root.startMs))
    width: root.width
    height: 2
    color: root.playheadColor
    opacity: 0.8
  }

  MouseArea {
    anchors.fill: parent
    acceptedButtons: Qt.LeftButton
    cursorShape: Qt.PointingHandCursor
    onClicked: function (mouse) {
      root.clickedAt(root.startMs + (root.endMs - root.startMs) * (mouse.y / Math.max(1, height)))
    }
  }
}

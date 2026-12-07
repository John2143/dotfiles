//@ pragma AppId micring
import QtQuick
import Quickshell
import Quickshell.Io

// The transcript window's entrypoint: one app id, one floating window, and an
// IPC target so `micring view` reuses the window instead of opening a second.
ShellRoot {
  id: root
  property string meetingId: Quickshell.env("MICRING_OPEN") || ""

  IpcHandler {
    target: "micring"

    function open(id: string): string {
      root.meetingId = id
      win.visible = true
      view.reload()
      return "ok"
    }
  }

  Theme {
    id: theme
  }

  FloatingWindow {
    id: win
    title: "micring"
    implicitWidth: 1100
    implicitHeight: 900
    minimumSize: Qt.size(720, 480)
    color: theme.base
    visible: root.meetingId !== ""

    // Sized from the window rather than with anchors.fill: a component root's
    // `parent` is still null while its bindings first evaluate, so the anchor
    // would never be applied and the window would stay empty.
    MeetingView {
      id: view
      width: win.width
      height: win.height
      meetingId: root.meetingId
      theme: theme
      onCloseRequested: win.visible = false
    }

  }
}

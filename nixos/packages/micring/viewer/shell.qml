//@ pragma AppId micring
import QtQuick
import Quickshell
import Quickshell.Io

// The transcript window's entrypoint: one app id, one floating window, and an
// IPC target so `micring view` reuses the window instead of opening a second.
// Closing the window ends the process, so a closed viewer never lingers to
// answer IPC without a window.
ShellRoot {
  id: root
  property string meetingId: Quickshell.env("MICRING_OPEN") || ""

  IpcHandler {
    target: "micring"

    function open(id: string, at: int): string {
      view.jumpMs = at
      root.meetingId = id
      win.visible = true
      view.reload()
      return "ok"
    }
  }

  Component.onCompleted: view.jumpMs = parseInt(Quickshell.env("MICRING_AT") || "-1")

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

    // The compositor closed the window: stop the audio and quit, rather than
    // leave a windowless process behind.
    onClosed: {
      view.stopPlayback()
      Qt.quit()
    }

    // Sized from the window rather than with anchors.fill: a component root's
    // `parent` is still null while its bindings first evaluate, so the anchor
    // would never be applied and the window would stay empty.
    MeetingView {
      id: view
      width: win.width
      height: win.height
      meetingId: root.meetingId
      theme: theme
      onCloseRequested: Qt.quit()
      onOpenRequested: function (id) {
        view.jumpMs = -1
        root.meetingId = id
      }
    }

  }
}

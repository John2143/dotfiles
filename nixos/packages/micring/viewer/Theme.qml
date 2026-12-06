import QtQuick
import Quickshell
import Quickshell.Io

// Catppuccin Mocha/Latte, copied from nixos/modules/theme.nix, and the mode
// theme-switch writes to ~/.local/state/theme/mode.
QtObject {
  id: theme

  readonly property string home: Quickshell.env("HOME") || ""
  property bool dark: true

  // A QtObject has no default property, so the FileView is a named property.
  property FileView modeFile: FileView {
    path: theme.home + "/.local/state/theme/mode"
    watchChanges: true
    printErrors: false
    onLoaded: theme.dark = String(text()).trim() !== "light"
    onFileChanged: reload()
  }

  readonly property var darkPalette: ({
    base: "1e1e2e", mantle: "181825", surface0: "313244", surface1: "45475a",
    text: "cdd6f4", subtext0: "a6adc8", overlay0: "6c7086",
    mauve: "cba6f7", teal: "94e2d5", peach: "fab387", blue: "89b4fa",
    green: "a6e3a1", pink: "f5c2e7", yellow: "f9e2af", sky: "89dceb",
    red: "f38ba8"
  })

  readonly property var lightPalette: ({
    base: "eff1f5", mantle: "e6e9ef", surface0: "ccd0da", surface1: "bcc0cc",
    text: "4c4f69", subtext0: "6c6f85", overlay0: "9ca0b0",
    mauve: "8839ef", teal: "179299", peach: "fe640b", blue: "1e66f5",
    green: "40a02b", pink: "ea76cb", yellow: "df8e1d", sky: "04a5e5",
    red: "d20f39"
  })

  function c(key) {
    var palette = dark ? darkPalette : lightPalette
    return "#" + (palette[key] || palette.text)
  }

  readonly property color base: c("base")
  readonly property color mantle: c("mantle")
  readonly property color surface0: c("surface0")
  readonly property color surface1: c("surface1")
  readonly property color text: c("text")
  readonly property color subtext0: c("subtext0")
  readonly property color overlay0: c("overlay0")
}

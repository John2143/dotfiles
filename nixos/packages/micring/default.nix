# micring: an always-on 5-minute ring buffer of the microphone plus chosen app
# playback, which can be clipped, held, and transcribed with voxtype.
#
# The Python is stdlib only; everything it shells out to (pw-record, pw-link,
# pw-dump, pw-metadata, ffmpeg, notify-send, wl-copy, xdg-open, quickshell and
# the ML voxtype build) is baked into its PATH here, so nothing depends on the
# session PATH for anything but systemctl.
{
  lib,
  writers,
  pipewire,
  ffmpeg-headless,
  libnotify,
  quickshell,
  wl-clipboard,
  xdg-utils,
  voxtype,
}: let
  runtimePath = lib.makeBinPath [
    pipewire
    ffmpeg-headless
    libnotify
    quickshell
    wl-clipboard
    xdg-utils
    voxtype
  ];
in
  writers.writePython3Bin "micring" {flakeIgnore = ["E501" "W503"];}
  (builtins.replaceStrings ["@RUNTIME_PATH@" "@VIEWER_DIR@"]
    [runtimePath "${./viewer}"]
    (builtins.readFile ./micring.py))

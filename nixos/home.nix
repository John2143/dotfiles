{
  config,
  inputs,
  pkgs,
  lib,
  pkgs-stable,
  compName,
  ...
}: let
  # Blank the monitors on demand, but never while the session is locked: DPMS off with a
  # locker up is the documented crash path (hyprwm/hyprlock#953 issues 1+2, #434, #480).
  # LockedHint catches the stale-lock case where no locker process is left to grep for;
  # Noctalia's own lock state (`noctalia msg status`) catches a lock whose PAM session
  # has not been updated yet.
  hypr-blank = pkgs.writeShellApplication {
    name = "hypr-blank";
    runtimeInputs = [ pkgs.coreutils pkgs.systemd pkgs.hyprland pkgs.libnotify pkgs.jq pkgs.noctalia ];
    text = ''
      sid="''${XDG_SESSION_ID:-}"
      [ -n "$sid" ] || sid="$(loginctl show-user "''${USER:-$(id -un)}" -p Display --value 2>/dev/null || true)"
      hint="$(loginctl show-session "''${sid:-0}" -p LockedHint --value 2>/dev/null || true)"
      noctalia_locked="$(noctalia msg status 2>/dev/null | jq -r '.locked // false' 2>/dev/null || true)"
      if [ "$hint" = "yes" ] || [ "$noctalia_locked" = "true" ]; then
        notify-send -u low "Screen blank skipped" "session is locked (LockedHint=$hint, noctalia=$noctalia_locked) — DPMS off while locked is a known crash path"
        exit 0
      fi
      hyprctl dispatch 'hl.dsp.dpms({ action = "disable" })'
    '';
  };

  # Bound Hyprland's log, which is a firehose whenever a screencast is live
  # (xdg-desktop-portal-hyprland, Fluxer/Discord). The portal used until 2026-12-14 opened
  # a capture session per frame (measured 2026-12-13: ~113 sessions/s while DP-3 was
  # shared) and Hyprland writes five DEBUG lines for each, ~56 KiB/s.
  # Hyprland opens the log WITHOUT O_APPEND and keeps its fd, so truncating the file in
  # place frees the tmpfs pages while the writer's offset keeps climbing: the file turns
  # sparse and `st_size` reads as gigabytes, while `du` (allocated) is the number the cap
  # applies to. Renaming or deleting the file instead would leave Hyprland writing to an
  # unlinked inode, and nothing would grow at the path.
  hypr-log-cap = pkgs.writeShellApplication {
    name = "hypr-log-cap";
    runtimeInputs = [ pkgs.coreutils ];
    text = ''
      rt="''${XDG_RUNTIME_DIR:-/run/user/$(id -u)}"
      limit="''${HYPR_LOG_CAP_BYTES:-67108864}" # 64 MiB allocated
      keep="''${HYPR_LOG_KEEP_BYTES:-8388608}"  # 8 MiB tail per rotation
      for f in "$rt"/hypr/*/hyprland.log; do
        [ -f "$f" ] || continue
        used="$(du -B1 "$f" 2>/dev/null | cut -f1)" || continue
        [ -n "$used" ] && [ "$used" -gt "$limit" ] || continue
        sig="$(basename "$(dirname "$f")")"
        out="/tmp/hyprland-$sig-$(date +%Y%m%d-%H%M%S).tail.log"
        if tail -c "$keep" "$f" >"$out" 2>/dev/null; then :; else
          rm -f "$out"
          out=""
        fi
        : >"$f" || continue
        printf 'hypr-log-cap: %s (%s allocated) -> %s\n' "$f" "$used" "''${out:-no snapshot}"
      done
      # Two snapshots are enough to see what preceded a stop date; /tmp is on disk here.
      find /tmp -maxdepth 1 -name 'hyprland-*.tail.log' -printf '%T@ %p\n' 2>/dev/null |
        sort -rn | tail -n +3 | cut -d' ' -f2- |
        while IFS= read -r old; do rm -f "$old"; done || true
    '';
  };

  # Hyprland's main thread can wedge on a flapping output and never return to its event
  # loop. Measured 2026-12-13, twice in two hours: DP-3 at 2560x1440@239.97 dropped, and
  # each time the compositor sat at 1.0 cores of pure userspace with no IPC — hyprctl
  # timed out, connections queued on .socket.sock, the log stopped, the screen froze.
  # Nothing can be dispatched into a wedged main thread, so the only recovery is a
  # restart. The restart lands on the greetd login prompt, which needs a password at
  # tty1 (no autologin by design), so this only helps when someone is at the desk.
  # Three consecutive timeouts before acting, so one slow moment is not a session kill.
  hyprland-watchdog = pkgs.writeShellApplication {
    name = "hyprland-watchdog";
    runtimeInputs = [ pkgs.coreutils pkgs.hyprland pkgs.procps pkgs.systemd ];
    text = ''
      state="''${XDG_RUNTIME_DIR:-/run/user/$(id -u)}/hyprland-watchdog.fails"
      max="''${HYPRLAND_WATCHDOG_FAILS:-3}"
      # The nixpkgs wrapper renames the process to .Hyprland-wrapp (comm is cut to 15 chars);
      # -n picks the newest when a dead session's compositor lingers.
      pid="$(pgrep -n -u "$(id -u)" -x 'Hyprland|\.Hyprland-wrapp')" || true
      # No compositor at all: nothing to watch, and a kill would be a no-op.
      if [ -z "''${pid:-}" ]; then rm -f "$state"; exit 0; fi
      # hyprctl needs the instance signature. Find the live compositor's own directory
      # by matching $pid against the first line of each hyprland.lock. The user
      # manager's HYPRLAND_INSTANCE_SIGNATURE can still name the previous session after
      # a compositor abort and relogin when the manager lingered (Linger=yes on office),
      # and every check would then fail against the dead socket and abort a healthy
      # compositor. With no matching live directory, stay out of the way rather than
      # guess.
      sig=""
      for lock in "''${XDG_RUNTIME_DIR:-/run/user/$(id -u)}"/hypr/*/hyprland.lock; do
        if [ ! -f "$lock" ]; then continue; fi
        lpid="$(head -n 1 "$lock" 2>/dev/null || true)"
        if [ "$lpid" = "$pid" ]; then
          sig="$(basename "$(dirname "$lock")")"
          break
        fi
      done
      if [ -z "$sig" ]; then rm -f "$state"; exit 0; fi
      if HYPRLAND_INSTANCE_SIGNATURE="$sig" timeout 10 hyprctl monitors >/dev/null 2>&1; then
        rm -f "$state"
        exit 0
      fi
      fails=0
      # `[ -f ] && x` would return 1 on the first timeout and errexit would end the run
      # before the counter moves, so this is an if.
      if [ -f "$state" ]; then fails="$(cat "$state" 2>/dev/null || echo 0)"; fi
      fails=$((fails + 1))
      printf '%s\n' "$fails" >"$state"
      logger -t hyprland-watchdog -p user.warning "hyprctl timed out $fails time(s); Hyprland pid $pid"
      if [ "$fails" -ge "$max" ]; then
        rm -f "$state"
        logger -t hyprland-watchdog -p user.err "Hyprland pid $pid unresponsive on $fails consecutive checks: aborting it so systemd-coredump captures the stack and greetd offers a fresh session"
        kill -ABRT "$pid" || true
      fi
    '';
  };

  # Screen capture: record a region with wf-recorder, upload the MKV, and let the
  # site's Temporal pipeline build the web MP4 (H.264 sources are remuxed with
  # `-c copy`, not re-encoded). The script body lives in .config/screenrec.sh so it
  # stays readable and shellcheck-able; writeShellApplication adds the shebang,
  # `set -o errexit/nounset/pipefail`, the PATH and the shellcheck run.
  screenrec = pkgs.writeShellApplication {
    name = "screenrec";
    runtimeInputs = [
      pkgs.coreutils
      pkgs.util-linux # flock
      pkgs.jq
      pkgs.curl
      pkgs.slurp
      pkgs.libnotify # notify-send
      pkgs.fuzzel
      pkgs.wl-clipboard
      pkgs.trash-cli
      pkgs.xdg-utils
      pkgs.hyprland # hyprctl
      pkgs-stable.wf-recorder
    ];
    text = builtins.readFile ../.config/screenrec.sh;
  };

  # Screenshots must show what is actually on screen, but the screen-share blackout
  # (no_screen_share window rules) filters every wlr-screencopy client and Noctalia
  # captures with wlr-screencopy. Lift the blackout for the run of one capture and
  # put it back when Noctalia's overlay closes; if the overlay never opens (IPC
  # error) the blackout is restored after ~5 s.
  #
  # While a share or a recording is running the blackout stays on: un-blackening then
  # would feed the private windows into the live stream for as long as the overlay is
  # open. Window props only: notification toasts are layer surfaces and cannot be
  # un-blackened at runtime.
  screenshot-visible = pkgs.writeShellApplication {
    name = "screenshot-visible";
    runtimeInputs = [ pkgs.coreutils pkgs.hyprland pkgs.jq pkgs.noctalia pkgs.pipewire pkgs.libnotify ];
    text = ''
      private='^(TeamSpeak 3|[Dd]iscord|[Vv]esktop|[Oo]bsidian|app\.fluxer\.FluxerDesktop|fluxer(-bin)?)$'

      # Mirrors the window rules: the class list above, plus the Firefox windows the
      # Bitwarden title rule blacks out (its extension panel is a popup, not a window).
      addresses="$(hyprctl -j clients | jq -r --arg re "$private" '.[] | select((.class | test($re)) or ((.class | test("^firefox$")) and (.title | test("^Bitwarden")))) | .address')"

      blackout() {
        local address
        for address in $addresses; do
          hyprctl dispatch "hl.dsp.window.set_prop({ prop = \"no_screen_share\", value = \"$1\", window = \"address:$address\" })" >/dev/null || true
        done
      }

      overlay_open() {
        hyprctl -j layers | jq -e '[.. | .namespace? // empty | select(test("^noctalia-(screenshot-region|annotate)$"))] | any' >/dev/null
      }

      # A live capture is either a portal screencast (xdg-desktop-portal-hyprland publishes
      # a PipeWire node named xdph-streaming-<id>, src/portals/Screencopy.cpp:1325) or a
      # local wf-recorder run (screenrec). This script's own capture has not started yet.
      capturing() {
        pw-dump 2>/dev/null | jq -e 'any(.[]; ((.info?.props?["node.name"]? // "") | startswith("xdph-streaming-")))' >/dev/null && return 0
        pgrep -x wf-recorder >/dev/null 2>&1 && return 0
        return 1
      }

      lifted=0
      if capturing; then
        notify-send -u low "Screenshot keeps the share blackout" "a screen capture is running, so private windows stay black in this screenshot" || true
      else
        blackout 0
        lifted=1
        trap 'blackout 1' EXIT
      fi

      status=0
      noctalia msg "$@" || status=$?

      # The IPC replies as soon as the overlay is scheduled; the frame is captured
      # while it is open, so wait for it to appear and then for it to close. The
      # deadline stops an abandoned overlay from leaving the blackout off.
      if [ "$lifted" = 1 ]; then
        for _ in $(seq 1 50); do
          overlay_open && break
          sleep 0.1
        done
        deadline=$((SECONDS + 900))
        while overlay_open && [ "$SECONDS" -lt "$deadline" ]; do
          sleep 0.1
        done
      fi

      exit "$status"
    '';
  };

  # voxtype: GPU whisper, multilingual. office is 8 P-cores + 16 E-cores and measured best
  # at 16 threads (2.01 s/short clip; 24 was 4% faster, 32 thrashed on E-cores). arch is
  # 8C/16T, where 8 physical threads is the right count.
  voxtypeThreads = if compName == "office" then 16 else 8;
  voxtypeModel = "large-v3-turbo";
  # arch (Pascal, fp16: 0) is encoder-bound: constrained 4-language detection costs a second full
  # encoder pass (~1.4 s) and the full 30 s window another ~1 s. Measured on arch, same 5.4 s
  # clip: 4 langs/no cwo 3.0 s, 4 langs/cwo 1.9 s, en/no cwo 1.55 s, en+cwo 0.51 s.
  # office is 0.25 s either way on the 7900 XTX (fp16 + coopmat), so it keeps all four languages.
  voxtypeLanguage =
    if compName == "office"
    then ''["en", "es", "fr", "zh"]''
    else ''"en"'';
  voxtypeContextWindow = compName != "office";

  # ECAPA-TDNN speaker-embedding model (GGUF, voxasr native embedder) for voxtype's
  # ML/hybrid diarization. Pinned so micring's first transcription does not download it
  # at runtime (voxtype src/setup/model.rs).
  ecapaModel = pkgs.fetchurl {
    url = "https://models.voxtype.io/diarization/ecapa-tdnn-f16-gguf/ecapa-tdnn-f16.gguf";
    hash = "sha256-AVH4qC2tsMTWR9TH8Poev2Y37GA8lbqhDpV1fzat8tU=";
  };
  # Only the desktops run micring; other hosts should not fetch a 40 MB model.
  micringHost = builtins.elem compName ["arch" "office"];

  primaryPackages = with pkgs; [
    # fonts
    # https://github.com/NixOS/nixpkgs/blob/master/pkgs/data/fonts/nerdfonts/shas.nix
    playerctl
    nerd-fonts.jetbrains-mono # font
    nerd-fonts.roboto-mono # font also, "FiraCode" "DejaVuSansMono" "FiraMono"

    # cli
    ffmpeg

    #@ embedded programming
    #@ gcc-arm-embedded # arm compiler
    #@ openocd # open debugger
    #@ probe-rs # rust <-> stm32
    #@ stlink # stm32 programmer
    #@ stm32cubemx # stm32 ide

    # desktop tools (bars, clipbaords, notifications, etc)
    pulseaudio # pactl (audio)
    kdePackages.dolphin # file browser
    thunar # file browser 2
    wl-clipboard # copy-paste via cli
    jetbrains-mono # font
    alacritty # terminal
    pwvucontrol # volume control
    pkgs-stable.pamixer # volume control
    wl-clipboard-x11 # clipboard compatibility for some apps
    libnotify # notifications cli
    fuzzel # dmenu-style picker (screenrec clip menu)
    #spotifyd # play to spotify device if needed

    hypr-blank # blank the monitors; refuses while the session is locked
    screenrec # region capture -> upload; CTRL+SHIFT+9 / 6 / 0 / 8
    screenshot-visible # region screenshot that ignores the screen-share blackout

    # desktop programs (programs you can open)
    firefox # browser
    # floorp # browser
    gthumb # image viewer
    #vesktop # discord
    #discordo # discord
    #equibop # discord
    # discord-canary # discord
    #@ krita
    #@ kdePackages.kdenlive # video editor
    # kdeconnect # phone sync (now in main settings)
    #v4l-utils # video inputs for linux (obs)
    vlc # video player
    wev # wayland event viewer

    # Other / unsorted
    appimage-run
    #@ betaflight-configurator
    lshw
    #@ darktable
    # kubernetes-helm

    gparted

    pavucontrol # audio
    qpwgraph

    #plasma5Packages.kdeconnect-kde
    #kdePackages.ark
    #kdePackages.gwenview
    #warp-terminal # agent terminal

    #wineWowPackages.stable
    ungoogled-chromium # browser backup

    xlsclients
  ];

  # not needed for minimal stuff not on security cam
  extensionPackages = with pkgs; [
    discord # discord
    # Fluxer, the Discord alternative this fleet self-hosts at
    # chat.john.cloud.2143.me (tenant-john/deploy/fluxer). nixpkgs ships the
    # official AppImage as fluxer-bin; only office and arch get this list.
    fluxer-bin
    fluxer-canary-bin
    wineWow64Packages.stable
    #wineWow64Packages.waylandFull
    #wine64

    winetricks
    slurp # use mouse to get a point on screen
    pkgs-stable.wf-recorder # screen recording
    pkgs-stable.normcap # OCR screen recognition
    hyprpicker # color picker

    temurin-jre-bin-21 # java

    # both these depend on deno, which takes forever to compile on non-gui hosts
    # also clang ICE in rusty-v8 on unstable, so pull from stable
    #pkgs-stable.yt-dlp # youtube-dl
    #pkgs-stable.mpv # video player
    #nicotine-plus # soulseek client

    #mullvad-vpn # vpn  # DISABLED: gitlab.gnome.org 503 for gtk-doc dependency
    #plex-desktop # plex
    #spotify # music
    (prismlauncher.override {
      jdks = [
        #temurin-bin-21
        #temurin-bin-8
        temurin-bin-17
      ];
    })
    #r2modman # game modding
    #rusty-path-of-building # Path of Exile build planner
    #bitwarden-desktop # password manager
    kind
    pkgs-stable.mongodb-compass
    doctl # DigitalOcean CLI
    hcloud # Hetzner CLI
    desec-dns # deSEC DNS API client: domains, rrsets, scoped tokens
    rclone # S3/B2/RustFS sync
    velero # K8s backup/migration
    e1s
    dbeaver-bin # db browser

    # code-cursor # agent terminal: I swapped to omp
    obs-studio # streaming
    easyeffects
    evremap
    imagemagick
    #godot # game engine / gdscript
    gdtoolkit_4 # gdscript linter/formatter
    protonup-qt

    #hyprcap # video screenshot tool for hyprland

    #nvtop # unfree
  ];

  # If we are on office computer, then also add the following:
  optionalPackagesOffice = with pkgs; [
    amdgpu_top # gpu stats
    kicad # PCB Hardware Layout (includes kicad-cli)
    #blender
    #openscad # parametric 3D CAD
    #wine-wayland # wine
  ];

  # On my other computer, I want to install these
  optionalPackagesUpstairs = with pkgs; [
    kicad # PCB Hardware Layout (includes kicad-cli)
    #prusa-slicer # 3d printer slicer
    monero-cli
    monero-gui
    cryptsetup
    woeusb-ng

    #wineWowPackages.stable
    #winetricks
    #wineWowPackages.waylandFull
  ];
in {
  imports = [
    ./home-cli.nix
    ./modules/theme.nix
    ./modules/status-helpers.nix
    ./modules/noctalia.nix
    ./modules/autoclicker.nix
    ./modules/micring.nix
    ./modules/little-oil-record.nix
  ];

  home.pointerCursor = {
    enable = true;
    name = "Adwaita";
    package = pkgs.adwaita-icon-theme;
    size = 24;
    gtk.enable = true;
  };

  services.udiskie = {
    enable = true;
    settings.program_options = {};
  };

  # Check hostname to determine what to install
  home.packages =
    if compName == "office"
    then primaryPackages ++ optionalPackagesOffice ++ extensionPackages
    else if compName == "arch"
    then primaryPackages ++ optionalPackagesUpstairs ++ extensionPackages
    else primaryPackages;


  wayland.windowManager.hyprland = let
    mkLua = lib.generators.mkLuaInline;
    # Workspaces are numbered and shown by name via default_name. Since Hyprland 0.57,
    # named workspaces have no id in the IPC; Waybar 0.15 keys its buttons on that id
    # and drops named workspaces from the bar. Ids also order the bar.
    ws = {
      A1 = "1"; A2 = "2"; A3 = "3"; A4 = "4"; A5 = "5";
      B1 = "6"; B2 = "7"; B3 = "8"; B4 = "9"; B5 = "10";
      disc = "11"; obsidian = "12"; spotify = "13"; steam = "14"; ts = "15";
      # MOONLIGHT (the iPad's headless output, modules/ipad-display.nix).
      ip1 = "16"; ip2 = "17";
    };
    # persistent keeps every fixed workspace alive (and therefore in Noctalia's
    # `workspaces` widget) even while empty — being called "default" for a monitor is
    # not enough once a named workspace has been focused elsewhere.
    wsRule = name: monitor: { workspace = ws.${name}; default_name = name; monitor = mkLua monitor; default = true; persistent = true; };
  in {
    enable = true;
    package = pkgs.hyprland;
    xwayland.enable = true;
    systemd.enable = true;
    # `systemd.variables` replaces the module default (it is a plain `default`), so the
    # whole list is repeated here. XDG_SESSION_ID is what Noctalia uses to find the
    # logind session for its unit: it resolves $XDG_SESSION_ID first and only then falls
    # back to SessionForPID, which fails because the unit lives in
    # user@1000.service/app.slice rather than session-c1.scope. Without it the lock
    # signal monitor is disabled (`loginctl lock-session` never reaches the shell) and
    # the brightness service logs NoSessionForPID on every run.
    systemd.variables = [
      "DISPLAY"
      "HYPRLAND_INSTANCE_SIGNATURE"
      "WAYLAND_DISPLAY"
      "XDG_CURRENT_DESKTOP"
      "XDG_SESSION_TYPE"
      "XDG_SESSION_ID"
    ];
    configType = "lua";

    settings = {
      # ---- Locals (Lua variables) ----
      terminal = { _var = (if compName == "arch" then "systemd-run --user --scope --slice=terminal.slice -- alacritty" else "alacritty"); };
      fileManager = { _var = "dolphin"; };
      menu = { _var = "noctalia msg panel-toggle launcher"; };
      mainMod = { _var = "SUPER"; };
      MONITOR_LEFT = { _var = if compName == "office" then "DP-2" else "DP-3"; };
      MONITOR_RIGHT = { _var = if compName == "office" then "DP-1" else "HDMI-A-2"; };

      # ---- Monitors ----
      monitor = [
        { output = mkLua "MONITOR_LEFT"; mode = (if compName == "arch" then "2560x1440@239.97" else "highrr"); position = "0x0"; scale = 1; bitdepth = 8; }
        { output = mkLua "MONITOR_RIGHT"; mode = (if compName == "arch" then "2560x1440@144" else "highrr"); position = "2560x0"; scale = 1; }
      ];

      # ---- Environment ----
      env = [
        { _args = ["XCURSOR_SIZE" "24"]; }
        { _args = ["XCURSOR_THEME" "Adwaita"]; }
        # Qt apps take their palette from the settings portal (theme-switch).
        { _args = ["QT_QPA_PLATFORMTHEME" "xdgdesktopportal"]; }
      ];

      # ---- Curves ----
      curve = [
        { _args = ["myBezier" { type = "bezier"; points = [ [0.05 0.9] [0.1 1.05] ]; }]; }
      ];

      # ---- Animations ----
      animation = [
        { _args = [{ leaf = "windows"; enabled = true; speed = 7; bezier = "myBezier"; }]; }
        { _args = [{ leaf = "windowsOut"; enabled = true; speed = 7; bezier = "default"; style = "popin 80%"; }]; }
        { _args = [{ leaf = "border"; enabled = true; speed = 10; bezier = "default"; }]; }
        { _args = [{ leaf = "borderangle"; enabled = true; speed = 8; bezier = "default"; }]; }
        { _args = [{ leaf = "fade"; enabled = true; speed = 7; bezier = "default"; }]; }
        { _args = [{ leaf = "workspaces"; enabled = true; speed = 6; bezier = "default"; }]; }
      ];

      # ---- Main config (hl.config) ----
      config = {
        debug = {
          # Off: the log costs CPU per captured frame during a share, and the watchdog's
          # cores are the diagnostic now. hyprland-log-cap stays as a backstop.
          disable_logs = true;
        };

        general = {
          gaps_in = 2;
          gaps_out = 5;
          border_size = 2;
          # col (active_border/inactive_border) is applied by nixos/modules/theme.nix.
          layout = "dwindle";
          allow_tearing = true;
        } // (if compName == "secu" then { gaps_in = 0; gaps_out = 0; } else {});

        decoration = {
          rounding = 3;
          blur = {
            enabled = true;
            size = 3;
            passes = 1;
          };
        };

        dwindle = {
          preserve_split = true;
        };

        misc = {
          disable_splash_rendering = true;
          force_default_wallpaper = 0;
          # lets a fresh Noctalia lock take over a lock whose owner died — without it Hyprland
          # refuses every re-lock and the session is stuck locked with no prompt (2026-09-17)
          allow_session_lock_restore = true;
        };

        input = {
          kb_layout = "us";
          kb_variant = "";
          kb_model = "";
          kb_options = "ctrl:nocaps,fkeys:basic_13-24";
          kb_rules = "";
          follow_mouse = 0;
          touchpad = {
            natural_scroll = false;
          };
          # 1:1 on purpose. Firefox's Wayland pointer lock drops every motion event under 1 px
          # (bugzilla 1739598), so a gain below 1 is a deadzone in browser games. Pointer speed
          # comes from the mice's onboard DPI instead (office G502 X, arch G502 HERO). 2026-11-08
          sensitivity = 0;
          accel_profile = "flat";
        };
      };

      # ---- Workspace rules ----
      workspace_rule = [
        (wsRule "A1" "MONITOR_LEFT")
        (wsRule "A2" "MONITOR_LEFT")
        (wsRule "A3" "MONITOR_LEFT")
        (wsRule "A4" "MONITOR_LEFT")
        (wsRule "A5" "MONITOR_LEFT")
        (wsRule "B1" "MONITOR_RIGHT")
        (wsRule "B2" "MONITOR_RIGHT")
        (wsRule "B3" "MONITOR_RIGHT")
        (wsRule "B4" "MONITOR_RIGHT")
        (wsRule "B5" "MONITOR_RIGHT")
        (wsRule "ts" "MONITOR_RIGHT")
        (wsRule "disc" "MONITOR_RIGHT")
        (wsRule "steam" "MONITOR_RIGHT")
        (wsRule "obsidian" "MONITOR_RIGHT")
        (wsRule "spotify" "MONITOR_RIGHT")
        # The iPad's output is dynamic, so these are written out rather than
        # built with wsRule: that helper always sets default = true, and only the
        # first workspace of a monitor may be the default. monitor needs the
        # quoted Lua string; mkLua would look up a nonexistent Lua variable.
        { workspace = ws.ip1; default_name = "ip1"; monitor = mkLua ''"MOONLIGHT"''; default = true; }
        { workspace = ws.ip2; default_name = "ip2"; monitor = mkLua ''"MOONLIGHT"''; }
      ];
      # ---- Layer rules (Noctalia surfaces) ----
      # Noctalia animates its own surfaces; Hyprland's layersIn/out fights that and tears.
      # The second rule adds the blur the removed waybar rule used to provide.
      layer_rule = [
        { name = "noctalia-no-anim"; match = { namespace = "^noctalia-(bar-.+|notification|dock|panel|attached-panel|osd|window-switcher)$"; }; no_anim = true; }
        { name = "noctalia-blur"; match = { namespace = "^noctalia-(bar-.+|notification|dock|panel|attached-panel|osd|window-switcher)$"; }; ignore_alpha = 0.5; blur = true; blur_popups = true; }
        # Shell surfaces that carry content a share must not leak: notification toasts
        # (message text), the panel and attached panel (notification centre, clipboard,
        # media) and the window switcher/overview launcher (window titles and previews).
        # Window rules cannot reach layer surfaces; the bar stays visible.
        { name = "noctalia-share-privacy"; match = { namespace = "^noctalia-(notification|panel|attached-panel|window-switcher|overview-launcher)$"; }; no_screen_share = true; }
      ];
      # ---- Window rules ----
      window_rule = [
        # Noctalia's Settings window is the only xdg-toplevel it creates; everything else
        # is a layer surface. 9:16-ish portrait panel, floating.
        { match = { class = "^dev\\.noctalia\\.Noctalia$"; }; float = true; size = "monitor_w*0.5625 monitor_h*0.85"; }
        # micring's transcript viewer: a floating reading window, 60% x 85%.
        { match = { class = "^micring$"; }; float = true; size = "monitor_w*0.6 monitor_h*0.85"; }
        # steam
        { match = { class = "^[Ss]team$"; }; workspace = ws.steam; no_initial_focus = true; }
        # TeamSpeak + qpwgraph
        { match = { class = "TeamSpeak 3"; }; workspace = ws.ts; }
        { match = { class = "org.rncbc.qpwgraph"; }; workspace = ws.ts; }
        # discord / vesktop
        { match = { class = "^[Vv]esktop$"; }; workspace = ws.disc; no_initial_focus = true; }
        { match = { class = "^[Dd]iscord$"; }; workspace = ws.disc; no_initial_focus = true; }
        # obsidian
        { match = { class = "^[Oo]bsidian$"; }; workspace = ws.obsidian; no_initial_focus = true; }
        # spotify
        { match = { class = "^[Ss]potify$"; }; workspace = ws.spotify; no_initial_focus = true; }
        # xwaylandvideobridge (hide)
        { match = { class = "^xwaylandvideobridge$"; }; opacity = "0.0 override 0.0 override"; no_anim = true; no_focus = true; no_initial_focus = true; }
        # PoE trading overlays, old and new fork (hide)
        { match = { class = "^(awakened-poe-trade|exiled-exchange-2)$"; }; no_anim = true; no_focus = true; no_blur = true; no_initial_focus = true; }
        # Screen-share privacy: Hyprland paints black rectangles over these windows in
        # every capture (wlr-screencopy -- what xdg-desktop-portal-hyprland uses -- and
        # ext-image-capture), while the local compositor keeps drawing them normally.
        # Captures taken with wlr-screencopy, hyprcap among them, are filtered too.
        # Add an app by class here to keep it out of every screen share.
        { match = { class = "TeamSpeak 3"; }; no_screen_share = true; }
        { match = { class = "^([Dd]iscord|[Vv]esktop)$"; }; no_screen_share = true; }
        { match = { class = "^[Oo]bsidian$"; }; no_screen_share = true; }
        # Fluxer reports the class its desktop entry declares. Read off the running client
        # 2026-12-12 (`hyprctl -j clients`): the bwrap wrapper does not change the app_id,
        # so `app.fluxer.FluxerDesktop` is what Hyprland matches, not `fluxer-bin`. The bare
        # names cover a binary started outside the packaged desktop entry.
        { match = { class = "^(app\\.fluxer\\.FluxerDesktop|fluxer(-bin)?)$"; }; no_screen_share = true; }
        # Bitwarden's extension panel is a Wayland popup surface of the Firefox window,
        # not a window, so it cannot carry a rule of its own and only appears black when
        # the whole browser is blacked out. This covers the vault's pop-out window (page
        # title "Bitwarden") and any Firefox window whose active tab is a Bitwarden page.
        { match = { class = "^firefox$"; title = "^Bitwarden"; }; no_screen_share = true; }
        # polkit auth dialogs
        { match = { title = "^(Authentication required|Authentication Required).*"; }; float = true; center = true; }
      ];
      # ---- Binds ----
      bind = [
        # App launchers
        { _args = [(mkLua ''mainMod .. " + Return"'') (mkLua "hl.dsp.exec_cmd(terminal)")]; }
        { _args = [(mkLua ''mainMod .. " + Space"'') (mkLua "hl.dsp.exec_cmd(menu)")]; }
        { _args = [(mkLua ''mainMod .. " + CTRL + Space"'') (mkLua "hl.dsp.exec_cmd(fileManager)")]; }
        { _args = [(mkLua ''mainMod .. " + E"'') (mkLua "hl.dsp.exec_cmd(fileManager)")]; }
        { _args = [(mkLua ''mainMod .. " + Q"'') (mkLua "hl.dsp.window.close()")]; }
        # Light/dark toggle (also Noctalia's theme control and `theme-switch toggle`).
        { _args = [(mkLua ''mainMod .. " + SHIFT + T"'') (mkLua ''hl.dsp.exec_cmd([[theme-switch toggle]])'')]; }

        # bspwm-like
        { _args = [(mkLua ''mainMod .. " + D"'') (mkLua "hl.dsp.window.pseudo()")]; }
        { _args = [(mkLua ''mainMod .. " + F"'') (mkLua "hl.dsp.window.fullscreen()")]; }
        { _args = [(mkLua ''mainMod .. " + S"'') (mkLua ''hl.dsp.window.float({ action = "toggle" })'')]; }
        { _args = [(mkLua ''mainMod .. " + SHIFT + S"'') (mkLua ''hl.dsp.layout("togglesplit")'')]; }

        # Clipboard
        { _args = ["SUPER + V" (mkLua ''hl.dsp.exec_cmd([[noctalia msg panel-toggle clipboard]])'')]; }
        # Control center (notifications tab), settings, and the Noctalia window switcher
        # (hold semantics: the overlay stays up while ALT+Tab is held).
        { _args = ["SUPER + SHIFT + N" (mkLua ''hl.dsp.exec_cmd([[noctalia msg panel-toggle control-center notifications]])'')]; }
        { _args = ["SUPER + comma" (mkLua ''hl.dsp.exec_cmd([[noctalia msg settings-toggle]])'')]; }
        { _args = ["ALT + Tab" (mkLua ''hl.dsp.exec_cmd([[noctalia msg window-switcher hold]])'')]; }
        { _args = ["ALT + SHIFT + Tab" (mkLua ''hl.dsp.exec_cmd([[noctalia msg window-switcher hold reverse]])'')]; }

        # Screenshots — Noctalia's built-in region capture replaces grim/slurp/swappy.
        # The juush uploads take the PNG on stdin and write it to screenshot_location.
        { _args = ["CTRL + SHIFT + 1" (mkLua ''hl.dsp.exec_cmd([[screenshot-visible screenshot-region --copy-to-clipboard --no-save-to-file]])'')]; }
        { _args = ["CTRL + SHIFT + ALT + 1" (mkLua ''hl.dsp.exec_cmd([[screenshot-visible screenshot-region --copy-to-clipboard --no-save-to-file]])'')]; }
        { _args = ["CTRL + SHIFT + 2" (mkLua ''hl.dsp.exec_cmd([[screenshot-visible screenshot-region --annotate --no-save-to-file --no-copy-to-clipboard --pipe-to-command --pipe-command "fish -c 'set loc (screenshot_location); cat > \$loc; juush \$loc'"]])'')]; }
        { _args = ["CTRL + SHIFT + 3" (mkLua ''hl.dsp.exec_cmd([[sleep 1; screenshot-visible screenshot-region --no-save-to-file --no-copy-to-clipboard --pipe-to-command --pipe-command "fish -c 'set loc (screenshot_location); cat > \$loc; juush \$loc'"]])'')]; }
        { _args = ["CTRL + SHIFT + ALT + 4" (mkLua ''hl.dsp.exec_cmd([[screenshot-visible screenshot-region --no-save-to-file --no-copy-to-clipboard --pipe-to-command --pipe-command "fish -c 'set loc (screenshot_location); cat > \$loc; juush \$loc'"]])'')]; }
        { _args = ["CTRL + SHIFT + 4" (mkLua ''hl.dsp.exec_cmd([[screenshot-visible screenshot-region --no-save-to-file --no-copy-to-clipboard --pipe-to-command --pipe-command "fish -c 'set loc (screenshot_location); cat > \$loc; juush \$loc'"]])'')]; }
        { _args = ["CTRL + SHIFT + 5" (mkLua ''hl.dsp.exec_cmd([[fish -c 'wl-paste > ~/screenshots/clipboard.txt; juush ~/screenshots/clipboard.txt']])'')]; }
        # Screen recording: start (asks for a region), start reusing the last region,
        # stop, one-key toggle, and the last-clip menu.
        { _args = ["CTRL + SHIFT + 9" (mkLua ''hl.dsp.exec_cmd([[screenrec start]])'')]; }
        { _args = ["CTRL + SHIFT + ALT + 9" (mkLua ''hl.dsp.exec_cmd([[screenrec start --reuse]])'')]; }
        { _args = ["CTRL + SHIFT + 6" (mkLua ''hl.dsp.exec_cmd([[screenrec stop]])'')]; }
        { _args = ["CTRL + SHIFT + 0" (mkLua ''hl.dsp.exec_cmd([[screenrec toggle]])'')]; }
        { _args = ["CTRL + SHIFT + 8" (mkLua ''hl.dsp.exec_cmd([[screenrec last]])'')]; }
        { _args = ["CTRL + SHIFT + 7" (mkLua ''hl.dsp.exec_cmd([[fish -c 'hyprpicker | wl-copy']])'')]; }

        # Move focus (vim keys)
        { _args = [(mkLua ''mainMod .. " + H"'') (mkLua ''hl.dsp.focus({ direction = "left" })'')]; }
        { _args = [(mkLua ''mainMod .. " + J"'') (mkLua ''hl.dsp.focus({ direction = "down" })'')]; }
        { _args = [(mkLua ''mainMod .. " + K"'') (mkLua ''hl.dsp.focus({ direction = "up" })'')]; }
        { _args = [(mkLua ''mainMod .. " + L"'') (mkLua ''hl.dsp.focus({ direction = "right" })'')]; }

        # Workspace switching (left monitor A1-A5)
        { _args = [(mkLua ''mainMod .. " + 1"'') (mkLua ''function() hl.dispatch(hl.dsp.focus({ monitor = MONITOR_LEFT })) hl.dispatch(hl.dsp.focus({ workspace = "${ws.A1}" })) end'')]; }
        { _args = [(mkLua ''mainMod .. " + 2"'') (mkLua ''function() hl.dispatch(hl.dsp.focus({ monitor = MONITOR_LEFT })) hl.dispatch(hl.dsp.focus({ workspace = "${ws.A2}" })) end'')]; }
        { _args = [(mkLua ''mainMod .. " + 3"'') (mkLua ''function() hl.dispatch(hl.dsp.focus({ monitor = MONITOR_LEFT })) hl.dispatch(hl.dsp.focus({ workspace = "${ws.A3}" })) end'')]; }
        { _args = [(mkLua ''mainMod .. " + 4"'') (mkLua ''function() hl.dispatch(hl.dsp.focus({ monitor = MONITOR_LEFT })) hl.dispatch(hl.dsp.focus({ workspace = "${ws.A4}" })) end'')]; }
        { _args = [(mkLua ''mainMod .. " + 5"'') (mkLua ''function() hl.dispatch(hl.dsp.focus({ monitor = MONITOR_LEFT })) hl.dispatch(hl.dsp.focus({ workspace = "${ws.A5}" })) end'')]; }

        # Workspace switching (right monitor B1-B5, named)
        { _args = [(mkLua ''mainMod .. " + SHIFT + 1"'') (mkLua ''function() hl.dispatch(hl.dsp.focus({ monitor = MONITOR_RIGHT })) hl.dispatch(hl.dsp.focus({ workspace = "${ws.B1}" })) end'')]; }
        { _args = [(mkLua ''mainMod .. " + SHIFT + 2"'') (mkLua ''function() hl.dispatch(hl.dsp.focus({ monitor = MONITOR_RIGHT })) hl.dispatch(hl.dsp.focus({ workspace = "${ws.B2}" })) end'')]; }
        { _args = [(mkLua ''mainMod .. " + SHIFT + 3"'') (mkLua ''function() hl.dispatch(hl.dsp.focus({ monitor = MONITOR_RIGHT })) hl.dispatch(hl.dsp.focus({ workspace = "${ws.B3}" })) end'')]; }
        { _args = [(mkLua ''mainMod .. " + SHIFT + 4"'') (mkLua ''function() hl.dispatch(hl.dsp.focus({ monitor = MONITOR_RIGHT })) hl.dispatch(hl.dsp.focus({ workspace = "${ws.B4}" })) end'')]; }
        { _args = [(mkLua ''mainMod .. " + SHIFT + 5"'') (mkLua ''function() hl.dispatch(hl.dsp.focus({ monitor = MONITOR_RIGHT })) hl.dispatch(hl.dsp.focus({ workspace = "${ws.B5}" })) end'')]; }
        { _args = [(mkLua ''mainMod .. " + SHIFT + Q"'') (mkLua ''function() hl.dispatch(hl.dsp.focus({ monitor = MONITOR_RIGHT })) hl.dispatch(hl.dsp.focus({ workspace = "${ws.ts}" })) end'')]; }
        { _args = [(mkLua ''mainMod .. " + SHIFT + W"'') (mkLua ''function() hl.dispatch(hl.dsp.focus({ monitor = MONITOR_RIGHT })) hl.dispatch(hl.dsp.focus({ workspace = "${ws.disc}" })) end'')]; }
        { _args = [(mkLua ''mainMod .. " + SHIFT + E"'') (mkLua ''function() hl.dispatch(hl.dsp.focus({ monitor = MONITOR_RIGHT })) hl.dispatch(hl.dsp.focus({ workspace = "${ws.obsidian}" })) end'')]; }

        # Workspace scroll
        { _args = [(mkLua ''mainMod .. " + bracketright"'') (mkLua ''hl.dsp.focus({ workspace = "e-1" })'')]; }
        { _args = [(mkLua ''mainMod .. " + bracketleft"'') (mkLua ''hl.dsp.focus({ workspace = "e+1" })'')]; }

        # Move workspace to monitor
        { _args = [(mkLua ''mainMod .. " + CTRL + bracketright"'') (mkLua ''hl.dsp.exec_cmd("hyprctl dispatch movecurrentworkspacetomonitor r")'')]; }
        { _args = [(mkLua ''mainMod .. " + CTRL + bracketleft"'') (mkLua ''hl.dsp.exec_cmd("hyprctl dispatch movecurrentworkspacetomonitor l")'')]; }
        { _args = [(mkLua ''mainMod .. " + CTRL + period"'') (mkLua ''hl.dsp.exec_cmd("hyprctl dispatch movecurrentworkspacetomonitor 0")'')]; }
        { _args = [(mkLua ''mainMod .. " + CTRL + comma"'') (mkLua ''hl.dsp.exec_cmd("hyprctl dispatch movecurrentworkspacetomonitor 1")'')]; }
        { _args = [(mkLua ''mainMod .. " + CTRL + slash"'') (mkLua ''hl.dsp.exec_cmd("hyprctl dispatch movecurrentworkspacetomonitor 2")'')]; }
        # iPad: move the focused workspace / window to the headless output. The
        # dispatch takes a monitor name as readily as r/l/index.
        { _args = [(mkLua ''mainMod .. " + CTRL + I"'') (mkLua ''hl.dsp.exec_cmd("hyprctl dispatch movecurrentworkspacetomonitor MOONLIGHT")'')]; }
        { _args = [(mkLua ''mainMod .. " + CTRL + SHIFT + I"'') (mkLua ''hl.dsp.window.move({ workspace = "${ws.ip1}" })'')]; }

        # Move window to workspace
        { _args = [(mkLua ''mainMod .. " + CTRL + SHIFT + 1"'') (mkLua ''hl.dsp.window.move({ workspace = "${ws.A1}" })'')]; }
        { _args = [(mkLua ''mainMod .. " + CTRL + SHIFT + 2"'') (mkLua ''hl.dsp.window.move({ workspace = "${ws.A2}" })'')]; }
        { _args = [(mkLua ''mainMod .. " + CTRL + SHIFT + 3"'') (mkLua ''hl.dsp.window.move({ workspace = "${ws.A3}" })'')]; }
        { _args = [(mkLua ''mainMod .. " + CTRL + SHIFT + 4"'') (mkLua ''hl.dsp.window.move({ workspace = "${ws.A4}" })'')]; }
        { _args = [(mkLua ''mainMod .. " + CTRL + SHIFT + 5"'') (mkLua ''hl.dsp.window.move({ workspace = "${ws.A5}" })'')]; }
        { _args = [(mkLua ''mainMod .. " + CTRL + SHIFT + 6"'') (mkLua ''hl.dsp.window.move({ workspace = "${ws.B1}" })'')]; }
        { _args = [(mkLua ''mainMod .. " + CTRL + SHIFT + 7"'') (mkLua ''hl.dsp.window.move({ workspace = "${ws.B2}" })'')]; }
        { _args = [(mkLua ''mainMod .. " + CTRL + SHIFT + 8"'') (mkLua ''hl.dsp.window.move({ workspace = "${ws.B3}" })'')]; }
        { _args = [(mkLua ''mainMod .. " + CTRL + SHIFT + 9"'') (mkLua ''hl.dsp.window.move({ workspace = "${ws.B4}" })'')]; }
        { _args = [(mkLua ''mainMod .. " + CTRL + SHIFT + 0"'') (mkLua ''hl.dsp.window.move({ workspace = "${ws.B5}" })'')]; }
        { _args = [(mkLua ''mainMod .. " + CTRL + SHIFT + Q"'') (mkLua ''hl.dsp.window.move({ workspace = "${ws.ts}" })'')]; }
        { _args = [(mkLua ''mainMod .. " + CTRL + SHIFT + W"'') (mkLua ''hl.dsp.window.move({ workspace = "${ws.disc}" })'')]; }
        { _args = [(mkLua ''mainMod .. " + CTRL + SHIFT + E"'') (mkLua ''hl.dsp.window.move({ workspace = "${ws.obsidian}" })'')]; }

        # Sleep / wake / quit
        # locked = true: this key must fire while the session IS locked, otherwise a stale lock
        # leaves only the TTY escape. `session lock` is a request to Noctalia, which takes over
        # a lock whose owner died — that refusal is what bricked the session on 2026-09-17.
        { _args = ["CTRL + ALT + L" (mkLua ''hl.dsp.exec_cmd([[noctalia msg session lock]])'') { locked = true; }]; }
        { _args = ["CTRL + ALT + M" (mkLua ''hl.dsp.exec_cmd([[hypr-blank]])'')]; }
        { _args = ["Print" (mkLua ''hl.dsp.dpms({ action = "enable" })'')]; }
        { _args = [(mkLua ''mainMod .. " + SHIFT + M"'') (mkLua "hl.dsp.exit()")]; }

        # Voxtype voice-to-text (push-to-talk on SUPER+A)
        { _args = [(mkLua ''mainMod .. " + A"'') (mkLua ''hl.dsp.exec_cmd([[voxtype record start]])'')]; }
        { _args = [(mkLua ''mainMod .. " + A"'') (mkLua ''hl.dsp.exec_cmd([[voxtype record stop]])'') { release = true; }]; }

        # micring: transcribe the last 5 minutes, and hold from 5 min ago or from now.
        # The next press of the same hold key stops and transcribes it.
        { _args = [(mkLua ''mainMod .. " + SHIFT + A"'') (mkLua ''hl.dsp.exec_cmd([[micring transcribe 300]])'')]; }
        { _args = [(mkLua ''mainMod .. " + SHIFT + R"'') (mkLua ''hl.dsp.exec_cmd([[micring hold toggle --since 300]])'')]; }
        { _args = [(mkLua ''mainMod .. " + CTRL + SHIFT + R"'') (mkLua ''hl.dsp.exec_cmd([[micring hold toggle --since 0]])'')]; }
        # Dictation history panel (the focused bar, so a second bar does not double-toggle).
        { _args = [(mkLua ''mainMod .. " + SHIFT + V"'') (mkLua ''hl.dsp.exec_cmd([[noctalia msg plugin john/voxtype:bar focused history]])'')]; }

        # Media keys
        { _args = ["XF86AudioRaiseVolume" (mkLua ''hl.dsp.exec_cmd([[noctalia msg volume-up]])'')]; }
        { _args = ["XF86AudioLowerVolume" (mkLua ''hl.dsp.exec_cmd([[noctalia msg volume-down]])'')]; }
        { _args = [(mkLua ''mainMod .. " + XF86AudioRaiseVolume"'') (mkLua ''hl.dsp.exec_cmd([[fish -c "~/.config/focussed-vol-adjust.sh 0.05+"]])'')]; }
        { _args = [(mkLua ''mainMod .. " + XF86AudioLowerVolume"'') (mkLua ''hl.dsp.exec_cmd([[fish -c "~/.config/focussed-vol-adjust.sh 0.05-"]])'')]; }
        { _args = [(mkLua ''mainMod .. " + XF86AudioMute"'') (mkLua ''hl.dsp.exec_cmd([[fish -c "~/.config/focussed-vol-adjust.sh toggle"]])'')]; }


        # TeamSpeak mute: Prior mutes mic, Next mutes sound
        { _args = ["Prior" (mkLua ''hl.dsp.exec_cmd("teamspeak-mute-status --toggle")'')]; }
        { _args = ["Next" (mkLua ''hl.dsp.exec_cmd("teamspeak-mute-status --toggle-output")'')]; }
        { _args = ["KP_Subtract" (mkLua ''hl.dsp.pass({ window = "class:^(discord)$" })'')]; }
        { _args = ["XF86AudioPrev" (mkLua ''hl.dsp.pass({ window = "class:^(discord)$" })'')]; }

        # Pass CTRL+ALT+D to PoE trading overlays, old and new fork
        { _args = ["CTRL + ALT + D" (mkLua ''hl.dsp.pass({ window = "class:^(awakened-poe-trade|exiled-exchange-2)$" })'')]; }
        { _args = [(mkLua ''mainMod .. " + CTRL + ALT + D"'') (mkLua "hl.dsp.exec_cmd(terminal)")]; }

        # PoE shortcuts
        { _args = [(mkLua ''mainMod .. " + Z"'') (mkLua ''hl.dsp.exec_cmd([[fish -c 'ydotool key 28:1 28:0; ydotool type "/hideout"; ydotool key 28:1 28:0;']])'')]; }
        { _args = [(mkLua ''mainMod .. " + X"'') (mkLua ''hl.dsp.exec_cmd([[fish -c 'ydotool key 28:1 28:0; ydotool type "/menagerie"; ydotool key 28:1 28:0;']])'')]; }

        # PoE inventory tools
        { _args = ["F10" (mkLua ''hl.dsp.exec_cmd([[notify-send -u low "Little Oil" "Emptying inventory..." && fish -c 'little_oil emptyr']])'')]; }
        { _args = ["F11" (mkLua ''hl.dsp.exec_cmd([[notify-send -u low "Little Oil" "Emptying inventory..." && fish -c 'little_oil empty']])'')]; }
        { _args = ["F12" (mkLua ''hl.dsp.exec_cmd([[notify-send -u low "Little Oil" "Calibrating..." && fish -c 'little_oil reset_inv']])'')]; }

        # Autoclicker stop hotkey (the daemon keeps running; only the mode turns off)
        { _args = [(mkLua ''mainMod .. " + Escape"'') (mkLua ''hl.dsp.exec_cmd([[autoclicker off]])'')]; }
        # Notify slurp result
        { _args = [(mkLua ''mainMod .. " + N"'') (mkLua ''hl.dsp.exec_cmd([[fish -c "notify-send (slurp -p)"]])'')]; }

        # Rename workspace to active window class
        { _args = [(mkLua ''mainMod .. " + R"'') (mkLua ''hl.dsp.exec_cmd([[fish -c 'hyprctl dispatch renameworkspace $(hyprctl activeworkspace -j | jq -r ".id") $(hyprctl activewindow -j | jq -r ".class")']])'')]; }

        # Scroll workspaces
        { _args = [(mkLua ''mainMod .. " + mouse_down"'') (mkLua ''hl.dsp.focus({ workspace = "e+1" })'')]; }
        { _args = [(mkLua ''mainMod .. " + mouse_up"'') (mkLua ''hl.dsp.focus({ workspace = "e-1" })'')]; }

        # Mouse binds for move/resize
        { _args = [(mkLua ''mainMod .. " + mouse:272"'') (mkLua "hl.dsp.window.drag()") { mouse = true; }]; }
        { _args = [(mkLua ''mainMod .. " + mouse:273"'') (mkLua "hl.dsp.window.resize()") { mouse = true; }]; }
      ];

      # ---- Startup hook (runs after compositor is ready) ----
      on = [
        { _args = ["hyprland.start" (mkLua (''
          function()
            hl.exec_cmd("tmux setenv -g HYPRLAND_INSTANCE_SIGNATURE " .. os.getenv("HYPRLAND_INSTANCE_SIGNATURE"))
        '' + ''
            hl.exec_cmd("fish -c \"if test -f ~/dotfiles/.config/startup.fish; tmux new-session -d; sleep 1; fish ~/dotfiles/.config/startup.fish; end\"")
        '' + ''
            hl.exec_cmd("fish ~/.xprofile.fish")
            hl.exec_cmd("systemd-run --user --scope --slice=app.slice -- voxtype daemon")
          end
        ''))]; }
      ];
    };
  };

  home.activation.flatpakOverrides = lib.hm.dag.entryAfter ["writeBoundary"] ''
    ${pkgs.flatpak}/bin/flatpak remote-add --user --if-not-exists \
      flathub https://dl.flathub.org/repo/flathub.flatpakrepo || true
    ${pkgs.flatpak}/bin/flatpak install --user --noninteractive \
      flathub com.teamspeak.TeamSpeak3 || true
    # own-name: Qt's tray (StatusNotifierItem) must claim this bus name; PID is 5 inside the sandbox.
    ${pkgs.flatpak}/bin/flatpak override --user \
      --talk-name=org.kde.StatusNotifierWatcher \
      --own-name=org.kde.StatusNotifierItem-5-1 \
      com.teamspeak.TeamSpeak3 || true
  '';

  # blueman-applet's KillSwitch plugin soft-blocks hci0 whenever BlueZ restarts
  # and momentarily reports no powered adapter (2026-12-27 05:22:49, after
  # btproxy restarted bluetoothd). plugin-list holds user overrides only, so
  # "!KillSwitch" disables just that default plugin without pinning the others.
  # The activation unit's PATH has no dbus-daemon, hence the explicit path.
  home.activation.bluemanDisableKillSwitch = lib.hm.dag.entryAfter ["writeBoundary"] ''
    XDG_RUNTIME_DIR="''${XDG_RUNTIME_DIR:-/run/user/$(id -u)}" ${pkgs.dbus}/bin/dbus-run-session --dbus-daemon=${pkgs.dbus}/bin/dbus-daemon -- ${pkgs.dconf}/bin/dconf write /org/blueman/general/plugin-list "['!KillSwitch']" || true
  '';

  # flatpak's xdg-download (com.teamspeak.TeamSpeak3 --filesystems=xdg-download)
  # only resolves when ~/.config/user-dirs.dirs exists; without it the sandbox
  # gets no ~/Downloads bind mount.
  xdg.userDirs = lib.mkIf (compName == "arch") {
    enable = true;
    download = "$HOME/Downloads";
  };

  xdg.configFile = {
    "alacritty/alacritty.toml".source = config.lib.file.mkOutOfStoreSymlink ../.config/alacritty/alacritty.toml;

    # xdph defaults to 120; DP-3 runs at 240 and Hyprland's cost scales with capture rate.
    # Upstream xdph#440: the stream can still deliver up to ~2x this.
    "hypr/xdph.conf".text = ''
      screencopy {
          max_fps = 60
      }
    '';
    #"get_mullvad.fish".source = config.lib.file.mkOutOfStoreSymlink ../.config/get_mullvad.fish;

    "focussed-vol-adjust.sh".source =
      builtins.fetchGit {
        url = "https://github.com/Orbsa/hyprland-pipewire-focused-volume-adjust";
        ref = "master";
        rev = "c268b0269617c5109585044ef6eac8623090891f";
      }
      + "/hpfva.sh";

    # Voxtype dictation: whisper on the GPU (vulkanSupport in shared-configuration.nix),
    # large-v3-turbo with auto-detect constrained to the four languages actually dictated.
    # gpu_wait_secs is raised from the default 5 because the daemon is started from the
    # Hyprland hook and would otherwise load the model on CPU if it wins the render-node race.
    "voxtype/config.toml".text = ''
      # Managed by dotfiles/nixos/home.nix — edit the repo, not this file.
      state_file = "auto"
      engine = "whisper"

      [hotkey]
      key = "SCROLLLOCK"
      modifiers = []
      mode = "push_to_talk"
      enabled = false

      [audio]
      device = "default"
      sample_rate = 16000
      max_duration_secs = 60

      [whisper]
      model = "${voxtypeModel}"
      language = ${voxtypeLanguage}
      threads = ${toString voxtypeThreads}
      context_window_optimization = ${if voxtypeContextWindow then "true" else "false"}
      gpu_wait_secs = 20
      translate = false
      # Keep VRAM free while voxtype is idle, at the cost of a model load at the
      # start of each dictation. Both keys are needed: on_demand_loading stops
      # the model being held between recordings and gpu_isolation transcribes in
      # a child that exits so the driver actually hands the ~1.5 GiB back —
      # upstream's settings UI pairs them because either one alone leaves the
      # memory allocated. micring is unaffected: `voxtype meeting import` already
      # runs as its own short-lived process.
      on_demand_loading = true
      gpu_isolation = true

      [output]
      mode = "type"
      fallback_to_clipboard = true
      type_delay_ms = 0
      pre_type_delay_ms = 0

      [output.notification]
      on_recording_start = false
      on_recording_stop = false
      on_transcription = true

      [osd]
      enabled = true
      frontend = "native"
      position = "bottom-center"
      width_px = 400
      height_px = 48
      margin_px = 24
      top_margin = 0.85
      opacity = 0.95
      waveform_window_secs = 3.0
      peak_decay_db_per_sec = 6.0
      waveform_gain = 10.0

      [text]
      spoken_punctuation = false
      smart_auto_submit = false

      [vad]
      enabled = false

      [meeting]
      enabled = false
      offer_enable = false
      my_name = "John"

      [meeting.diarization]
      backend = "hybrid"
      ${lib.optionalString micringHost "embedder_model = \"${ecapaModel}\""}

      [history]
      enabled = true
      retention_days = 0

      [status]
      icon_theme = "emoji"
    '';
  };

  # hypridle intentionally NOT enabled (2026-09-18): locking is manual-only, so there is no
  # idle timer, no 5-min auto-lock and no DPMS-off listener (the documented AMD crash path,
  # hyprwm/hyprlock#953). Lock = CTRL+ALT+L / macropad x (`noctalia msg session lock`);
  # blank = CTRL+ALT+M. `loginctl lock-session` reaches Noctalia through logind's Lock
  # signal, but it takes the idle path — bind the IPC verb instead. That logind path
  # depends on XDG_SESSION_ID reaching noctalia.service (see hyprland.systemd.variables
  # above): without it the unit cannot resolve its session (NoSessionForPID) and the lock
  # monitor stays disabled.

  # Aggressive stop timeout for the user service that can block home-manager
  # activation (sd-switch hangs waiting for it to stop).
  systemd.user.services.udiskie.Service.TimeoutStopSec = 10;

  # Keeps the runtime tmpfs bounded while a screencast is live (see hypr-log-cap).
  # The reaper that ran until now was a transient unit writing its script to /tmp, so it
  # vanished at the next boot and nothing capped the log again.
  systemd.user.services.hyprland-log-cap = {
    Unit.Description = "Keep the Hyprland debug log bounded in the runtime tmpfs";
    Service = {
      Type = "oneshot";
      ExecStart = "${hypr-log-cap}/bin/hypr-log-cap";
    };
  };

  systemd.user.timers.hyprland-log-cap = {
    Unit.Description = "Cap the Hyprland debug log once it grows past 64 MiB";
    Timer = {
      OnBootSec = "2min";
      OnUnitActiveSec = "5min";
    };
    Install.WantedBy = ["timers.target"];
  };

  # Restarts a wedged compositor (see hyprland-watchdog). 30 s ticks with 5 s accuracy:
  # the default timer accuracy of 1 min would stretch the detection window past 3 min.
  systemd.user.services.hyprland-watchdog = {
    Unit.Description = "Abort Hyprland when it stops answering IPC";
    Service = {
      Type = "oneshot";
      ExecStart = "${hyprland-watchdog}/bin/hyprland-watchdog";
    };
  };

  systemd.user.timers.hyprland-watchdog = {
    Unit.Description = "Check the Hyprland IPC socket every 30 s";
    Timer = {
      OnBootSec = "1min";
      OnUnitActiveSec = "30s";
      AccuracySec = "5s";
    };
    Install.WantedBy = ["timers.target"];
  };
}

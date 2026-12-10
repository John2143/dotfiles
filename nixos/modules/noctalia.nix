# Noctalia v5.6.0 — the single Wayland shell: bar, panels, notifications, OSD,
# lock screen, clipboard history, launcher, wallpaper.
#
# Colour authority stays with `theme-switch` (nixos/modules/theme.nix): Noctalia
# paints its own surfaces from the CatppuccinDotfiles palette below and is
# explicitly forbidden from writing GTK/dconf/Alacritty/Hyprland state
# (`sync_color_scheme = false`, both template catalogues switched off), so the
# two pipelines cannot fight over the same files.
#
# Every key here is validated by `noctalia config validate` at build time
# (`checkConfig`), so a key that does not exist in 5.6.0 fails the build instead
# of silently doing nothing. 5.6.0 predates `color-picker` and
# `media.circular_album_art`: do not add them.
{
  config,
  pkgs,
  lib,
  compName,
  osConfig,
  inputs,
  ...
}: let
  isDesk = builtins.elem compName ["arch" "office"];

  # Hosts that receive the Home Assistant token (age.secrets.hass-credentials in
  # nixos/shared-cli-configuration.nix). The HA plugin, its tiles and the camera pill
  # exist only where that secret does.
  hasHass = builtins.elem compName ["arch" "office"];
  haUrl = "https://home.ts.2143.me";
  haWsUrl = "wss://home.ts.2143.me/api/websocket";

  # Cameras whose stills are preloaded for the panel; keep in step with CAMERAS
  # in noctalia-plugins/dotfiles-bar/camera_panel.luau.
  camEntities = [
    "camera.back_yard_fluent_2"
    "camera.front_door_fluent"
    "camera.front_driveway_fluent"
    "camera.front_gate_fluent"
    "camera.garage_fluent_2"
    "camera.side_yard_fluent"
  ];

  # The camera feed pulls the camera over WebRTC from the go2rtc instance Home
  # Assistant embeds. HLS is not usable here: Home Assistant serves it in 8 s
  # segments, and a player has to wait for a whole segment, so the picture runs
  # 10-15 s behind live and pan/tilt cannot be judged against it.
  hass-camera-python-env = pkgs.python3.withPackages (p: [p.aiortc p.numpy p.websockets]);

  # The companions import hass_webrtc from their own directory, so the sources are
  # copied side by side into one store path instead of being passed as single files.
  hass-camera-python = pkgs.runCommand "hass-camera-python" {} ''
    mkdir -p $out
    # Store paths carry a hash prefix; name the copies so the imports resolve.
    install -m 0644 ${./hass_webrtc.py} $out/hass_webrtc.py
    install -m 0644 ${./hass-camera-feed.py} $out/hass-camera-feed.py
    install -m 0644 ${./hass-camera-listen.py} $out/hass-camera-listen.py
  '';

  # Writes the HA token to the noctalia unit's RuntimeDirectory (tmpfs, 0600) just
  # before the shell starts, as a TOML fragment that ~/.config/noctalia/hassio-secret.toml
  # includes by directory. The token never enters the Nix store, config.toml or
  # settings.toml, and a failed write leaves the directory empty, which the include
  # (a directory) still accepts.
  hassio-token-include = pkgs.writeShellApplication {
    name = "noctalia-hassio-token-include";
    runtimeInputs = [pkgs.coreutils];
    text = ''
      umask 077
      dir="''${XDG_RUNTIME_DIR:-/run/user/$(id -u)}/noctalia-hassio"
      mkdir -p "$dir"
      chmod 0700 "$dir"
      out="$dir/token.toml"
      tmp="$out.tmp"
      if [ -r /run/agenix/hass-credentials ]; then
        token=$(tr -d '[:space:]' < /run/agenix/hass-credentials)
        printf '[plugin_settings."pozzoo/hassio"]\nha_token = "%s"\n' "$token" > "$tmp"
      else
        printf '# /run/agenix/hass-credentials unreadable: pozzoo/hassio stays unauthenticated\n' > "$tmp"
      fi
      mv -f "$tmp" "$out"
    '';
  };

  # Prints the path of a fresh JPEG from one HA camera. Each call writes a new file and
  # deletes that camera's older ones, because ui.image reloads only when its path changes.
  # The bearer header goes through a process substitution so the token never sits in argv.
  hass-camera-snapshot = pkgs.writeShellApplication {
    name = "hass-camera-snapshot";
    runtimeInputs = [pkgs.curl pkgs.coreutils pkgs.findutils];
    text = ''
      umask 077
      entity="$1"
      dir="''${XDG_RUNTIME_DIR:-/tmp}/hass-camera"
      mkdir -p "$dir"
      chmod 0700 "$dir"
      out="$dir/$entity-$(date +%s%N).jpg"
      if ! curl -sf --max-time 8 \
        -H @<(printf 'Authorization: Bearer %s\n' "$(cat /run/agenix/hass-credentials)") \
        -o "$out.part" "${haUrl}/api/camera_proxy/$entity"; then
        rm -f "$out.part"
        exit 1
      fi
      mv -f "$out.part" "$out"
      find "$dir" -maxdepth 1 -name "$entity-*.jpg" ! -path "$out" -delete
      printf '%s\n' "$out"
    '';
  };

  # Pixel-stream companion for the camera panel: ask Home Assistant for a WebRTC
  # session on the camera, then publish decoded frames from the Python producer
  # beside this module. `--stop` kills the companion that wrote <socket>.pid.
  # The token goes in the environment, not argv, so it never shows up in ps.
  hass-camera-feed = pkgs.writeShellApplication {
    name = "hass-camera-feed";
    runtimeInputs = [pkgs.coreutils hass-camera-python-env];
    text = ''
      if [ "''${1:-}" = "--stop" ]; then
        sock="''${2:?usage: hass-camera-feed --stop <socket>}"
        if [ -r "$sock.pid" ]; then
          kill "$(cat "$sock.pid")" 2>/dev/null || true
        fi
        rm -f "$sock" "$sock.pid" "$sock.ready" "$sock.beat" "$sock.log"
        exit 0
      fi
      entity="''${1:?usage: hass-camera-feed <entity> <socket>}"
      sock="''${2:?usage: hass-camera-feed <entity> <socket>}"
      if [ ! -r /run/agenix/hass-credentials ]; then
        echo "hass-camera-feed: /run/agenix/hass-credentials is unreadable" >&2
        exit 3
      fi
      # Earlier attempts for this camera leave sockets, logs and markers behind;
      # the still (<entity>.jpg) is the preload cache and stays.
      dir=$(dirname "$sock")
      for stale in "$dir/''${entity}"-*; do
        rm -f "$stale"
      done
      # The still is the preload cache, so it lives in persistent state and
      # survives a reboot (XDG_RUNTIME_DIR does not).
      camera_state="''${XDG_STATE_HOME:-''${HOME}/.local/state}/noctalia-camera"
      mkdir -p "$camera_state"
      chmod 0700 "$camera_state"
      NOCTALIA_CAMERA_STATE="$camera_state"
      NOCTALIA_HA_TOKEN="$(tr -d '[:space:]' < /run/agenix/hass-credentials)"
      NOCTALIA_HA_WS="${haWsUrl}"
      export NOCTALIA_CAMERA_STATE NOCTALIA_HA_TOKEN NOCTALIA_HA_WS
      exec python3 ${hass-camera-python}/hass-camera-feed.py --path "$sock" --entity "$entity" --log "$sock.log"
    '';
  };

  # One-way audio over WebRTC: the companion opens an audio-only session with the
  # camera and pipes the decoded PCM into paplay. The companion is the player (it
  # calls setsid), so `--stop` killing its process group really ends the sound; a
  # previous version recorded a wrapper pid and left ffplay playing. Only one
  # listener exists at a time. The token goes in the environment, not argv.
  hass-camera-listen = pkgs.writeShellApplication {
    name = "hass-camera-listen";
    runtimeInputs = [pkgs.coreutils pkgs.util-linux pkgs.pulseaudio hass-camera-python-env];
    text = ''
      dir="''${XDG_RUNTIME_DIR:-/tmp}/noctalia-camera"
      mkdir -p "$dir"
      chmod 0700 "$dir"
      pidfile="$dir/audio.pid"
      playing="$dir/audio.playing"
      lock="$dir/audio.lock"

      stop_audio() {
        if [ -r "$pidfile" ]; then
          pid=$(cat "$pidfile" 2>/dev/null || true)
          case "$pid" in
            "" | *[!0-9]*) ;;
            *)
              kill -TERM -- "-$pid" 2>/dev/null || kill -TERM "$pid" 2>/dev/null || true
              ;;
          esac
          rm -f "$pidfile"
        fi
        rm -f "$playing"
      }

      if [ "''${1:-}" = "--stop" ]; then
        exec 9>"$lock"
        flock 9
        stop_audio
        exit 0
      fi

      entity="''${1:?usage: hass-camera-listen <entity>}"
      if [ ! -r /run/agenix/hass-credentials ]; then
        echo "hass-camera-listen: /run/agenix/hass-credentials is unreadable" >&2
        exit 3
      fi
      exec 9>"$lock"
      flock 9
      stop_audio
      NOCTALIA_HA_TOKEN="$(tr -d '[:space:]' < /run/agenix/hass-credentials)"
      NOCTALIA_HA_WS="${haWsUrl}"
      export NOCTALIA_HA_TOKEN NOCTALIA_HA_WS
      # The companion becomes the player in this process group.
      printf '%s\n' "$$" >"$pidfile"
      # 9>&- keeps the lock out of the player's descriptors.
      exec 9>&-
      exec python3 ${hass-camera-python}/hass-camera-listen.py \
        --entity "$entity" --pidfile "$pidfile" --playing "$playing"
    '';
  };

  # Preset positions of a Reolink PTZ camera. Without an option it prints
  # {"state": ..., "options": [...]}; with one it selects that option. The token
  # rides in a header file, not argv.
  hass-camera-preset = pkgs.writeShellApplication {
    name = "hass-camera-preset";
    runtimeInputs = [pkgs.coreutils pkgs.curl pkgs.jq];
    text = ''
      entity="''${1:?usage: hass-camera-preset <select.entity> [option]}"
      header() { printf 'Authorization: Bearer %s\n' "$(tr -d '[:space:]' < /run/agenix/hass-credentials)"; }
      if [ "$#" -lt 2 ]; then
        state=$(curl -sf --max-time 8 -H @<(header) "${haUrl}/api/states/$entity") || {
          printf '{"state":"unavailable","options":[]}\n'
          exit 0
        }
        jq -c '{state: .state, options: (.attributes.options // [])}' <<<"$state"
        exit 0
      fi
      jq -nc --arg entity "$entity" --arg option "$2" '{entity_id: $entity, option: $option}' |
        curl -sf --max-time 10 -H @<(header) -H 'Content-Type: application/json' \
          --data-binary @- "${haUrl}/api/services/select/select_option" >/dev/null
    '';
  };

  # State and switching of a camera's floodlight. Without an argument it prints
  # {"state": ...}; with on, off or toggle it calls the matching light service.
  # The token rides in a header file, not argv.
  hass-camera-light = pkgs.writeShellApplication {
    name = "hass-camera-light";
    runtimeInputs = [pkgs.coreutils pkgs.curl pkgs.jq];
    text = ''
      entity="''${1:?usage: hass-camera-light <light.entity> [on|off|toggle]}"
      header() { printf 'Authorization: Bearer %s\n' "$(tr -d '[:space:]' < /run/agenix/hass-credentials)"; }
      if [ "$#" -lt 2 ]; then
        state=$(curl -sf --max-time 8 -H @<(header) "${haUrl}/api/states/$entity") || {
          printf '{"state":"unavailable"}\n'
          exit 0
        }
        jq -c '{state: .state}' <<<"$state"
        exit 0
      fi
      case "$2" in
        on | off | toggle) ;;
        *)
          echo "hass-camera-light: expected on, off or toggle" >&2
          exit 2
          ;;
      esac
      jq -nc --arg entity "$entity" '{entity_id: $entity}' |
        curl -sf --max-time 10 -H @<(header) -H 'Content-Type: application/json' \
          --data-binary @- "${haUrl}/api/services/light/turn_$2" >/dev/null
    '';
  };

  # One fresh frame per camera, so the panel's cold-open placeholder is never a
  # picture from another time of day. The feed overwrites these while it runs;
  # the timer below covers the long gaps between views.
  hass-camera-still = pkgs.writeShellApplication {
    name = "hass-camera-still";
    runtimeInputs = [pkgs.coreutils pkgs.curl];
    text = ''
      umask 077
      dir="''${XDG_STATE_HOME:-$HOME/.local/state}/noctalia-camera"
      mkdir -p "$dir"
      chmod 0700 "$dir"
      auth=$(mktemp)
      trap 'rm -f "$auth"' EXIT
      printf 'Authorization: Bearer %s\n' "$(tr -d '[:space:]' < /run/agenix/hass-credentials)" >"$auth"
      # One process per camera: a snapshot can take a second, and six in series
      # would outlast the timer interval. The .part name means a half-written
      # JPEG never reaches the panel.
      for entity in ${lib.concatStringsSep " " camEntities}; do
        (
          if curl -sf --max-time 10 -H @"$auth" -o "$dir/$entity.jpg.part" "${haUrl}/api/camera_proxy/$entity"; then
            mv -f "$dir/$entity.jpg.part" "$dir/$entity.jpg"
          else
            rm -f "$dir/$entity.jpg.part"
          fi
        ) &
      done
      wait
    '';
  };

  # PTZ for the camera panel. `move` asks reolink's ptz_move for a continuous move
  # at a speed (cameras that accept one); `press` is the plain direction button for
  # fixed-speed cameras. The token rides in a header file, not argv.
  hass-camera-ptz = pkgs.writeShellApplication {
    name = "hass-camera-ptz";
    runtimeInputs = [pkgs.coreutils pkgs.curl];
    text = ''
      action="''${1:?usage: hass-camera-ptz move|press <button> [speed]}"
      entity="''${2:?}"
      case "$entity" in
        button.*) ;;
        *)
          echo "hass-camera-ptz: expected a button.<entity> id" >&2
          exit 2
          ;;
      esac
      header() { printf 'Authorization: Bearer %s\n' "$(tr -d '[:space:]' < /run/agenix/hass-credentials)"; }
      case "$action" in
        move)
          speed="''${3:?usage: hass-camera-ptz move <button> <speed>}"
          case "$speed" in
            *[!0-9]* | "")
              echo "hass-camera-ptz: speed must be an integer 1-64" >&2
              exit 2
              ;;
          esac
          if [ "$speed" -lt 1 ] || [ "$speed" -gt 64 ]; then
            echo "hass-camera-ptz: speed must be an integer 1-64" >&2
            exit 2
          fi
          curl -sf -o /dev/null --max-time 5 -X POST \
            -H @<(header) -H 'Content-Type: application/json' \
            -d "{\"entity_id\":\"$entity\",\"speed\":$speed}" \
            "${haUrl}/api/services/reolink/ptz_move"
          ;;
        press)
          curl -sf -o /dev/null --max-time 5 -X POST \
            -H @<(header) -H 'Content-Type: application/json' \
            -d "{\"entity_id\":\"$entity\"}" \
            "${haUrl}/api/services/button/press"
          ;;
        *)
          echo "hass-camera-ptz: unknown action $action" >&2
          exit 2
          ;;
      esac
    '';
  };

  # First-run pins for the hassio panel: every macropad entity plus both thermostats.
  # Seeded only when the file is missing, so pins edited in the panel survive deploys.
  hassioPins = pkgs.writeText "hassio-managed-entities.json" (builtins.toJSON [
    "light.john_bedroom_amaran_halo_300x_1"
    "light.john_bedroom_light"
    "light.john_bedroom_lamp"
    "light.plug_bedroom_superbright"
    "light.plug_bedroom_ac_and_fan_switch"
    "light.wiz_color_strip"
    "fan.john_ac_combo_fans"
    "fan.plug_upstairs_desktop_computer_switch"
    "fan.k3b_us_pga0539a"
    "climate.john_bedroom"
    "climate.john_s_eight_sleep_side_climate"
  ]);

  # Catppuccin hex without the leading '#': Mocha for dark, Latte for light.
  # Kept byte-identical with nixos/modules/theme.nix so the shell and the rest of
  # the session render the same palette.
  palettes = {
    dark = {
      rosewater = "f5e0dc";
      flamingo = "f2cdcd";
      pink = "f5c2e7";
      mauve = "cba6f7";
      red = "f38ba8";
      maroon = "eba0ac";
      peach = "fab387";
      yellow = "f9e2af";
      green = "a6e3a1";
      teal = "94e2d5";
      sky = "89dceb";
      sapphire = "74c7ec";
      blue = "89b4fa";
      lavender = "b4befe";
      text = "cdd6f4";
      subtext1 = "bac2de";
      subtext0 = "a6adc8";
      overlay2 = "9399b2";
      overlay1 = "7f849c";
      overlay0 = "6c7086";
      surface2 = "585b70";
      surface1 = "45475a";
      surface0 = "313244";
      base = "1e1e2e";
      mantle = "181825";
      crust = "11111b";
    };
    light = {
      rosewater = "dc8a78";
      flamingo = "dd7878";
      pink = "ea76cb";
      mauve = "8839ef";
      red = "d20f39";
      maroon = "e64553";
      peach = "fe640b";
      yellow = "df8e1d";
      green = "40a02b";
      teal = "179299";
      sky = "04a5e5";
      sapphire = "209fb5";
      blue = "1e66f5";
      lavender = "7287fd";
      text = "4c4f69";
      subtext1 = "5c5f77";
      subtext0 = "6c6f85";
      overlay2 = "7c7f93";
      overlay1 = "8c8fa1";
      overlay0 = "9ca0b0";
      surface2 = "acb0be";
      surface1 = "bcc0cc";
      surface0 = "ccd0da";
      base = "eff1f5";
      mantle = "e6e9ef";
      crust = "dce0e8";
    };
  };

  # Noctalia's roles are Material-style names; each points at the Catppuccin
  # colour that plays that part. One mapping for both flavours, so dark and light
  # cannot drift apart.
  roleColours = {
    primary = "mauve";
    on_primary = "crust";
    secondary = "peach";
    on_secondary = "crust";
    tertiary = "teal";
    on_tertiary = "crust";
    error = "red";
    on_error = "crust";
    surface = "base";
    on_surface = "text";
    surface_container = "surface0";
    on_surface_variant = "subtext0";
    outline_variant = "surface2";
    shadow = "crust";
    hover = "teal";
    on_hover = "crust";
  };

  hex = mode: colour: "#${palettes.${mode}.${colour}}";

  paletteMode = mode: let
    c = hex mode;
  in
    (lib.mapAttrs (_role: colour: c colour) roleColours)
    // {
      # `parsePaletteFile` rejects a mode object without a `terminal` block, even
      # though the docs present it as optional. Values are the ones theme.nix
      # renders into alacritty.toml.
      terminal = {
        background = c "base";
        foreground = c "text";
        cursor = c "rosewater";
        cursor_text = c "base";
        selection_bg = c "rosewater";
        selection_fg = c "base";
        normal = {
          black = c "surface1";
          red = c "red";
          green = c "green";
          yellow = c "yellow";
          blue = c "blue";
          magenta = c "pink";
          cyan = c "teal";
          white = c "subtext1";
        };
        bright = {
          black = c "surface2";
          red = c "red";
          green = c "green";
          yellow = c "yellow";
          blue = c "blue";
          magenta = c "pink";
          cyan = c "teal";
          white = c "subtext0";
        };
      };
    };

  palette = {
    version = 2;
    base = "Catppuccin";
    dark = paletteMode "dark";
    light = paletteMode "light";
  };

  settings = {
    shell = {
      font_family = "JetBrainsMono Nerd Font";
      clipboard_enabled = true;
      # Replaces lxqt-policykit-agent; the old agent must be gone or the two race
      # for org.freedesktop.PolicyKit1 and the loser never prompts.
      polkit_agent = true;
      setup_wizard_enabled = false;
      telemetry_enabled = false;
      external_ip_enabled = false;
      screen_time_enabled = false;
    };

    storage.key_source = "secret-service";

    theme = {
      mode = "dark";
      shell_mode = "follow";
      source = "custom";
      custom_palette = "CatppuccinDotfiles";
      # Noctalia writes org.gnome.desktop.interface color-scheme on every theme
      # application unless this is off; theme-switch owns that key.
      sync_color_scheme = false;
      templates = {
        # The built-in templates edit app configs (Alacritty import, gtk.css,
        # kdeglobals, hyprland.lua) and several write dconf. All of that is
        # theme-switch's job here.
        enable_builtin_templates = false;
        enable_community_templates = false;
        builtin_ids = [];
        community_ids = [];
      };
    };

    # Shared sunrise/sunset schedule for night light and theme-auto. Coordinates
    # instead of geocoding: no network round-trip at shell start.
    location = {
      auto_locate = false;
      latitude = 40.7128;
      longitude = -74.006;
    };

    nightlight = {
      enabled = compName != "secu" && compName != "arch";
      temperature_day = 6500;
      temperature_night = 3500;
    };

    weather = {
      enabled = true;
      refresh_minutes = 30;
      unit = "imperial";
    };

    lockscreen = {
      enabled = true;
      # Locking stays manual (CTRL+ALT+L): no idle timer, no lock-on-suspend.
      lock_before_suspend = false;
      dnd = false;
      grace_period_seconds = 0;
      blurred_desktop = false;
    };

    # The image itself is pushed by theme-switch (wallpaper-path asset); only the
    # surface is enabled here.
    wallpaper.enabled = true;

    dock.enabled = false;

    notification = {
      enable_daemon = true;
      position = "top_right";
      # "top" (the default) sits below fullscreen windows, so a toast during a
      # fullscreen game/video is invisible; "overlay" keeps them on top.
      layer = "overlay";
      # Two outputs: put the toast stack on the monitor holding keyboard focus,
      # which is what dunst's follow = keyboard did.
      follow_focused_output = true;
      width = 360;
      keep_dismissed_in_history = true;
      group_by_app = true;
      history_retention_hours = 0;
      # First matching filter wins. Never put `allowed_urgencies` on a catch-all:
      # resolveNotificationFilter() does not fall through on an urgency mismatch,
      # it suppresses with fullySuppress = true, which silently drops every
      # low/normal notification even with DND off. Also note play_sound defaults
      # to true per filter.
      filter_order = ["base_station_connect"];
      # Base-station pairing popups are noise: no toast, no history entry.
      filter.base_station_connect = {
        enabled = true;
        match = "blueman";
        match_content = "^LHB-";
        show_toast = false;
        save_history = false;
        play_sound = false;
      };
    };

    osd = {
      position = "top_center";
      hide_delay_ms = 1400;
    };

    plugins = {
      enabled = [
        "john/deskflow"
        "john/voxtype"
        "john/dotfiles-bar"
      ]
      ++ lib.optionals isDesk ["john/micring"]
      ++ lib.optionals hasHass ["pozzoo/hassio"];
      auto_update = "none";
      source = [
        {
          name = "dotfiles";
          kind = "path";
          location = "${../../noctalia-plugins}";
          enabled = true;
        }
      ]
      ++ lib.optionals hasHass [
        {
          # pozzoo/hassio comes from here; only plugins listed in `enabled` load.
          name = "community";
          kind = "path";
          location = "${inputs.noctalia-community}";
          enabled = true;
        }
      ];
    };

    bar.default = {
      position = "top";
      enabled = true;
      thickness = 38;
      background_opacity = 0.88;
      radius = 12;
      margin_ends = 12;
      margin_edge = 0;
      padding = 10;
      widget_spacing = 6;
      capsule = true;
      capsule_fill = "surface_container";
      capsule_radius = 8.0;

      start =
        ["workspaces" "newworkspace"]
        ++ (lib.optionals (osConfig.hardware.bluetooth.enable or false) ["bluetooth"])
        # Media sits at the end of the start section rather than in the centre:
        # a centred widget is positioned independently of its neighbours, so a
        # long title ran underneath the end section.
        ++ ["active_window" "media_custom"];

      center = [];

      end =
        ["privacy" "screenrec"]
        ++ (lib.optionals isDesk ["ipad"])
        ++ ["tailscale"]
        ++ (lib.optionals isDesk ["deskflow" "micring"])
        ++ [
          "voxtype"
          "group:hardware"
          "group:clock"
          "updates"
        ]
        ++ (lib.optionals (compName == "arch") ["thermostat" "bed_thermostat"])
        ++ (lib.optionals hasHass ["hassio" "camera"])
        ++ [
          "vast"
          "weather"
          "theme_toggle"
          "battery"
          "autoclicker"
          "tray"
          "volume"
          "notifications"
          "control-center"
        ];

      capsule_group = [
        {
          id = "hardware";
          # hw_cpu stays first: a collapsed accordion shows only its first member.
          members =
            ["hw_cpu" "hw_ram" "hw_temp"]
            ++ lib.optionals isDesk ["hw_gpu" "hw_vram" "hw_gpu_temp"];
          accordion = true;
          accordion_direction = "start";
        }
        {
          id = "clock";
          members = ["clock" "clock_date"];
          accordion = true;
          accordion_direction = "start";
        }
      ];
    };

    widget =
      (lib.optionalAttrs isDesk {
        # The micring bar widget only exists where the plugin is enabled.
        micring.type = "john/micring:bar";
      })
      // (lib.optionalAttrs hasHass {
        # Left: toggle the pozzoo/hassio:entity_manager panel. Right: open HA in the browser.
        # Both come from the plugin's own widget script.
        hassio.type = "pozzoo/hassio:status";
      })
      // {
      workspaces = {
        style = "regular";
        # Every workspace in nixos/home.nix carries a `default_name`, so the name
        # is what identifies a workspace on the bar.
        label_source = "name";
        max_label_chars = 8;
        focused_output_only = true;
      };

      newworkspace = {
        type = "custom_button";
        glyph = "plus";
        tooltip = "New temporary workspace";
        actions.left = ''exec fish -c 'set ID (math (date +%s) % 9000 + 1000); hyprctl dispatch "hl.dsp.focus({workspace="$ID"})"' '';
      };

      bluetooth.show_label = false;

      active_window = {
        max_length = 260;
        display = "icon_and_text";
      };

      media_custom.type = "john/dotfiles-bar:media";

      privacy.hide_inactive = true;

      screenrec.type = "john/dotfiles-bar:screenrec";

      ipad.type = "john/dotfiles-bar:ipad";

      tailscale.type = "john/dotfiles-bar:tailscale";

      deskflow.type = "john/deskflow:bar";

      voxtype.type = "john/voxtype:bar";

      # Left opens Noctalia's own system monitor (control-center "system" tab),
      # the same way the clock opens the calendar tab; btop stays on middle.
      hw_cpu = {
        type = "sysmon";
        stat = "cpu_usage";
        actions.left = "panel-toggle control-center system";
        actions.middle = "exec toggle-btop";
      };

      hw_ram = {
        type = "sysmon";
        stat = "ram_used";
        actions.left = "panel-toggle control-center system";
        actions.middle = "exec toggle-btop";
      };

      hw_temp = {
        type = "sysmon";
        stat = "cpu_temp";
        actions.left = "panel-toggle control-center system";
        actions.middle = "exec toggle-btop";
      };

      # Placed for their side effect as much as for display. GPU probes are
      # refcounted per series and only run while a consumer holds a reference
      # (system_monitor_service.cpp), so with no GPU widget on the bar the
      # control-center system tab was the only consumer: its GPU card appeared a
      # few seconds after opening and its history started empty every time. One
      # widget per series the tab plots keeps the sampler and its history alive.
      # Desk hosts only: an open NVML/ROCm session can hold a hybrid laptop's
      # discrete GPU awake.
      hw_gpu = {
        type = "sysmon";
        stat = "gpu_usage";
        actions.left = "panel-toggle control-center system";
        actions.middle = "exec toggle-btop";
      };

      hw_vram = {
        type = "sysmon";
        stat = "gpu_vram_used";
        actions.left = "panel-toggle control-center system";
        actions.middle = "exec toggle-btop";
      };

      hw_gpu_temp = {
        type = "sysmon";
        stat = "gpu_temp";
        actions.left = "panel-toggle control-center system";
        actions.middle = "exec toggle-btop";
      };

      clock = {
        format = "{:%H:%M:%S}";
        actions.left = "panel-toggle control-center calendar";
        actions.right = "exec copy-date";
        actions.middle = "exec toggle-calendar";
      };

      clock_date = {
        type = "clock";
        format = "{:%A, %e %B %Y}";
        actions.right = "exec copy-date";
      };

      updates.type = "john/dotfiles-bar:updates";

      thermostat.type = "john/dotfiles-bar:thermostat";

      bed_thermostat.type = "john/dotfiles-bar:bed_thermostat";

      camera.type = "john/dotfiles-bar:camera";

      vast.type = "john/dotfiles-bar:vast";

      weather = {
        type = "weather";
        show_condition = true;
        show_temperature = true;
        actions.right = "exec toggle-weather";
      };

      theme_toggle = {
        type = "theme_mode";
        actions.left = "exec theme-switch toggle";
      };

      battery.hide_when_full = false;

      autoclicker.type = "john/dotfiles-bar:autoclicker";

      tray.hide_passive = true;

      volume = {
        device = "output";
        actions.left = "exec fish ~/.config/polybar/scripts/sinks.fish scarlett";
        actions.middle = "exec fish ~/.config/polybar/scripts/sinks.fish bluetooth";
        actions.right = "panel-toggle control-center audio";
      };

      notifications.hide_when_no_unread = false;
    };
  }
  // lib.optionalAttrs hasHass {
    # ha_token is not here: it arrives at runtime through hassio-secret.toml's [include].
    plugin_settings."pozzoo/hassio" = {
      ha_url = haUrl;
      shortcut_entity_1 = "light.john_bedroom_amaran_halo_300x_1";
      shortcut_entity_2 = "light.john_bedroom_light";
    };

    # Home shows at most 6 shortcuts: two HA tiles replace wifi and caffeine.
    control_center.shortcuts = [
      {type = "pozzoo/hassio:ha_toggle_1";}
      {type = "pozzoo/hassio:ha_toggle_2";}
      {type = "bluetooth";}
      {type = "nightlight";}
      {type = "notification";}
      {type = "power_profile";}
    ];
  };
in {
  programs.noctalia = {
    enable = true;
    systemd.enable = true;
    checkConfig = true;
    customPalettes.CatppuccinDotfiles = palette;
    inherit settings;
  };

  home.packages = lib.optionals hasHass [
    hass-camera-feed
    hass-camera-light
    hass-camera-listen
    hass-camera-preset
    hass-camera-ptz
    hass-camera-snapshot
    hass-camera-still
  ];

  # Autoloaded beside config.toml and not checked by checkConfig, so the include of a
  # runtime-only path cannot fail the build.
  xdg.configFile."noctalia/hassio-secret.toml" = lib.mkIf hasHass {
    text = ''
      # A directory include: every *.toml inside is merged, so the shell still loads
      # even when the token was never written. noctalia-hassio-token-include
      # (ExecStartPre) fills it at shell start; the unit's RuntimeDirectory makes the
      # directory exist before that. A missing include would invalidate the whole
      # merged config, an empty directory does not.
      [include]
      files = ["$XDG_RUNTIME_DIR/noctalia-hassio/"]
    '';
  };

  home.activation.hassioPins = lib.mkIf hasHass (lib.hm.dag.entryAfter ["writeBoundary"] ''
    pins="${config.xdg.stateHome}/noctalia/plugins/data/pozzoo/hassio/managed_entities.json"
    if [ ! -e "$pins" ]; then
      run install -d -m 0700 "$(dirname "$pins")"
      run install -m 0600 ${hassioPins} "$pins"
    fi
  '');

  # The stills in ~/.local/state/noctalia-camera are what the panel paints while a
  # camera dials in; keeping them under a minute old is what stops a night view
  # from flashing the morning's frame. OnBootSec also repairs a suspend gap.
  systemd.user.services.hass-camera-stills = lib.mkIf hasHass {
    Unit.Description = "Refresh the camera stills the Noctalia panel preloads";
    Service = {
      Type = "oneshot";
      ExecStart = lib.getExe hass-camera-still;
      TimeoutStartSec = 90;
    };
  };

  systemd.user.timers.hass-camera-stills = lib.mkIf hasHass {
    Unit.Description = "Keep one recent frame per camera for the Noctalia panel";
    Timer = {
      OnBootSec = "1min";
      OnUnitActiveSec = "1min";
      AccuracySec = "10s";
    };
    Install.WantedBy = ["timers.target"];
  };

  # Plugins resolve helper binaries (media-player, tailscale-status,
  # nix-update-status, ...) through `runAsync`/`runStream`, which inherit this
  # unit's environment; the default user-unit PATH can miss the system profile.
  systemd.user.services.noctalia = lib.mkIf config.programs.noctalia.systemd.enable {
    Service =
      {
        # sd-switch blocks home-manager activation on a wedged shell otherwise.
        TimeoutStopSec = 10;
        Environment = ["PATH=/run/current-system/sw/bin:/etc/profiles/per-user/john/bin"];
      }
      // lib.optionalAttrs hasHass {
        # Exists before ExecStartPre, so the directory include always resolves even
        # if the token write fails.
        RuntimeDirectory = ["noctalia-hassio"];
        RuntimeDirectoryMode = "0700";
        # Leading "-": a failed token write must never stop the shell from starting.
        ExecStartPre = "-${lib.getExe hassio-token-include}";
      };
  };
}

# Edit this configuration file to define what should be installed on
# your system. Help is available in the configuration.nix(5) man page, on
# https://search.nixos.org/options and in the NixOS manual (`nixos-help`).
# ./shared-games-configuration.nix
{
  config,
  lib,
  pkgs,
  pkgs-stable,
  inputs,
  ...
}: let
  vast-waybar-status = pkgs.writeShellApplication {
    name = "vast-waybar-status";
    runtimeInputs = with pkgs; [jq coreutils curl systemd];
    text = ''
            CACHE=/tmp/vast-waybar-status.json
            MAX_AGE=55

            if [ -f "$CACHE" ]; then
                age=$(( $(date +%s) - $(stat -c %Y "$CACHE") ))
                if [ "$age" -lt "$MAX_AGE" ]; then
                    content=$(cat "$CACHE")
                    if [ -n "$content" ]; then
                        echo "$content"
                        exit 0
                    else
                        exit 1
                    fi
                fi
            fi

            # Non-secret config from the user profile (label, local port). The
            # vastai wrapper handles its own VAST_API_KEY sourcing, so we don't
            # need to touch /run/agenix/vast-credentials here.
            LABEL=vllm-deepseek-v4
            LOCAL_PORT=8001
            PROFILE="$HOME/.config/vast/profile"
            if [ -f "$PROFILE" ]; then
                set -a
                # shellcheck disable=SC1090
                . "$PROFILE"
                set +a
                # If the profile uses fish syntax (set -gx ...) instead of bash-
                # compatible KEY=value, sourcing silently sets nothing. Detect by
                # checking whether key vars are empty despite a non-empty profile.
                if [ -z "''${VAST_LABEL:-}" ] && [ -z "''${VAST_LOCAL_PORT:-}" ] && [ -s "$PROFILE" ]; then
                  echo "vast-waybar-status: $PROFILE sourced but no KEY=VALUE vars read (fish syntax?). Using defaults." >&2
                fi
                LABEL="''${VAST_LABEL:-$LABEL}"
                LOCAL_PORT="''${VAST_LOCAL_PORT:-$LOCAL_PORT}"
            fi

            if ! raw=$(timeout 15 vastai show instances --raw 2>/dev/null); then
                : > "$CACHE"
                exit 1
            fi
            if ! credit_raw=$(timeout 15 vastai show user --raw 2>/dev/null); then
                : > "$CACHE"
                exit 1
            fi
            # Hide the widget when there are zero instances at all (any status).
            # A sleeping/stopped instance still counts — only truly empty → hidden.
            total=$(echo "$raw" | jq --arg label "$LABEL" \
                '[.[] | select(.label == $label)] | length')
            if [ "$total" = "0" ]; then
                : > "$CACHE"
                exit 0
            fi

            running=$(echo "$raw" | jq -c --arg label "$LABEL" \
                '[.[] | select(.label == $label) | select(.actual_status == "running")]')
            count=$(echo "$running" | jq 'length')
            hourly=$(echo "$running" | jq '[.[].dph_total | tonumber] | add // 0')
            credit=$(echo "$credit_raw" | jq -r '.credit // 0')

            tunnel_up=0
            systemctl --user is-active --quiet vast-tunnel.service && tunnel_up=1
            vllm_ready=0
            curl -fsS --max-time 3 "http://localhost:$LOCAL_PORT/v1/models" \
                >/dev/null 2>&1 && vllm_ready=1

            if [ "$tunnel_up" = 1 ] && [ "$vllm_ready" = 1 ]; then
                class="vast-ready"; icons="▲●"; state="tunnel UP, vLLM READY"
            elif [ "$tunnel_up" = 1 ]; then
                class="vast-tunnel-up"; icons="▲○"; state="tunnel UP, vLLM not responding"
            else
                class="vast-tunnel-down"; icons="▼○"; state="tunnel DOWN"
            fi

            hrs_str=""
            if [ "$(echo "$hourly" | jq '. > 0')" = "true" ]; then
                hrs_str=$(jq -rn --arg b "$credit" --arg h "$hourly" '
                    ($b | tonumber) as $bal | ($h | tonumber) as $hr |
                    ($bal / $hr) as $total_hours |
                    ($total_hours | floor) as $hours |
                    (($total_hours - $hours) * 60 | round) as $minutes |
                    "\($hours):\($minutes | tostring | if length == 1 then "0" + . else . end)"
                ')
            fi

            count_suffix=""
            [ "$count" -gt 1 ] && count_suffix="×$count"

            balance_fmt=$(printf '%.2f' "$credit")
            hourly_fmt=$(printf '%.2f' "$hourly")

            text="''${LABEL}''${count_suffix} $icons \$$balance_fmt"
            [ -n "$hrs_str" ] && text="$text $hrs_str"

            if [ "$count" = "0" ]; then
                per_instance="  (no running instances)"
            else
                per_instance=$(echo "$running" | jq -r '.[] |
                    "  inst \(.id): \(.gpu_name)×\(.num_gpus // 1) $\(.dph_total)/hr"')
            fi

            tooltip="Vast.ai (label: $LABEL)
      $per_instance

      State:     $state
      Balance:   \$$balance_fmt
      Rate:      \$$hourly_fmt/hr (sum)"
            [ -n "$hrs_str" ] && tooltip="$tooltip
      Remaining: ~$hrs_str"

            result=$(jq -nc --arg t "$text" --arg tt "$tooltip" --arg c "$class" \
                '{text: $t, tooltip: $tt, class: $c}')
            printf '%s' "$result" > "$CACHE"
            echo "$result"

    '';
  };

  # Renders PNG graphs + ASCII summary from a vast-destroy metrics dir.
  # vast-destroy invokes this after scp; user can also run it manually for
  # re-rendering historical sessions in ~/vast-metrics/.
  vast-render-metrics = pkgs.writeShellApplication {
    name = "vast-render-metrics";
    runtimeInputs = [
      (pkgs.python3.withPackages (p: with p; [pandas matplotlib numpy]))
    ];
    text = ''
      exec python3 ${../.config/vast-render-metrics.py} "$@"
    '';
  };

  # The Intel controller (USB 8087:0aa7) is unused: every paired device lives on
  # the ASUS dongle. hciN numbering is not stable across boots, so look the
  # index up by MAC and power off that one.
  btmgmt-off = pkgs.writeShellApplication {
    name = "btmgmt-off";
    runtimeInputs = [pkgs.bluez pkgs.gawk];
    text = ''
      target="04:D3:B0:87:47:8A"
      idx=$(btmgmt info | awk -v want="$target" '
        /^hci[0-9]+:/ { i = $1; sub(/^hci/, "", i); sub(/:$/, "", i); next }
        /^[ \t]+addr / { if ($2 == want) { print i; exit } }
      ')
      if [ -z "$idx" ]; then
        echo "controller $target not present, nothing to do"
        exit 0
      fi
      btmgmt --index "$idx" power off
    '';
  };
in {
  options.custom.desktop.enable = lib.mkOption {
    type = lib.types.bool;
    default = true;
    description = "Enable the Hyprland desktop stack (compositor, keyring, portal routing and desktop agents).";
  };

  config = {
    hardware.uinput.enable = true;
    # setup my two input channels
    nixpkgs.config = {
      permittedInsecurePackages = [
        "electron-39.8.10"
      ];
    };

    fonts.packages = with pkgs; [
      scientifica
      noto-fonts
      noto-fonts-color-emoji
      noto-fonts-cjk-sans
    ];

    fonts.fontconfig.defaultFonts = {
      monospace = ["JetBrainsMono Nerd Font" "Noto Sans Mono"];
      sansSerif = ["Noto Sans"];
      serif = ["Noto Serif"];
      emoji = ["Noto Color Emoji"];
    };
    fonts.fontconfig.antialias = true;
    fonts.fontconfig.hinting = {
      enable = true;
      style = "slight";
    };
    # A default, not a fact: the stripe order is a property of the panel, and the
    # kernel does not report it (panel-raspberrypi-touchscreen.c never sets
    # display_info.subpixel_order, so DRM says SUBPIXEL_UNKNOWN). Hosts whose
    # panel differs override this; term's does.
    fonts.fontconfig.subpixel = {
      rgba = lib.mkDefault "rgb";
      lcdfilter = "default";
    };

    # audio
    services.pipewire = {
      enable = true;
      alsa.enable = true;
      alsa.support32Bit = true;
      pulse.enable = true;
      extraConfig = {
        pipewire-pulse."chrome-no-audio" = {
          "pulse.rules" = [
            {
              # prevent all sources matching "Chromium" from messing with the volume
              matches = [{"application.name" = "~Chromium.*";}];
              actions = {quirks = ["block-source-volume"];};
            }
          ];
        };
      };
      # WirePlumber's `extraConfig` keys are *file names*, so the section wrapper
      # (`monitor.bluez.properties = { … }`) cannot be expressed with it: the
      # block used to land as flat top-level keys and never took effect.
      # configPackages writes the file verbatim, the same way
      # modules/blueferry.nix already does for its seat-monitoring fragment.
      wireplumber.configPackages = [
        (pkgs.writeTextDir "share/wireplumber/wireplumber.conf.d/51-bluez.conf" ''
          monitor.bluez.properties = {
            bluez5.enable-sbc-xq = true
            bluez5.enable-msbc = true
            bluez5.enable-hw-volume = true
            # a2dp_sink is the role this machine was missing: without it there is
            # no endpoint for a phone or laptop (an A2DP source) to stream into.
            bluez5.roles = [ hsp_hs hsp_ag a2dp_source a2dp_sink hfp_hf hfp_ag ]
          }
        '')
      ];
      #jack.enable = true;
    };

    xdg.portal = {
      enable = true;
      extraPortals = with pkgs; [
        xdg-desktop-portal-gtk
      ];
      xdgOpenUsePortal = true;
    };
    # Lowercase on purpose: xdg-desktop-portal lowercases XDG_CURRENT_DESKTOP
    # before looking for <desktop>-portals.conf, so a "Hyprland" key generates
    # /etc/xdg/xdg-desktop-portal/Hyprland-portals.conf, which it never reads.
    xdg.portal.config = lib.mkIf config.custom.desktop.enable {
      hyprland = {
        default = ["hyprland" "gtk"];
      };
    };
    # Ensure systemd user services (xdg-desktop-portal and backends)
    # inherit the user's environment so they can find Firefox and MIME
    # associations.  This is normally done by display managers like GDM/SDDM
    # but Lemurs does not.  Without it, flatpak apps cannot open links.
    systemd.user.settings.Manager = {
      DefaultEnvironment = [
        "PATH=/run/wrappers/bin:/etc/profiles/per-user/%u/bin:/run/current-system/sw/bin:/home/%u/.local/share/flatpak/exports/bin:/var/lib/flatpak/exports/bin"
        "XDG_DATA_DIRS=/home/%u/.local/share/flatpak/exports/share:/var/lib/flatpak/exports/share:/run/current-system/sw/share"
        # /etc/xdg first: setting this variable at all disables the implicit
        # /etc/xdg default, and system-level configs live there — including
        # /etc/xdg/xdg-desktop-portal/hyprland-portals.conf, without which the
        # portal frontend does not honour its own routing (found 2026-11-24).
        "XDG_CONFIG_DIRS=/etc/xdg:/home/%u/.local/share/flatpak/exports/etc/xdg:/var/lib/flatpak/exports/etc/xdg:/run/current-system/sw/etc/xdg"
        "XDG_RUNTIME_DIR=/run/user/%U"
      ];
      DefaultTimeoutStopSec = "30s";
    };
    xdg.mime = rec {
      enable = true;
      addedAssociations = defaultApplications;
      defaultApplications = {
        "x-scheme-handler/http" = "firefox.desktop";
        "x-scheme-handler/https" = "firefox.desktop";
        "x-scheme-handler/about" = "firefox.desktop";
        "x-scheme-handler/unknown" = "firefox.desktop";
        "x-scheme-handler/spotify" = "com.spotify.Client.desktop";
        "application/pdf" = "firefox.desktop";
        "application/json" = "firefox.desktop";
        "application/zip" = "ark.desktop";
        "application/vnd.appimage" = "AppImageLauncher.desktop";
        "application/x-7z-compressed" = "ark.desktop";
        "application/x-compressed-tar" = "ark.desktop";
        "application/yaml" = "firefox.desktop";
        "audio/x-mpegurl" = "mpv.desktop";
        "image/jpeg" = "gwenview.desktop";
        "image/png" = "gwenview.desktop";
        "image/svg+xml" = "gwenview.desktop";
        "image/webp" = "gwenview.desktop";
        "inode/directory" = "thunar.desktop";
        "text/css" = "firefox.desktop";
        "text/csv" = "firefox.desktop";
        "text/plain" = "firefox.desktop";
        "video/mp4" = "mpv.desktop";
        "video/quicktime" = "mpv.desktop";
        "video/webm" = "mpv.desktop";
      };
    };

    # graphical
    programs.hyprland = lib.mkIf config.custom.desktop.enable {
      enable = true;
      xwayland.enable = true;
      withUWSM = true;
    };

    # No PAM service is declared here any more: Noctalia's lock screen authenticates through
    # `noctalia-pam-helper`, which uses NixOS's built-in "login" PAM service. Declaring a
    # "hyprlock" service is what hyprlock's own default needed — it fell back to
    # /etc/pam.d/su when /etc/pam.d/hyprlock was absent.
    security.polkit.enable = true;

    # Secret Service (org.freedesktop.secrets) for libsecret clients: Chromium's
    # password store, and BlueFerry, which keys its encrypted contact cache and
    # message history off it — without a provider every sync failed with "the
    # desktop keyring is unavailable", as these machines had no keyring daemon at
    # all. nixpkgs' lemurs module already sets enableGnomeKeyring from this
    # option, so the login keyring is created and unlocked by the login password.
    services.gnome.gnome-keyring = lib.mkIf config.custom.desktop.enable {
      enable = true;
    };

    # Noctalia reads battery state (and charge limits) over D-Bus from upower
    # rather than sysfs, so the service has to exist; Waybar used to pull the
    # package in transitively without ever enabling the daemon.
    services.upower = lib.mkIf config.custom.desktop.enable {
      enable = true;
    };

    # games
    services.flatpak = lib.mkIf config.custom.desktop.enable {
      enable = true;
    };
    programs.ydotool = lib.mkIf config.custom.desktop.enable {
      enable = true;
    };

    # bluetooth
    services.blueman = lib.mkIf config.custom.desktop.enable {
      enable = true;
    };
    # The packaged unit is Type=dbus and already sets ExecStart=, and it ships no
    # [Install] section, so nothing ever started it. The empty first element
    # resets the packaged ExecStart=; without it systemd counts two ExecStart=
    # lines and refuses the unit ("bad-setting"). wantedBy/partOf/after and
    # serviceConfig are first-class NixOS unit options
    # (nixos/lib/systemd-unit-options.nix); the unit's [Install] section is not
    # used because NixOS never runs `systemctl enable`.
    systemd.user.services.blueman-applet = lib.mkIf config.custom.desktop.enable {
      wantedBy = ["graphical-session.target"];
      partOf = ["graphical-session.target"];
      after = ["graphical-session.target"];
      serviceConfig.ExecStart = lib.mkForce [
        ""
        "${pkgs.blueman}/bin/blueman-applet"
      ];
    };

    # bluetoothd sets AutoEnable=true globally, so both controllers come up
    # powered on every time it (re)starts — and that power-on happens after the
    # unit is already "active", so the script waits before switching the Intel
    # radio off. It is pulled in by bluetooth.service (see below) as well as by
    # multi-user.target, and it leaves itself inactive so each restart re-runs it.
    systemd.services.bluetooth-hci1-off = {
      description = "Power off the unused Intel Bluetooth controller";
      wantedBy = ["multi-user.target"];
      after = ["bluetooth.service"];
      serviceConfig = {
        Type = "oneshot";
        ExecStartPre = "${pkgs.coreutils}/bin/sleep 3";
        ExecStart = "${btmgmt-off}/bin/btmgmt-off";
        RemainAfterExit = false;
      };
    };
    # Restarting bluetoothd re-powers both controllers; this makes the oneshot
    # run again each time instead of only once at boot.
    # Gated: without hardware.bluetooth.enable there is no packaged
    # bluetooth.service providing ExecStart=, so adding Wants= to it would leave
    # an ExecStart-less unit that systemd refuses ("bad-setting") — the unit then
    # never starts at all.
    systemd.services.bluetooth.wants = lib.mkIf config.hardware.bluetooth.enable [
      "bluetooth-hci1-off.service"
    ];

    #systemd.timers."kdeconnect-refresh" = {
    #wantedBy = [ "timers.target" ];
    #timerConfig = {
    #OnBootSec = "5m";
    #OnUnitActiveSec = "5m";
    #Unit = "kdeconnect-refresh.service";
    #};
    #};

    #systemd.services."kdeconnect-refresh" = {
    #script = ''
    #${pkgs.fish}/bin/fish -c "DBUS_SESSION_BUS_ADDRESS=unix:path=/run/user/1000/bus kdeconnect-cli --refresh"
    #'';
    #serviceConfig = {
    #Type = "oneshot";
    #User = "john";
    #};
    #};
    nixpkgs.overlays = [
      (final: prev: {
        autoclicker = inputs.autoclicker.packages.${prev.stdenv.hostPlatform.system}.default;
      })
      # iPhone Bluetooth bridge, packaged locally (not in nixpkgs). Hosts opt in
      # with services.blueferry.enable; see modules/blueferry.nix.
      (final: prev: {
        blueferry = final.callPackage ./packages/blueferry.nix {};
      })
      # deSEC DNS API client (`desec`), packaged locally (not in nixpkgs). Installed
      # per user from home.nix.
      (final: prev: {
        desec-dns = final.callPackage ./packages/desec-dns.nix {};
      })
      # micring: rolling mic + app-audio ring buffer with voxtype transcription.
      # Installed per user from modules/micring.nix.
      (final: prev: {
        micring = final.callPackage ./packages/micring {};
      })
      (final: prev: {
        # Vulkan whisper: GPU acceleration on both desktops (arch: NVIDIA legacy_580/Pascal,
        # office: amdgpu/RADV). Built from the flake input at 1.3.2 rather than nixpkgs 1.1.1,
        # because micring needs three things 1.1.1 does not have: ML/hybrid diarization
        # (the `ml-diarization` cargo feature, which pulls in onnxruntime via `ort`),
        # `meeting import` (import a two-channel WAV as a meeting) and the dictation
        # `history` command/panel. nixpkgs' buildRustPackage passes buildFeatures into the
        # derivation as cargoBuildFeatures/cargoCheckFeatures, so those are the levers here.
        voxtype = let
          system = prev.stdenv.hostPlatform.system;
          unwrapped = inputs.voxtype.packages.${system}.voxtype-vulkan-unwrapped.overrideAttrs (old: {
            cargoBuildFeatures = old.cargoBuildFeatures ++ ["ml-diarization"];
            cargoCheckFeatures = old.cargoCheckFeatures ++ ["ml-diarization"];
            # libsqlite3-sys links -lsqlite3 and the flake's buildInputs do not carry
            # it (the same link error the 1.1.1 override worked around).
            buildInputs = (old.buildInputs or []) ++ [prev.onnxruntime prev.sqlite];
            # Stops ort-sys downloading ONNX Runtime inside the sandbox.
            ORT_LIB_LOCATION = "${prev.onnxruntime}/lib";
            # ort-sys static-links by default and nixpkgs' onnxruntime ships only
            # shared libraries, so ask it for dynamic linking explicitly.
            ORT_PREFER_DYNAMIC_LINK = "1";
            # The ML tests would fetch the ECAPA model.
            doCheck = false;
          });
        in
          # Same wrapper as upstream's wrapOnnx, plus quickshell for `meeting view` and
          # `history view`; without it the history panel's "Open full history" fails.
          prev.symlinkJoin {
            name = "voxtype-ml-${unwrapped.version}";
            paths = [unwrapped];
            nativeBuildInputs = [prev.makeWrapper];
            postBuild = ''
              wrapProgram $out/bin/voxtype \
                --prefix PATH : ${prev.lib.makeBinPath (with prev; [
                wtype
                dotool
                wl-clipboard
                ydotool
                xdotool
                xclip
                libnotify
                pciutils
              ])} \
                --suffix PATH : ${prev.lib.makeBinPath (with prev; [
                ffmpeg-headless
                pulseaudio
                xdg-utils
                bubblewrap
                curl
                which
                quickshell
              ])} \
                --set ORT_DYLIB_PATH ${prev.onnxruntime}/lib/libonnxruntime.so \
                --prefix LD_LIBRARY_PATH : ${prev.onnxruntime}/lib
            '';
            inherit (unwrapped) version meta;
          };
        voxtype-osd-native = inputs.voxtype.packages.${prev.stdenv.hostPlatform.system}.osd-native.overrideAttrs (old: {
          CARGO_HTTP_USER_AGENT = "Mozilla/5.0 (X11; Linux x86_64; rv:137.0) Gecko/20100101 Firefox/137.0";
          # Same "-lsqlite3 not found" link failure as voxtype above: this package
          # builds the same crate tree with --features=osd-native, so it pulls
          # libsqlite3-sys too and needs the same buildInput.
          buildInputs = (old.buildInputs or []) ++ [prev.sqlite];
        });
      })
    ];

    # voxtype itself is only installed by arch-configuration.nix; every other host
    # was getting the OSD with nothing to drive it. On aarch64 that dead package
    # also drags a full wgpu/vello Rust build into the closure (term).
    environment.systemPackages =
      [pkgs.autoclicker vast-waybar-status vast-render-metrics]
      ++ lib.optionals pkgs.stdenv.hostPlatform.isx86_64 [pkgs.voxtype-osd-native];
  };
}
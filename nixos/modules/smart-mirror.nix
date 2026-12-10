# Smart mirror — a host that boots straight into a single fullscreen Home
# Assistant dashboard on a black background, with no window manager, no
# desktop session, and no keyboard input required.
#
# Session stack: greetd (no greeter — starts the session directly) →
# cage (Wayland kiosk compositor; runs exactly one client fullscreen) →
# chromium in --kiosk. Same boot-to-one-app shape as secu-configuration.nix,
# minus Hyprland: a mirror needs no WM, workspaces, keybinds, or bar.
#
# The HA side is not configured here. For a clean single-screen result:
#   - create a dashboard with one view, make it the kiosk user's default,
#   - install the HACS "kiosk-mode" integration so "?kiosk" hides the
#     sidebar/header (see the `url` option),
#   - use a dark theme with a black background
#     (--primary-background-color: #000000).
{
  config,
  lib,
  pkgs,
  ...
}: let
  cfg = config.services.smart-mirror;

  # kanshi applies the panel rotation, and re-applies it every time the output
  # is (re-)initialised. That re-application is the whole point: cage resets an
  # output to the unrotated default whenever the connector is re-probed (which
  # on this mirror happens whenever the HDMI link blips or the screen is
  # power-cycled), so a one-shot rotation does not survive. kanshi watches the
  # output configuration and re-applies its matching profile when it changes.
  kanshiConfig = pkgs.writeText "smart-mirror-kanshi.conf" ''
    profile {
      output ${cfg.output} enable transform ${cfg.transform}
    }
  '';

  # Waits for the dashboard to answer before the browser's only navigation.
  # The kiosk session starts seconds after boot, often before Tailscale or
  # Home Assistant is up; without this the first load fails and the blank page
  # it leaves is never retried (card #58). Exits 0 either way: on timeout it
  # warns and lets the browser try, so a bad URL cannot hang the session.
  waitForUrl = pkgs.writeShellApplication {
    name = "smart-mirror-wait-for-url";
    runtimeInputs = [pkgs.coreutils pkgs.curl];
    text = ''
      url="''${1:?url required}"
      timeout="''${2:-300}"
      interval="''${3:-5}"
      # A SECONDS inherited from the session environment would push the
      # deadline out of reach and hold the browser back forever.
      SECONDS=0
      deadline=$((SECONDS + timeout))
      while ! curl -skf --max-time 5 -o /dev/null "$url"; do
        if [ "$SECONDS" -ge "$deadline" ]; then
          echo "smart-mirror-wait-for-url: $url still unreachable after ''${timeout}s" >&2
          exit 0
        fi
        sleep "$interval"
      done
    '';
  };

  # Runs *inside* the cage session — a Wayland client needs a compositor to
  # talk to — and before the browser, so the browser maps onto the rotated
  # output from the start rather than being resized out from under itself.
  # kanshi creates no window, so cage's single-window mode is unaffected.
  client = pkgs.writeShellApplication {
    name = "smart-mirror-client";
    runtimeInputs = [cfg.browser pkgs.kanshi pkgs.coreutils];
    text = ''
      kanshi -c ${kanshiConfig} &

      # A service worker or code cache left by an older Home Assistant frontend
      # can pin the page to its white pre-JS body forever. Cookies and local
      # storage live outside these directories, so the login survives.
      #
      # The cost, accepted deliberately: the service worker is Home Assistant's
      # offline cache, so with HA unreachable the kiosk now shows nothing where
      # it could once show a cached dashboard. A mirror with no HA has nothing
      # worth showing, and a stale frontend is a failure it never recovers from.
      profile="$HOME/${cfg.userDataDir}"
      case "$profile" in
        "$HOME"/?*)
          rm -rf "$profile/Default/Service Worker" "$profile/Default/Code Cache"
          ;;
        *)
          echo "smart-mirror-client: not cleaning '$profile': not under $HOME" >&2
          ;;
      esac

      ${lib.getExe waitForUrl} "${cfg.url}" ${toString cfg.startupTimeout} 5

      # cage paints a solid black backdrop; the chromium window fills it.
      # A persistent --user-data-dir keeps the Home Assistant login across
      # reboots (log in once, by hand, with a keyboard attached).
      args=(
        --ozone-platform=wayland
        --kiosk
        --user-data-dir="$HOME/${cfg.userDataDir}"
        --password-store=basic
        --hide-scrollbars
        --noerrdialogs
        --disable-infobars
        --no-first-run
        --no-default-browser-check
        --disable-session-crashed-bubble
        --disable-component-update
        --check-for-update-interval=31536000
        ${lib.escapeShellArgs cfg.extraFlags}
      )
      exec ${lib.getExe cfg.browser} \
        --disable-features=TranslateUI,Translate,MediaRouter \
        "''${args[@]}" "${cfg.url}"
    '';
  };

  kiosk = pkgs.writeShellApplication {
    name = "smart-mirror-session";
    text = ''
      exec ${pkgs.cage}/bin/cage -s -- ${lib.getExe client}
    '';
  };

  # Attaches wayvnc to whichever compositor owns the kiosk output. The socket is
  # discovered, not hardcoded: cage creates wayland-<n> in the session's runtime
  # dir, and kanshi's own socket is named fr.emersion.kanshi.wayland-<n>, which
  # the glob does not match. The highest number wins, which is the newest
  # compositor — a killed session's socket is left behind unlinked but a newer
  # one takes the next number. Waiting up to 120 s covers the window where the
  # unit starts before cage has created its socket.
  #
  # --max-fps caps software encoding: this board has no video encoder, so every
  # frame is CPU work. --render-cursor puts the pointer into the captured frame,
  # which a screencopy of a kiosk compositor otherwise omits.
  wayvncLauncher = pkgs.writeShellApplication {
    name = "smart-mirror-wayvnc";
    runtimeInputs = [pkgs.coreutils pkgs.wayvnc];
    text = ''
      runtime_dir="/run/user/$(id -u)"
      wayland_display=""
      for _ in $(seq 1 120); do
        for candidate in "$runtime_dir"/wayland-[0-9]; do
          if [ -S "$candidate" ]; then
            wayland_display=$candidate
          fi
        done
        if [ -n "$wayland_display" ]; then
          break
        fi
        sleep 1
      done
      if [ -z "$wayland_display" ]; then
        echo "smart-mirror-wayvnc: no Wayland socket in $runtime_dir after 120s" >&2
        exit 1
      fi
      export XDG_RUNTIME_DIR="$runtime_dir"
      export WAYLAND_DISPLAY="''${wayland_display##*/}"
      exec wayvnc --config /etc/wayvnc/config --max-fps 10 --render-cursor
    '';
  };
in {
  options.services.smart-mirror = {
    enable = lib.mkEnableOption "the Home Assistant smart-mirror kiosk";

    url = lib.mkOption {
      type = lib.types.str;
      example = "https://home.ts.2143.me/mirror/0?kiosk";
      description = "Dashboard URL loaded fullscreen at boot.";
    };

    startupTimeout = lib.mkOption {
      type = lib.types.ints.positive;
      default = 300;
      description = ''
        Seconds to wait for the dashboard URL to answer before starting the
        browser anyway. Guards a boot where the network is not up yet.
      '';
    };

    user = lib.mkOption {
      type = lib.types.str;
      default = "john";
      description = "User the kiosk session runs as (must exist).";
    };

    browser = lib.mkOption {
      type = lib.types.package;
      default = pkgs.chromium;
      defaultText = lib.literalExpression "pkgs.chromium";
      description = "Browser used for the kiosk.";
    };

    output = lib.mkOption {
      type = lib.types.str;
      default = "HDMI-A-1";
      description = ''
        DRM connector the kiosk renders to, as named by wlr-randr and
        /sys/class/drm (for example HDMI-A-1). Used only to apply the rotation.
      '';
    };

    transform = lib.mkOption {
      type = lib.types.enum [
        "normal"
        "90"
        "180"
        "270"
        "flipped"
        "flipped-90"
        "flipped-180"
        "flipped-270"
      ];
      default = "normal";
      description = ''
        Output transform for a panel that is mounted rotated. "90" is a 90°
        counter-clockwise rotation. Applied by kanshi, which re-applies it
        whenever the output configuration changes — cage on its own drops it
        as soon as the HDMI connector is re-probed.
      '';
    };

    userDataDir = lib.mkOption {
      type = lib.types.str;
      default = ".local/share/smart-mirror";
      description = ''
        Browser profile directory, relative to the kiosk user's home.
        Persisted across reboots so the Home Assistant session survives.
      '';
    };

    extraFlags = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [];
      example = ["--force-device-scale-factor=1" "--lang=en-US"];
      description = "Extra flags appended to the browser command line.";
    };
  };

  config = lib.mkIf cfg.enable {
    # greetd owns the display: no login prompt, the kiosk command *is* the
    # session. If it crashes, greetd restarts it (restart defaults to true),
    # which is exactly the self-healing behaviour a wall-mounted display wants.
    services.greetd = {
      enable = true;
      settings.default_session = {
        command = lib.getExe kiosk;
        user = cfg.user;
      };
    };

    # wayvnc listens on loopback only; the sole way in is `rd mirror`, an SSH
    # tunnel whose host key is pinned in nixos/rustdesk-tunnel.nix. No VNC
    # password is set, deliberately: the only scheme macOS Screen Sharing
    # accepts is DES, and that secret cannot live in the nix store. Same shape
    # as the RustDesk whitelist rule — SSH is the gate.
    environment.etc."wayvnc/config".text = ''
      address=127.0.0.1
      port=5900
    '';

    # A user unit, not a system one: greetd starts the kiosk as cfg.user, so a
    # user manager is already running (user@<uid>.service) and the compositor
    # socket lives in that same runtime dir.
    systemd.user.services.smart-mirror-vnc = {
      description = "wayvnc for the smart-mirror kiosk (loopback only; reach it with rd mirror)";
      wantedBy = ["default.target"];
      # greetd restarts a crashed kiosk; the VNC server must survive those
      # restarts without hitting systemd's default start limit.
      startLimitIntervalSec = 0;
      serviceConfig = {
        ExecStart = lib.getExe wayvncLauncher;
        Restart = "always";
        RestartSec = 5;
      };
    };

    # seatd hands the compositor the GPU/input seat without the caller being
    # a logind session. Same pattern as secu-configuration.nix.
    services.seatd.enable = true;

    # Wayland + GL for cage/chromium.
    hardware.graphics.enable = true;

    # The console must never blank out — the mirror is always-on.
    boot.kernelParams = ["consoleblank=0"];

    # Home Assistant's frontend expects an emoji-capable sans font.
    fonts.packages = with pkgs; [noto-fonts noto-fonts-color-emoji];

    environment.systemPackages = [pkgs.cage cfg.browser];
  };
}

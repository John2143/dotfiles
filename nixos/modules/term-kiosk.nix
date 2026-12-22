# Two-tab touch kiosk for term: greetd (no greeter) → cage (Wayland kiosk
# compositor) → one Chromium window with one tab per configured URL.
# Same boot-to-one-app shape as smart-mirror.nix, but without --kiosk so the
# tab strip stays visible as the touch switcher, and with several URLs opened
# as tabs of the same window instead of one --kiosk page.
{
  config,
  lib,
  pkgs,
  ...
}: let
  cfg = config.services.term-kiosk;

  # Waits for every tab's URL to answer before the browser's only navigation.
  # The kiosk session starts seconds after boot, often before OctoPrint or the
  # network/Tailscale is up; without this the first load fails and the blank
  # tab it leaves is never retried. Exits 0 either way: on timeout it warns
  # and lets the browser try, so a bad URL cannot hang the session.
  waitForUrls = pkgs.writeShellApplication {
    name = "term-kiosk-wait-for-urls";
    runtimeInputs = [pkgs.coreutils pkgs.curl];
    text = ''
      timeout=${toString cfg.startupTimeout}
      # A SECONDS inherited from the session environment would push the
      # deadline out of reach and hold the browser back forever.
      SECONDS=0
      deadline=$((SECONDS + timeout))
      for url in "$@"; do
        while ! curl -skf --max-time 5 -o /dev/null "$url"; do
          if [ "$SECONDS" -ge "$deadline" ]; then
            echo "term-kiosk-wait-for-urls: $url still unreachable after ''${timeout}s" >&2
            exit 0
          fi
          sleep 5
        done
      done
    '';
  };

  # Runs *inside* the cage session — a Wayland client needs a compositor to
  # talk to — and starts the browser with one tab per URL. No --kiosk: the
  # tab strip is the touch-driven switcher between OctoPrint and Home
  # Assistant. cage maximises the single window to the panel.
  client = pkgs.writeShellApplication {
    name = "term-kiosk-client";
    runtimeInputs = [cfg.browser pkgs.coreutils];
    text = ''
      # A service worker or code cache left by an older Home Assistant frontend
      # can pin the page to its white pre-JS body forever. Cookies and local
      # storage live outside these directories, so the logins survive.
      profile="$HOME/${cfg.userDataDir}"
      case "$profile" in
        "$HOME"/?*)
          rm -rf "$profile/Default/Service Worker" "$profile/Default/Code Cache"
          ;;
        *)
          echo "term-kiosk-client: not cleaning '$profile': not under $HOME" >&2
          ;;
      esac

      ${lib.getExe waitForUrls} ${lib.escapeShellArgs cfg.urls}

      # A persistent --user-data-dir keeps the OctoPrint and Home Assistant
      # logins across reboots (Home Assistant's is created once, by hand, with
      # a keyboard).
      args=(
        --ozone-platform=wayland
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
        "''${args[@]}" ${lib.escapeShellArgs cfg.urls}
    '';
  };

  kiosk = pkgs.writeShellApplication {
    name = "term-kiosk-session";
    text = ''
      exec ${pkgs.cage}/bin/cage -s -- ${lib.getExe client}
    '';
  };
in {
  options.services.term-kiosk = {
    enable = lib.mkEnableOption "the term two-tab touch kiosk";

    user = lib.mkOption {
      type = lib.types.str;
      default = "john";
      description = "User the kiosk session runs as (must exist).";
    };

    urls = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [];
      description = "Tabs opened at startup, in order.";
    };

    startupTimeout = lib.mkOption {
      type = lib.types.ints.positive;
      default = 300;
      description = ''
        Seconds to wait for the tab URLs to answer before starting the
        browser anyway. Guards a boot where the network is not up yet.
      '';
    };

    browser = lib.mkOption {
      type = lib.types.package;
      default = pkgs.chromium;
      defaultText = lib.literalExpression "pkgs.chromium";
      description = "Browser used for the kiosk.";
    };

    userDataDir = lib.mkOption {
      type = lib.types.str;
      default = ".local/share/term-kiosk";
      description = ''
        Browser profile directory, relative to the kiosk user's home.
        Persisted across reboots so the logins survive.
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
    # session. If it crashes, greetd restarts it (restart defaults to true).
    services.greetd = {
      enable = true;
      settings.default_session = {
        command = lib.getExe kiosk;
        user = cfg.user;
      };
    };

    # seatd hands the compositor the GPU/input seat without the caller being
    # a logind session. Same pattern as smart-mirror.nix.
    services.seatd.enable = true;

    # Wayland + GL for cage/chromium.
    hardware.graphics.enable = true;

    # The console must never blank out — the panel is always-on.
    boot.kernelParams = ["consoleblank=0"];

    environment.systemPackages = [pkgs.cage cfg.browser];
  };
}

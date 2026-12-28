# Edit this configuration file to define what should be installed on
# your system. Help is available in the configuration.nix(5) man page, on
# https://search.nixos.org/options and in the NixOS manual (`nixos-help`).
{
  config,
  lib,
  pkgs,
  pkgs-stable,
  inputs,
  compName,
  sshKeys,
  ...
}: {
  imports = [
    ./security-hardware-configuration.nix
    ./modules/user-john.nix
    #./modules/ollama.nix
    # inputs.home-manager.nixosModules.default
  ];
  home-manager.users."john" = import ./home-remote.nix;
  services.getty.autologinUser = "john";

  # term has no desktop stack: the shared module's Hyprland/keyring/portal/
  # agents are gated off here (arch/office/secu keep them).
  custom.desktop.enable = false;

  # greetd → cage → one Chromium window with two tabs (OctoPrint, Home
  # Assistant). The tab strip stays visible as the touch switcher.
  services.term-kiosk = {
    enable = true;
    user = "john";
    urls = [
      "http://127.0.0.1:5000"
      "https://home.ts.2143.me/"
    ];
  };

  # OctoPrint runs on term (the printer is USB-attached) and is reachable only
  # over loopback. Login is zero-touch: autologinLocal lets Chromium (from
  # 127.0.0.1) become john, firstRun=false skips the setup wizard, and the
  # admin user is created on first start by the preStart hook below.
  services.octoprint = {
    enable = true;
    host = "127.0.0.1";
    port = 5000;
    extraConfig = {
      server.firstRun = false;
      accessControl = {
        autologinLocal = true;
        autologinAs = "john";
        autologinHeadsupAcknowledged = true;
      };
      printerConnection = {
        autoconnect = true;
        preferred = {
          connector = "serial";
          parameters = {
            port = "/dev/ttyACM0";
            baudrate = 115200;
          };
        };
      };
      # Nix owns the package, so softwareupdate can only fail (no pip). The two
      # health checks throw every hour here: no gcode_thumbnail_tool module, and
      # no /dev/vcio for vcgencmd. The plugin list key really is `_disabled`.
      plugins = {
        _disabled = ["softwareupdate"];
        health_check.disabled = ["gtt_unusable" "pi_undervoltage"];
      };
    };
  };

  # The official overlay's touch node is disabled (see the boot.loader comment),
  # so no kernel driver takes the official panel's reset-gpios edge
  # (<&reg_display 1 1>): the attiny holds RST_TP_N low, the FT5506 does not
  # ACK on I2C, and the firmware touch buffer stays empty. Release it through
  # the attiny gpiochip (offset 1 = RST_TP_N) once the display has come up:
  # the boot run waits for cage to have taken DRM master (so the panel
  # regulator is enabled before we set the bit), and the timer re-asserts it
  # every 30 s in case a display power cycle re-sets the attiny's PORTC.
  systemd.services.term-touch-reset = {
    description = "Release the 7-inch touch controller from reset";
    after = ["systemd-udevd.service"];
    path = [pkgs.libgpiod pkgs.coreutils pkgs.procps];
    serviceConfig.Type = "oneshot";
    script = ''
      for _ in $(seq 1 180); do
        pgrep -f 'bin/cage -s' >/dev/null && break
        sleep 1
      done
      chip=
      for d in /sys/bus/i2c/devices/10-0045/gpiochip*; do
        [ -e "$d" ] && chip="/dev/$(basename "$d")"
      done
      if [ -z "$chip" ]; then
        echo "term-touch-reset: attiny gpiochip not found" >&2
        exit 1
      fi
      # gpioset v2 holds the line until killed; the line value lives in the
      # attiny register (and the kernel's gpio cache), so 1 s is plenty.
      timeout 1 gpioset -c "$chip" 1=1 || true
    '';
  };

  systemd.timers.term-touch-reset = {
    wantedBy = ["timers.target"];
    timerConfig = {
      OnBootSec = "60s";
      OnUnitInactiveSec = "30s";
      Unit = "term-touch-reset.service";
    };
  };

  # OctoPrint status → node_exporter textfile → pite's home-nodes scrape. The
  # runtime directory holds the OctoPrint session cookie between samples, so
  # OctoPrint does not log a login every 15 s. See docs/term-kiosk.md.
  systemd.services.octoprint-metrics = {
    description = "Publish OctoPrint status to the node_exporter textfile";
    serviceConfig = {
      Type = "oneshot";
      ExecStart = "${pkgs.python3}/bin/python3 ${./scripts/octoprint-metrics.py}";
      TimeoutStartSec = "30s";
      RuntimeDirectory = "octoprint-metrics";
      RuntimeDirectoryMode = "0700";
      RuntimeDirectoryPreserve = true;
      # Drop systemd's four info lines per run; the script logs failures as warnings.
      LogLevelMax = "notice";
    };
  };

  systemd.timers.octoprint-metrics = {
    wantedBy = ["timers.target"];
    timerConfig = {
      OnBootSec = "30s";
      OnUnitActiveSec = "15s";
      AccuracySec = "5s";
    };
  };

  # pytest-check 3.1.0's test_long_locals_follow_verbosity asserts the string
  # "99" is absent from pytest output; on aarch64 the python interpreter's
  # store path hash contains "99" (…hiz99inc…), so the test fails there for
  # reasons unrelated to the package. nixpkgs already disables it on Darwin.
  # Disable it here (via the global python package extension hook) so the
  # OctoPrint closure can build for term.
  nixpkgs.overlays = [
    (final: prev: {
      pythonPackagesExtensions = prev.pythonPackagesExtensions ++ [
        (pyFinal: pyPrev: {
          pytest-check = pyPrev.pytest-check.overridePythonAttrs (old: {
            disabledTests = (old.disabledTests or []) ++ ["test_long_locals_follow_verbosity"];
          });
        })
      ];
    })
  ];

  systemd.services.octoprint = {
    serviceConfig.Restart = "on-failure";
    # lib.mkAfter: append after the module's own preStart (which copies
    # config.yaml into the state dir). Without users.yaml OctoPrint's
    # autologin has no user to log in as, so create john once with a random
    # password; the password is never used because autologin always applies.
    preStart = lib.mkAfter ''
      base=${config.services.octoprint.stateDir}
      if [ ! -f "$base/users.yaml" ]; then
        pw="$(od -An -N16 -tx1 /dev/urandom | tr -d ' \n')"
        ${pkgs.octoprint.python.withPackages (ps: [ ps.octoprint ])}/bin/octoprint --basedir "$base" user add john --password "$pw" --admin
      fi
    '';
  };

  # term's DSI panel is the only display, so the per-host subpixel order is
  # unambiguous to override here: BGR, not the RGB default. Wrong order shows
  # colour fringes on glyph edges (red on one side, blue on the other).
  fonts.fontconfig.subpixel.rgba = "bgr";

  # The Pi 4's onboard BCM4345C0 is a UART ("serial1") HCI controller. Only the
  # Pi 4 firmware config enables it — hardware.bluetooth is what creates
  # bluetooth.service with an ExecStart= and loads the HCI attach at boot.
  hardware.bluetooth.enable = true;
  hardware.bluetooth.powerOnBoot = true;

  # Swap for this 1 GB Pi: zram first, then a 4 GB SD swapfile as the
  # last-resort overflow. Same pattern as the other Pis (see
  # remote-cli-config.nix and mirror-configuration.nix).
  zramSwap.enable = true;
  # Keep the ~1 GiB manual zram that was tested on term; the shared Pi default
  # is 50% of RAM (~430 MiB on this 861 MiB board).
  zramSwap.memoryPercent = 100;
  boot.kernel.sysctl."vm.swappiness" = "100";
  swapDevices = [{ device = "/swapfile"; size = 4096; }];

  # Use the systemd-boot EFI boot loader.;
  boot.loader = {
    grub.enable = false;
    generic-extlinux-compatible.enable = true;
    # The firmware must own the DTB. term's DISPLAY (DSI) panel — the official
    # 7" touchscreen — is enabled by overlays in config.txt on the firmware
    # partition, and FDTDIR makes u-boot reload a bare generation DTB,
    # discarding what the firmware merged. Without FDTDIR, u-boot passes the
    # firmware's DTB through and the overlays survive. This is the same
    # setting nixos-hardware uses for Pi boards.
    #
    # NixOS does not manage the firmware partition (/dev/mmcblk0p1). Its
    # [all] section ends with, in this order:
    #   dtoverlay=vc4-kms-v3d,noaudio
    #   dtoverlay=vc4-kms-dsi-7inch,disable_touch
    #   dtoverlay=rpi-7inch-mainline-panel
    #   dtoverlay=fwts-overlay
    # and overlays/ holds overlay_map.dtb, vc4-kms-v3d{,-pi4}.dtbo and
    # vc4-kms-dsi-7inch.dtbo from pkgs.raspberrypifw, plus
    # rpi-7inch-mainline-panel.dtbo and fwts-overlay.dtbo compiled
    # from ./term-rpi-7inch-mainline-panel.dts and
    # ./term-rpi-7inch-fwts.dts (dtc -@). `disable_touch` drops the overlay's
    # i2c ts@38 node: the official panel's touch controller has no IRQ, so
    # edt_ft5x06 cannot probe; the firmware polls the controller instead and
    # the fwts overlay binds mainline's raspberrypi-ts driver to that buffer.
    # Dropping ts@38 also drops the driver that deasserts the touch
    # controller's reset-gpio, so systemd's term-touch-reset releases it via
    # the attiny gpiochip (and re-asserts it every 30 s).
    # The original is config.txt.bak. `noaudio` is required: on this mainline kernel HDMI
    # audio defers forever (-517), vc4's bind loops, the DSI bridge never
    # attaches, and the looping driver hangs shutdown until the 10-minute
    # reboot watchdog fires.
    generic-extlinux-compatible.useGenerationDeviceTree = false;
    #systemd-boot.enable = true;
  };

  virtualisation.podman = {
    enable = true;
    dockerCompat = true;
  };

  services.seatd.enable = true;

  services.resolved = {
    enable = true;
    settings = {
      Resolve = {
        DNSOverTLS = "true";
        DNSSEC = "true";
        Domains = [
          "~."
        ];
        FallbackDNS = [
          "1.1.1.1"
          "1.0.0.1"
        ];
      };
    };
  };

  networking.hostName = compName; # Define your hostname.
  networking.networkmanager.enable = true; # Easiest to use and most distros use this by default.
  networking.nameservers = [
    "1.1.1.1"
  ];

  time.timeZone = "America/New_York";
  i18n.defaultLocale = "en_US.UTF-8";
  console = {
    font = "Lat2-Terminus16";
    keyMap = "us";
  };

  # List packages installed in system profile. To search, run:
  # $ nix search wget
  environment.systemPackages = with pkgs; [
    git
    fish
    curl
  ];

  programs.gnupg.agent = {
    enable = true;
    enableSSHSupport = true;
  };

  programs.fish.enable = true;

  # ================
  # === Services ===
  # ================

  services.openssh.enable = true;

  # Enable the OpenSSH daemon.
  users.users."john".openssh.authorizedKeys.keys = sshKeys;
  security.rtkit.enable = true;

  # networking.firewall.allowedTCPPorts = [
  #   5353 # avahi
  #   7777 # games
  # ];
  # networking.firewall.allowedUDPPorts = [  ];
  #networking.firewall.enable = true;

  # Do NOT change this value unless you have manually inspected all the changes it would make to your configuration,
  # and migrated your data accordingly.
  #
  # For more information, see `man configuration.nix` or https://nixos.org/manual/nixos/stable/options#opt-system.stateVersion .
  system.stateVersion = "26.05"; # Did you read the comment?
}

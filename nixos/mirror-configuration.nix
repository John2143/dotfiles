# mirror — wall-mounted Home Assistant display.
#
# Boots straight into one fullscreen HA dashboard on a black background.
# The session (greetd → cage → chromium --kiosk) lives in
# modules/smart-mirror.nix; everything here is host identity + admin access.
#
# Admin is SSH-only: the finished mirror has no keyboard, and greetd owns
# tty1 with no login prompt. To recover a wedged session, Ctrl+Alt+F2 if a
# keyboard is still attached, otherwise reboot (the kiosk restarts itself).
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
    ./mirror-hardware-configuration.nix
    ./modules/user-john.nix
    ./modules/smart-mirror.nix
    ./modules/mirror-backlight.nix
  ];
  home-manager.users."john" = import ./home-remote.nix;

  # === Smart mirror session ===
  services.smart-mirror = {
    enable = true;
    user = "john";
    # "mirror" = dashboard slug, "0" = its first view. "?kiosk" is honoured
    # by the HACS kiosk-mode integration to hide the sidebar and header; it
    # is a client-side nicety, not a security boundary.
    url = "https://home.ts.2143.me/mirror/0?kiosk";
    # The panel is mounted in portrait: "90" is the 90° counter-clockwise turn
    # that puts "up" back at the top. Applied by kanshi, not by the kernel —
    # see the boot.kernelParams comment below for why.
    transform = "90";
  };

  # === Panel backlight ===
  # Control lives in modules/mirror-backlight.nix; this only picks the level.
  # The LCD's backlight board (P001, silkscreened 24V/GND/COP/ON/DC/PWM) takes
  # 24 V from the MP118TX plus an enable line and two dim inputs. The Pi drives
  # all of it:
  #
  #   GPIO17 -> ON   the driver's "on" window is 2.0-5 V, so 3.3 V is direct
  #   GPIO18 -> PWM  alt5 / PWM0, through a 5 V level shifter and 1k
  #   GPIO19 -> DC   alt5 / PWM1, through the same shifter, then 4k7 + 22uF
  #
  # MEASURED BEHAVIOUR ON THIS UNIT (verified by sweeping each line with the
  # other held at zero, watching the glass):
  #
  #   PWM is the only brightness control. Higher duty = brighter.
  #   DC is NOT a dimmer. It acts as a clamp: held at 0 it gives PWM its full
  #   range; raised (2.4 V measured) it caps how bright PWM can get, which is
  #   why 10/30/50 % all looked alike until DC was parked at 0.
  #
  # So the operating condition is DC duty = 0, then PWM duty = brightness.
  # The 4k7 + 22uF low-pass on the DC line is therefore dead weight: it only
  # ever fed a line that does nothing when driven. It is left wired so that
  # parking DC at 0 is a software matter, but it can be removed and GPIO19
  # freed with no functional loss.
  #
  # This also means there is no linearity problem to correct: PWM has no
  # capacitor across it, so duty maps straight to brightness. (An earlier
  # plan to compensate a non-linear DC voltage is obsolete — that measurement
  # was of a line that does not control brightness.)
  #
  # This DTB has TWO bcm2835-pwm controllers and it matters which one you
  # enable, because they drive different pins:
  #
  #   pwm@7e20c000  label `pwm`   disabled   groups pwm0-*: gpio12/13/18/19/45/52/53
  #   pwm@7e20c800  label `pwm1`  okay       groups pwm1-*: gpio40/41 (analogue audio)
  #
  # Pin groups are named <controller-label>-<channel>-gpio<pin>, so GPIO18 and
  # GPIO19 are outputs of 7e20c000 — the disabled one. Enabling 7e20c800 and
  # pointing it at pins 18/19 instead (which is what a first attempt did) leaves
  # alt5 selected on those pins while the peripheral that actually drives them
  # stays powered down: the pins sit low and nothing dims.
  #
  # Targeting 7e20c000 also means 7e20c800 is left alone, so analogue audio
  # keeps working — no pinctrl is taken away from gpio40/41.
  #
  # Nodes are addressed by path because there are two nodes with identical
  # compatibles and the labels are easy to mix up; the path cannot be.
  #
  # fdtoverlay applies this at build time, so a bad overlay fails
  # `nixos-rebuild build` instead of failing the boot — which matters on a
  # wall-mounted box whose only recovery is the UART header or the SD card.
  hardware.deviceTree.overlays = [
    {
      name = "pwm-18-19";
      dtsText = ''
        /dts-v1/;
        /plugin/;
        / {
          compatible = "brcm,bcm2711";

          /* PWM0 on GPIO18 and PWM1 on GPIO19, both alt5. The legacy pinctrl
             binding encodes alt5 as brcm,function = <2>. */
          fragment@0 {
            target-path = "/soc/gpio@7e200000";
            __overlay__ {
              pwm_pins_18_19: pwm_pins_18_19 {
                brcm,pins = <18 19>;
                brcm,function = <2 2>;
              };
            };
          };

          /* The controller that actually owns gpio18/19. pwm@7e20c800, which
             owns gpio40/41 for analogue audio, is deliberately left alone. */
          fragment@1 {
            target-path = "/soc/pwm@7e20c000";
            __overlay__ {
              pinctrl-names = "default";
              pinctrl-0 = <&pwm_pins_18_19>;
              status = "okay";
            };
          };
        };
      '';
    }
  ];

  # PWM is the only brightness control; DC is parked at 0 by the service (see
  # modules/mirror-backlight.nix). 40 is a starting point, not a measurement —
  # adjust once you've looked at it in the room.
  services.mirror-backlight = {
    enable = true;
    brightness = 40;
  };

  # Raspberry Pi 4: the firmware loads u-boot, which distro-boots
  # /boot/extlinux/extlinux.conf. There is no EFI firmware on this box, so
  # systemd-boot (and grub) are both wrong here. Same pattern the other Pis in
  # this repo use — see remote-cli-config.nix.
  boot.loader = {
    grub.enable = false;
    generic-extlinux-compatible.enable = true;
  };

  # Consoles and memory headroom. The consoles are carried over from the
  # configuration this machine already runs; the memory settings are the fix
  # for this Pi locking up (sshd stops answering while ICMP keeps replying —
  # sshd cannot fork, the kernel still does).
  #
  #   zram     ~900 MB of fast compressed swap (the 50%-of-RAM default on a
  #            2 GB Pi 4). On its own this is NOT enough: a chromium kiosk
  #            plus a nix rebuild exhausts it and the box wedges.
  #   swapfile 4 GB backstop on the SD card. Slow, but it is the difference
  #            between "crawling" and "dead". Same pairing the other Pis in
  #            this repo use — see remote-cli-config.nix.
  #
  # The consoles matter because the finished mirror has no keyboard; without
  # them a wedged kiosk is only reachable over SSH.
  #
  # The panel is physically mounted in portrait, so the output needs a 90°
  # counter-clockwise turn — otherwise "up" points to the right.
  #
  # That turn is not done here. cage has no orientation handling whatsoever
  # (its whole option set is -d/-D/-h/-m/-s/-v), so it is applied by kanshi —
  # see services.smart-mirror.transform above.
  #
  # Both the mode and the output are forced. The reason recorded here for a
  # long time was wrong, and it is worth saying so plainly rather than
  # repeating it:
  #
  #   The old comment claimed this panel's EDID is unreliable ("0 bytes while
  #   the screen is off") and that the `e` flag existed to survive a dropped
  #   hot-plug line. Neither was true. The connector read `disconnected` with
  #   0-byte EDID because the controller board was UNPOWERED at the time — the
  #   board that converts HDMI to LVDS has its own 12 V and the mirror's
  #   original mainboard was most likely feeding it. HDMI's EDID EEPROM is
  #   powered by the SOURCE's +5 V on pin 18, so a dead board still answers
  #   DDC: "EDID reads 256 bytes" proves the cable is attached, not that the
  #   scaler is alive. Once the board had power, EDID reported 1920x1080@60,
  #   preferred, at a 148.5 MHz pixel clock, every time.
  #
  # So the forced mode and the `e` flag are belt-and-braces here, not a fix
  # for a known fault:
  #   * 1920x1080@60 is this panel's native mode, and pinning it means a boot
  #     never lands on the kernel's no-EDID VESA fallback (1024x768, 800x600,
  #     848x480, 640x480) even if the board is slow to wake.
  #   * `e` keeps the output alive if hot-plug ever does drop, and this
  #     display is permanently wired to this box, so there is nothing worth
  #     detecting.
  #
  # Two costs to keep in mind. The forced mode is built by the kernel's GTF
  # maths (drm_mode_create_from_cmdline_mode), not copied from the EDID, so
  # the blanking is a hair off the native CEA timing — same resolution, same
  # ~60 Hz, hsync within ~0.5% of native. And because `e` drives a connector
  # with nothing attached, pointing this at a port the cable is NOT in leaves
  # a CRTC feeding a phantom sink, which trips a WARN in
  # __vc4_hvs_stop_channel() on teardown. Keep this name and
  # services.smart-mirror.output on the same port as the cable; the panel is
  # currently on HDMI-A-1.
  #
  # Neither rotate= nor panel_orientation= is used here:
  #   rotate=             rejected unless a mode string is given too, and it
  #                       sets plane rotation that the compositor owns anyway.
  #   panel_orientation=  accepted without a mode, and the kernel does set the
  #                       connector's "panel orientation" property, and wlroots
  #                       does know how to translate "Left Side Up" into output
  #                       transform 90 (backend/drm/drm.c). But that translation
  #                       is an exported helper for compositors to call, and
  #                       cage never calls it — so the property did nothing
  #                       observable. It was dropped rather than left in place
  #                       pretending to work: a future cage that does read it
  #                       would rotate on top of kanshi's transform, and
  #                       90 + 90 = 180°.
  boot.kernelParams = [
    "console=ttyS0,115200n8"
    "console=ttyAMA0,115200n8"
    "console=tty0"
    "video=HDMI-A-1:1920x1080@60e"
  ];
  zramSwap.enable = true;
  # Compressed swap is the cheap tier: fill it eagerly instead of reclaiming.
  boot.kernel.sysctl."vm.swappiness" = "100";
  swapDevices = [{device = "/swapfile"; size = 4096;}];

  # BCM2835 hardware watchdog + panic=10; see modules/crash-capture.nix.
  custom.crashCapture = {
    enable = true;
    notify = false; # no ntfy-topic-url secret on this host
  };
  # crash-capture syncs journald every 1s; on an SD card 30s is the better trade.
  services.journald.settings.Journal.SyncIntervalSec = lib.mkForce "30s";
  # crash-capture.nix relies on panic_on_oops=1; the Pi kernel defaults to 0.
  boot.kernel.sysctl."kernel.panic_on_oops" = 1;

  networking.hostName = compName; # Define your hostname.
  networking.networkmanager.enable = true;

  time.timeZone = "America/New_York";
  i18n.defaultLocale = "en_US.UTF-8";
  console = {
    font = "Lat2-Terminus16";
    keyMap = "us";
  };

  environment.systemPackages = with pkgs; [
    git
    curl
    htop
    # Diagnostics for a display with no keyboard: grim captures the running
    # compositor (cage exposes wlr-screencopy; verified 1080x1920), wlr-randr
    # reports and edits output state (cage exposes wlr-output-management).
    grim
    wlr-randr
    # gpioset/gpioget drive the backlight board's ON line (P001 pin 12).
    # /dev/gpiochip0 is root:root 0600, so this needs sudo for now.
    libgpiod
  ];

  programs.fish.enable = true;
  programs.gnupg.agent = {
    enable = true;
    enableSSHSupport = true;
  };

  # ================
  # === Services ===
  # ================

  services.openssh.enable = true;
  users.users."john".openssh.authorizedKeys.keys = sshKeys;

  # Pair a Bluetooth keyboard (the Pi 4's onboard BCM4345C0 on serial1).
  hardware.bluetooth.enable = true;
  hardware.bluetooth.powerOnBoot = true;

  security.rtkit.enable = true;

  # Do NOT change this value unless you have manually inspected all the changes it would make to your configuration,
  # and migrated your data accordingly.
  #
  # For more information, see `man configuration.nix` or https://nixos.org/manual/nixos/stable/options#opt-system.stateVersion .
  system.stateVersion = "26.05"; # Did you read the comment?
}

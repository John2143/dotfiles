{config, lib, pkgs, ...}:
# Panel backlight control for the repurposed Lululemon Mirror.
#
# Hardware, measured on this unit (see mirror-configuration.nix for the full
# story). The backlight board's P001 header is silkscreened
# 24V/GND/COP/ON/DC/PWM and the Pi drives four of those pins:
#
#   GPIO17 -> ON    backlight enable, 3.3 V direct (window is 2.0-5 V)
#   GPIO18 -> PWM   brightness. Higher duty = brighter. This is the ONLY dimmer.
#   GPIO19 -> DC    not a dimmer. It CLAMPS: at 0 it gives PWM full range,
#                   raised it caps how bright PWM can get. Parked at 0 here.
#   (COP is a fixed 3.3 V feed, not controlled here.)
#
# Both PWM channels are on the bcm2835-pwm controller at fe20c000, which the
# device tree overlay in mirror-configuration.nix enables. The other controller
# (fe20c800) belongs to analogue audio and is left alone.
#
# Chips are resolved by sysfs path rather than by number: pwmchipN and
# gpiochipN numbering is not something to depend on, and picking the wrong PWM
# controller silently drives pins 40/41 (audio) instead of 18/19.
let
  cfg = config.services.mirror-backlight;
  libgpiod = pkgs.libgpiod;

  # Emit the sysfs path of the PWM controller that owns GPIO18/19.
  # readlink is called by absolute path: a systemd unit's PATH is not something
  # to depend on, and coreutils is not in the default one.
  pwmChip = ''
    for d in /sys/class/pwm/pwmchip*; do
      t=$(${pkgs.coreutils}/bin/readlink -f "$d/device")
      case "$t" in
        */fe20c000.pwm) echo "$d"; exit 0 ;;
      esac
    done
    echo "mirror-backlight: no pwmchip for fe20c000.pwm (is the device tree overlay applied?)" >&2
    exit 1
  '';

  # Emit the gpiochip name of the SoC pin controller (not the firmware one).
  gpioChip = ''
    for d in /sys/bus/gpio/devices/gpiochip*; do
      t=$(${pkgs.coreutils}/bin/readlink -f "$d")
      case "$t" in
        */fe200000.gpio/gpiochip*) echo "''${d##*/}"; exit 0 ;;
      esac
    done
    echo "mirror-backlight: no gpiochip for fe200000.gpio" >&2
    exit 1
  '';

  brightnessCmd = pkgs.writeShellApplication {
    name = "mirror-brightness";
    runtimeInputs = [pkgs.coreutils pkgs.gawk];
    text = ''
      pct="''${1:-}"
      # Up to two decimals. The pwm clock is 10 MHz, so a 1 ms period is 10000
      # cycles and 0.01 % is exactly one cycle: the finest step the peripheral
      # can output, and therefore the finest worth accepting.
      printf '%s\n' "$pct" | awk '
        $0 !~ /^[0-9]+(\.[0-9]{1,2})?$/ { exit 1 }
        $0 + 0 > 100 { exit 2 }
      ' || { echo "usage: mirror-brightness <0-100>[.xx]" >&2; exit 2; }
      chip=$(${pwmChip})
      # pwm0 is GPIO18 -> P001 14 PWM. 1 ms period = 1e6 ns, so duty = pct * 1e4 ns.
      duty=$(printf '%s\n' "$pct" | awk '{ printf "%d", $1 * 10000 + 0.5 }')
      echo "$duty" > "$chip/pwm0/duty_cycle"
      echo "$pct"
    '';
  };
in {
  options.services.mirror-backlight = {
    enable = lib.mkEnableOption "Lululemon Mirror panel backlight";

    brightness = lib.mkOption {
      type = lib.types.numbers.between 0 100;
      default = 40;
      description = ''
        Backlight brightness applied at boot, as a percentage of PWM duty.
        Two decimals are meaningful: 0.01 % is one PWM cycle at 1 kHz.
      '';
    };
  };

  config = lib.mkIf cfg.enable {
    environment.systemPackages = [brightnessCmd];

    # pwm_bcm2835 is a module, and udev loads it asynchronously off the
    # overlay's modalias. Left to itself the unit can beat it and fail on a
    # boot that was merely a bit faster. Naming it here makes modules-load
    # bring it up before sysinit, so the chip is there when this runs.
    boot.kernelModules = ["pwm_bcm2835"];

    # Order matters: configure the dim lines BEFORE asserting ON, otherwise the
    # panel flashes at whatever the driver's default is.
    systemd.services.mirror-backlight = {
      description = "Configure panel backlight PWM (DC parked, PWM = brightness)";
      wantedBy = ["multi-user.target"];
      before = ["mirror-backlight-on.service"];
      after = ["systemd-modules-load.service"];
      serviceConfig = {
        Type = "oneshot";
        RemainAfterExit = true;
      };
      script = ''
        # Bollards around a race that has already been lost once: the module is
        # pinned above, but give the platform device a few seconds to bind
        # rather than assume the probe landed with it.
        chip=""
        i=0
        while [ "$i" -lt 30 ]; do
          if chip=$(${pwmChip} 2>/dev/null) && [ -n "$chip" ]; then break; fi
          chip=""
          i=$((i + 1))
          sleep 1
        done
        if [ -z "$chip" ]; then
          ${pwmChip}
          exit 1
        fi
        for n in 0 1; do
          [ -e "$chip/pwm$n" ] || echo "$n" > "$chip/export"
          echo 1000000 > "$chip/pwm$n/period"
        done
        # DC parked at zero: this is what gives PWM its full authority.
        echo 0 > "$chip/pwm1/duty_cycle"
        # floor(x + 0.5): round half up, and emit an integer — sysfs rejects
        # Nix's default float rendering ("1000.000000").
        echo ${toString (builtins.floor (1.0 * cfg.brightness * 10000 + 0.5))} > "$chip/pwm0/duty_cycle"
        # Enable last, so the first output is already the configured level.
        echo 1 > "$chip/pwm1/enable"
        echo 1 > "$chip/pwm0/enable"
      '';
    };

    # gpioset holds the line until the process exits, so this runs for as long
    # as the system is up. Restart=always keeps it held if it ever dies.
    systemd.services.mirror-backlight-on = {
      description = "Hold the panel backlight enable line high";
      wantedBy = ["multi-user.target"];
      after = ["mirror-backlight.service"];
      requires = ["mirror-backlight.service"];
      serviceConfig = {
        Type = "exec";
        ExecStart = "${pkgs.writeShellScript "mirror-backlight-on" ''
          exec ${libgpiod}/bin/gpioset -c "$(${gpioChip})" 17=1
        ''}";
        Restart = "always";
        RestartSec = 1;
      };
    };
  };
}

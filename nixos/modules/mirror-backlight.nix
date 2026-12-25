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

  # Below this the dim input sees too few pulses, the boost stage shuts down
  # and LATCHES there. Raising the duty afterwards does not bring it back, and
  # neither does a reboot: the enable pin floats rather than going driven-low,
  # so the driver never sees an off->on edge. Measured on this unit 2026-12-09:
  # 0.85 % still lit, below that dark and latched. 1.0 % keeps a margin.
  #
  # Text rather than a float so it can be interpolated into shell verbatim;
  # fromJSON turns it back into a number for the assertion below.
  brightnessFloor = "1.0";

  brightnessCmd = pkgs.writeShellApplication {
    name = "mirror-brightness";
    runtimeInputs = [pkgs.coreutils pkgs.gawk pkgs.systemd];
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

      # 0 is off, and off is the enable line — never a zero duty, which the
      # driver latches on. Park the duty at the floor first, so that if the pin
      # floats high instead of being treated as low the panel comes up dim
      # rather than latched.
      if printf '%s\n' "$pct" | awk '{ exit !($1 + 0 == 0) }'; then
        echo 10000 > "$chip/pwm0/duty_cycle"
        systemctl stop mirror-backlight-on.service
        echo 0
        exit 0
      fi

      # Refuse the band that latches the driver.
      if printf '%s\n' "$pct" | awk -v f=${brightnessFloor} '{ exit !($1 + 0 < f) }'; then
        echo "mirror-brightness: below ${brightnessFloor} % the driver shuts down and latches off," >&2
        echo "  and only an enable cycle brings it back. Use 0 for off, or ${brightnessFloor}+ for lit." >&2
        exit 3
      fi

      # pwm0 is GPIO18 -> P001 14 PWM. 1 ms period = 1e6 ns, so duty = pct * 1e4 ns.
      duty=$(printf '%s\n' "$pct" | awk '{ printf "%d", $1 * 10000 + 0.5 }')
      echo "$duty" > "$chip/pwm0/duty_cycle"
      # Starting an already-running unit is a no-op; starting a stopped one runs
      # the enable cycle below, which clears a driver left latched by an earlier
      # out-of-range value. So this doubles as the recovery path.
      systemctl start mirror-backlight-on.service
      echo "$pct"
    '';
  };

  # HTTP control API for Home Assistant (REST sensor + rest_command). Authless
  # like arch's screen-control, reachable on the LAN; only the backlight can be
  # changed. State is read from sysfs and the enable unit, not tracked in memory.
  brightnessApi = pkgs.writeScript "mirror-backlight-api" ''
    #!${pkgs.python3}/bin/python3
    import json
    import os
    import subprocess
    import sys
    from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

    PORT = int(sys.argv[1])
    BRIGHTNESS = "${brightnessCmd}/bin/mirror-brightness"
    SYSTEMCTL = "${pkgs.systemd}/bin/systemctl"
    ENABLE_UNIT = "mirror-backlight-on.service"


    def pwm_chip():
        for name in sorted(os.listdir("/sys/class/pwm")):
            if not name.startswith("pwmchip"):
                continue
            d = os.path.join("/sys/class/pwm", name)
            dev = os.path.realpath(os.path.join(d, "device"))
            if dev.endswith("/fe20c000.pwm"):
                return d
        raise RuntimeError("no pwmchip for fe20c000.pwm")


    def state():
        chip = pwm_chip()
        with open(os.path.join(chip, "pwm0", "duty_cycle")) as f:
            duty = int(f.read().strip())
        on = subprocess.run([SYSTEMCTL, "is-active", "--quiet", ENABLE_UNIT]).returncode == 0
        return {"on": on, "brightness": round(duty / 10000.0, 2) if on else 0.0}


    class Handler(BaseHTTPRequestHandler):
        protocol_version = "HTTP/1.1"

        def reply(self, code, payload):
            body = json.dumps(payload).encode()
            self.send_response(code)
            self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)

        def log_message(self, fmt, *args):
            print("%s %s" % (self.address_string(), fmt % args), file=sys.stderr, flush=True)

        def do_GET(self):
            if self.path != "/brightness":
                return self.reply(404, {"error": "not found"})
            try:
                return self.reply(200, state())
            except Exception as err:
                return self.reply(500, {"error": str(err)})

        def do_POST(self):
            if self.path != "/brightness":
                return self.reply(404, {"error": "not found"})
            try:
                length = int(self.headers.get("Content-Length") or "0")
                if length <= 0 or length > 1024:
                    raise ValueError("body required, at most 1024 bytes")
                data = json.loads(self.rfile.read(length))
                value = data["brightness"]
                if isinstance(value, bool) or not isinstance(value, (int, float)):
                    raise ValueError("brightness must be a number")
                value = float(value)
                if value < 0 or value > 100:
                    raise ValueError("brightness must be 0-100")
                if 0 < value < 1.0:
                    raise ValueError("brightness must be 0 or at least 1.0")
            except (ValueError, KeyError, TypeError, json.JSONDecodeError) as err:
                return self.reply(400, {"error": str(err)})
            arg = "0" if value == 0 else "%.2f" % value
            proc = subprocess.run([BRIGHTNESS, arg], capture_output=True, text=True, timeout=20)
            if proc.returncode != 0:
                return self.reply(500, {"error": proc.stderr.strip() or "mirror-brightness failed"})
            try:
                return self.reply(200, state())
            except Exception as err:
                return self.reply(500, {"error": str(err)})


    ThreadingHTTPServer(("0.0.0.0", PORT), Handler).serve_forever()
  '';
in {
  options.services.mirror-backlight = {
    enable = lib.mkEnableOption "Lululemon Mirror panel backlight";

    brightness = lib.mkOption {
      type = lib.types.numbers.between 0 100;
      default = 40;
      description = ''
        Backlight brightness applied at boot, as a percentage of PWM duty.
        Two decimals are meaningful: 0.01 % is one PWM cycle at 1 kHz.

        Must be at least ${brightnessFloor}: below that the driver shuts down and
        latches off. 0 is a runtime-only value (`mirror-brightness 0`), because
        booting dark is what latches it.
      '';
    };

    apiPort = lib.mkOption {
      type = lib.types.port;
      default = 50052;
      description = "TCP port for the backlight HTTP API (LAN, no authentication).";
    };
  };

  config = lib.mkIf cfg.enable {
    environment.systemPackages = [brightnessCmd];

    # A boot value inside the latch band would put the panel dark on every boot
    # and need an enable cycle to undo, so refuse it at build time.
    assertions = [{
      assertion = cfg.brightness >= builtins.fromJSON brightnessFloor;
      message = ''
        services.mirror-backlight.brightness is ${toString cfg.brightness}, below the ${brightnessFloor} % floor.
        The backlight driver shuts down and latches off in that range; use ${brightnessFloor} or above.
      '';
    }];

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
        # Every start gives the driver a real off->on edge. A pin that merely
        # floats and then goes high does not clear a latch, so this is also what
        # makes `systemctl restart mirror-backlight-on` the recovery command.
        ExecStartPre = "${pkgs.writeShellScript "mirror-backlight-en-cycle" ''
          ${pkgs.coreutils}/bin/timeout 1 ${libgpiod}/bin/gpioset -c "$(${gpioChip})" 17=0 || true
        ''}";
        ExecStart = "${pkgs.writeShellScript "mirror-backlight-on" ''
          exec ${libgpiod}/bin/gpioset -c "$(${gpioChip})" 17=1
        ''}";
        Restart = "always";
        RestartSec = 1;
      };
    };

    networking.firewall.allowedTCPPorts = [cfg.apiPort];

    systemd.services.mirror-backlight-api = {
      description = "HTTP API for the mirror panel backlight";
      wantedBy = ["multi-user.target"];
      after = ["network-online.target" "mirror-backlight.service"];
      wants = ["network-online.target"];
      requires = ["mirror-backlight.service"];
      serviceConfig = {
        ExecStart = "${brightnessApi} ${toString cfg.apiPort}";
        Restart = "always";
        RestartSec = 2;
      };
    };
  };
}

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

  # The chosen level in percent, kept while the panel is off (the duty is parked
  # then). On /run, so a boot starts again from cfg.brightness.
  levelFile = "/run/mirror-backlight/level";

  brightnessCmd = pkgs.writeShellApplication {
    name = "mirror-brightness";
    runtimeInputs = [pkgs.coreutils pkgs.gawk pkgs.systemd];
    text = ''
      # Power and level are separate: a number only sets the level, on/off only
      # switch the panel. The level survives off, so `on` comes back to it.
      arg="''${1:-}"
      chip=$(${pwmChip})

      # pwm0 is GPIO18 -> P001 14 PWM. 1 ms period = 1e6 ns, so duty = pct * 1e4 ns.
      apply() {
        awk -v p="$1" 'BEGIN { printf "%d\n", p * 10000 + 0.5 }' > "$chip/pwm0/duty_cycle"
      }

      case "$arg" in
        off)
          # Off is the enable line, never a zero duty, which the driver latches
          # on. Park the duty at the floor first, so that if the pin floats high
          # instead of being treated as low the panel comes up dim, not latched.
          apply ${brightnessFloor}
          systemctl stop mirror-backlight-on.service
          ;;
        on)
          apply "$(cat ${levelFile})"
          # A no-op if already running. From off it runs the enable cycle below,
          # so off then on also recovers a latched driver.
          systemctl start mirror-backlight-on.service
          ;;
        *)
          # Up to two decimals. The pwm clock is 10 MHz, so a 1 ms period is
          # 10000 cycles and 0.01 % is exactly one cycle: the finest step the
          # peripheral can output, and therefore the finest worth accepting.
          printf '%s\n' "$arg" | awk '
            $0 !~ /^[0-9]+(\.[0-9]{1,2})?$/ { exit 1 }
            $0 + 0 > 100 { exit 1 }
          ' || { echo "usage: mirror-brightness <${brightnessFloor}-100>[.xx] | on | off" >&2; exit 2; }
          # Refuse 0 and the band that latches the driver.
          if printf '%s\n' "$arg" | awk -v f=${brightnessFloor} '{ exit !($1 + 0 < f) }'; then
            echo "mirror-brightness: the minimum is ${brightnessFloor} %; below it the driver shuts down and latches off." >&2
            echo "  Use 'mirror-brightness off' to turn the panel off." >&2
            exit 3
          fi
          echo "$arg" > ${levelFile}
          if systemctl is-active --quiet mirror-backlight-on.service; then
            apply "$arg"
          fi
          ;;
      esac
      echo "$arg"
    '';
  };

  # HTTP control API for Home Assistant (REST sensor + rest_command). Authless
  # like arch's screen-control, reachable on the LAN; only the backlight can be
  # changed. POST takes "on" (true/false), "brightness" (1-100) or both.
  brightnessApi = pkgs.writeScript "mirror-backlight-api" ''
    #!${pkgs.python3}/bin/python3
    import json
    import subprocess
    import sys
    import threading
    from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

    PORT = int(sys.argv[1])
    BRIGHTNESS = "${brightnessCmd}/bin/mirror-brightness"
    SYSTEMCTL = "${pkgs.systemd}/bin/systemctl"
    ENABLE_UNIT = "mirror-backlight-on.service"
    LEVEL_FILE = "${levelFile}"
    FLOOR = ${brightnessFloor}
    # A request is up to two commands; do not interleave them or read mid-write.
    LOCK = threading.Lock()


    def state():
        with open(LEVEL_FILE) as f:
            level = float(f.read())
        on = subprocess.run([SYSTEMCTL, "is-active", "--quiet", ENABLE_UNIT]).returncode == 0
        return {"on": on, "brightness": level}


    def commands(data):
        """Validate a request body and return the mirror-brightness arguments."""
        if not isinstance(data, dict) or not data or set(data) - {"on", "brightness"}:
            raise ValueError("body must have on, brightness or both")
        args = []
        if "brightness" in data:
            value = data["brightness"]
            if isinstance(value, bool) or not isinstance(value, (int, float)):
                raise ValueError("brightness must be a number")
            if not FLOOR <= value <= 100:
                raise ValueError("brightness must be %s-100; use on: false to turn off" % FLOOR)
            args.append("%.2f" % value)
        if "on" in data:
            if not isinstance(data["on"], bool):
                raise ValueError("on must be true or false")
            args.append("on" if data["on"] else "off")
        return args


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
                with LOCK:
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
                args = commands(json.loads(self.rfile.read(length)))
            except ValueError as err:
                return self.reply(400, {"error": str(err)})
            try:
                with LOCK:
                    for arg in args:
                        proc = subprocess.run([BRIGHTNESS, arg], capture_output=True, text=True, timeout=20)
                        if proc.returncode != 0:
                            raise RuntimeError(proc.stderr.strip() or "mirror-brightness failed")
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
        latches off. To turn the panel off, use `mirror-brightness off`.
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
        ${pkgs.coreutils}/bin/mkdir -p ${builtins.dirOf levelFile}
        echo ${toString cfg.brightness} > ${levelFile}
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

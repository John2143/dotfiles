# term kiosk

`term` is the wall-mounted Raspberry Pi 4 panel in John's room. It boots straight into a two-tab
touch kiosk: OctoPrint for the Prusa i3 MK3 and Home Assistant for the house.

## Session

`greetd` defaults to a single session that runs:

```
cage -s -- term-kiosk-client
```

`term-kiosk-client` waits (up to `services.term-kiosk.startupTimeout`, default 300 s) for both URLs
to answer, then launches one Chromium window with both URLs as tabs:

- `http://127.0.0.1:5000` — OctoPrint
- `https://home.ts.2143.me/` — Home Assistant

The tab strip stays visible (no `--kiosk`) and is the touch switcher between the two pages. The
Chromium profile lives in `~/.local/share/term-kiosk`, so both logins survive reboots; Home
Assistant's login was created once by hand with the wireless keyboard.

Enable/configure in `nixos/security-configuration.nix`; the module is `nixos/modules/term-kiosk.nix`
(`services.term-kiosk.{enable,user,urls,startupTimeout,browser,userDataDir,extraFlags}`). Hyprland and
the other desktop services are removed from term via `custom.desktop.enable = false` in
`nixos/shared-configuration.nix`.

## OctoPrint

Runs locally on term (the printer is USB-attached), listening on `127.0.0.1:5000` only.
`/dev/ttyACM0` at 115200 baud, autoconnect enabled. Login is automatic from localhost
(`accessControl.autologinLocal = true`, `autologinAs = "john"`); the `john` admin user is created
once on first start with a random password by the `octoprint` service's `preStart` hook.

If the OctoPrint connection stays in **Connecting** after opening the port, check the printer's LCD
— a "thermal not calibrated" state blocks the handshake. Restarting the printer brings OctoPrint to
**Operational**.

## Touchscreen

The official 7-inch DSI panel's touch is read from the firmware buffer by mainline
`raspberrypi-ts` (`nixos/term-rpi-7inch-fwts.dts`). The overlay carries no axis flags; the firmware
coordinates are already native 0..800 / 0..480.

`dtoverlay=vc4-kms-dsi-7inch,disable_touch` drops the vendor I2C touch node, which also drops the
driver that used to deassert the touch controller's reset. `term-touch-reset.service` releases the
attiny GPIO reset line itself (and the timer re-runs it every 30 s). Keep `fwts-overlay.dtbo` in the
firmware partition's `overlays/` in sync with the DTS: compile with
`dtc -@ -I dts -O dtb -o fwts-overlay.dtbo nixos/term-rpi-7inch-fwts.dts` and copy it to
`/run/media/john/FIRMWARE/overlays/` (the partition is not managed by NixOS; back up first).

### Warm-boot DSI quirk

Some warm reboots fail to initialise the display bridge:

```
vc4_dsi fe700000.dsi: transfer interrupt wait timeout
tc358762 fe700000.dsi.0: error initializing bridge (-110)
```

The panel still appears connected, but touch may not work until a cold power cycle. See card #880.

## Remote power cycling

term is plugged into the HA smart plug `switch.plug_range_ex_a` (Third Reality 3RSP02028BZ,
display name `Plug: term` (formerly `Plug: Amaran Light`), area John Bedroom). Home Assistant can
turn it off and on, which cold-power-cycles the Pi and clears the DSI quirk:

```
POST /api/services/switch/turn_off  {"entity_id": "switch.plug_range_ex_a"}
# wait a few seconds
POST /api/services/switch/turn_on   {"entity_id": "switch.plug_range_ex_a"}
```

From `office`, the skill helper prints JSON and mints a short-lived token:

```fish
python3 ~/.omp/agent/skills/home-assistant-engineer/ha-api.py POST /api/services/switch/turn_off '{"entity_id":"switch.plug_range_ex_a"}'
python3 ~/.omp/agent/skills/home-assistant-engineer/ha-api.py POST /api/services/switch/turn_on '{"entity_id":"switch.plug_range_ex_a"}'
```

There is no HA script/automation for the sequence yet; the API calls are the current interface.
Toggling off then on is a hard power cycle (no clean shutdown first).

## Monitoring

`octoprint-metrics.timer` runs `nixos/scripts/octoprint-metrics.py` every 15 s. It writes
`/var/lib/node_exporter/textfile/octoprint.prom`, which pite scrapes with the rest of term's
node_exporter (`home-nodes` job, `term.local:9100`) and remote-writes to Mimir.

| Metric | Meaning |
|---|---|
| `octoprint_up` | the OctoPrint API answered |
| `octoprint_connection_state{state}` | the current state, e.g. `Operational`, `Connecting`, `Offline`, `Printing from SD` |
| `octoprint_printer_connected`, `octoprint_printer_error` | printer operational / in an error state |
| `octoprint_temperature_{actual,target}_celsius{heater}` | heaters, only while the printer is operational |
| `octoprint_job_progress_percent`, `octoprint_job_print_time_seconds`, `octoprint_job_print_time_left_seconds` | only while a job is loaded |

The Grafana dashboard <https://grafana.ts.2143.me/d/octoprint> shows these plus term's CPU
temperature, load, memory, disk and service state. The alert rules live in the argo repo
(`workloads/observability/grafana-dashboards/octoprint-alerts.yaml`):

- `octoprint-down` — the API has not answered for 5 minutes
- `octoprint-connecting-stuck` — `Connecting` for 15 minutes
- `octoprint-metrics-stale` — the textfile is older than 180 s for 5 minutes

A printer that is `Offline` does not alert, on purpose: it is often switched off.

The sampler logs in through the localhost autologin and keeps the session cookie in
`/run/octoprint-metrics`, so OctoPrint logs a login only when it restarts, not on every sample.
OctoPrint's `softwareupdate` plugin and the `gtt_unusable` and `pi_undervoltage` health checks are
disabled in Nix because they can only fail here and filled the log with tracebacks.

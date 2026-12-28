# Hardware Specs: term

**Generated:** 2026-12-27 (replaces the unreachable placeholder)

## System Overview

| Field | Value |
|---|---|
| Hostname | term |
| OS | NixOS 27.05 (Axolotl) `27.05.20261226.08188e7` |
| Kernel | 6.18.71 aarch64 |
| Platform | Raspberry Pi 4 Model B Rev 1.1 (BCM2711, 1 GB) |
| Revision | `00a03111` |

## CPU

| Field | Value |
|---|---|
| Model | ARM Cortex-A72 (4×, BCM2711) |
| Architecture | aarch64 |
| Cores | 4 (1 per core, 1 cluster) |
| Max Frequency | 1.5 GHz |
| Min Frequency | 600 MHz |
| L1d Cache | 128 KiB (4 instances) |
| L1i Cache | 192 KiB (4 instances) |
| L2 Cache | 1 MiB (1 instance) |

## Memory

| Type | Size |
|---|---|
| RAM | 1 GiB (861 MiB usable) |
| Swap | 4.8 GiB: 4 GiB `/swapfile` + 861 MiB `/dev/zram0` (`zramSwap.memoryPercent = 100`, `vm.swappiness = 100`) |

## Storage

| Device | Size | Type | Filesystem | Mount |
|---|---|---|---|---|
| mmcblk0 | 59.5 GiB | SD card (64 GB, `mmc-SC64G_0xb13e4803`) | | |
| mmcblk0p1 | 30 MiB | firmware/boot partition (unmanaged) | vfat | `/run/media/john/FIRMWARE` (when mounted) |
| mmcblk0p2 | 59.4 GiB | root | ext4 | `/` |
| zram0 | 861 MiB | compressed RAM swap | swap | `[SWAP]` |

## GPU and display

- **VideoCore VI** (integrated in BCM2711)
- Official Raspberry Pi 7-inch DSI touchscreen, 800×480 (`card2-DPI-1`, connected)
- Touch: firmware touch buffer, bound by mainline `raspberrypi-ts`; the touch controller's reset line is released by `term-touch-reset.service`/`.timer` (attiny GPIO line 1)
- Firmware-partition overlays (unmanaged by NixOS, in `config.txt`): `vc4-kms-v3d,noaudio`, `vc4-kms-dsi-7inch,disable_touch`, `rpi-7inch-mainline-panel`, `fwts-overlay`

## Network

- WiFi: Broadcom BCM43455 (`wlan0`, `DC:A6:32:0B:A4:B4`, `192.168.5.70/24`, serves the panel)
- Ethernet: `end0` (`DC:A6:32:0B:A4:B3`, down / no carrier)
- Tailscale: `tailscale0` `100.64.0.39/32`
- Bluetooth: onboard UART HCI `hci0` (`DC:A6:32:0B:A4:B5`)

## USB

- `1d6b:0002` / `1d6b:0003` xHCI root hubs
- `2109:3431` USB 2.0 hub
- `2c99:0002` Original Prusa i3 MK3 (Prusa Research), `/dev/ttyACM0` (115200 baud, OctoPrint)
- `36b0:3002` Wireless 2.4G Dongle (keyboard/mouse dongle)

## Temperature Sensors

- `cpu-thermal` — ~62 °C at idle

## Notes

- **Role:** wall-mounted two-tab touch kiosk: OctoPrint (local on `127.0.0.1:5000`, autologin as `john`) and Home Assistant (`https://home.ts.2143.me/`). See `docs/term-kiosk.md`.
- **Power:** powered through the Third Reality 3RSP02028BZ smart plug `switch.plug_range_ex_a` (HA display name `Plug: term`, formerly `Plug: Amaran Light`, area John Bedroom). Toggling it off for ~4 s and back on cold-power-cycles the Pi; verified from Home Assistant on 2026-12-27.
- **Warm-reboot DSI quirk:** some warm boots log `vc4_dsi fe700000.dsi: transfer interrupt wait timeout` and `tc358762 fe700000.dsi.0: error initializing bridge (-110)`; a cold power cycle (via the smart plug) clears it. Tracked in card #880.
- **Touch reset:** the official overlay's `ts@38` node is disabled (`disable_touch`), so its driver does not release the touch controller reset; `term-touch-reset.service` sets the attiny GPIO line and the timer re-asserts it every 30 s.
- **BGR subpixels:** `fonts.fontconfig.subpixel.rgba = "bgr"` is set for this panel.
- **Printer gotcha:** if the Prusa stops in a "thermal not calibrated" state, OctoPrint opens `/dev/ttyACM0` but stays in `Connecting`; restarting the printer completes the handshake and the printer shows `Operational` (Prusa-Firmware 3.14.1).
- NixOS boot: `generic-extlinux-compatible` with `useGenerationDeviceTree = false` so the firmware's merged overlays survive u-boot.

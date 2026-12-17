# Hardware Specs: aman

**Generated:** 2026-05-06T05:58:26Z · **Corrected:** 2026-12-17 (board, CPU, storage, OS; original was collected before the Pi was identified)

## System Overview

| Field | Value |
|---|---|
| Hostname | aman |
| OS | NixOS 27.05 (Axolotl) `27.05.20261209.a349d4b` |
| Kernel | 6.18.67 aarch64 |
| Platform | Raspberry Pi 3 Model B Plus Rev 1.3 (BCM2837, 1 GB) |

## CPU

| Field | Value |
|---|---|
| Model | ARM Cortex-A53 (4×, BCM2837) |
| Architecture | aarch64 |
| Cores | 4 |
| Max Frequency | 1.4 GHz |

## Memory

| Type | Size |
|---|---|
| RAM | 1 GiB (861 MiB usable) |
| Swap | zram only (430 MiB); no swapfile in the SD image, the 4 GiB `/swapfile` returns on first deploy |

## Storage

| Device | Size | Type | Filesystem | Mount |
|---|---|---|---|---|
| mmcblk0 | 29.8 GiB | SD card (32 GB) | | |
| mmcblk0p1 | 30 MB | firmware/boot partition (unmanaged) | vfat | `/boot` |
| mmcblk0p2 | 29.8 GiB | root (grown on first boot) | ext4 | `/` |

## GPU

**VideoCore IV** (integrated in BCM2837)

## Network

- Ethernet: Microchip LAN78xx over USB (`enu1u1u1`, 1 Gbps link once on the mainline DTB)
- WiFi: Broadcom BCM43455 (`wlan0`, down)
- Tailscale (`tailscale0`), Avahi with reflector enabled

## USB

- Single USB 2.0 root hub (the Ethernet controller sits on it)

## Notes

- **Not** a Mullvad host: `mullvad.nix` was dropped in #172. Blank slate, being considered as the LAN DNS reflector (`services.resolved` with DNS-over-TLS is configured per host but not a LAN-wide forwarder).
- Boots the mainline DTB (`broadcom/bcm2837-rpi-3-b-plus.dtb` via `FDTDIR`); the firmware's vendor DTB leaves the USB controller unbound on the mainline kernel, killing Ethernet.
- SD image built from `nix build .#images.aman-sd`; first boot grows the partition by reading sysfs (not lsblk) and the image ships without a swapfile.
- No DMI data (ARM platform).

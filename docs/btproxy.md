# btproxy

Home Assistant reaches Bluetooth through ESPHome-style proxies, not through a host's Bluetooth
stack: the HA pod keeps its own network namespace, with no `hostNetwork` and no `/run/dbus` mount.
Each host runs `services.btproxy` (`nixos/modules/btproxy.nix`), which speaks the ESPHome API on
`6053` and is added to HA as an ordinary ESPHome device. The binary is built locally
(`nixos/packages/btproxy.nix`, v0.10.0, not in nixpkgs) and exposed as `pkgs.btproxy` from
`shared-cli-configuration.nix`, because `closet` imports only that file.

| Host | Radio served | Pinned by | Area |
|---|---|---|---|
| `arch` | onboard Intel AC 3168 — `04:D3:B0:87:47:8A` | `adapterMac` | Office |
| `office` | `hci0` dongle — `C4:3D:1A:F3:0E:7A` | `adapter` | Office |
| `closet` | `hci0` CSR stick — `00:1A:7D:DA:71:13` | `adapter` | Closet |

`adapterMac` exists because btproxy takes an `hciN` index, and the index shifts when a host has
two radios. The module resolves the address with `btmgmt info` in a wrapper at start. The API port
is opened only to cluster sources (`10.42.0.0/16` plus the closet node address), so it is not
reachable from the LAN. There is no encryption key: any host that can reach the port can use the
proxy and its bonded devices, which is why the firewall rule matters.

## Adding a proxy to Home Assistant

`Settings → Devices & services → Add integration → ESPHome`, then the host and port `6053` —
by address, because cluster pods get no multicast, so `_esphomelib._tcp` discovery never fires.
HA creates a `bluetooth` entry per proxy whose `source` is the adapter's MAC address; that is the
scanner HA will use. Renaming or re-pointing a proxy leaves the entry's *title* stale until the
integration is reloaded.

## Decisions

**`arch` serves only the Intel radio.** The ASUS dongle (`E8:9C:25:57:33:DC`) keeps BlueFerry and
the bonded MacBook/iPad (both connected most of the time). It must never be pooled into the proxy:
btproxy pauses scanning for a connect, and on a recovery it can run its `-bluetoothd-restart`
command, which restarts `bluetoothd` and drops those links. Earlier work already hit what a second
active adapter costs — transient `/org/bluez/hciN/dev_*` objects, blueman `KeyError` on every
Connected change, and repeated iOS pairing prompts. If more connection slots are wanted, add a
dedicated dongle, not that one.

**`office`'s proxy is not used (2026-12-07).** Amaran's lamp kept landing on it and every connect
aborted there (`le-connection-abort-by-local`). `arch` reaches the same lamp and connects to it,
so the office entry is to be removed from HA rather than left as a stronger-signal trap. HA picks
the scanner per device by RSSI across every adapter that has seen the address
(`habluetooth/auto_scheduler.py`); there is no per-device pinning, so an adapter left in place can
always take a device back.

**A device must not be held by another controller.** The amaran Halo stopped advertising while the
phone's mesh app held it, and no proxy could see it. Unpair/close the app when HA should have it.

**Capacity.** `-connections` is 3 slots per adapter by default and they add up per adapter; passive
advertisements cost nothing. Only devices that need a GATT connection (lamps, locks) occupy a slot.

## Known gap: `closet` scans badly

`closet` runs `bluetoothd` without `-E` — BlueFerry supplies that flag only where it is enabled,
and `closet` has no BlueFerry. Without `-E` there is no `AdvertisementMonitorManager1`, so btproxy
falls back to active-only discovery (`internal/ble/bluez/watch.go`, `SetActiveOnly(true)`) and logs
`advertisement monitors unavailable … the controller filters duplicate advertisements` followed by
`no advertisements, restarting discovery`. Two ways out, both untested on that host:

- give `closet` the same `bluetoothd` override BlueFerry installs (`nixos/modules/blueferry.nix:112-129`),
  lifted out of the BlueFerry gate; or
- `services.btproxy.backend = "kernel"` with `hardware.bluetooth.enable = false` — nothing on
  `closet` needs `bluetoothd`, and the module's assertion permits it.

## Checking it

```
systemctl is-active btproxy                    # on each host
ss -ltn | grep 6053
journalctl -u btproxy | grep -E "scanning|monitor|connect"
```

A healthy proxy alternates `scanning actively` / `scanning passively` and never logs
`advertisement monitors unavailable`. `bluetoothctl --timeout 30 scan on` on the host is the
cheapest way to confirm a radio hears a given device at all; if the address never appears there,
no proxy arrangement will help. In HA, `Settings → Devices & services → Bluetooth` lists every
adapter, and `Settings → Devices & services → ESPHome` shows the proxies themselves.

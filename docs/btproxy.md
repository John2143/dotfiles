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
| `office` | onboard Intel AX201 — `C4:3D:1A:F3:0E:7A` | `adapter` | Office |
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

**`office`'s proxy is not used (2026-12-07).** Its radio is the onboard Intel AX201
(`8087:0026`), not a dongle, and it hears Amaran's lamp at **-84 … -95 dBm**; every connect there
aborted with `le-connection-abort-by-local` (0 completions over 70 attempts). `arch`'s Intel radio
hears the same lamp at **-63 dBm** and completes the GATT connect, so the office entry is to be
removed from HA rather than left as a scanner that can take the lamp back. This is a range
failure, not a proxy bug: a direct `bluetoothctl connect` on office failed identically. HA picks
the scanner per device by RSSI across every adapter that has seen the address
(`habluetooth/auto_scheduler.py`); there is no per-device pinning, so an adapter left in place can
always take a device back.

**A connected lamp advertises beacons, not the proxy service.** The Halo emits the Mesh Proxy
advertisement (`ADV_IND`, 16-bit service `0x1828`, service data `00` + the 8-byte network ID) only
while it has no proxy client. With a client attached it emits only Secure Network Beacons
(`ADV_NONCONN_IND`, AD type `0x2b`, the same network ID). "Beacons only, no connectable
advertisement" is therefore the *healthy connected* state — do not read it as a fault, and do not
expect a `btmon` capture to show the proxy advertisement while Home Assistant is holding the lamp.
A lamp that is asleep, powered off, or held by the phone's mesh app can go silent or proxy-less;
unpair/close the app when HA should have it.

**A wedged Home Assistant looks like a range error.** After a run of failed connects HA's bluetooth
manager can report `BleakOutOfConnectionSlotsError … no scanner is currently scanning` and stop
attempting altogether — the amaran entry then needs a reload (`Settings → Devices & services →
amaran → ⋮ → Reload`, or a HA restart) or it never retries. `le-connection-abort-by-local` and
`GATT operation error: Interference/range` mean the chosen scanner cannot reach the lamp: check
RSSI and which adapter won the device, not the integration.

*Measured across the cut-over (2026-12-07): at 01:22 HA reported `connection_attempts 1`,
`connections_made 0` for `arch` against `70` / `0` for `office` — the lamp was unreachable then, so
that reading proved nothing. By 06:44 UTC the recorder showed the lamp `unavailable → off → on`,
`arch`'s adapter reported `Connected: yes` for `A4:C1:38:58:01:6F`, and 120 s of `btmon` on `hci1`
held 42 advertisements from the lamp — all `ADV_NONCONN_IND`, the connected-state beacon traffic
described above. Nothing has completed on office's AX201.*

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

## Enabling a radio that was deauthorized takes a reboot

`arch` kept the Intel radio deauthorized for months with a udev rule. Removing that rule only
matters at USB enumeration: `nixos-rebuild switch` does not re-enumerate the bus, so after the
switch that moved the proxy onto it the device still read `authorized=0`, no `hci` existed, and
btproxy looped on `btproxy: no Bluetooth adapter with address 04:D3:B0:87:47:8A`. Either reboot, or
authorize the running device once:

```
echo 1 | sudo tee /sys/bus/usb/devices/<dev>/authorized    # 1-14 on arch
```

The trap is that the loop looks like a broken resolver. It is not — the wrapper exits 1 by design
until the adapter exists, and `Restart=always` retries every 5 s, so the proxy recovers on its own
once the radio registers.

## A `bluetoothd` restart must not soft-block the radio

On 2026-12-27 btproxy restarted `bluetoothd` on `office`, and `hci0` stayed soft-blocked from 05:22
until it was unblocked by hand that evening. blueman-applet's `KillSwitch` plugin did it: for a
moment BlueZ reported no powered adapter, and the plugin answered with a soft block.

So the plugin is off on every host that imports `nixos/home.nix`. The activation
`bluemanDisableKillSwitch` writes `['!KillSwitch']` to the dconf key
`/org/blueman/general/plugin-list` on every switch. That replaces the whole list: other blueman
plugins switched on or off in its window go back to their defaults at the next switch.

If a radio is off for no clear reason:

```
rfkill list bluetooth                              # "Soft blocked: yes" is this failure
dconf read /org/blueman/general/plugin-list        # expect ['!KillSwitch']
sudo rfkill unblock bluetooth
```

After a restart, `blueferry-btmgmt-set-class@0` can fail once with `Busy` because the adapter is
still coming up. `sudo systemctl restart blueferry-btmgmt-set-class@0` clears it.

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

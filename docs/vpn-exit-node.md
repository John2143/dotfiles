# The vpin exit node, and the two watchdogs that guard it

Last updated 2026-12-10.

`vpin` is a Raspberry Pi 3B that is the tailnet's US Mullvad exit node
(`mullvad-us-vpin-deccam`, tags `tag:vpin` + `tag:vpn-endpoint`) and serves a
SOCKS5 proxy on its tailnet address, port 1080. Its Mullvad egress is the
reason the node exists, so most of its failure modes are "the tunnel is down"
and most of its recovery is "get the tunnel back".

Two independent watchdogs guard it. Knowing which one acted tells you where to
look.

## Hardware watchdog (`custom.crash-capture`)

vpin and mirror both run `custom.crashCapture` with `notify = false`
(neither host has the ntfy secret). That brings `panic=10` on the kernel
command line, `kernel.panic`/`panic_on_oops`/`hardlockup_panic` = 10/1/1,
`RuntimeWatchdogUSec=1min` and journald `SyncIntervalSec` forced to 30 s —
crash-capture's own 1 s would grind the SD card.

The BCM2835 timer tops out around 15 s; the kernel re-arms it on systemd's
behalf, so a 60 s runtime watchdog is safe. Check it with:

```fish
cat /sys/class/watchdog/watchdog0/state /sys/class/watchdog/watchdog0/timeout
systemctl show -p RuntimeWatchdogUSec --value
```

Expect `active`, `60`, `1min`. If a host hangs, it now reboots itself after
about a minute instead of sitting dead until someone notices — vpin sat dead
for eleven days after a 2026-11-28 undervoltage hang, which is what this
whole arrangement is for.

## Software watchdog (`mullvad-connectivity-watchdog`)

`nixos/modules/mullvad.nix`. A oneshot, first run 2 minutes after boot, then
every 60 s. Each run pings three resolvers and asks tailscaled whether the
node is online; both healthy means it resets the failure clock and exits.

Otherwise it walks a recovery ladder: reconnect Mullvad, rotate to another
relay, bring up the wired NIC (then Wi-Fi, but only when wired is down *and* a
Wi-Fi profile exists), restart NetworkManager, restart the daemon, restart
tailscaled. Each step re-tests before moving on.

### Quarantine: the node stops offering itself

When the ladder runs out — typically one or two minutes into an outage — the
node is not trusted, so it withdraws:

- `tailscale set --advertise-exit-node=false`
- `mullvad-socks-proxy.service` stopped
- an nft table `watchdog_quarantine` with a forward hook `policy drop`

The point is that a half-broken exit node is worse than no exit node: clients
routed through it would silently lose their traffic. It comes back on its own
within one cycle (≤60 s) of the next fully healthy check, which deletes the
table, re-advertises, and starts the SOCKS proxy.

**If `tailscale exit-node list` has no `vpin` entry**, look here first:

```fish
sudo ls -l /var/lib/mullvad-watchdog/          # quarantined, reboots
journalctl -u mullvad-connectivity-watchdog -b --no-pager -o cat | tail -60
```

The marker's contents are the epoch when quarantine started. Because the
marker lives in `/var/lib`, a reboot during an outage comes back still closed:
`tailscale-exit-node.service` and `mullvad-socks-proxy.service` both refuse to
start while it exists.

To force a check instead of waiting for the timer:

```fish
sudo systemctl start mullvad-connectivity-watchdog
journalctl -u mullvad-connectivity-watchdog -n 30 --no-pager -o cat
```

"Healthy again: lifting quarantine" means it is back. If it is healthy but you
still do not see the node from a peer, restart tailscaled:

```fish
sudo systemctl restart tailscaled
```

### Verify from a peer, never from the node

The control server is headscale, not Tailscale's. Because of headscale
[#3502](https://github.com/juanfont/headscale/issues/3502), a node's own
`Self.ExitNodeOption` can stay stale after a toggle while its peers see the
truth. So `tailscale status --json | jq .Self` on vpin proves nothing:

```fish
tailscale exit-node list | grep mullvad-us-vpin-deccam
```

Run that from any other node (office, pite). Approvals are never dropped —
headscale's policy auto-approves `exitNode` for `tag:vpn-endpoint` — so
re-advertising needs no admin action.

## Reboots are capped at one per 24 hours

A quarantined node stays quarantined; it does not reboot in a loop. After ten
minutes of continuous failure it reboots once, and the epoch is appended to
`/var/lib/mullvad-watchdog/reboots`. Past one entry in the rolling 24 h it logs
`CRITICAL: reboot cap reached` and only keeps trying soft recovery.

The log is pruned on every check. A future-dated entry (a clock jump on a board
with no RTC) has a negative age and counts as recent, so a broken clock can
only make the cap stricter, never looser.

After investigating an unexpected reboot, reset the budget for that host:

```fish
sudo rm -f /var/lib/mullvad-watchdog/reboots
```

## Rollback

Both halves are ordinary NixOS configuration. To go back to the generation
before them:

```fish
ssh vpin.local 'sudo nix-env -p /nix/var/nix/profiles/system --switch-generation 37; and sudo /nix/var/nix/profiles/system/bin/switch-to-configuration boot; and sudo systemctl reboot'
```

A reboot is required, not optional: it drops the `panic=10` kernel parameter
and the nft table (nft tables do not survive a reboot, and vpin has no `nft`
binary on `PATH` to delete one by hand). Afterwards remove
`/var/lib/mullvad-watchdog`, or the next boot stays quarantined under the old
rules.

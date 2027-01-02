# tailmix: several tailnets on one machine

Since 2026-12-26 `macbook`, `office` and `arch` run [tailmix](https://github.com/maisem/tailmix)
instead of Tailscale, because one Tailscale client can only join one tailnet at a time.
Every other host still runs `tailscaled`.

| Profile | Tailnet | Control server |
|---|---|---|
| `home` | `ts.2143.me` | Headscale on the home cluster (`default/headscale`) |
| `plat` | `ts.cloud.2143.me` | Headscale on the platform cluster (`cloud-argo`, `platform/headscale`) |
| `ewan` | `tailnet.internal` | Ewan's Headscale, `https://net.ewan.green` (not ours) |

Modules: `nixos/tailmix.nix` (Linux), `nixos/tailmix-darwin.nix` (Mac), shared options in
`nixos/modules/tailmix-common.nix`.

## What works differently

- **There is no `tailscale` command for these connections.** Name the profile:
  `tailmix status`, `tailmix ts --profile home status`, `tailmix ts --profile plat ping plat-nyc`.
- **On a tailmix machine, use names, not `100.64.x.x`.** These tailnets all number their hosts from
  `100.64.0.1`, so tailmix gives every peer its own local address in `100.127.0.0/16`. Those differ
  per machine. A peer's `100.64.x.x` address does not connect from the three tailmix machines; it
  still works from hosts that run Tailscale.
- **Short names such as `nas` come from `services.tailmix.searchDomains`,** set in `nixos/tailmix.nix`
  and `nixos/tailmix-darwin.nix`. `ts.2143.me` is searched before `ts.cloud.2143.me`. Still write full
  names in configs and URLs. A change made with `tailmix dns search` lasts until `tailmix-profiles`
  next runs.
- **The three machines have new addresses on `home`.** Anything with an old one saved needs changing:

  | Host | Old | New |
  |---|---|---|
  | `arch` | `100.64.0.1` | `100.64.0.42` |
  | `office` | `100.64.0.3` | `100.64.0.41` |
  | `macbook` | `100.64.0.31` | `100.64.0.38` |

- **Names from Headscale `extra_records` are not served by tailmix.** Add each new `home` record that
  points at `192.168.6.6` to `homeExtraHosts` in `tailmix-common.nix` too, or it will not resolve on
  these three machines.
- **`arch` gets its default DNS from the `home` profile only while that profile runs.**
  `defaultDnsProfile` imports the profile's DNS policy with
  `tailmix dns routes set --profile home --accept-all=true`, not an exact `.` binding. An exact
  root binding fails closed (SERVFAIL) while the profile is down; at boot that blocks the
  control-server lookup `net.2143.me` needs, so every profile stays `starting` and arch has no
  working DNS at all. An accept-all import is withdrawn when the profile is unavailable, leaving
  `networking.nameservers` to answer until the tailnet is back.
- **`arch` is no longer a subnet router.** `closet` is the primary for the home subnets, `nas` the
  standby.
- **Pods reach `office.ts.2143.me` at its LAN address, `192.168.5.209`.** litellm and Frigate use it
  for Ollama. Pods on `office` and `arch` cannot connect to its `100.64` address, so `coredns-custom`
  in `nixos/closet-configuration.nix` overrides the name for all pods.

## The `ewan` tailnet

- `ssh jonathan-vm` reaches John's VM at `10.249.52.10`. The SSH entry and the pinned host key are in
  `nixos/modules/ewan-vm.nix`. They match the names `jonathan-vm` and `john2143.vm.tailnet.internal`,
  not the bare IP, which needs `-i` and `john2143@`.
- For podman, use `ssh jonathan-vm podman ps`. The `podman system connection add` command on
  `id.ewan.green` does not work here yet: podman 6.2 cannot read ML-DSA keys, in the key file or in
  `known_hosts`. Podman 6.3 should (due February 2027, not tested). Once it is installed, run this and
  then use `podman -c jonathan`:

      podman system connection add jonathan ssh://john2143@jonathan-vm/run/compute/podman.sock

  Podman ignores the system-wide host-key pin and accepts unknown hosts. If `ssh-keygen -F 10.249.52.10`
  prints nothing, copy the pin across first:

      grep '^10.249.52.10 ' /etc/ssh/ssh_known_hosts >> ~/.ssh/known_hosts
- The VM is not on the tailnet itself. The node `jonathan` advertises a route to it, which
  `routeAcceptAllProfiles` accepts.
- Each machine signs in once, with a passkey, and needs its own authorised key at
  `~/.ssh/id_mldsa44-ed25519_ewan`:

      sudo tailmix ts -p ewan login --login-server=https://net.ewan.green

- If SSH refuses the host key, ask Ewan whether the VM was rebuilt before changing anything. If it was,
  update the key in `ewan-vm.nix` and run `ssh-keygen -R 10.249.52.10`.
- If `tailmix ts -p ewan ping jonathan` answers but every connection times out, check that Ewan's Headscale
  is 0.29.8 or newer. Older versions make Tailscale 1.106 clients send older peers a handshake they
  cannot read.

## If `tailmix status` says the socket is missing on the Mac

`dial unix /var/run/tailmix/tailmixd.sock: connect: no such file or directory` means the
LaunchDaemon is down. Check the job, not the config:

    sudo launchctl print system/io.github.maisem.tailmixd

`/nix` is an encrypted volume that `org.nixos.darwin-store` mounts after boot. A launchd
job that execs a `/nix/store` binary before that fails with `EX_CONFIG` (78), and
`KeepAlive` does not retry a spawn failure. `tailmix-darwin.nix` therefore declares the
daemon with nix-darwin's `command` (not raw `ProgramArguments`), which wraps it in
`/bin/wait4path /nix/store` like the other nix-darwin jobs. Keep that wrapper: a raw
path in `ProgramArguments` brings the boot race back.

If the job is stuck in `spawn failed`, start it and then the profiles job by hand (the
profiles job only runs at boot, on a plist change, or when kickstarted; it applies the
profiles, search domains and DNS search order):

    sudo launchctl kickstart -k system/io.github.maisem.tailmixd
    sudo launchctl kickstart system/io.github.maisem.tailmix-profiles

## Going back to Tailscale

The old Tailscale entries of the three machines were deleted from Headscale on 2026-12-27, so going
back needs a new login on each one. Take `./nixos/tailmix.nix` (or `tailmix-darwin.nix`) out of the
host in `flake.nix`, enable Tailscale again, rebuild, and log in.

Never run both on one machine. On `office`, a `tailscaled` that came back during the switch kept
`tailmixd` from starting. Do not install Tailscale.app on the Mac beside tailmix.

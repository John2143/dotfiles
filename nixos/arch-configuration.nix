# Edit this configuration file to define what should be installed on
# your system. Help is available in the configuration.nix(5) man page, on
# https://search.nixos.org/options and in the NixOS manual (`nixos-help`).
{
  config,
  pkgs,
  pkgs-stable,
  inputs,
  lib,
  sshKeys,
  ...
}: {
  imports = [
    ./arch-hardware-configuration.nix
    # Direct link to the MacBook's USB Ethernet adapter, same 10.66.0.1 as office
    # so the Mac's `thunderbolt` entry works in either machine.
    ./modules/macbook-link.nix
    ./modules/user-john.nix
    ./modules/vllm.nix
    # ./modules/frigate.nix  # migrated to k8s on big (2026-08-01); file kept for rollback
    ./modules/teamspeak.nix
    ./modules/nut-ups.nix
    ./modules/blueferry.nix
    ./modules/btproxy.nix
    ./modules/cpu-priority.nix
    ./modules/vban-send.nix

    # inputs.home-manager.nixosModules.default
    ./modules/home-openbao-seal.nix
  ];
  home-manager.users."john" = import ./home.nix;

  # Login keys for the admin account. shared-cli-configuration.nix enables sshd
  # but no module declared keys for it, so access depended on a hand-edited
  # ~/.ssh/authorized_keys: adding a client key to `my-keys` and rebuilding
  # changed nothing. Doing it here makes flake.nix the single source of truth.
  # sshd still accepts ~/.ssh/authorized_keys too, so nothing is revoked.
  users.users."john".openssh.authorizedKeys.keys = sshKeys;

  # Leave `trusted-users` alone. A trusted user is root-equivalent to the nix
  # daemon — it may override sandboxing, substituters and keys for every user —
  # so it is not worth granting just to silence "ignoring the client-specified
  # setting 'netrc-file' / 'trusted-public-keys': you are not a trusted user".
  # The cache is configured system-wide instead: modules/attic.nix (imported by
  # flake.nix for this host) sets substituters, trusted-public-keys and
  # netrc-file, and the daemon applies those regardless of what the client asks
  # for. Keep ~/.config/nix/nix.conf free of restricted keys — a client copy is
  # ignored with the warning above, and would shadow the system key if john ever
  # did become trusted. John's stale copy was removed 2026-11-24 (it carried the
  # old 2143nix key, and nothing in this repo referenced its netrc).
  # (The commented value below is john's SSH public key, not a nix signing key —
  # nix wants `name:base64` there, so it would be inert.)
  #nix.settings.trusted-users = [ "@wheel" ];
  #nix.settings.trusted-public-keys = [
  #"ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIFVckq0oXyXkxiLo39typ6PR039XrLwze/Cb0PZaTzmi john@office"
  #];

  #services.getty.autologinUser = "john";

  # Use the systemd-boot EFI boot loader.
  boot.loader = {
    efi.canTouchEfiVariables = true;
    systemd-boot.enable = true;
  };
  boot.supportedFilesystems = ["ntfs"];
  # Desktop swap is a safety valve, not a cache: the anonymous working set is
  # ~24.5 GiB resident + ~19.8 GiB swapped on 32 GiB RAM, so a low swappiness
  # would OOM-kill instead of paging (fleet default is 10, see swap-tuning.nix).
  boot.kernel.sysctl."vm.swappiness" = "61";
  boot.binfmt.emulatedSystems = ["aarch64-linux"];
  boot.kernelModules = [
    "target_core_mod"
    "iscsi_target_mod"
  ];

  # The Realtek RTL8761BU in the ASUS USB-BT500 (0b05:190e) aborts its firmware
  # with "RTL: hw err, trigger devcoredump (51)" when USB autosuspend parks it,
  # and that crash drops every Bluetooth link at once (2026-11-19 21:23, after
  # ~91 min up, taking the Mac, iPad and iPhone with it). This kernel build sets
  # btusb.enable_autosuspend=Y, so turn it off for the driver and pin the
  # dongle's power control: the parameter covers the driver, the rule covers the
  # device node across re-plugs.
  boot.kernelParams = ["btusb.enable_autosuspend=0"];

  # The same dongle has a second fault: its isochronous interface exposes alt
  # 0-5 and no alt 6, so btusb_work() falls past alt 6 straight to alt 1 (9
  # byte packets), and wideband speech comes back as "corrupted SCO packet".
  # The patch prefers the largest altsetting the adapter actually has (alt 5,
  # 49 bytes). It is an RFC from linux-bluetooth, not upstream as of 6.18.64,
  # so drop it once a real fix lands. Costs a kernel rebuild plus every
  # out-of-tree module (nvidia legacy_580, arch-hardware-configuration.nix).
  boot.kernelPatches = [
    #{
      #name = "btusb-rtl8761b-alt-5-4";
      #patch = ./patches/btusb-rtl8761b-alt-5-4.patch;
    #}
  ];

  services.udev.extraRules = ''
    # The Realtek dongle (0b05:190e) keeps the paired devices: the MacBook, the
    # iPhone and the iPad are bonded to its controller, and BlueFerry pins it.
    # It stays powered and autosuspend-off (see boot.kernelParams above).
    #
    # The onboard Intel radio (8087:0aa7) is left authorized rather than
    # deauthorized as it used to be: it is no longer idle, it is btproxy's
    # adapter, pinned by address in services.btproxy below.
    ACTION=="add|change", SUBSYSTEM=="usb", ATTR{idVendor}=="0b05", ATTR{idProduct}=="190e", TEST=="power/control", ATTR{power/control}="on"

    # The ASM1074 hub behind the motherboard's internal USB 3 headers has two
    # faulty USB 3 ports. The kernel retried them every 4 s with the hub locked
    # ("Cannot enable. Maybe the USB cable is bad?"), so anything that reads
    # every USB device stalled: `probe-rs list` took 112 s instead of 0.2 s
    # (2026-12-24). This turns off only their USB 3 side; the same sockets keep
    # working at USB 2 speed through hub 1-3. Remove it once the header cables
    # are reseated or replaced. "bind" is a new hub, "add" the replay at boot.
    ACTION=="add|bind", SUBSYSTEM=="usb", KERNEL=="2-7:1.0", ATTRS{idVendor}=="174c", ATTRS{idProduct}=="3074", TEST=="2-7-port1/disable", ATTR{2-7-port1/disable}="1", ATTR{2-7-port2/disable}="1"
  '';

  # Panic dumps in reserved RAM: efivarfs is 192K with ~136K free here, too
  # small for a 112-180K dump.
  custom.crashCapture.enable = true;
  custom.crashCapture.ramoops.enable = true;

  services.seatd.enable = true;

  services.resolved = {
    enable = true;
    settings = {
      Resolve = {
        DNSOverTLS = "true";
        DNSSEC = "true";
        # No global "~." domain: tailmix claims "~." on tailscale0, and resolved
        # queries every scope with an equal match and keeps the first answer, so
        # tailnet names raced public DNS and lost. The servers in
        # networking.nameservers still answer whenever tailmix is down.
        FallbackDNS = [
          "1.1.1.1"
          "1.0.0.1"
        ];
      };
    };
  };

  networking.hostName = "arch";

  # Any spare port, so the cable works wherever it is plugged in (eno1 is the
  # one the MacBook's adapter actually reaches).
  services.macbookLink.interfaces = ["eno1" "enp7s0" "enp2s0f1"];
  networking.networkmanager.enable = true; # Easiest to use and most distros use this by default.
  # The k3s API VIP (192.168.5.10) is announced by MetalLB over BGP only, so a
  # direct on-link ARP for it goes unanswered (arch saw `192.168.5.10 dev
  # enp2s0f0 FAILED`), and a fresh install has no kube-proxy rules to reach it,
  # so the join hangs. Send it via the router, which has the BGP route.
  # `onlink`: NM can fire `up` before the DHCP subnet route exists, and without
  # it `ip` rejects the gateway ("Nexthop has invalid gateway"; first boot of
  # the reinstall, 2026-11-29).
  networking.networkmanager.dispatcherScripts = [
    {
      type = "basic";
      source = pkgs.writeText "k3s-vip-route" ''
        [ "$1" = "enp2s0f0" ] && [ "$2" = "up" ] || exit 0
        ${pkgs.iproute2}/bin/ip route replace 192.168.5.10/32 via 192.168.5.1 dev enp2s0f0 onlink
      '';
    }
  ];

  # No tailnet subnet route from this desktop. k3s-server.nix advertises the LAN
  # and MetalLB subnets from k3s servers that run Tailscale, and headscale makes
  # the online, approved router with the lowest node ID the primary on each
  # restart. arch runs tailmix, not tailscaled, so it is not a router; closet is
  # the primary, nas the standby.

  # mDNS on the stable links only. Left to itself avahi joins every interface,
  # including each k3s pod's ephemeral veth pair; the pod churn makes it
  # re-probe the host name, and five conflicts on 2026-11-19 left it calling
  # itself arch-6.local. enp2s0f0 is the LAN, eno1 the direct MacBook link.
  services.avahi.settings.server.allow-interfaces = ["enp2s0f0" "eno1"];

  networking.nameservers = [
    "1.1.1.1"
    "192.168.1.12"
  ];

  virtualisation.podman = {
    enable = true;
    dockerCompat = true;
  };

  # Set your time zone.
  time.timeZone = "America/New_York";
  i18n.defaultLocale = "en_US.UTF-8";
  console = {
    font = "Lat2-Terminus16";
    keyMap = "us";
  };

  # Second keyboard (winkeyless ps2avrGB) remapped to F13-F24.
  # F23 and F24 are the last standard Linux function keycodes (KEY_F23, KEY_F24).
  # Any additional keys beyond F24 should use XF86Launch* (Launch8, Launch9, etc.)
  # to continue the pattern from the existing XF86Launch5/6/7 mappings.
  # Hyprland binds in hyprland.conf map these to actual commands.

  environment.systemPackages = [
    #inputs.hyprcap.packages.x86_64-linux.default
    pkgs.voxtype
    #inputs.self.packages.x86_64-linux.waytop
    # Discord Rich Presence for Proton games (Timestone/UMVC3). Steam launch
    # option: /run/current-system/sw/bin/rpc-bridge-steam %command%
    (pkgs.callPackage ./packages/rpc-bridge.nix {})
  ];

  # openrgb flakes occasionally — keep the unit out of "failed" state so it
  # doesn't trip exit-code-4 in switch-to-configuration's post-activation scan.
  systemd.services.openrgb.enable = lib.mkForce false;

  custom.k3sStorageAfter = ["mnt-longhorn.mount"];

  # k3s server — joins through the API VIP; identity and cluster networking
  # come from modules/k3s-net.nix.
  custom.k3sNet = {
    ipv4 = "192.168.5.76";
    # The node IPv6 is this NIC MAC's EUI-64 form under the router's fd00:1::/64,
    # i.e. fd00:1::9ab7:85ff:fe23:4890. Derived, so it cannot rotate the way the
    # old stable-privacy address did — flannel's VTEP must not move.
    ipv6Mac = "98:b7:85:23:48:90";
    # Reserve 12 CPU + 16 GiB RAM for the system (Hyprland desktop, 32 GiB total per lshw). k8s gets 4 CPU, ~15.3 GiB.
    systemReserved = "cpu=12,memory=16Gi";
    # k3s re-applies --node-label on every start, so only labels arch should
    # always carry belong here. The first two were set by hand on the old Node;
    # create-default-disk makes Longhorn (with create-default-disk-labeled-nodes=true)
    # create the /mnt/longhorn disk. To keep a re-registered arch off the MetalLB
    # edge until the node-named lists in argo are updated (docs/node-maintenance.md
    # "Add a node" step 3), label it exclude-from-external-load-balancers by hand.
    nodeLabels = ["workload-type=general" "node.longhorn.io/create-default-disk=true"];
  };
  custom.backup.enable = true;

  # Building screen-control directly instead of nix run (which was slow and
  # didn't reliably pass the systemd `path` environment through to the binary).
  nixpkgs.overlays = [
    (final: prev: {
      screen-control = inputs.screen-control.defaultPackage.${prev.stdenv.hostPlatform.system};
    })
  ];

  # iPhone messages/contacts/notifications over Bluetooth (MAP/PBAP/ANCS).
  services.blueferry.enable = true;

  # shared-configuration.nix powers off the Intel radio by address
  # (btmgmt-off, 04:D3:B0:87:47:8A) to keep blueman and iOS away from an unused
  # second adapter. That adapter is btproxy's now, so drop the oneshot and both
  # things that start it: bluetooth.service's wants= and its own wantedBy.
  systemd.services.bluetooth-hci1-off.enable = lib.mkForce false;
  systemd.services.bluetooth-hci1-off.wantedBy = lib.mkForce [];
  systemd.services.bluetooth.wants = lib.mkForce [];

  # Bluetooth proxy for the HA pod. BlueFerry keeps bluetoothd, so the backend
  # auto-selects BlueZ and shares the adapter instead of taking it exclusively.
  services.btproxy = {
    enable = true;
    # The onboard Intel radio (the AC 3168's Bluetooth). Pinned by address:
    # the dongle keeps the paired devices, and the index this radio gets
    # depends on which USB bus probes first.
    adapterMac = "04:D3:B0:87:47:8A";
    area = "Office";
    # The HA pod lives in another netns; its traffic can arrive masqueraded as
    # the closet node address.
    allowedSources = [
      "10.42.0.0/16"
      "192.168.5.36"
    ];
  };

  # PipeWire "Public (VBAN)" output sink. Selecting it in the sound dialog
  # streams audio to Music Assistant on closet (UDP 6980). The matching MA
  # VBAN Receiver expects sender 192.168.5.76, stream name "arch".
  services.vbanSend = {
    enable = true;
    destinationPort = 6980;
    streamName = "arch";
  };

  # Google Drive at ~/gdrive (see nixos/modules/rclone-gdrive.nix).
  services.rclone-gdrive.enable = true;

  systemd.services.screen-control = {
    description = "REST screen control server";
    after = ["network.target"];
    wantedBy = ["multi-user.target"];
    serviceConfig = {
      ExecStart = "${pkgs.screen-control}/bin/screen-control";
      Restart = "always";
      RestartSec = 5;
      User = "john";
      Group = "users";
    };
    path = [pkgs.hyprland];
  };

  networking.firewall.allowedTCPPorts = [
    50051 # screen-control REST API (arch-configuration.nix:290, screen-control/src/main.rs:129)
    10250 # kubelet (k3s agent)
    18080 # monero p2p (monerod)
    5580 # matter-server (hostNetwork pod)
    179 # BGP (MetalLB speaker)
  ];
  networking.firewall.allowedUDPPorts = [
    5540 # matter-server (hostNetwork pod)
    8472 # flannel VXLAN (k3s)
  ];
  networking.firewall.allowedTCPPortRanges = [
    {
      from = 30000;
      to = 32767;
    } # Kubernetes NodePort range
  ];

  # NAS CIFS mounts live in ./modules/nas-mounts.nix (shared across workstations).

  # ollama disabled: CUDA build broken upstream (GCC ICE in ggml-cuda),
  # and arch GPU has <8GB VRAM — only gemma4 fits, never used in practice.
  # services.ollama = {
  #   package = pkgs.ollama-cuda;
  #   # Disk-constrained host: only gemma4 is auto-pulled. Don't run ollama-sync
  #   # here — it would mirror every model from the NAS and fill the SSD.
  #   modelNames = ["gemma4"];
  # };
  # vLLM disabled: GPU VRAM too small for the models we'd want to serve here.

  # Firewall enabled via shared-cli-configuration.nix.

  # Copy the NixOS configuration file and link it from the resulting system
  # (/run/current-system/configuration.nix). This is useful in case you
  # accidentally delete configuration.nix.
  # ── NUT UPS monitoring ────────────────────────────────────────────
  # Desktop k3s node — notify-send, wall, k3s drain, then poweroff.
  # See modules/nut-ups.nix for the shared config.
  custom.nut-ups = {
    enable = false; # TODO: true once Goldenmate UPS arrives
    k3sDrain = true;
    desktopNotifications = true;
  };

  # ── Valve base station power management ───────────────────────────
  # No UPS on this host: after a power cut the PC and the stations reboot
  # together and the stations come up ON (firmware default). The boot timer
  # returns them to standby; the periodic leg covers units plugged in later.
  custom.basestation = {
    enable = true;
    standbyInterval = "30min";
  };
  # system.copySystemConfiguration = true;

  # This option defines the first version of NixOS you have installed on this particular machine,
  # and is used to maintain compatibility with application data (e.g. databases) created on older NixOS versions.
  #
  # Most users should NEVER change this value after the initial install, for any reason,
  # even if you've upgraded your system to a new NixOS release.
  #
  # This value does NOT affect the Nixpkgs version your packages and OS are pulled from,
  # so changing it will NOT upgrade your system.
  #
  # This value being lower than the current NixOS release does NOT mean your system is
  # out of date, out of support, or vulnerable.
  #
  # Do NOT change this value unless you have manually inspected all the changes it would make to your configuration,
  # and migrated your data accordingly.
  #
  # For more information, see `man configuration.nix` or https://nixos.org/manual/nixos/stable/options#opt-system.stateVersion .
  system.stateVersion = "24.11";
}

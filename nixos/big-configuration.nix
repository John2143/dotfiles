# Big Machine — Proxmox VM (32 cores, 128 GB RAM, virtio, SeaBIOS)
#
# === INSTALL FROM LIVE CD ===
#   sudo nix --experimental-features "nix-command flakes" run github:nix-community/disko -- --mode disko ./nixos/modules/disko_big.nix
#   sudo mount /dev/disk/by-label/NIXROOT /mnt
#   sudo nixos-install --flake .#big
#
# === POST-INSTALL (age key + secrets) ===
#   1. On big:  ssh-keygen -f ~/.ssh/age -N "" -C "john@big" && cat ~/.ssh/age.pub
#   2. On office: paste into secrets/agenix-rules.nix as big = "...", add big to:
#      - k3s-local-token, attic-admin-token, build-cluster-key publicKeys
#      - agenix -r -i ~/.ssh/age && git commit -am "add big" && git push
#   3. On big:  git pull && uncomment big-post-install.nix in flake.nix
#      sudo nixos-rebuild switch --flake .#big
#
# === GOTCHAS ===
#   - Do NOT set boot.loader.grub.device; disko already provides boot.loader.grub.devices.
#     Setting both causes "duplicate devices in mirroredBoots" assertion failure.
#   - k3s 1.35+ rejects custom labels in the kubernetes.io namespace. Use node-role. prefix.
#   - Secrets must be re-encrypted with the new host's age key before post-install rebuild.

{
  config,
  lib,
  pkgs,
  pkgs-stable,
  inputs,
  compName,
  sshKeys,
  modulesPath,
  ...
}: {
  imports = [
    (modulesPath + "/profiles/qemu-guest.nix") # Proxmox VM virtio drivers
    ./big-hardware-configuration.nix
    ./modules/user-john.nix
    ./modules/home-openbao-seal.nix
  ];
  home-manager.users."john" = import ./home-cli.nix;

  boot.loader.grub.enable = true;

  # 192 GB RAM — no zram or swap needed
  # zswap would add CPU overhead for no benefit

  virtualisation.podman = {
    enable = true;
    dockerCompat = true;
  };

  # ── Volatile/growing data off the 100G root disk ───────────────────────
  # /tmp is RAM-backed (tmpfs): ephemeral by design, so it can never fill
  # the root disk, and it's faster than any disk. The 2T scsi1 disk is 100%
  # longhorn's (see modules/disko_big.nix), so it's left alone here.
  boot.tmp.useTmpfs = true;
  boot.tmp.tmpfsSize = "16G";

  # ── Kernel crash capture ───────────────────────────────────────────────
  # A panic on this VM reboots within 10 s (kernel.panic in platform/base.nix)
  # and leaves nothing behind: SeaBIOS has no EFI pstore, and serial0 is a
  # socket nobody reads. ramoops keeps the oops in reserved RAM, which survives
  # the warm reset, and pstore-archive copies it to /var/lib/crash-archive.
  # memAddress replaces the module default (0x10000000 = 256 MiB). This guest's
  # /proc/iomem reads "System RAM" 0x100000-0x7ffd2fff and 0x100000000-0x147fffffff;
  # the default sits in low RAM where SeaBIOS places the kernel and initrd, so the
  # last 4 MiB of high RAM is used instead: 0x147fc00000 + 0x400000 == 0x148000000,
  # i.e. the region ends exactly on the last usable byte, 4 MiB aligned.
  custom.crashCapture.enable = true;
  custom.crashCapture.ramoops.enable = true;
  custom.crashCapture.ramoops.memAddress = "0x147fc00000";
  # big is not an ntfy-topic-url recipient and secrets/agenix-rules.nix
  # forbids granting it, so the record is discovered from the archive file and
  # the pstore-archive journal line instead of a push.
  custom.crashCapture.notify = false;

  # serial0 is wired to a unix socket by Proxmox; without a console= argument
  # the kernel never writes to it. tty0 keeps the VGA console, ttyS0 carries
  # panic output to the reader installed on bigp.
  boot.kernelParams = ["console=tty0" "console=ttyS0,115200n8"];

  # Weekly TRIM. Only reclaims space on the Proxmox thin pool if the VM's
  # disks have `discard=on` (otherwise QEMU silently drops guest discards).
  services.fstrim.enable = true;

  # ── Growing /var dirs relocated onto the 2T longhorn zvol ───────────────
  # Bind-mounts the persistent/growing /var dirs onto the 2T scsi1 disk
  # (mounted at /var/lib/longhorn by disko_big.nix). Longhorn only manages
  # its own subdirs (replicas/, engine-binaries/), so a .system/ subtree is
  # safe and keeps free-space accounting accurate (same filesystem).
  # `nofail` + `depends` keep boot safe: nothing mounts before the zvol is
  # up, and a missing disk can never brick boot. Source dirs are created by
  # the tmpfiles rule below and persist on the zvol's ext4.
  #
  # NOTE: on the first `nixos-rebuild switch`, migrate existing data first
  # (with the relevant service stopped), e.g.:
  #   rsync -a /var/lib/rancher/     /var/lib/longhorn/.system/rancher/     # k3s
  #   rsync -a /var/lib/containers/  /var/lib/longhorn/.system/containers/  # podman
  # The originals stay on the root disk until you delete them.
  fileSystems."/var/log" = {
    device = "/var/lib/longhorn/.system/log";
    fsType = "none";
    options = [ "bind" "nofail" ];
    depends = [ "/var/lib/longhorn" ];
  };
  fileSystems."/var/cache" = {
    device = "/var/lib/longhorn/.system/cache";
    fsType = "none";
    options = [ "bind" "nofail" ];
    depends = [ "/var/lib/longhorn" ];
  };
  fileSystems."/var/tmp" = {
    device = "/var/lib/longhorn/.system/tmp";
    fsType = "none";
    options = [ "bind" "nofail" ];
    depends = [ "/var/lib/longhorn" ];
  };
  fileSystems."/var/lib/containers" = {
    device = "/var/lib/longhorn/.system/containers";
    fsType = "none";
    options = [ "bind" "nofail" ];
    depends = [ "/var/lib/longhorn" ];
  };
  fileSystems."/var/lib/rancher" = {
    device = "/var/lib/longhorn/.system/rancher";
    fsType = "none";
    options = [ "bind" "nofail" ];
    depends = [ "/var/lib/longhorn" ];
  };
  systemd.tmpfiles.rules = [
    "d /var/lib/longhorn/.system/log 0755 root root -"
    "d /var/lib/longhorn/.system/cache 0755 root root -"
    "d /var/lib/longhorn/.system/tmp 1777 root root -"
    "d /var/lib/longhorn/.system/containers 0711 root root -"
    "d /var/lib/longhorn/.system/rancher 0755 root root -"
  ];

  networking.hostName = compName;
  networking.networkmanager.enable = true;

  time.timeZone = "America/New_York";
  i18n.defaultLocale = "en_US.UTF-8";
  console = {
    font = "Lat2-Terminus16";
    keyMap = "us";
  };

  environment.systemPackages = with pkgs; [
    git
    fish
    curl
    htop
    iotop
    lm_sensors
    pciutils
  ];

  programs.gnupg.agent = {
    enable = true;
    enableSSHSupport = true;
  };

  programs.fish.enable = true;

  # ================
  # === Services ===
  # ================

  services.openssh.enable = true;
  users.users."john".openssh.authorizedKeys.keys = sshKeys;
  # Proxmox guest agent — enables qm guest exec / graceful shutdown from hypervisor
  services.qemuGuest.enable = true;

  security.rtkit.enable = true;

  # === k3s node identity (flags live in modules/k3s-net.nix) ===
  custom.k3sNet = {
    autoNodeIp = true;
    # host-role=system marks NixOS-managed always-on hosts eligible for
    # hostNetwork pods with LAN ports (see argo docs/music-assistant.md).
    nodeLabels = ["workload-type=general" "node.longhorn.io/create-default-disk=true" "host-role=system"];
  };

  # Kubelet defaults to maxPods=110. big carries most of the cluster's pods
  # and was sitting at the cap. Its pod CIDR is 10.42.4.0/24 (~253 usable
  # addresses), so 250 is the practical ceiling without widening the node
  # CIDR; going higher needs a larger node-cidr-mask-size-ipv4 and a node
  # re-registration, not just a kubelet bump.
  services.k3s.extraKubeletConfig = {
    maxPods = 250;
  };

  # Firewall — k3s ports
  networking.firewall.allowedTCPPorts = [
    10250 # kubelet
    # Music Assistant hostNetwork (remove when MA moves to a dedicated Pi;
    # see argo docs/music-assistant.md).
    8095 # music-assistant web/API
    8097 # music-assistant streamserver
    8927 # music-assistant Sendspin server
    51593 # music-assistant Spotify Connect pairing
  ];
  networking.firewall.allowedUDPPorts = [
    5540 # matter-server (hostNetwork pod)
    # Music Assistant VBAN Receiver (remove when MA moves to a dedicated Pi;
    # see argo docs/music-assistant.md).
    6980 # music-assistant VBAN public aux (arch)
    6981 # music-assistant VBAN public aux (office)
    8472 # flannel VXLAN
  ];
  networking.firewall.allowedTCPPortRanges = [
    { from = 30000; to = 32767; } # NodePort range
  ];

  # matter-server API (5580, hostNetwork pod) is LAN-invisible: allow only cluster
  # sources (pod CIDRs + node IPs as masquerade sources + closet ULA for v6).
  # This host uses the iptables firewall backend: extraCommands runs just before
  # the final reject rule, so -A nixos-fw ... -j nixos-fw-accept lands before the
  # drop (extraInputRules is nftables-backend-only and would be silently ignored).
  networking.firewall.extraCommands = ''
    iptables -A nixos-fw -p tcp -m tcp --dport 5580 -s 10.42.0.0/16 -j nixos-fw-accept
    iptables -A nixos-fw -p tcp -m tcp --dport 5580 -s 192.168.5.9 -j nixos-fw-accept
    iptables -A nixos-fw -p tcp -m tcp --dport 5580 -s 192.168.5.36 -j nixos-fw-accept
    iptables -A nixos-fw -p tcp -m tcp --dport 5580 -s 192.168.5.68 -j nixos-fw-accept
    iptables -A nixos-fw -p tcp -m tcp --dport 5580 -s 192.168.5.76 -j nixos-fw-accept
    iptables -A nixos-fw -p tcp -m tcp --dport 5580 -s 192.168.5.175 -j nixos-fw-accept
    iptables -A nixos-fw -p tcp -m tcp --dport 5580 -s 192.168.5.209 -j nixos-fw-accept
    ip6tables -A nixos-fw -p tcp -m tcp --dport 5580 -s fd42:42:42::/48 -j nixos-fw-accept
    ip6tables -A nixos-fw -p tcp -m tcp --dport 5580 -s fd00:1::36 -j nixos-fw-accept
  '';

  system.stateVersion = "26.05";
}

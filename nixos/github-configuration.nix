# GitHub runner VM — Proxmox VM 101 (2×20 vCPU, 40 GB RAM, SeaBIOS, virtio)
#
# === INSTALL FROM LIVE CD ===
#   On bigp: qm create 101 --name github-nixos --machine q35 --cpu host \
#     --sockets 1 --cores 2 --memory 4096 --net0 virtio,firewall=1,bridge=vmbr0 \
#     --scsihw virtio-scsi-single --scsi0 local-lvm:25,iothread=1 \
#     --ide2 local:iso/nixos-minimal-26.05.5845.b3fe9581c906-x86_64-linux.iso,media=cdrom \
#     --serial0 socket --agent 1 --ostype l26 --boot order=ide2\;scsi0
#   On installer: clone https://github.com/John2143/dotfiles.git, then
#     sudo nix --experimental-features "nix-command flakes" \
#       run github:nix-community/disko -- --mode disko ./nixos/modules/disko_github.nix
#   Pre-seed the agenix identity so first-boot activation can decrypt secrets:
#     sudo mkdir -p /mnt/home/john/.ssh
#     sudo ssh-keygen -f /mnt/home/john/.ssh/age -N "" -C "john@github"
#   Re-encrypt secrets on office (secrets/agenix-rules.nix + agenix -r), then:
#     sudo nixos-install --no-root-passwd --flake /tmp/dotfiles#github
#
# === GOTCHAS ===
#   - SeaBIOS + GRUB, like big — disko's EF02 partition provides grub.devices.
#     Do NOT set boot.loader.grub.device (duplicate-device assertion).
#   - Podman dockerCompat asserts it conflicts with virtualisation.docker.
#   - The podman socket group is hard-coded to "podman"; the runner user must be in it.
{
  config,
  lib,
  pkgs,
  sshKeys,
  modulesPath,
  ...
}: let
  # Shared options for both runners — keep the org and personal instances in lockstep.
  runnerCommon = {
    user = "github-runner";
    group = "github-runner";
    extraPackages = [
      pkgs.podman
      # GitHub-hosted parity: plain `run:` steps call these bare. bash/coreutils/git/
      # tar/gzip are already on the module's default PATH — do not duplicate them.
      pkgs.curl
      pkgs.wget
      # the module's dockerCompat wrapper is an internal runCommand; reproduce it on the
      # service PATH so workflows can call `docker`. Route through the rootful podman
      # service socket (--remote) — client-side rootless podman needs subuid/newuidmap/
      # fuse-overlayfs plumbing; the socket server runs as root and avoids all of it.
      (pkgs.writeShellScriptBin "docker" "exec ${pkgs.podman}/bin/podman --remote --url unix:///run/podman/podman.sock \"$@\"")
      pkgs.gawk
      pkgs.kubectl
      # util-linux — `setsid`, `unshare`, `script`, `mount`. The oh-my-pi suites
      # use them directly: packages/utils/test/ptree-timeout.test.ts launches its
      # worker with `setsid`, and its mount-namespace tests probe with `unshare`.
      # Hosted GitHub runners ship util-linux, so tests assume it is callable.
      pkgs.util-linux
      # skopeo — nix-built container tarballs are pushed with `skopeo copy docker-archive://…`
      # (brickBreaker-reimagined, bevy2025, openfrontpro, openfrontAPIDiscordBots, rots-authserver);
      # the workflows' `sudo apt-get install skopeo` steps can't run here (no sudo).
      pkgs.skopeo
      # cachix — cachix-action v10's `nix-env -iA cachix` installs to
      # ~/.nix-profile/bin which is NOT on the service PATH, so the action's
      # bare `cachix use/push` calls fail with "Unable to locate executable".
      # Pre-installing it on PATH makes the action's install step a harmless no-op.
      pkgs.cachix
      # attic — the `Push to Attic` CI steps and nix's post-build-hook (see
      # modules/attic.nix). The runner user has home /var/empty, so the steps set
      # XDG_CONFIG_HOME=/etc, where that module writes the shared client config.
      pkgs.attic-client
      # jq + openssh: fleet-patch.yml calls `jq` and scripts/fleet-patch.sh calls
      # `ssh` bare, so nothing is resolved from the nixpkgs registry at run time.
      pkgs.jq
      pkgs.openssh
    ];
    serviceOverrides = {
      # module defaults (ProtectSystem=strict, PrivateUsers, syscall filter) break podman/docker
      ProtectSystem = lib.mkForce false;
      ProtectHome = lib.mkForce false;
      PrivateUsers = lib.mkForce false;
      RestrictAddressFamilies = lib.mkForce ["AF_INET" "AF_INET6" "AF_UNIX" "AF_NETLINK" "AF_PACKET"];
      RestrictNamespaces = lib.mkForce false;
      SystemCallFilter = lib.mkForce [];
      # RestrictSUIDSGID makes the kernel reject chmod with S_ISUID/S_ISGID
      # (EPERM) in the runner's seccomp filter. oh-my-pi's edit-tool suite chmods
      # a fixture to 04750 and asserts the bit survives a move, which fails on
      # the hosted-parity assumption that a runner can set suid bits. Inert for
      # privilege gain here: NoNewPrivileges=yes and CapabilityBoundingSet="".
      RestrictSUIDSGID = lib.mkForce false;
    };
  };

  # Extra 2143-Labs org runners on this VM. They share /nix/store, so rots4's publish job
  # only links what its build jobs built. Each needs its own name, workDir (which is also its
  # HOME, so its own ~/.cache/rots4-target cargo cache) and runtime dir.
  orgRunner = n: {
    enable = true;
    url = "https://github.com/2143-Labs";
    tokenFile = config.age.secrets.github-token.path;
    name = "github-${toString n}";
    replace = true;
    extraLabels = ["nixos"];
    workDir = "/var/lib/containers/work-2143-labs-${toString n}";
    extraEnvironment = { XDG_RUNTIME_DIR = "/run/github-runner/2143-labs-${toString n}"; };
  } // runnerCommon;

  # Forgejo Actions runners for git.2143.me (one job each): 5..8 registered to the user John2143,
  # 9..12 to the org 2143-Labs. Registered offline:
  # `forgejo-cli actions register --secret-stdin --scope <John2143|2143-Labs> --name forgejo-<n>`.
  # The UUID is the first 16 characters of that secret (not secret by itself); the agenix file
  # holds all 40. They run as github-runner like the GitHub runners (trusted nix user, podman
  # group), with HOME on the CI disk. Forgejo sets no RUNNER_NAME: rots4's test-authserver takes
  # its port offset from the suffix, so 5..8 stay clear of github..github-4 (0..300).
  forgejoRunnerUuids = {
    "5" = "66313865-3533-6639-6433-396564383935";
    "6" = "32633866-6632-3036-3535-663461613839";
    "7" = "61643437-3737-3436-6336-653861383962";
    "8" = "32383834-3335-3331-3833-346330663531";
    "9" = "37316231-3637-3762-6338-333732663031";
    "10" = "38356536-6264-6632-6465-623266386337";
    "11" = "64326539-3438-3635-3561-366366666566";
    "12" = "31646161-6233-3965-6138-383131343564";
  };
  forgejoRunner = n: {
    enable = true;
    settings = {
      runner = {
        capacity = 1;
        labels = ["self-hosted:host" "nixos:host"];
        envs.RUNNER_NAME = "forgejo-${n}";
      };
      server.connections.forgejo = {
        url = "https://git.2143.me/";
        uuid = forgejoRunnerUuids.${n};
      };
    };
    secrets.server.connections.forgejo.token_url = config.age.secrets."forgejo-runner-${n}".path;
    # Host mode: jobs see only this PATH. Parity with the GitHub runners' PATH plus node for
    # JavaScript actions (actions/checkout@v7 is node24), and grep/sed, which workflow `run:`
    # steps call bare (GitHub-hosted runners ship them).
    hostPackages =
      [pkgs.bash pkgs.coreutils pkgs.git pkgs.gnutar pkgs.gzip pkgs.nodejs_24 config.nix.package]
      ++ runnerCommon.extraPackages
      ++ [pkgs.gnugrep pkgs.gnused];
  };
  forgejoRunnerSecret = n: {
    file = ../secrets/forgejo-runner-${n}.age;
    mode = "0400";
    owner = "root";
    group = "root";
  };
  # Replace the module's DynamicUser sandbox with the GitHub runners' identity and CI-disk HOME.
  forgejoRunnerUnit = n: let
    dir = "forgejo-runner/${n}";
  in {
    environment = {
      HOME = lib.mkForce "/var/lib/containers/${dir}";
      XDG_RUNTIME_DIR = "/run/${dir}";
    };
    serviceConfig = {
      DynamicUser = lib.mkForce false;
      User = "github-runner";
      Group = "github-runner";
      StateDirectory = lib.mkForce "containers/${dir}";
      WorkingDirectory = lib.mkForce "/var/lib/containers/${dir}";
      ExecPaths = lib.mkForce [];
      RuntimeDirectory = dir;
      # Same device view as the GitHub runners (their module sets PrivateDevices): without it,
      # jobs see the VM's bochs /dev/dri/card0, which has no Vulkan driver, so tests that skip on
      # a missing /dev/dri (rots4 build_client_app_windowless_builds) panic with "Unable to find a GPU".
      PrivateDevices = true;
    };
  };
in {
  imports = [
    (modulesPath + "/profiles/qemu-guest.nix") # Proxmox VM virtio drivers
    ./github-hardware-configuration.nix # fileSystems owned by disko (see modules/disko_github.nix)
    ./modules/user-john.nix
  ];

  # The runner user needs to configure binary caches: cachix-action's
  # `cachix use` writes the cache into nix.conf, and non-trusted users get
  # "This user doesn't have permissions to configure binary caches".
  # mkForce: avoid a dup "root" from nixpkgs' default definition.
  nix.settings.trusted-users = lib.mkForce [ "root" "github-runner" ];
  # fleet-deploy builds the aarch64 hosts (pite vpin aman term mirror) on this runner.
  boot.binfmt.emulatedSystems = ["aarch64-linux"];
  # Four runners build at once on 40 vCPUs: cap each derivation's parallelism (cargo -j) so
  # concurrent Bevy builds don't exhaust RAM. Auto-GC keeps the store from filling the root
  # disk between the nightly GCs.
  nix.settings.cores = 20;
  nix.settings.min-free = 5 * 1024 * 1024 * 1024;
  nix.settings.max-free = 20 * 1024 * 1024 * 1024;
  # A wedged Attic cache answers narinfo but stalls NAR bodies; until 2026-12-07
  # that failed every build job. Build from source instead of failing, and do
  # not spend 300 s x 5 attempts discovering the cache is wedged.
  nix.settings.fallback = true;
  nix.settings.stalled-download-timeout = 30;
  nix.settings.filetransfer-retry-attempts = 2;
  # modules/attic.nix points /etc/attic/config.toml at the push token. CI jobs
  # (GitHub and Forgejo runners, all user github-runner, home /var/empty) push
  # with XDG_CONFIG_HOME=/etc, so the runner group must read it. The token is
  # pull+push on 2143nix only; the admin token lives on nas alone.
  age.secrets.attic-push-token = {
    group = lib.mkForce "github-runner";
    mode = lib.mkForce "0440";
  };
  # 40 GB RAM (VM 101); swap guards bursts when several runners build at once.
  swapDevices = [ { device = "/var/lib/swapfile"; size = 8192; } ];
  # disko provides boot.loader.grub.devices from the EF02 partition — do NOT set
  # boot.loader.grub.device (big-configuration.nix gotcha: duplicate-device assertion).

  boot.initrd.availableKernelModules = [
    "virtio_pci"
    "virtio_scsi"
    "virtio_blk"
    "virtio_net"
    "sd_mod"
    "ext4"
  ];

  networking.hostName = "github";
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
    k3s # provides kubectl via `k3s kubectl`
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
  # Proxmox guest agent — graceful shutdown from hypervisor
  services.qemuGuest.enable = true;

  # Tailscale for tailnet connectivity — no subnet route advertisement.
  services.tailscale.enable = true;

  # ============================================================
  # === k3s — standalone single-node CI cluster              ===
  # ============================================================

  age.secrets.k3s-ci-token = {
    file = ../secrets/k3s-ci-token.age;
    mode = "0400";
    owner = "root";
    group = "root";
  };

  services.k3s = {
    enable = true;
    role = "server";
    tokenFile = config.age.secrets.k3s-ci-token.path;
    extraFlags = toString [
      "--cluster-init" # standalone single-node cluster
      "--disable=traefik" # not used — Gateway API on home cluster
      "--disable=servicelb" # no external load balancer needed
      "--flannel-backend=host-gw" # direct routing, lower overhead
    ];
    gracefulNodeShutdown = {
      enable = true;
      shutdownGracePeriod = "20s";
      shutdownGracePeriodCriticalPods = "10s";
    };
  };

  # k3s needs avahi for mDNS — systemd ordering and clean resolv.conf.
  systemd.services.k3s = {
    after = ["avahi-daemon.service"];
    wants = ["avahi-daemon.service"];
    environment.K3S_RESOLV_CONF = "/etc/rancher/k3s/resolv.conf";
    serviceConfig = {
      TimeoutStopSec = lib.mkForce "30s";
    };
  };

  # Clean resolv.conf for k3s pods — strips the Tailscale MagicDNS search
  # domain (ts.2143.me) to prevent ndots:5 expansion from prepending it
  # to external hostnames. Keeps 100.100.100.100 as the upstream so pods
  # can still resolve tailnet names via MagicDNS.
  environment.etc."rancher/k3s/resolv.conf".text = ''
    nameserver 100.100.100.100
  '';

  # Prevent systemd-networkd from flushing custom ip rules created by
  # external tools (like our pod-CIDR routing fix below). Without this,
  # systemd-networkd removes rules it doesn't know about on restart.
  systemd.network.config.networkConf."ManageForeignRoutingPolicyRules" = "no";

  # Add an ip rule that directs pod CIDR traffic to the main routing table
  # BEFORE Tailscale's rule 5270 sends everything to table 52.
  #
  # Without this, Tailscale's `default dev tailscale0` in table 52 captures
  # pod-to-pod traffic between k3s nodes (because Tailscale's `throw` entries
  # only cover the local node's /24 on cni0, not remote pod CIDRs reached
  # via flannel.1). The result: cross-node pod networking silently fails.
  #
  # Priority 2500 is safely below Tailscale's range (5200-5500), so this rule
  # fires before Tailscale's table 52 lookup at rule 5270.
  # The `to 10.42.0.0/16` narrows it to k3s pod traffic only — non-pod traffic
  # falls through to Tailscale's rules as normal.
  systemd.services.pod-cidr-route = {
    description = "Add ip rule for pod CIDR traffic before Tailscale";
    after = ["tailscaled.service" "network.target"];
    wants = ["tailscaled.service"];
    wantedBy = ["multi-user.target"];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
    };
    script = ''
      ${pkgs.iproute2}/bin/ip rule add priority 2500 from all to 10.42.0.0/16 lookup main 2>/dev/null || true
    '';
  };

  # Firewall — k3s ports
  networking.firewall.allowedTCPPorts = [
    6443 # k3s API server
    10250 # kubelet
    2379 # etcd client
    2380 # etcd peer
  ];
  networking.firewall.allowedUDPPorts = [
    8472 # k3s flannel
  ];
  networking.firewall.allowedTCPPortRanges = [
    {
      from = 30000;
      to = 32767;
    } # NodePort range
  ];

  # ── GitHub Actions org runner (2143-Labs) ─────────────────────────
  age.secrets.github-token = {
    file = ../secrets/github-token.age;
    mode = "0400";
    owner = "root";
    group = "root";
  };

  # ── GitHub Actions personal runner (John2143) ────────────────────
  age.secrets.github-personal-token = {
    file = ../secrets/github-personal-token.age;
    mode = "0400";
    owner = "root";
    group = "root";
  };

  # Podman with docker-compat — container builds in CI jobs.
  # dockerCompat asserts it conflicts with virtualisation.docker; do NOT enable both.
  virtualisation.podman = {
    enable = true;
    dockerCompat = true;
    dockerSocket.enable = true; # /run/docker.sock → podman socket (socket group is "podman")
    autoPrune.enable = true; # weekly; keeps the 25G disk from filling with CI images
  };

  # podman 5 reads `unqualified-search-registries`; the nixpkgs module only emits legacy
  # [[registry]] aliases, so `docker build` of short names (e.g. FROM rust:1.97-alpine)
  # fails with "no unqualified-search registries are defined". Override the generated file.
  environment.etc."containers/registries.conf" = lib.mkForce {
    text = ''
      unqualified-search-registries = ["docker.io"]
      [[registry]]
      location = "docker.io"
      [[registry]]
      location = "quay.io"
    '';
  };

  users.groups.github-runner = {};
  users.users.github-runner = {
    isSystemUser = true;
    group = "github-runner";
    extraGroups = ["podman"]; # the podman module hard-codes SocketGroup = "podman"; no docker group exists
    # Rootless podman (docker build/pull runs client-side as this user) needs uid/gid
    # mapping ranges to unpack image layers — without them: "insufficient UIDs or GIDs
    # available in user namespace ... Check /etc/subuid and /etc/subgid"
    subUidRanges = [{startUid = 1000000; count = 65536;}];
    subGidRanges = [{startGid = 1000000; count = 65536;}];
  };

  # Runner workspace on disk, not the /run tmpfs default (RAM pressure on a 4G box).
  systemd.tmpfiles.rules = [
    "d /var/lib/github-runner-work 0755 github-runner github-runner -"
    "d /var/lib/github-runner-work-john2143-com 0755 github-runner github-runner -"
    "d /var/lib/github-runner-work-dotfiles 0755 github-runner github-runner -"
    "d /var/lib/github-runner-work-timestone-dev 0755 github-runner github-runner -"
    # oh-my-pi's runner skips the bind-mount pattern below: it has no legacy
    # /var/lib path to preserve, so it points workDir straight at the CI disk.
    # The runner treats workDir as HOME and only wipes its contents
    # (find -mindepth 1 -delete), so tmpfiles creating it is enough for the
    # unit's BindPaths to resolve at boot.
    #
    # Keep the basename short: HOME ends up inside rendered tool arguments, and
    # packages/tui/test/task-progress-render.test.ts asserts that
    # `$HOME/private/file` survives a 40-column previewLine, so HOME must stay
    # at 27 characters or less.
    "d /var/lib/containers/omp 0755 github-runner github-runner -"
    "d /var/lib/containers/work-2143-labs-2 0755 github-runner github-runner -"
    "d /var/lib/containers/work-2143-labs-3 0755 github-runner github-runner -"
    "d /var/lib/containers/work-2143-labs-4 0755 github-runner github-runner -"
  ];

  # CI bulk storage — 100G ZFS disk (tank/vm-101-cache, ext4 "ci-cache")
  # attached as scsi1 by the hypervisor. Mounted at /var/lib/containers
  # (podman's default graphroot) so image layers + build cache live off the
  # 25G boot disk; the runner workspaces are bind-mounted onto subdirs of the
  # same disk. The work dirs are created on the disk during provisioning.
  fileSystems."/var/lib/containers" = {
    device = "/dev/disk/by-uuid/8a989915-27d7-4659-826c-83d84df88925";
    fsType = "ext4";
    options = [ "defaults" ];
  };
  fileSystems."/var/lib/github-runner-work" = {
    device = "/var/lib/containers/work-2143-labs";
    fsType = "none";
    options = [ "bind" ];
  };
  fileSystems."/var/lib/github-runner-work-john2143-com" = {
    device = "/var/lib/containers/work-john2143-com";
    fsType = "none";
    options = [ "bind" ];
  };
  fileSystems."/var/lib/github-runner-work-dotfiles" = {
    device = "/var/lib/containers/work-dotfiles";
    fsType = "none";
    options = [ "bind" ];
  };
  fileSystems."/var/lib/github-runner-work-timestone-dev" = {
    device = "/var/lib/containers/work-timestone-dev";
    fsType = "none";
    options = [ "bind" ];
  };

  services.github-runners."2143-labs" = {
    enable = true;
    url = "https://github.com/2143-Labs"; # org URL — a repo URL breaks org-wide tokens with 404
    tokenFile = config.age.secrets.github-token.path;
    name = "github"; # org-unique runner name; service unit: github-runner-2143-labs
    replace = true; # re-registration succeeds if a stale "github" runner lingers
    extraLabels = ["nixos"];
    workDir = "/var/lib/github-runner-work";
    # skopeo/containers-storage rootless needs XDG_RUNTIME_DIR writable by the
    # service user; the module's RuntimeDirectory github-runner/<name> is owned
    # by github-runner, /run/containers is not.
    extraEnvironment = { XDG_RUNTIME_DIR = "/run/github-runner/2143-labs"; };
  } // runnerCommon;

  services.github-runners."2143-labs-2" = orgRunner 2;
  services.github-runners."2143-labs-3" = orgRunner 3;
  services.github-runners."2143-labs-4" = orgRunner 4;

  # Personal-account repos are served by REPO-level runners — GitHub has no
  services.github-runners."john2143-com" = {
    enable = true;
    url = "https://github.com/John2143/john2143.com"; # repo URL — two segments = repos/ endpoint
    tokenFile = config.age.secrets.github-personal-token.path;
    name = "github-personal"; # unique within the repo; service unit: github-runner-john2143-com
    replace = true;
    extraLabels = ["nixos"];
    workDir = "/var/lib/github-runner-work-john2143-com";
    extraEnvironment = { XDG_RUNTIME_DIR = "/run/github-runner/john2143-com"; };
  } // runnerCommon;

  services.github-runners."dotfiles" = {
    enable = true;
    url = "https://github.com/John2143/dotfiles";
    tokenFile = config.age.secrets.github-personal-token.path;
    name = "github-dotfiles"; # service unit: github-runner-dotfiles
    replace = true;
    extraLabels = ["nixos"];
    workDir = "/var/lib/github-runner-work-dotfiles";
    extraEnvironment = { XDG_RUNTIME_DIR = "/run/github-runner/dotfiles"; };
  } // runnerCommon;

  # oh-my-pi fork — .github/workflows/fork-sync.yml rebases `john` onto
  # upstream/main daily and gates the push on the full bun test suite. The
  # workflow runs inside `nix develop`, which resolves the fork's own flake, so
  # this runner needs the shared store (already the case on this host).
  services.github-runners."oh-my-pi" = {
    enable = true;
    url = "https://github.com/John2143/oh-my-pi"; # repo URL — two segments = repos/ endpoint
    tokenFile = config.age.secrets.github-personal-token.path;
    name = "github-oh-my-pi"; # unique within the repo; service unit: github-runner-oh-my-pi
    replace = true;
    extraLabels = ["nixos"];
    workDir = "/var/lib/containers/omp";
    extraEnvironment = { XDG_RUNTIME_DIR = "/run/github-runner/oh-my-pi"; };
  } // runnerCommon;

  # envfs serves /bin/* and /usr/bin/* from the PATH of the requesting process,
  # so FHS shebangs in test fixtures (`#!/bin/bash` in oh-my-pi's upstream
  # tests) resolve on this NixOS runner. Mounts over /bin and /usr/bin: apply
  # with `nixos-rebuild boot` + reboot, not a live switch.
  services.envfs.enable = true;

  # A process with no PATH at all (oh-my-pi's Rust suite spawns
  # `/bin/sh -c '/bin/sleep 30'` under an empty environment) gets these from the
  # fallback directory instead: `path` if the requester has no PATH at all,
  # which otherwise carries only env and sh. Test fixtures assume the FHS set.
  services.envfs.extraFallbackPathCommands = ''
    ln -sf ${pkgs.coreutils}/bin/* ${pkgs.procps}/bin/* ${pkgs.bash}/bin/bash $out/
  '';

  # Timestone-dev runner — UMVC3 rollback builds
  services.github-runners."timestone-dev" = {
    enable = true;
    url = "https://github.com/John2143/Timestone-dev"; # repo URL — two segments = repos/ endpoint
    tokenFile = config.age.secrets.github-personal-token.path;
    name = "github-timestone"; # unique within the repo; service unit: github-runner-timestone-dev
    replace = true;
    extraLabels = ["nixos"];
    workDir = "/var/lib/github-runner-work-timestone-dev";
    extraEnvironment = { XDG_RUNTIME_DIR = "/run/github-runner/timestone-dev"; };
  } // runnerCommon;

  # ── Forgejo Actions runners (git.2143.me, user John2143 5..8, org 2143-Labs 9..12) ─────────
  age.secrets.forgejo-runner-5 = forgejoRunnerSecret "5";
  age.secrets.forgejo-runner-6 = forgejoRunnerSecret "6";
  age.secrets.forgejo-runner-7 = forgejoRunnerSecret "7";
  age.secrets.forgejo-runner-8 = forgejoRunnerSecret "8";
  age.secrets.forgejo-runner-9 = forgejoRunnerSecret "9";
  age.secrets.forgejo-runner-10 = forgejoRunnerSecret "10";
  age.secrets.forgejo-runner-11 = forgejoRunnerSecret "11";
  age.secrets.forgejo-runner-12 = forgejoRunnerSecret "12";
  services.forgejo-runner.instances = lib.genAttrs ["5" "6" "7" "8" "9" "10" "11" "12"] forgejoRunner;
  systemd.services.forgejo-runner-5 = forgejoRunnerUnit "5";
  systemd.services.forgejo-runner-6 = forgejoRunnerUnit "6";
  systemd.services.forgejo-runner-7 = forgejoRunnerUnit "7";
  systemd.services.forgejo-runner-8 = forgejoRunnerUnit "8";
  systemd.services.forgejo-runner-9 = forgejoRunnerUnit "9";
  systemd.services.forgejo-runner-10 = forgejoRunnerUnit "10";
  systemd.services.forgejo-runner-11 = forgejoRunnerUnit "11";
  systemd.services.forgejo-runner-12 = forgejoRunnerUnit "12";

  system.stateVersion = "25.11";
}

# Edit this configuration file to define what should be installed on
# your system. Help is available in the configuration.nix(5) man page, on
# https://search.nixos.org/options and in the NixOS manual (`nixos-help`).
{
  config,
  lib,
  pkgs,
  pkgs-stable,
  inputs,
  sshKeys,
  ...
}: {
  imports = [
    ./office-hardware-configuration.nix
    ./modules/user-john.nix
    ./modules/ollama.nix
    # Seat gate for the frigate-genai dispatcher: publishes
    # frigate_genai_gate_open / free VRAM / loaded models to node_exporter.
    ./modules/frigate-genai-seated.nix
    ./modules/teamspeak.nix
    #./waybar.nix
    ./modules/esrgan-upscaler.nix
    ./modules/nut-ups.nix
    ./modules/blueferry.nix
    ./modules/btproxy.nix
    ./modules/vban-send.nix

    # inputs.home-manager.nixosModules.default
  ];
  home-manager.users."john" = import ./home.nix;

  # Login keys for the admin account. shared-cli-configuration.nix enables sshd
  # but no module declared keys for it, so access depended on a hand-edited
  # ~/.ssh/authorized_keys: adding a client key to `my-keys` and rebuilding
  # changed nothing. Doing it here makes flake.nix the single source of truth.
  # sshd still accepts ~/.ssh/authorized_keys too, so nothing is revoked.
  users.users."john".openssh.authorizedKeys.keys = sshKeys;

  # iPhone messages/contacts/notifications over Bluetooth (MAP/PBAP/ANCS).
  services.blueferry.enable = true;

  # Bluetooth proxy for the HA pod; shares the adapter with BlueFerry's
  # bluetoothd via the BlueZ backend.
  services.btproxy = {
    enable = true;
    adapter = "hci0";
    area = "Office";
    allowedSources = [
      "10.42.0.0/16"
      "192.168.5.36"
    ];
  };

  # PipeWire "Public (VBAN)" output sink. Selecting it in the sound dialog
  # streams audio to Music Assistant on closet (UDP 6981). The matching MA
  # VBAN Receiver expects sender 192.168.5.209, stream name "office".
  services.vbanSend = {
    enable = true;
    destinationPort = 6981;
    streamName = "office";
  };

  # Google Drive at ~/gdrive (see nixos/modules/rclone-gdrive.nix).
  services.rclone-gdrive.enable = true;

  # Use the systemd-boot EFI boot loader.
  #boot.loader.systemd-boot.enable = true;
  boot.loader = {
    efi.canTouchEfiVariables = true;
    systemd-boot.enable = true;
  };

  virtualisation.podman = {
    enable = true;
    dockerCompat = true;
  };

  # The ROTS render worker (rots4's nixosModules.render): a Temporal pull worker that renders a
  # recorded game to MP4 in a rootless podman container with this machine's GPU.
  age.secrets.rots-render-env = {
    # ROTS_S3_ACCESS_KEY / ROTS_S3_SECRET_KEY for bucket rots4-replays. systemd reads this as
    # root before dropping to `User`, so root ownership is enough.
    file = ../secrets/rots-render-env.age;
    mode = "0400";
    owner = "root";
    group = "root";
  };
  age.secrets.rots-render-registry = {
    # The zot login podman uses (REGISTRY_AUTH_FILE) to pull rots4's render-* images. podman runs
    # as john, so this one has to be readable by john.
    file = ../secrets/rots-render-registry.age;
    mode = "0400";
    owner = "john";
  };
  services.rots-render = {
    enable = true;
    user = "john";
    environmentFile = config.age.secrets.rots-render-env.path;
    registryAuthFile = config.age.secrets.rots-render-registry.path;
  };

  # edge-tofu's lab connector: a rootless container that dials edge slot s1 over WireGuard,
  # serves `served-from-home`, relays the edge's log pushes and is the only SSH path to the
  # slot (10.61.0.1). Its key and wg0.conf live in ~/.local/state/edge-tofu/lab, the script in
  # the edge-tofu checkout; see that repo's README "The lab connector". john lingers, so this
  # starts at boot. The unit mirrors what quadlet generates: `--sdnotify=conmon` + Type=notify
  # so systemd tracks conmon, and pasta stays in this unit's cgroup for as long as it runs.
  systemd.user.services.edge-lab = {
    description = "edge-tofu lab connector (WireGuard to edge slot s1)";
    unitConfig.ConditionUser = "john";
    wantedBy = ["default.target"];
    # `/run/wrappers` for newuidmap and newgidmap, which rootless podman needs setuid.
    path = ["/run/wrappers" config.virtualisation.podman.package];
    serviceConfig = {
      Type = "notify";
      NotifyAccess = "all";
      Delegate = true;
      KillMode = "mixed";
      ExecStart = lib.concatStringsSep " " [
        "${config.virtualisation.podman.package}/bin/podman run"
        "--name edge-lab --replace --rm --cgroups=split --sdnotify=conmon -d"
        "--cap-add NET_ADMIN --device /dev/net/tun"
        "-v %h/.local/state/edge-tofu/lab:/lab:ro"
        "-v %h/repos/edge-tofu/lab/run.sh:/opt/run.sh:ro"
        "docker.io/library/alpine@sha256:f59abe656b692d901e184be3445e084786602108599d2a51d229c0f5a48c71bf"
        "sh /opt/run.sh"
      ];
      ExecStop = "${config.virtualisation.podman.package}/bin/podman rm -v -f -i edge-lab";
      ExecStopPost = "${config.virtualisation.podman.package}/bin/podman rm -v -f -i edge-lab";
      Restart = "always";
      RestartSec = 15;
      TimeoutStartSec = 120;
    };
  };

  networking.hostName = "office"; # Define your hostname.
  networking.networkmanager.enable = true; # Easiest to use and most distros use this by default.
  # The Wi-Fi card (Intel 700-series CNVi) is 6 GHz capable, and the XGS serves
  # the main SSID on 6g, but the kernel's regulatory domain defaults to 00
  # (world), which marks 6 GHz channels unusable and leaves wlp0s20f3 on 5 GHz
  # ch 40. This nixpkgs has no networking.wireless.regulatoryDomain option and
  # the cfg80211 sysfs parameter is read-only, so set it on the command line;
  # it is read when cfg80211 loads, i.e. it takes effect at the next boot.
  boot.kernelParams = ["cfg80211.ieee80211_regdom=US"];
  # The k3s API VIP (192.168.5.10) is announced by MetalLB over BGP only, so a
  # direct on-link ARP for it from wifi goes unanswered and the agent cannot
  # join. Send it via the router, which has the BGP route.
  networking.networkmanager.dispatcherScripts = [
    {
      type = "basic";
      source = pkgs.writeText "k3s-vip-route" ''
        [ "$1" = "wlp0s20f3" ] && [ "$2" = "up" ] || exit 0
        ${pkgs.iproute2}/bin/ip route replace 192.168.5.10/32 via 192.168.5.1 dev wlp0s20f3
      '';
    }
  ];
  # Direct wire to the MacBook: its AX88179A USB adapter plugs into the onboard
  # eno1 (2.5G, r8169). The link itself lives in modules/macbook-link.nix so arch
  # serves the same address; the point is the path, not the sharing — Deskflow's
  # input events stay off the Mac's Wi-Fi (20-330 ms, ~100 ms jitter).
  #
  # macOS makes a newly attached Ethernet service primary, so its DHCP gateway
  # becomes the default route and the Mac loses internet. One-time fix on the
  # Mac, recorded in docs/ipad-second-display.md:
  #   networksetup -ordernetworkservices "Wi-Fi" "AX88179A" "Thunderbolt Bridge" "Tailscale"
  services.macbookLink.interfaces = ["eno1"];

  # This wire exists for Deskflow, so unlike the module default the server starts
  # with the session instead of being started by hand.
  systemd.user.services.deskflow.wantedBy = lib.mkForce ["graphical-session.target"];

  #networking.wireless.secretsFile = "/run/secrets/wireless.env";
  #networking.wireless.networks = {
  #jimmys_2G.pskRaw = "ext:PSK_HOME";
  #};

  # Set your time zone.
  time.timeZone = "America/New_York";

  # Configure network proxy if necessary
  # networking.proxy.default = "http://user:password@proxy:port/";
  # networking.proxy.noProxy = "127.0.0.1,localhost,internal.domain";

  # Select internationalisation properties.
  i18n.defaultLocale = "en_US.UTF-8";
  console = {
    font = "Lat2-Terminus16";
    keyMap = "us";
    # useXkbConfig = true; # use xkb.options in tty.
  };

  # Enable sound.
  # sound.enable = true;
  # hardware.pulseaudio.enable = true;

  # i9-14900K has Intel Vmin Shift degradation; RMA pending (2026-11). Cap boost
  # below the 5.7 GHz top bins; lowered stepwise when scripts/office-cpu-test.sh fails.
  powerManagement.cpufreq.max = 5400000;

  custom.k3sNet.autoNodeIp = true;

  # office's only uplink is wifi. These taints keep every network-storage pod and
  # every Longhorn component off it (Longhorn tolerates wifi=true, not this value);
  # storage-free pods get the toleration automatically from the argo app
  # wifi-node-policy. wifi-overflow makes the scheduler prefer wired nodes.
  # Applied only when the node first registers. If office gets a wired uplink:
  # delete both entries here AND run
  #   kubectl taint node office wifi- wifi-overflow-
  custom.k3sNodeTaints = [
    "wifi=no-network-storage:NoSchedule"
    "wifi-overflow=true:PreferNoSchedule"
  ];
  custom.backup.enable = true;
  # the desktop: kured never reboots it (wifi taint), and a guard on its own
  # switches would fight interactive work
  custom.deadman.enable = false;

  # Panic survival + crash evidence. The 2026-11-07 oops in the mm teardown path
  # (cpu8/9 already offlined) panicked the kernel, and with kernel.panic = 0 the
  # box hung until a manual power cycle; the oops itself never reached the
  # journal. See modules/crash-capture.nix.
  custom.crashCapture.enable = true;
  custom.crashCapture.ramoops.enable = true;

  environment.systemPackages = with pkgs; [
    rocmPackages.rocm-smi
    #inputs.hyprcap.packages.x86_64-linux.default
    pkgs.voxtype
    #inputs.self.packages.x86_64-linux.waytop
  ];

  services.ollama = {
     package = pkgs.ollama-rocm;
  };



  # Ollama (ROCm) for Frigate GenAI. Serves on :11434 via Tailscale + LAN.

  # drones
  services.upower.enable = true;

  # Firewall enabled via shared-cli-configuration.nix.
  networking.firewall.allowPing = true;

  networking.firewall.allowedTCPPorts = [
    8080  # lobby-server (Steam Lobby demo, WAN forward)
    10250 # kubelet (k3s agent)
    5580 # matter-server (hostNetwork pod)
  ];
  networking.firewall.allowedUDPPorts = [
    5540 # matter-server (hostNetwork pod)
    8472 # flannel VXLAN (k3s)
  ];
  networking.firewall.allowedTCPPortRanges = [
    { from = 30000; to = 32767; } # Kubernetes NodePort range
  ];

  # Allow windows to see the samba share
  #services.samba-wsdd = {
  #enable = true;
  #openFirewall = true;
  #};

  #services.samba = {
  #enable = true;
  #securityType = "user";
  #openFirewall = true;
  #settings = {
  #global = {
  #"workgroup" = "WORKGROUP";
  #"server string" = "smbnix";
  #"netbios name" = "smbnix";
  #"security" = "user";
  ##"use sendfile" = "yes";
  ##"max protocol" = "smb2";
  ## note: localhost is the ipv6 localhost ::1
  #"hosts allow" = "192.168.1. 127.0.0.1 localhost";
  #"hosts deny" = "0.0.0.0/0";
  #"guest account" = "john";
  #"map to guest" = "bad user";
  #};
  #"john_camera_readonly" = {
  #"path" = "/mnt/share/camera/";
  #"browseable" = "yes";
  #"read only" = "yes";
  #"guest ok" = "yes";
  #"create mask" = "0644";
  #"directory mask" = "0755";
  #"force user" = "john";
  #"force group" = "john";
  #};
  #};
  #};

  #programs.ssh.extraConfig = ''
  #Host eu.nixbuild.net
  #PubkeyAcceptedKeyTypes ssh-ed25519
  #ServerAliveInterval 60
  #IPQoS throughput
  #IdentityFile /home/john/.ssh/id_ed25519
  #'';

  #programs.ssh.knownHosts = {
  #nixbuild = {
  #hostNames = [ "eu.nixbuild.net" ];
  #publicKey = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIPIQCZc54poJ8vqawd8TraNryQeJnvH1eLpIDgbiqymM";
  #};
  #};

  # ── NUT UPS monitoring ────────────────────────────────────────────
  # Desktop k3s node — notify-send, wall, k3s drain, then poweroff.
  # See modules/nut-ups.nix for the shared config.
  custom.nut-ups = {
    enable = false;  # TODO: true once Goldenmate UPS arrives
    k3sDrain = true;
    desktopNotifications = true;
  };
  boot.kernel.sysctl = {
    # IPv6 forwarding (set by podman/docker/k3s) suppresses router-advertisement
    # acceptance per-interface. Without an IPv6 default route, the k3s agent
    # (v1.35.4+) cannot auto-detect an IPv6 node-ip, and fails validation
    # against the dual-stack cluster CIDR set by closet (the server).
    # Setting default.accept_ra=2 lets new interfaces (wlp0s20f3 via NM) accept
    # RAs even when forwarding is enabled, restoring the IPv6 default route.
    "net.ipv6.conf.default.accept_ra" = 2;
  };
  boot.binfmt.emulatedSystems = ["aarch64-linux"];
  # Do NOT change this value unless you have manually inspected all the changes it would make to your configuration,
  # and migrated your data accordingly.
  #
  # For more information, see `man configuration.nix` or https://nixos.org/manual/nixos/stable/options#opt-system.stateVersion .
  services.esrgan-upscaler.enable = true;
  system.stateVersion = "23.11"; # Did you read the comment?
}


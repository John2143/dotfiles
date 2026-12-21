{
  config,
  lib,
  pkgs,
  ...
}: let
  # All builders in the cluster.
  # x86_64 builders: office (kvm + nixos-test), arch (cuda), nas (storage),
  # big (64-core Proxmox VM).
  # aarch64 builders: pite (Pi 4, 1.8G), vpin (Pi 3/4, 3.7G).
  # Capabilities: kvm = can run VMs, nixos-test = can run NixOS tests,
  # cuda = has CUDA toolkit, big-parallel = can handle large builds.
  # rank N: this host delegates ONLY to builders of rank < N. rank 0 = pure
  # sink (never delegates). arch(2) → office/nas(1) → big(0); pite/vpin(0)
  # are aarch64 sinks. Hosts not in builderDefs get rank 999 (delegate to all).
  builderDefs = {
    office = {
      maxJobs = 6;
      rank = 1;
      system = "x86_64-linux";
      systems = ["x86_64-linux" "aarch64-linux"];
      supportedFeatures = ["kvm" "nixos-test" "big-parallel"];
      hostKey = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIOKf5HRPeKfVHALjx7Evp3T9Z7ik9sewpNqOAWOy8dS8";
    };
    arch = {
      maxJobs = 2;
      rank = 2;
      system = "x86_64-linux";
      supportedFeatures = ["cuda" "big-parallel"];
      hostKey = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIBZx+UeGOlNlL08WTwYps1TkGZkedaEmUuZ3Iy4O5gK2";
    };
    big = {
      maxJobs = 8;
      rank = 0;
      system = "x86_64-linux";
      supportedFeatures = ["big-parallel"];
      hostKey = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIDTQYNKdAp9+7zT/R5kC8QlzowHqrNss6iQNOi7xnGhF";
    };
    nas = {
      maxJobs = 2;
      rank = 1;
      system = "x86_64-linux";
      supportedFeatures = [];
      hostKey = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIMvQyGzoOh27IaKrCVPamoObXNdk0RweJ6IBx9kN0kQJ";
    };
    pite = {
      maxJobs = 1;
      rank = 0;
      system = "aarch64-linux";
      supportedFeatures = [];
      hostKey = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAID1rtTicPGEiIp+A6/cYEJLK6LBdAyPl+ks2IZmkO9Xr";
    };
    vpin = {
      maxJobs = 2;
      rank = 0;
      system = "aarch64-linux";
      supportedFeatures = [];
      hostKey = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIKWjl1w13Nce4AQ2oEl/QjyBImVROff3mafjLNhL5uEq";
    };
  };

  isBuilder = builtins.elem config.networking.hostName
    (builtins.attrNames builderDefs);

  mkMachine = name: def: {
    hostName = "${name}.local";
    sshUser = "nixbuild";
    sshKey = config.age.secrets.build-cluster-key.path;
    inherit (def) maxJobs system supportedFeatures;
  } // lib.optionalAttrs (def ? systems) {
    inherit (def) systems;
  };

  # A host may delegate ONLY to builders of strictly lower rank, so the
  # delegation graph is acyclic: a drv can never be re-delegated back to a
  # coordinator that holds its build lock (the mutual-wait deadlock that
  # caused 12–24h stalls). Rank-0 hosts (big/pite/vpin) never delegate.
  # Hosts not in builderDefs use rank 999 → they delegate to every builder.
  buildMachines = let
    selfRank = (builderDefs.${config.networking.hostName} or {rank = 999;}).rank;
  in
    lib.mapAttrsToList mkMachine
    (lib.filterAttrs (name: def: def.rank < selfRank) builderDefs);
in {
  # ── SSH: pin builder host keys ────────────────────────────────────
  # Builders are reached over mDNS (<name>.local), which anything on the LAN can
  # answer; pinned keys make a spoofed responder fail the handshake. Only the
  # system-wide file is consulted for these names (UserKnownHostsFile /dev/null),
  # so a stale entry in root's ~/.ssh/known_hosts can never conflict. A
  # reinstalled builder needs its new key in builderDefs above:
  # `ssh-keyscan -t ed25519 <tailnet-ip>`, cross-checked against <name>.local.
  # Keys collected 2026-12-20, cross-checked .local vs tailnet / fleet-patching.nix.
  programs.ssh.knownHosts = lib.mapAttrs' (name: def:
    lib.nameValuePair "builder-${name}" {
      hostNames = ["${name}.local"];
      publicKey = def.hostKey;
    })
  builderDefs;
  programs.ssh.extraConfig = let
    builderHosts = builtins.concatStringsSep " "
      (map (name: "${name}.local") (builtins.attrNames builderDefs));
  in ''
    Host ${builderHosts}
      StrictHostKeyChecking yes
      UserKnownHostsFile /dev/null
  '';
  nix.distributedBuilds = true;
  nix.buildMachines = buildMachines;
  nix.settings.builders-use-substitutes = true;

  # Lower CPU scheduling priority on builders so remote builds
  # don't disrupt interactive use (gaming, desktop apps).
  nix.daemonCPUSchedPolicy = lib.mkIf isBuilder "idle";

  # ── Shared cluster SSH key ───────────────────────────────────────
  # One keypair for all cluster SSH. Private key deployed via agenix
  # to every builder; public key in nixbuild's authorized_keys.
  age.secrets.build-cluster-key = {
    file = ../../secrets/build-cluster-key.age;
    mode = "0400";
    owner = "root";
    group = "root";
  };

  # ── Builder-only: nixbuild user to accept connections ────────────
  users.users.nixbuild = lib.mkIf isBuilder {
    isSystemUser = true;
    group = "nixbuild";
    shell = pkgs.bash;
    createHome = false;
    openssh.authorizedKeys.keys = [
      "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIO+dLtM35wMPfnsd7krzS8lXcKzi7b1A2OEtJi8viHMz build-cluster"
    ];
  };
  users.groups.nixbuild = lib.mkIf isBuilder {};

  # ── Builder-only: nixbuild may only run the nix store protocol ─────
  # Same restrictions nixpkgs' nix.sshServe applies to nix-ssh. Clients use the
  # default `ssh` build protocol, i.e. `nix-store --serve --write`. `Match All`
  # closes the block so later extraConfig lines (nas's backup block) stay global.
  services.openssh.extraConfig = lib.mkIf isBuilder ''
    Match User nixbuild
      AllowAgentForwarding no
      AllowTcpForwarding no
      PermitTTY no
      PermitTunnel no
      X11Forwarding no
      ForceCommand ${config.nix.package.out}/bin/nix-store --serve --write
    Match All
  '';

  # Still required: the serve protocol imports the client's unsigned build
  # inputs. This keeps nixbuild root-equivalent through the store; the
  # ForceCommand above only removes the shell.
  nix.settings.trusted-users = lib.mkIf isBuilder ["nixbuild"];
}
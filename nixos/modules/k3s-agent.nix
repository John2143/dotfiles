{
  config,
  lib,
  pkgs,
  ...
}: {
  imports = [./longhorn-host.nix ./k3s-net.nix ./k3s-gcroots.nix ./deadman.nix];

  options.custom.k3sNodeTaints = lib.mkOption {
    type = lib.types.listOf lib.types.str;
    default = [];
    description = "Node taints to apply when the k3s agent first registers.";
    example = ["seated=true:NoSchedule"];
  };

  config = {
    age.secrets.k3s-local-token = {
      file = ../../secrets/k3s-local-token.age;
      mode = "0400";
      owner = "root";
      group = "root";
    };

    # Node identity and shared flags come from modules/k3s-net.nix (custom.k3sNet).
    services.k3s = {
      enable = true;
      role = "agent";
      tokenFile = config.age.secrets.k3s-local-token.path;
      # Registration-time taints: k3s applies --node-taint only when the node
      # first joins. Retaint a running node with `kubectl taint`.
      extraFlags =
        lib.mkIf (config.custom.k3sNodeTaints != [])
        (map (t: "--node-taint=${t}") config.custom.k3sNodeTaints);
    };
    # Agent needs avahi to resolve .local server hostnames
    systemd.services.k3s = {
      after = [ "avahi-daemon.service" ];
      wants = [ "avahi-daemon.service" ];
      environment.K3S_RESOLV_CONF = "/etc/rancher/k3s/resolv.conf";
      serviceConfig = {
        TimeoutStopSec = lib.mkForce "30s";
      };
    };
    # Graceful k3s shutdown — tells kubelet to drain pods before systemd
    # sends SIGKILL. 90s for normal pods, 15s for critical (DNS, CNI).
    services.k3s.gracefulNodeShutdown = {
      enable = true;
      shutdownGracePeriod = "20s";
      shutdownGracePeriodCriticalPods = "10s";
    };
    # MetalLB — workers carry speakers (BGP to the router, memberlist
    # gossip between speakers) and the frr-k8s webhook/statuscleaner pod
    # (hostNetwork) can land here.
    networking.firewall.allowedTCPPorts = [
      179    # BGP (MetalLB speaker)
      7946   # MetalLB speaker memberlist gossip
      19443  # frr-k8s validation webhook
    ];
    networking.firewall.allowedUDPPorts = [
      3784   # BFD for BGP (MetalLB frr-k8s <-> MikroTik)
    ];
    # Clean resolv.conf for k3s pods — strips the Tailscale MagicDNS search
    # domain (ts.2143.me) to prevent ndots:5 expansion from prepending it
    # to external hostnames. Keeps 100.100.100.100 as the upstream so pods
    # can still resolve tailnet names (nas.ts.2143.me, etc.) via MagicDNS.
    environment.etc."rancher/k3s/resolv.conf".text = ''
      nameserver 100.100.100.100
    '';

    # Containerd mirror — route every ghcr.io pull through the in-cluster
    # registry (docker-registry, kube-system, ClusterIP 10.43.114.59) and its
    # GHCR pull-through cache. Refs keep the meaningful ghcr.io host; the
    # mirror key matches on the ref host and rewrites to the local endpoint.
    # The second endpoint is the anonymous GHCR fallback if the cache is
    # down/full (all cluster images are public, no imagePullSecrets). k3s
    # reads this file at startup ONLY — a `systemctl restart k3s` is required
    # after any change. Registry service IP must match the kube-system
    # docker-registry Service; if it ever changes, update this block.
    environment.etc."rancher/k3s/registries.yaml".text = ''
      mirrors:
        "10.43.114.59:5000":
          endpoint:
            - "http://10.43.114.59:5000"
        "ghcr.io":
          endpoint:
            - "http://10.43.114.59:5000"
            - "https://ghcr.io"
      configs:
        "10.43.114.59:5000":
          tls:
            insecure_skip_verify: true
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
    #
    # See research: ai_research/what-is-the-best-way-to-run-a-kubernetes-node-on-a-computer-that/final_report.md
    # Only Tailscale uses rule 5270/table 52; tailmix does not install that rule.
    systemd.services.pod-cidr-route = lib.mkIf config.services.tailscale.enable {
      description = "Add ip rule for pod CIDR traffic before Tailscale";
      after = [ "tailscaled.service" "network.target" ];
      wants = [ "tailscaled.service" ];
      wantedBy = [ "multi-user.target" ];
      serviceConfig = {
        Type = "oneshot";
        RemainAfterExit = true;
      };
      script = ''
        ${pkgs.iproute2}/bin/ip rule add priority 2500 from all to 10.42.0.0/16 lookup main 2>/dev/null || true
      '';
    };
  };
}

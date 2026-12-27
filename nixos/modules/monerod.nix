# monerod — always-on Monero node for BTCPay Server in the home cluster.
#
# The wallet RPC on 127.0.0.1:18081 is for this machine only. Pods use the
# restricted RPC on arch's pod gateway address. Nothing else can connect:
# in-peers=0 and the closed 18080 stop inbound P2P, and 18089 is accepted from
# pod addresses only. Outbound sync still works.
{
  lib,
  pkgs,
  ...
}: let
  # arch's cni0 address (pod CIDR 10.42.5.0/24). It changes if arch is ever
  # re-registered as a cluster node; workloads/btcpay in the argo repo uses it too.
  podGateway = "10.42.5.1";
  port = 18089;
  dataDir = "/mnt/monero/monero";
in {
  services.monero = {
    enable = true;
    inherit dataDir;
    limits.threads = 4;
    limits.syncSize = 100;
    extraConfig = ''
      rpc-restricted-bind-ip=${podGateway}
      rpc-restricted-bind-port=${toString port}
      confirm-external-bind=1
      in-peers=0
      hide-my-port=1
      no-zmq=1
      enable-dns-blocklist=1
      db-sync-mode=safe:sync
      check-updates=disabled
    '';
  };

  systemd.services.monero = {
    after = ["k3s.service" "network-online.target"];
    wants = ["k3s.service" "network-online.target"];
    unitConfig.RequiresMountsFor = "/mnt/monero";
    # At boot cni0 may not exist yet, so the bind fails: keep retrying.
    startLimitIntervalSec = 0;
    serviceConfig = {
      # The chain was synced by john's own monerod; "+" runs this as root.
      ExecStartPre = lib.mkBefore ["+${pkgs.coreutils}/bin/chown -R monero:monero ${dataDir}"];
      RestartSec = 10;
      # Closing the database can take minutes.
      TimeoutStopSec = "5min";
      CPUWeight = 20;
      IOSchedulingClass = "idle";
    };
  };

  networking.firewall.extraCommands = lib.mkAfter ''
    iptables -w -A nixos-fw -s 10.42.0.0/16 -d ${podGateway} -p tcp --dport ${toString port} -j nixos-fw-accept
  '';
}

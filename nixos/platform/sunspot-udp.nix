# UDP 2143 for the Sunspot collars, on both edges: forwards each datagram with
# a PROXY protocol v1 header (sender and edge addresses) to port 2144 of the
# device server in the cluster (2143-Labs/tenant-sunspot deploy/device/, whose
# Service has the fixed address below). Runbook: docs/operations/device-server.md
# in 2143-Labs/sunspot.
#
# A second nginx, not a server in edge.nix: that process carries every website,
# has nginx's default 512 connections and restarts when its config changes. UDP
# senders can be forged, so a flood here must not reach it.
{
  config,
  lib,
  pkgs,
  ...
}: let
  self = config.custom.platform;
  conf = pkgs.writeText "sunspot-udp.conf" ''
    daemon off;
    pid /run/sunspot-udp/nginx.pid;
    error_log stderr error;
    worker_processes 1;
    events { worker_connections 16384; }
    stream {
      server {
        listen ${self.publicIPv4}:2143 udp;
        proxy_pass 10.43.0.143:2144;
        proxy_protocol on;
        proxy_requests 1;
        proxy_responses 1;
        proxy_timeout 15s; # a device waits 15 s, an unanswered one holds two connections
      }
    }
  '';
in {
  config = lib.mkIf self.edge {
    networking.firewall.allowedUDPPorts = [2143];

    systemd.services.sunspot-udp = {
      description = "Sunspot collar messages, UDP 2143";
      wantedBy = ["multi-user.target"];
      after = ["network-online.target"];
      wants = ["network-online.target"];
      serviceConfig = {
        DynamicUser = true;
        RuntimeDirectory = "sunspot-udp";
        LimitNOFILE = 40000;
        ExecStart = "${lib.getExe config.services.nginx.package} -e stderr -c ${conf}";
        Restart = "always";
        RestartSec = 5;
      };
    };
  };
}

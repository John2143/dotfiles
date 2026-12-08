# Public edge on the two cloud voters: nginx passes raw TCP 80/443 to
# Traefik, which runs in the cluster with hostNetwork and binds only to
# 127.0.0.1:9080/9443 (cloud-argo platform/traefik). nginx never terminates
# TLS: it reads the SNI for routing (phase 4 maps home hostnames to the home
# connectors here) and prepends a PROXY v2 header, so Traefik sees the real
# client address and trusts that header only from 127.0.0.1.
#
# Living outside the cluster is deliberate: a broken Traefik rollout, or the
# control plane being down, cannot take the listener or a future home-site
# route with it.
{
  config,
  lib,
  pkgs,
  ...
}: let
  self = config.custom.platform;
in {
  config = lib.mkIf self.edge {
    services.nginx = {
      enable = true;
      streamConfig = ''
        # Default: the cluster gateway. Phase 4 adds home hostnames above it.
        map $ssl_preread_server_name $edge_https_upstream {
          default 127.0.0.1:9443;
        }

        server {
          # IPv4 only until the IPv6 edge (card #576) adds AAAA records.
          listen 0.0.0.0:443;
          ssl_preread on;
          proxy_pass $edge_https_upstream;
          proxy_protocol on;
        }

        server {
          listen 0.0.0.0:80;
          proxy_pass 127.0.0.1:9080;
          proxy_protocol on;
        }
      '';
    };

    networking.firewall = {
      # 53 is for cloud-dns (dnsdist); 80/443 are the public web entrypoint,
      # 8443 derper, 3478/3479 coturn and DERP.
      allowedTCPPorts = [80 443 8443 53];
      allowedUDPPorts = [3478 3479 53];
      allowedUDPPortRanges = [{from = 45000; to = 45999;}];
    };
    # TURN allocations own 45000-45999; keep the kernel's ephemeral allocator
    # out of that window so an outbound socket cannot collide with one.
    boot.kernel.sysctl."net.ipv4.ip_local_reserved_ports" = "45000-45999";

    # TURN + DERP for the tailnet and the call stack. Both bind the node's
    # public IPv4 (it is on the NIC, so coturn needs no external-ip) and are
    # reached directly, never through the 80/443 SNI listener. plat-home has
    # custom.platform.edge = false, so none of this is defined there.
    users.users.coturn = {isSystemUser = true; group = "coturn";};
    users.groups.coturn = {};
    users.users.derper = {isSystemUser = true; group = "derper";};
    users.groups.derper = {};

    # Realm + one static-auth-secret per consumer, written by hand because
    # nix cannot read secrets at build time. Owned by coturn so the relay can
    # read it: a config coturn cannot open makes it an open relay on 3478
    # with default ports (observed on s1, 2026-11-13).
    age.secrets.platform-edge-coturn = {
      file = ../../secrets/platform-edge-coturn.age;
      owner = "coturn";
      group = "coturn";
      mode = "0400";
    };

    systemd.services.coturn = {
      description = "coturn TURN relay";
      wantedBy = ["multi-user.target"];
      after = ["network-online.target"];
      wants = ["network-online.target"];
      serviceConfig = {
        User = "coturn";
        Group = "coturn";
        # coturn always writes a pidfile; give it one it owns rather than the
        # non-root fallback /var/tmp/turnserver.pid.
        RuntimeDirectory = ["turnserver"];
        # Listen and relay on the public address only: the node also has the
        # wg-plat mesh and k3s/CNI interfaces, and an unpinned relay address
        # could advertise one of those to a client.
        ExecStart = "${pkgs.coturn}/bin/turnserver -c ${config.age.secrets.platform-edge-coturn.path} --listening-ip=${self.publicIPv4} --relay-ip=${self.publicIPv4}";
        Restart = "always";
        RestartSec = 5;
      };
    };

    # -hostname is this node's IP: derper then mints a self-signed cert for it
    # on first start and skips SNI checks, so no per-node DNS record and no
    # shared certificate. The pin is the sha256 of that cert (A3).
    systemd.services.derper = {
      description = "tailscale DERP relay and STUN";
      wantedBy = ["multi-user.target"];
      after = ["network-online.target"];
      wants = ["network-online.target"];
      serviceConfig = {
        User = "derper";
        Group = "derper";
        StateDirectory = "derper";
        ExecStart = "${pkgs.tailscale.derper}/bin/derper -a ${self.publicIPv4}:8443 -http-port -1 -stun-port 3479 -certmode manual -certdir /var/lib/derper -hostname ${self.publicIPv4} -verify-client-url https://net.2143.me/verify -c /var/lib/derper/derper.key";
        Restart = "always";
        RestartSec = 5;
      };
    };
  };
}

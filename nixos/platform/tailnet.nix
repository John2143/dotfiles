# The cloud tailnet (headscale at net.cloud.2143.me, run by cloud-argo
# platform/headscale): friends reach the platform API only through it. The two
# cloud voters join as tag:kube-api, and the headscale ACL admits a tenant
# group to that tag on port 6443 alone. The name kube.cloud.2143.me (a k3s
# --tls-san) resolves to both nodes' tailnet addresses through headscale's
# extra_records.
#
# plat-home never joins: tailnet peers exchange their public endpoints, and a
# friend's client must not learn the home WAN address.
#
# The pre-auth key is only used by the first `tailscale up`, while the node is
# logged out. Tagged nodes do not expire, so the key's own expiry (24 h) does
# not matter afterwards; a reinstalled node needs a fresh key (see
# secrets/agenix-rules.nix).
{
  config,
  lib,
  ...
}: let
  self = config.custom.platform;
in {
  config = lib.mkIf (self.publicIPv4 != null) {
    age.secrets.platform-tailscale-authkey = {
      file = ../../secrets/platform-tailscale-authkey.age;
      mode = "0400";
      owner = "root";
      group = "root";
    };

    services.tailscale = {
      enable = true;
      authKeyFile = config.age.secrets.platform-tailscale-authkey.path;
      extraUpFlags = [
        "--login-server=https://net.cloud.2143.me"
        # The node keeps its own resolvers; MagicDNS is for clients.
        "--accept-dns=false"
      ];
      # UDP 41641, for direct (non-DERP) paths to clients.
      openFirewall = true;
      disableUpstreamLogging = true;
    };

    # The API is the only service the tailnet reaches; the headscale ACL
    # narrows it further per group.
    networking.firewall.interfaces.tailscale0.allowedTCPPorts = [6443];
  };
}

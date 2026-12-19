# wg-home exists only on the two cloud voters and carries two peers:
#   - pite (10.97.0.1), which dials the voters and is learned from the
#     handshake: metrics and the node-exporter scrapes.
#   - the home router's wg-platform (10.98.0.1) on UDP 51822, which the
#     voters dial: the platform's path to SeaweedFS, Temporal and Typesense.
# plat-home has no wg-home interface: it is already on the home LAN.
{
  config,
  lib,
  ...
}: let
  homePeers = import ./wg-home-peers.nix;
  self = config.custom.platform;
in {
  networking.wireguard.useNetworkd = false;

  networking.wireguard.interfaces = lib.optionalAttrs (self.wgHomeAddress != null) {
    wg-home = {
      ips = ["${self.wgHomeAddress}/24"];
      listenPort = 51821;
      privateKeyFile = "/var/lib/wireguard/wg-home.key";
      generatePrivateKeyFile = true;
      # pite sits on the interface's connected /24, but the router peer
      # carries the home LAN's service /32s, which need routes of their own.
      # NixOS adds one route per peer allowedIP when this is true.
      allowedIPsAsRoutes = true;
      # pite: no endpoint, it initiates and the voter learns it.
      # router: the voters initiate, because the router holds the policy.
      peers =
        lib.optional (homePeers.homePeer.wgPublicKey != null) {
          publicKey = homePeers.homePeer.wgPublicKey;
          allowedIPs = ["${homePeers.homePeer.wgAddress}/32"];
        }
        ++ [
          {
            publicKey = homePeers.routerPeer.wgPublicKey;
            endpoint = "${homePeers.routerPeer.endpoint}:${toString homePeers.routerPeer.endpointPort}";
            allowedIPs = homePeers.routerPeer.allowedIPs;
            persistentKeepalive = homePeers.routerPeer.persistentKeepalive;
          }
        ];
    };
  };

  # Alloy pod -> node-exporter on the same node; cross-node scrapes arrive
  # on wg-plat (the k3s node identity), and KSM reaches the API VIP. The
  # wg-plat opening carries plat-home's node-exporter to the cloud Alloy.
  # Keep these as separate option paths: an `interfaces = ... // ...` merge
  # would shallow-replace the interface set and drop the wg-plat rules.
  # 6443 and 10250 are NOT opened flat on cni0: k3s.nix opens them there only
  # for packets destined to this node's own wg address, which is where the
  # Service-VIP and own-kubelet DNATs land. A flat entry would also admit a
  # tenant pod reaching an edge node's public API/kubelet port through a
  # pod-network source (finding M1).
  networking.firewall.interfaces.cni0.allowedTCPPorts = [9101];
  networking.firewall.interfaces.wg-plat.allowedTCPPorts = [2379 2380 6443 9101 10250];
  # The cloud voter's provider firewall must forward this to the node.
  networking.firewall.allowedUDPPorts = lib.optional (self.wgHomeAddress != null) 51821;
  # Pite scrapes node-exporter across the tunnel; the home juush worker
  # reaches the platform Mongo members on NodePorts 30017-30019.
  networking.firewall.interfaces.wg-home.allowedTCPPorts = lib.optionals (self.wgHomeAddress != null) [9101 30017 30018 30019];
}

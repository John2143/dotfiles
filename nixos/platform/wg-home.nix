# wg-home exists only on the two cloud voters. pite dials them on UDP 51821
# and they learn its endpoint from the handshake. plat-home has no wg-home
# interface: the single Alloy on a cloud node scrapes its node-exporter over
# wg-plat, so no home-LAN direction is needed.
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
      # The /24 on the interface already routes the peers.
      allowedIPsAsRoutes = false;
      # One home peer, no endpoint: pite initiates and the voter learns it.
      peers = lib.optional (homePeers.homePeer.wgPublicKey != null) {
        publicKey = homePeers.homePeer.wgPublicKey;
        allowedIPs = ["${homePeers.homePeer.wgAddress}/32"];
      };
    };
  };

  networking.firewall =
    {
      # Alloy pod -> node-exporter on the same node; cross-node scrapes arrive
      # on wg-plat (the k3s node identity), and KSM reaches the API VIP. The
      # wg-plat opening carries plat-home's node-exporter to the cloud Alloy.
      interfaces.cni0.allowedTCPPorts = [6443 9100 10250];
      interfaces.wg-plat.allowedTCPPorts = [2379 2380 6443 9100 10250];
    }
    // lib.optionalAttrs (self.wgHomeAddress != null) {
      # The cloud voter's provider firewall must forward this to the node.
      allowedUDPPorts = [51821];
      # Pite scrapes node-exporter across the tunnel.
      interfaces.wg-home.allowedTCPPorts = [9100];
    };
}

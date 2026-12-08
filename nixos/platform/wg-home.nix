# wg-home: one interface on pite and each platform voter, separate from the
# wg-plat voter mesh. It carries only node-exporter scrapes and the Mimir push
# proxy; no cluster port is exposed on it.
#
# Direction: cloud voters listen on UDP 51821 and pite dials them; plat-home is
# behind the home NAT, so it dials pite at 192.168.5.9:51821 and keeps the
# mapping open. Both cloud voters learn pite's endpoint from pite's initiation.
{
  config,
  lib,
  ...
}: let
  homePeers = import ./wg-home-peers.nix;
  self = config.custom.platform;
  behindNat = self.publicIPv4 == null;
in {
  networking.wireguard.useNetworkd = false;

  networking.wireguard.interfaces.wg-home = {
    ips = ["${self.wgHomeAddress}/24"];
    listenPort = 51821;
    privateKeyFile = "/var/lib/wireguard/wg-home.key";
    generatePrivateKeyFile = true;
    # The /24 on the interface already routes the peers.
    allowedIPsAsRoutes = false;
    # Platform voters and plat-home share this list; plat-home adds the one
    # home peer, since it must initiate. The cloud voters dial pite.
    peers = lib.optional (homePeers.homePeer.wgPublicKey != null) (
      {
        publicKey = homePeers.homePeer.wgPublicKey;
        allowedIPs = ["${homePeers.homePeer.wgAddress}/32"];
      }
      // lib.optionalAttrs behindNat {
        endpoint = "192.168.5.9:51821";
        persistentKeepalive = 25;
      }
    );
  };

  networking.firewall = {
    # pite's public side has no WAN forward, but keep the home-internal test
    # path open; the cloud voters need it inbound.
    allowedUDPPorts = lib.optional (!behindNat) 51821;
    # Pite scrapes node-exporter across the tunnel.
    interfaces.wg-home.allowedTCPPorts = [9100];
    # Alloy pod -> node-exporter on the same node; cross-node scrapes arrive
    # on wg-plat (the k3s node identity), and KSM reaches the API VIP.
    interfaces.cni0.allowedTCPPorts = [6443 9100 10250];
    interfaces.wg-plat.allowedTCPPorts = [2379 2380 6443 9100 10250];
  };
}

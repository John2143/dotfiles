# Direction: pite dials every voter. The cloud voters are reached on
# publicIPv4:51821; plat-home is reached on the home LAN at
# 192.168.5.50:51821. The home router permits pite -> LAN new connections but
# not the reverse, so plat-home cannot be the initiator. The platform side
# never initiates and learns pite's endpoint from pite's handshake.
{
  config,
  lib,
  ...
}: let
  homePeers = import ./wg-home-peers.nix;
  self = config.custom.platform;
in {
  networking.wireguard.useNetworkd = false;

  networking.wireguard.interfaces.wg-home = {
    ips = ["${self.wgHomeAddress}/24"];
    listenPort = 51821;
    privateKeyFile = "/var/lib/wireguard/wg-home.key";
    generatePrivateKeyFile = true;
    # The /24 on the interface already routes the peers.
    allowedIPsAsRoutes = false;
    # Keep the list identical on all three voters: one home peer, no endpoint.
    peers = lib.optional (homePeers.homePeer.wgPublicKey != null) {
      publicKey = homePeers.homePeer.wgPublicKey;
      allowedIPs = ["${homePeers.homePeer.wgAddress}/32"];
    };
  };

  networking.firewall = {
    # The cloud voters need it inbound from the provider; plat-home needs it
    # for pite on the LAN. The home router does not forward it from the WAN.
    allowedUDPPorts = [51821];
    # Pite scrapes node-exporter across the tunnel.
    interfaces.wg-home.allowedTCPPorts = [9100];
    # Alloy pod -> node-exporter on the same node; cross-node scrapes arrive
    # on wg-plat (the k3s node identity), and KSM reaches the API VIP.
    interfaces.cni0.allowedTCPPorts = [6443 9100 10250];
    interfaces.wg-plat.allowedTCPPorts = [2379 2380 6443 9100 10250];
  };
}

# The home side of the wg-home link has two peers, both terminated at home.
# The platform voters' own entries live in nodes.nix (wgHomeAddress/
# wgHomePublicKey); every voter has a peer entry for each of these.
#
#   pite      (10.97.0.1)  dials the two cloud voters; metrics and the
#                          node-exporter scrapes. Its public key is null until
#                          pite's first deploy prints it.
#   router    (10.98.0.1)  the home MikroTik's wg-platform interface, UDP
#                          51821. The voters dial it; it carries the home
#                          LAN services the platform uses (SeaweedFS S3,
#                          Temporal, Typesense) and holds the allow rules.
#
# plat-home has no wg-home interface: it is on the home LAN already.
{
  homePeer = {
    name = "pite";
    wgAddress = "10.97.0.1";
    wgPublicKey = "GMxTSk0fbnFX6KqgxHJvatIkS86i74jw09+7f0+1oTo=";
  };

  routerPeer = {
    name = "router";
    wgAddress = "10.98.0.1";
    wgPublicKey = "O/JABV32szSu16LSdY9Ehga01QUObKzy/BrA2cTsfXk=";
    # Verizon CR1000B (108.56.153.222) DMZ-hosts everything to the MikroTik,
    # whose input chain accepts UDP 51821 ("wireguard platform access").
    endpoint = "108.56.153.222";
    # Only the services the platform may reach, each a /32 so the route is
    # explicit. The router's forward chain is the allow list
    # ("wg: platform -> ..."), then "wg: platform deny tunnel traffic not
    # allowed above"; nothing else on the LAN is routable through this peer.
    allowedIPs = [
      "192.168.6.31/32" # SeaweedFS S3 (seaweedfs-s3-lan)
      "192.168.6.20/32" # Temporal frontend
      "192.168.6.34/32" # Typesense
    ];
    persistentKeepalive = 25;
  };
}

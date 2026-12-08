# The home side of the wg-home link: pite. The platform voters' own entries
# live in nodes.nix (wgHomeAddress/wgHomePublicKey); there is exactly one home
# peer, and every voter has a peer entry for it.
#
# Direction: pite dials the two cloud voters, and plat-home dials pite (pite
# cannot dial into the home NAT). The public key is null until pite's first
# deploy prints it.
{
  homePeer = {
    name = "pite";
    wgAddress = "10.97.0.1";
    wgPublicKey = "GMxTSk0fbnFX6KqgxHJvatIkS86i74jw09+7f0+1oTo=";
  };
}

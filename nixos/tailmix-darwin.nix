{
  imports = [./modules/tailmix-darwin.nix ./modules/ewan-vm.nix];

  services.tailmix = {
    enable = true;
    profiles = ["home" "plat" "ewan"];
    routeAcceptAllProfiles = ["ewan"];
    # Home first, so a name on both tailnets means the home host.
    searchDomains = ["ts.2143.me" "ts.cloud.2143.me"];
  };
}

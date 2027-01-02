{
  imports = [./modules/tailmix-linux.nix ./modules/ewan-vm.nix];

  services.tailmix = {
    enable = true;
    profiles = ["home" "plat" "ewan"];
    routeAcceptAllProfiles = ["ewan"];
    # k3s sends pod DNS to 100.100.100.100, so it must resolve public names too.
    defaultDnsProfile = "home";
    # Home first, so a name on both tailnets means the home host.
    searchDomains = ["ts.2143.me" "ts.cloud.2143.me"];
  };
}

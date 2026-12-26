{
  imports = [./modules/tailmix-darwin.nix];

  services.tailmix = {
    enable = true;
    profiles = ["home" "plat"];
  };
}

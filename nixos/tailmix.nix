{
  imports = [./modules/tailmix-linux.nix];

  services.tailmix = {
    enable = true;
    profiles = ["home" "plat"];
  };
}

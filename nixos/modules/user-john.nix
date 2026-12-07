{
  #config,
  inputs,
  pkgs,
  pkgs-stable,
  compName,
  ...
}: let
  unfreePackages = with pkgs; [
  ];
in {
  # Define a user account. Don't forget to set a password with ‘passwd’.
  users.groups.plugdev = {};

  users.users.john = {
    isNormalUser = true;
    extraGroups = [
      "wheel" # to use sudo
      "networkmanager" # to manage network connections
      "input" # to access input devices
      "uinput" # for creating virtual input devices (autoclicker)
      "dialout" # for serial devices like Arduino
      "docker" # to use docker without sudo
      "ydotool" # can act as a virtual keyboard and mouse
      "seat" # used for login with lemurs
      "video" # to access video devices
      "audio" # to access audio devices
      "lp" # to access printers
      "scanner" # to access scanners
      "plugdev" # debug probes (J-Link, ST-LINK, etc.)
    ];
    initialPassword = "john";
    shell = pkgs.fish;
    packages = [
    ];
  };
  security.sudo.wheelNeedsPassword = false;

  home-manager = {
    useGlobalPkgs = true;
    useUserPackages = true;
    backupFileExtension = "hm-backup";
    # home-manager uses extraSpecialArgs instead of specialArgs, but it does the same thing
    extraSpecialArgs = {
      inherit inputs;
      pkgs-stable = pkgs-stable;
      compName = compName;
    };
    #sharedModles = [
    #inputs.sops-nix.homeManagerModles.sops
    #];
  };
}

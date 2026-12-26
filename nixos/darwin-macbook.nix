{
  lib,
  pkgs,
  pkgs-stable,
  pkgs-master,
  inputs,
  compName,
  sshKeys,
  ...
}: {
  nixpkgs.hostPlatform = "aarch64-darwin";

  nix.settings = {
    experimental-features = ["nix-command" "flakes"];
    max-jobs = 8;
    cores = 2;
    http-connections = 50;
    auto-optimise-store = true;
    keep-outputs = true;
    keep-derivations = true;
    extra-substituters = [
      "https://cache.numtide.com"
      "https://claude-code.cachix.org"
      "https://nix-community.cachix.org"
    ];
    extra-trusted-public-keys = [
      "niks3.numtide.com-1:DTx8wZduET09hRmMtKdQDxNNthLQETkc/yaX7M4qK0g="
      "claude-code.cachix.org-1:YeXf2aNu7UTX8Vwrze0za1WEDS+4DuI2kVeWEE4fsRk="
      "nix-community.cachix.org-1:mB9FSh9qf2dCimDSUo8Zy7bkq5CX+/rkCWyvRCYg3Fs="
    ];
  };

  nix.gc = {
    automatic = true;
    interval = {
      Weekday = 0;
      Hour = 3;
      Minute = 0;
    };
    options = "--delete-older-than 14d";
  };
  nix.registry.nixpkgs.flake = inputs.nixpkgs;

  networking.hostName = compName;
  networking.computerName = "John’s MacBook Pro";
  networking.localHostName = "Johns-MacBook-Pro";

  nixpkgs.config.allowUnfree = true;

  nixpkgs.overlays = [
    (final: prev: {
      desec-dns = final.callPackage ./packages/desec-dns.nix {};
    })
  ];

  _module.args.pkgs-stable = import inputs.nixpkgs-stable {
    inherit (pkgs.stdenv.hostPlatform) system;
    config = {allowUnfree = true;};
  };

  _module.args.pkgs-master = import inputs.nixpkgs-master {
    inherit (pkgs.stdenv.hostPlatform) system;
    config = {allowUnfree = true;};
  };

  environment.systemPackages = with pkgs; [
    git
    fish
    wget
    curl
    tmux
    vim
    btop
    tesseract
    inputs.agenix.packages.${pkgs.stdenv.hostPlatform.system}.default
    (import ./rustdesk-tunnel.nix {inherit pkgs;})
  ];

  programs.fish.enable = true;
  environment.shells = [pkgs.fish];

  # The daemon stays up for key-based logins from the other desktops, but
  # passwords are refused. A second (standard) account on this Mac otherwise
  # becomes a password-guessable SSH login on the LAN; keys live in
  # /etc/ssh/nix_authorized_keys.d/<user>, so none of that path needs PAM.
  # KbdInteractiveAuthentication must go off too: with UsePAM yes (macOS's
  # 100-macos.conf), pam_opendirectory would accept the same password there.
  services.openssh = {
    enable = true;
    extraConfig = ''
      PasswordAuthentication no
      KbdInteractiveAuthentication no
    '';
  };

  security.pam.services.sudo_local.touchIdAuth = true;

  programs.gnupg.agent = {
    enable = true;
    enableSSHSupport = true;
  };

  age.identityPaths = ["/Users/john/.ssh/age"];
  age.secrets =
    {
      llm-runtime-keys = {
        file = ../secrets/llm-runtime-keys.age;
        mode = "0400";
        owner = "john";
        group = "staff";
      };
      llm-admin-keys = {
        file = ../secrets/llm-admin-keys.age;
        mode = "0400";
        owner = "john";
        group = "staff";
      };
      # OMP MCP server config (server definitions + bearer tokens). Home-manager
      # links ~/.omp/agent/.mcp.json to it via nixos/modules/omp-config.nix.
      omp-mcp = {
        file = ../secrets/omp-mcp.json.age;
        mode = "0400";
        owner = "john";
        group = "staff";
      };
    }
    // lib.optionalAttrs (builtins.pathExists (toString ../secrets + "/forgejo-runner-mac.age")) {
      # Created after registering the Mac runner in Forgejo (docs/darwin-hosts.md).
      # Guarded so a rebuild before then still evaluates; the LaunchAgent in
      # home-macbook.nix enables itself once this secret exists.
      forgejo-runner-mac = {
        file = ../secrets/forgejo-runner-mac.age;
        mode = "0400";
        owner = "john";
        group = "staff";
      };
    };

  # cleanup = "none" and no --cleanup/--zap: the Tailscale.app bundle and any
  # other manually installed app must survive activation.
  homebrew = {
    enable = true;
    onActivation = {
      # Metadata refresh only: `onActivation.upgrade` stays false, so nix-darwin
      # still passes `--no-upgrade` and activation bumps no cask. Leaving this
      # off freezes Homebrew's cask index at the last manual `brew update`, and
      # an index that old 404s for any cask whose upstream deletes superseded
      # builds — fluxer dropped 2026.1112.200211, which is what failed the
      # 2026-12-12 activation with "Download failed ... 404" (~2 min after
      # `brew update` picked up 2026.1206.41017 the same cask installed clean).
      autoUpdate = true;
      cleanup = "none";
    };
    # `trusted = true` is required at tap level: Homebrew refuses untrusted
    # third-party taps during activation. The tap's DMG is Developer ID signed and
    # notarized — unlike nixpkgs' deskflow bundle, which is ad-hoc signed, so
    # every rebuild changes the cdhash and silently invalidates the Accessibility
    # grant (Apple TN3127).
    taps = [
      "peteonrails/voxtype"
      {
        name = "deskflow/tap";
        trusted = true;
      }
    ];
    casks = [
      "krita"
      "obs"
      "vlc"
      "dbeaver-community"
      "mongodb-compass"
      "maccy"
      "voxtype"
      "firefox"
      "discord"
      # Fluxer (chat.john.cloud.2143.me). The cask is the official notarised
      # universal build; nixpkgs' fluxer-bin is the Linux AppImage only.
      "fluxer"
      "prismlauncher"
      "deskflow"
      # PCB design for sunspot. nixpkgs' kicad is marked broken on Darwin; the
      # cask also links kicad-cli into /opt/homebrew/bin.
      "kicad"
      # Apple Mail needs a local IMAP/SMTP bridge for Proton Mail. nixpkgs'
      # `protonmail-bridge` is only the headless Go CLI (cmd/Desktop-Bridge,
      # Linux keyring libs); the signed app bundle and its privileged launcher
      # ship only in Proton's DMG, so this comes from the cask.
      "proton-mail-bridge"
    ];
    brews = [];
  };

  system.defaults = {
    dock = {
      autohide = true;
      autohide-delay = 0.0;
      autohide-time-modifier = 0.2;
      launchanim = false;
      orientation = "bottom";
      show-recents = false;
      static-only = true;
      tilesize = 36;
      mru-spaces = false;
      minimize-to-application = true;
    };
    finder = {
      AppleShowAllExtensions = false;
      AppleShowAllFiles = true;
      ShowPathbar = true;
      ShowStatusBar = true;
      FXDefaultSearchScope = "SCcf";
      FXPreferredViewStyle = "Nlsv";
      _FXShowPosixPathInTitle = true;
      FXEnableExtensionChangeWarning = false;
      QuitMenuItem = true;
    };
    NSGlobalDomain = {
      AppleShowAllExtensions = false;
      InitialKeyRepeat = 15;
      KeyRepeat = 2;
      NSAutomaticCapitalizationEnabled = false;
      NSAutomaticDashSubstitutionEnabled = false;
      NSAutomaticPeriodSubstitutionEnabled = false;
      NSAutomaticQuoteSubstitutionEnabled = false;
      NSAutomaticSpellingCorrectionEnabled = false;
      NSNavPanelExpandedStateForSaveMode = true;
      NSNavPanelExpandedStateForSaveMode2 = true;
      PMPrintingExpandedStateForPrint = true;
      PMPrintingExpandedStateForPrint2 = true;
      ApplePressAndHoldEnabled = false;
      NSWindowShouldDragOnGesture = true;
    };
    screencapture = {
      location = "~/Screenshots";
      type = "png";
      disable-shadow = true;
    };
    trackpad = {
      Clicking = true;
      TrackpadRightClick = true;
      TrackpadThreeFingerDrag = true;
    };
    menuExtraClock.Show24Hour = true;
    loginwindow.GuestEnabled = false;
  };

  # Personal Mac maps Caps Lock to Control. Do not set remapCapsLockToEscape
  # (the work Mac's setting) — the two conflict.
  system.keyboard = {
    enableKeyMapping = true;
    remapCapsLockToControl = true;
  };

  fonts.packages = with pkgs; [
    nerd-fonts.jetbrains-mono
    nerd-fonts.fira-code
    nerd-fonts.roboto-mono
  ];

  # One name for the direct link, whichever desktop the cable is plugged into:
  # both serve 10.66.0.1 on their spare NIC, so Deskflow can target a name
  # instead of an address. /etc/hosts is macOS's, so it is edited in place
  # rather than declared wholesale; any older `thunderbolt` line (10.99.0.1
  # before 2026-11-30) is dropped first so the name resolves to one address.
  #
  # It hangs off `postActivation` deliberately. nix-darwin's activate script
  # concatenates a fixed list of script names (preActivation, checks, etc,
  # homebrew, postActivation, ...) and never iterates the option, so a custom
  # `system.activationScripts.<name>` is accepted by the module system and then
  # silently never runs. postActivation is also the right phase: it runs after
  # nix-darwin has rewritten /etc.
  system.activationScripts.postActivation.text = ''
    mkdir -p /Users/john/Screenshots
    chown john:staff /Users/john/Screenshots

    if ! /usr/bin/grep -q '^10\.66\.0\.1[[:space:]]thunderbolt$' /etc/hosts; then
      /usr/bin/sed -i "" '/[[:space:]]thunderbolt$/d' /etc/hosts
      printf '10.66.0.1\tthunderbolt\n' >> /etc/hosts
    fi
  '';

  users.users.john = {
    name = "john";
    home = "/Users/john";
    uid = 501;
    shell = pkgs.fish;
    openssh.authorizedKeys.keys = sshKeys;
  };

  home-manager = {
    useGlobalPkgs = true;
    useUserPackages = true;
    backupFileExtension = "hm-backup";
    extraSpecialArgs = {inherit inputs pkgs-stable pkgs-master compName;};
    users.john = import ./home-macbook.nix;
  };

  system.primaryUser = "john";
  system.stateVersion = 7;
}

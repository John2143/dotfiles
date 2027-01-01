# Shared options for the tailmix multi-tailnet daemon. Platform-specific
# service definitions live in tailmix-linux.nix and tailmix-darwin.nix so the
# NixOS and nix-darwin module systems never evaluate each other's options.
{
  lib,
  pkgs,
  ...
}: {
  options.services.tailmix = {
    enable = lib.mkEnableOption "tailmix multi-tailnet daemon";

    package = lib.mkOption {
      type = lib.types.package;
      default = pkgs.callPackage ../packages/tailmix.nix {};
      description = "tailmix package to run.";
    };

    tunName = lib.mkOption {
      type = lib.types.str;
      default = if pkgs.stdenv.hostPlatform.isDarwin then "utun" else "tailscale0";
      description = "Host TUN interface name.";
    };

    profiles = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [];
      description = "tailmix profile names to ensure after the daemon starts.";
    };

    defaultDnsProfile = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      description = ''
        Profile whose tailnet DNS policy answers names no tailnet owns, imported
        with accept-all while that profile runs. Without one, 100.100.100.100
        returns SERVFAIL for public names.
      '';
    };

    searchDomains = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [];
      description = "Search domains for short host names, in order. Replaces the list in tailmix's state; empty clears it.";
    };

    routeAcceptAllProfiles = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [];
      description = ''
        Profiles whose advertised IP routes are accepted wholesale, re-asserted
        with "tailmix routes set --accept-all=true" every time tailmix-profiles
        runs. Profiles not listed accept no subnet routes.
      '';
    };

    extraFlags = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [];
      description = "Additional flags passed to tailmixd.";
    };

    homeExtraHosts = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [
        "home.ts.2143.me"
        "files-ui.ts.2143.me"
        "longhorn.ts.2143.me"
        "argocd.ts.2143.me"
        "immich.ts.2143.me"
        "cameras.ts.2143.me"
        "cams.ts.2143.me"
        "temporal.ts.2143.me"
        "unifi.ts.2143.me"
        "openbao.ts.2143.me"
        "stalwart.ts.2143.me"
        "mail.ts.2143.me"
        "registry.ts.2143.me"
        "grafana.ts.2143.me"
        "btcpay.ts.2143.me"
        "pbx.ts.2143.me"
        "ava.ts.2143.me"
        "big-oil.ts.2143.me"
        "music.ts.2143.me"
        "rots-replays.ts.2143.me"
        "book.aross.studio"
      ];
      description = "Headscale home extra_records names that tailmix MagicDNS cannot serve; mapped to 192.168.6.6.";
    };
  };
}

{
  config,
  lib,
  pkgs,
  ...
}: let
  cfg = config.services.tailmix;
  stateDir = "/var/lib/tailmix";

  daemonFlags = [
    "-state=${stateDir}/state.json"
    "-socket-dir=/var/run/tailmix"
    "-tun-name=${cfg.tunName}"
    "-auto-update=false"
    "-log-upload=false"
  ] ++ cfg.extraFlags;

  ensureProfiles = lib.concatStringsSep "\n" (map (name: ''
      list=$(tailmix profiles list --json) || {
        echo "tailmix: cannot list profiles" >&2
        exit 1
      }
      if ! printf '%s' "$list" | jq -e --arg n ${lib.escapeShellArg name} '.profiles | any(.name == $n)' >/dev/null; then
        tailmix profiles add ${lib.escapeShellArg name} || exit 1
      fi
    '') cfg.profiles);

  profileScript = ''
    ready=false
    for _ in $(seq 1 150); do
      if tailmix status --json >/dev/null 2>&1; then
        ready=true
        break
      fi
      sleep 0.2
    done
    if [ "$ready" != true ]; then
      echo "tailmix: daemon did not become ready" >&2
      exit 1
    fi
    ${ensureProfiles}
    ${lib.concatStringsSep "\n" (map (name: "tailmix routes set --profile ${lib.escapeShellArg name} --accept-all=true") cfg.routeAcceptAllProfiles)}
    ${lib.optionalString (cfg.defaultDnsProfile != null) ''
      # Import the profile's DNS policy instead of binding "." exactly. An exact
      # root binding fails closed while the profile is down, which at boot also
      # blocks the control-server lookup the profile needs to come up: tailmixd
      # captures all DNS and SERVFAILs it before the profile connects. An
      # accept-all import is withdrawn when the profile is unavailable, so
      # networking.nameservers answers until the tailnet is running again.
      tailmix dns routes unbind . --profile ${lib.escapeShellArg cfg.defaultDnsProfile} || true
      tailmix dns routes set --profile ${lib.escapeShellArg cfg.defaultDnsProfile} --accept-all=true
    ''}
    ${
      if cfg.searchDomains == []
      then "tailmix dns search clear"
      else "tailmix dns search set ${lib.escapeShellArgs cfg.searchDomains}"
    }
  '';
in {
  imports = [./tailmix-common.nix];

  config = lib.mkIf cfg.enable {
    environment.systemPackages = [cfg.package];

    # Headscale home extra_records are not projected by tailmix MagicDNS.
    networking.extraHosts = lib.concatMapStrings (name: "192.168.6.6 ${name}\n") cfg.homeExtraHosts;

    systemd.services.tailmixd = {
      description = "Tailmix multi-tailnet networking daemon";
      documentation = ["https://github.com/maisem/tailmix"];
      wantedBy = ["multi-user.target"];
      wants = ["network-online.target"];
      after =
        ["network-online.target"]
        ++ lib.optional config.networking.networkmanager.enable "NetworkManager-wait-online.service";
      stopIfChanged = false;
      # Without openresolv here, tailmixd runs systemd's resolvconf shim, which
      # rejects its arguments, and applies no DNS configuration at all.
      path =
        [pkgs.procps pkgs.getent pkgs.kmod]
        ++ lib.optional config.networking.resolvconf.enable config.networking.resolvconf.package;
      serviceConfig = {
        Type = "simple";
        ExecStart = "${lib.getExe' cfg.package "tailmixd"} ${lib.escapeShellArgs daemonFlags}";
        Restart = "on-failure";
        RestartSec = "5s";
        StateDirectory = "tailmix";
        StateDirectoryMode = "0700";
        RuntimeDirectory = "tailmix";
        RuntimeDirectoryMode = "0755";
      };
    };

    systemd.services.tailmix-profiles = lib.mkIf (cfg.profiles != []) {
      description = "Ensure tailmix profiles exist";
      wantedBy = ["multi-user.target"];
      after = ["tailmixd.service"];
      requires = ["tailmixd.service"];
      path = [cfg.package pkgs.jq pkgs.coreutils];
      script = profileScript;
      serviceConfig = {
        Type = "oneshot";
        RemainAfterExit = true;
      };
    };
  };
}

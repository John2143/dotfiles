{
  config,
  lib,
  pkgs,
  ...
}: let
  cfg = config.services.tailmix;
  stateDir = "/Library/Application Support/tailmix/state";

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
    ${
      if cfg.searchDomains == []
      then "tailmix dns search clear"
      else "tailmix dns search set ${lib.escapeShellArgs cfg.searchDomains}"
    }
  '';

  hostsEntries = lib.concatMapStrings (name: "  /bin/echo ${lib.escapeShellArg "192.168.6.6 ${name}"}\n") cfg.homeExtraHosts;
in {
  imports = [./tailmix-common.nix];

  config = lib.mkIf cfg.enable {
    environment.systemPackages = [cfg.package];

    # launchd activation runs after preActivation, so the directories must
    # exist before the daemons start. /etc is rewritten later in activation;
    # the hosts entries are appended in postActivation, alongside the existing
    # thunderbolt entry.
    system.activationScripts.preActivation.text = lib.mkAfter ''
      /bin/mkdir -p ${lib.escapeShellArg stateDir} /var/run/tailmix
      /usr/sbin/chown root:wheel ${lib.escapeShellArg stateDir} /var/run/tailmix
      /bin/chmod 0700 ${lib.escapeShellArg stateDir}
      /bin/chmod 0755 /var/run/tailmix
    '';

    system.activationScripts.postActivation.text = lib.mkAfter ''
      /usr/bin/sed -i "" '/^# BEGIN tailmix-home-records$/,/^# END tailmix-home-records$/d' /etc/hosts
      ${
        lib.optionalString (cfg.homeExtraHosts != []) ''
          {
            /bin/echo '# BEGIN tailmix-home-records'
            ${hostsEntries}
            /bin/echo '# END tailmix-home-records'
          } >> /etc/hosts
        ''
      }
    '';

    # `command` (not raw ProgramArguments) so nix-darwin wraps it in
    # /bin/wait4path /nix/store. /nix is an encrypted volume mounted by
    # org.nixos.darwin-store after boot; without the wait launchd tries to
    # spawn the store binary too early, records EX_CONFIG and never retries.
    launchd.daemons.tailmixd = {
      command = "${cfg.package}/bin/tailmixd ${lib.escapeShellArgs daemonFlags}";
      serviceConfig = {
        Label = "io.github.maisem.tailmixd";
        RunAtLoad = true;
        KeepAlive = true;
        ProcessType = "Interactive";
        StandardOutPath = "/var/log/tailmixd.log";
        StandardErrorPath = "/var/log/tailmixd.log";
      };
    };

    launchd.daemons.tailmix-profiles = lib.mkIf (cfg.profiles != []) {
      path = [cfg.package pkgs.jq pkgs.coreutils];
      script = profileScript;
      serviceConfig = {
        Label = "io.github.maisem.tailmix-profiles";
        RunAtLoad = true;
        KeepAlive = false;
        ProcessType = "Background";
        StandardOutPath = "/var/log/tailmix-profiles.log";
        StandardErrorPath = "/var/log/tailmix-profiles.log";
      };
    };
  };
}

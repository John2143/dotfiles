# Transactional NixOS iptables firewall scripts.
#
# Replaces the generated ExecStart/ExecReload/ExecStop of firewall.service
# (nixpkgs services/networking/firewall-iptables.nix) with per-address-family
# versions:
#
#   - IPv4 and IPv6 are built, verified, rolled back and stopped independently,
#     so a failure or interrupt on one family cannot leave the other half-done.
#   - Every rule gets the xtables lock wait (-w), including upstream bare lines
#     and the custom extraCommands/extraStopCommands blocks (which are run once
#     per family with the other family's binary replaced by a no-op).
#   - Reload snapshots each family, publishes the nixos-drop fail-closed guard,
#     builds the new ruleset, verifies one nixos-fw jump and a non-empty chain,
#     and only then removes nixos-drop. Any failure or signal restores that
#     family's snapshot before removing the guard; if the restore cannot be
#     verified the guard stays in place (fail-closed), never fail-open.
#   - Stop removes all nixos-drop jumps/chain, all nixos-fw jumps, and the
#     rpfilter jump per family, running extraStopCommands even if an earlier
#     cleanup step failed; a trap retries cleanup on interruption.
#
# Because extraCommands/extraStopCommands are executed once per family with the
# other family's binaries as no-ops, they must contain only iptables/ip6tables
# rule commands (which is what the NixOS firewall options intend).
#
# This module copies the rule-set generation from nixpkgs' iptables firewall
# module (unstable rev 23bf328 at the time of writing). If nixpkgs grows a new
# firewall-start rule/option, mirror it in rulesFor below.
{
  config,
  lib,
  pkgs,
  ...
}: let
  cfg = config.networking.firewall;
  inherit (config.boot.kernelPackages) kernel;

  kernelHasRPFilter =
    ((kernel.config.isEnabled or (x: false)) "IP_NF_MATCH_RPFILTER")
    || (kernel.features.netfilterRPFilter or false);

  enableIPv6 = config.networking.enableIPv6;
  families = ["4"] ++ lib.optional enableIPv6 "6";

  binFor = fam:
    if fam == "4"
    then "iptables"
    else "ip6tables";

  # Rule text for one family, matching the upstream firewall-start template
  # with literal per-family commands and -w on every invocation. The final
  # reflexive rules and INPUT jump are added after extraCommands in
  # buildFamilies below.
  rulesFor = fam: let
    bin = binFor fam;
    b = args: "${bin} -w ${args}";
    is4 = fam == "4";
    is6 = fam == "6";
  in
    lib.concatStringsSep "\n" (
      [
        "while ${bin} -w -D INPUT -j nixos-fw 2>/dev/null; do :; done"
        "for chain in nixos-fw nixos-fw-accept nixos-fw-log-refuse nixos-fw-refuse; do"
        "  ${bin} -w -F \"$chain\" 2>/dev/null || true"
        "  ${bin} -w -X \"$chain\" 2>/dev/null || true"
        "done"
        (b "-N nixos-fw-accept")
        (b "-A nixos-fw-accept -j ACCEPT")
        (b "-N nixos-fw-refuse")
      ]
      ++ (
        if cfg.rejectPackets
        then [
          (b "-A nixos-fw-refuse -p tcp ! --syn -j REJECT --reject-with tcp-reset")
          (b "-A nixos-fw-refuse -j REJECT")
        ]
        else [
          (b "-A nixos-fw-refuse -j DROP")
        ]
      )
      ++ [
        (b "-N nixos-fw-log-refuse")
      ]
      ++ lib.optionals cfg.logRefusedConnections [
        (b "-A nixos-fw-log-refuse -p tcp --syn -j LOG --log-level info --log-prefix \"refused connection: \"")
      ]
      ++ lib.optionals (cfg.logRefusedPackets && !cfg.logRefusedUnicastsOnly) [
        (b "-A nixos-fw-log-refuse -m pkttype --pkt-type broadcast -j LOG --log-level info --log-prefix \"refused broadcast: \"")
        (b "-A nixos-fw-log-refuse -m pkttype --pkt-type multicast -j LOG --log-level info --log-prefix \"refused multicast: \"")
      ]
      ++ [
        (b "-A nixos-fw-log-refuse -m pkttype ! --pkt-type unicast -j nixos-fw-refuse")
      ]
      ++ lib.optionals cfg.logRefusedPackets [
        (b "-A nixos-fw-log-refuse -j LOG --log-level info --log-prefix \"refused packet: \"")
      ]
      ++ [
        (b "-A nixos-fw-log-refuse -j nixos-fw-refuse")
        (b "-N nixos-fw")
        (b "-t mangle -D PREROUTING -j nixos-fw-rpfilter 2>/dev/null || true")
        (b "-t mangle -F nixos-fw-rpfilter 2>/dev/null || true")
        (b "-t mangle -X nixos-fw-rpfilter 2>/dev/null || true")
      ]
      ++ lib.optionals (kernelHasRPFilter && cfg.checkReversePath != false) (
        [
          (b "-t mangle -N nixos-fw-rpfilter 2>/dev/null || true")
          (b "-t mangle -A nixos-fw-rpfilter -m rpfilter --validmark ${
            lib.optionalString (cfg.checkReversePath == "loose") "--loose"
          } -j RETURN")
        ]
        ++ lib.optionals is4 [
          (b "-t mangle -A nixos-fw-rpfilter -p udp --sport 67 --dport 68 -j RETURN")
          (b "-t mangle -A nixos-fw-rpfilter -s 0.0.0.0 -d 255.255.255.255 -p udp --sport 68 --dport 67 -j RETURN")
        ]
        ++ lib.optionals cfg.logReversePathDrops [
          (b "-t mangle -A nixos-fw-rpfilter -j LOG --log-level info --log-prefix \"rpfilter drop: \"")
        ]
        ++ [
          (b "-t mangle -A nixos-fw-rpfilter -j DROP")
          (b "-t mangle -A PREROUTING -j nixos-fw-rpfilter")
        ]
      )
      ++ lib.concatMap (iface: [(b "-A nixos-fw -i ${iface} -j nixos-fw-accept")]) cfg.trustedInterfaces
      ++ [
        (b "-A nixos-fw -m conntrack --ctstate ESTABLISHED,RELATED -j nixos-fw-accept")
      ]
      ++ lib.concatLists (
        lib.mapAttrsToList (
          iface: ifaceCfg:
            map (port:
              b "-A nixos-fw -p tcp --dport ${toString port} -j nixos-fw-accept ${
                lib.optionalString (iface != "default") "-i ${iface}"
              }")
            ifaceCfg.allowedTCPPorts
        )
        cfg.allInterfaces
      )
      ++ lib.concatLists (
        lib.mapAttrsToList (
          iface: ifaceCfg:
            map (range:
              b "-A nixos-fw -p tcp --dport ${toString range.from}:${toString range.to} -j nixos-fw-accept ${
                lib.optionalString (iface != "default") "-i ${iface}"
              }")
            ifaceCfg.allowedTCPPortRanges
        )
        cfg.allInterfaces
      )
      ++ lib.concatLists (
        lib.mapAttrsToList (
          iface: ifaceCfg:
            map (port:
              b "-A nixos-fw -p udp --dport ${toString port} -j nixos-fw-accept ${
                lib.optionalString (iface != "default") "-i ${iface}"
              }")
            ifaceCfg.allowedUDPPorts
        )
        cfg.allInterfaces
      )
      ++ lib.concatLists (
        lib.mapAttrsToList (
          iface: ifaceCfg:
            map (range:
              b "-A nixos-fw -p udp --dport ${toString range.from}:${toString range.to} -j nixos-fw-accept ${
                lib.optionalString (iface != "default") "-i ${iface}"
              }")
            ifaceCfg.allowedUDPPortRanges
        )
        cfg.allInterfaces
      )
      ++ lib.optionals (is4 && cfg.allowPing) [
        (b "-A nixos-fw -p icmp --icmp-type echo-request ${
          lib.optionalString (cfg.pingLimit != null) "-m limit ${cfg.pingLimit} "
        }-j nixos-fw-accept")
      ]
      ++ lib.optionals is6 [
        (b "-A nixos-fw -p icmpv6 --icmpv6-type redirect -j DROP")
        (b "-A nixos-fw -p icmpv6 --icmpv6-type 139 -j DROP")
        (b "-A nixos-fw -p icmpv6 -j nixos-fw-accept")
        (b "-A nixos-fw -d fe80::/64 -p udp --dport 546 -j nixos-fw-accept")
      ]
    );

  buildFamilies = let
    mkBuild = fam: let
      bin = binFor fam;
    in ''
      build_family_${fam}() {
        (
          set -e
      ${rulesFor fam}
          run_extra_commands ${fam}
          ${bin} -w -A nixos-fw -j nixos-fw-log-refuse
          ${bin} -w -A INPUT -j nixos-fw
        )
      }
    '';
  in ''
    ${mkBuild "4"}
    ${mkBuild "6"}

    build_family() {
      case "$1" in
        4) build_family_4 ;;
        6) build_family_6 ;;
        *) return 1 ;;
      esac
    }
  '';

  common = builtins.readFile ./firewall-reload-safety/common.sh.in;
  mkScript = name: body: let
    text =
      "#!${pkgs.runtimeShell}\n"
      + (lib.replaceStrings
        [
          "@@MKTEMP@@"
          "@@RM@@"
          "@@BASH@@"
          "@@FAMILIES@@"
          "@@EXTRA_COMMANDS@@"
          "@@EXTRA_STOP_COMMANDS@@"
          "@@BUILD_FAMILIES@@"
        ]
        [
          "${pkgs.coreutils}/bin/mktemp"
          "${pkgs.coreutils}/bin/rm"
          "${pkgs.runtimeShell}"
          (lib.concatStringsSep " " families)
          cfg.extraCommands
          cfg.extraStopCommands
          buildFamilies
        ]
        common)
      + "\n"
      + body;
  in "${pkgs.writeScriptBin name text}/bin/${name}";

  startScript = mkScript "firewall-start" (builtins.readFile ./firewall-reload-safety/start.sh.in);
  reloadScript = mkScript "firewall-reload" (builtins.readFile ./firewall-reload-safety/reload.sh.in);
  stopScript = mkScript "firewall-stop" (builtins.readFile ./firewall-reload-safety/stop.sh.in);
in {
  config = lib.mkIf (cfg.enable && cfg.backend == "iptables") {
    systemd.services.firewall.serviceConfig = {
      ExecStart = lib.mkForce "@${startScript} firewall-start";
      ExecReload = lib.mkForce "@${reloadScript} firewall-reload";
      ExecStop = lib.mkForce "@${stopScript} firewall-stop";
    };
  };
}

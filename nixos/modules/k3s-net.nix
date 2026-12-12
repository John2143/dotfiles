# k3s node networking in one place: node-ip derivation (including MAC-derived
# EUI-64), the dual-stack cluster CIDRs, tls-sans, crash-recovery tuning and the
# sysctls every node needs. Hosts declare `custom.k3sNet` and nothing else.
#
# Hosts whose LAN addresses are dynamic set `autoNodeIp`: SLAAC temporary
# addresses rotate (and the LAN is gaining a routed global /64), so no
# --node-ip flag is passed; an ExecStartPre picks the address at k3s start from
# the host's own interfaces and writes it to a k3s config drop-in.
{
  config,
  lib,
  pkgs,
  ...
}: let
  cfg = config.custom.k3sNet;

  # lib.toHexString is uppercase and does not zero-pad, so normalise first.
  hex = n: let
    s = lib.toLower (lib.toHexString n);
  in
    if lib.stringLength s == 1 then "0" + s else s;

  # EUI-64 interface identifier: flip the U/L bit, insert ff:fe.
  # "98:b7:85:23:48:90" -> "9ab7:85ff:fe23:4890"
  eui64 = prefix: mac: let
    o = map (h: lib.fromHexString h) (lib.splitString ":" (lib.toLower mac));
    iid = [
      (lib.bitXor (lib.elemAt o 0) 2)
      (lib.elemAt o 1)
      (lib.elemAt o 2)
      255
      254
      (lib.elemAt o 3)
      (lib.elemAt o 4)
      (lib.elemAt o 5)
    ];
    word = i: hex (lib.elemAt iid (i * 2)) + hex (lib.elemAt iid (i * 2 + 1));
  in
    prefix + lib.concatMapStringsSep ":" word [ 0 1 2 3 ];

  ipv6 =
    if cfg.ipv6Mac != null
    then eui64 cfg.ipv6Prefix cfg.ipv6Mac
    else cfg.ipv6;

  # k3s reads <configPath>.d/*.yaml in name order after the config file itself,
  # and defaults configPath to /etc/rancher/k3s/config.yaml.
  dropinDir =
    if config.services.k3s.configPath != null
    then "${config.services.k3s.configPath}.d"
    else "/etc/rancher/k3s/config.yaml.d";

  # "fd00:1::" -> "fd00:1:" (and "fd00:1:" stays "fd00:1:"). `ip` prints
  # addresses in compressed form, so a matching address starts with the prefix
  # text up to and including its last colon.
  v6Match = lib.removeSuffix ":" (lib.removeSuffix "::" cfg.ipv6Prefix) + ":";

  # Absolute store paths: ExecStartPre runs with a minimal PATH.
  nodeIp =
    pkgs.writeShellScript "k3s-node-ip" ''
      set -eu

      ip=${pkgs.iproute2}/bin/ip
      awk=${pkgs.gawk}/bin/awk
      mkdir=${pkgs.coreutils}/bin/mkdir
      mktemp=${pkgs.coreutils}/bin/mktemp
      mv=${pkgs.coreutils}/bin/mv
      sleep=${pkgs.coreutils}/bin/sleep
      chmod=${pkgs.coreutils}/bin/chmod

      dir=${lib.escapeShellArg dropinDir}
      v4prefix=${lib.escapeShellArg cfg.ipv4Prefix}
      v6prefix=${lib.escapeShellArg v6Match}

      v4=
      v6=
      tries=0
      while :; do
        if [ -z "$v4" ]; then
          v4=$({ $ip -4 -o addr show scope global || true; } \
            | $awk -v p="$v4prefix" '{ a = $4; sub(/\/.*/, "", a); if (index(a, p) == 1) { print a; exit } }')
        fi
        if [ -z "$v6" ]; then
          v6=$({ $ip -6 -o addr show scope global primary -deprecated -tentative || true; } \
            | $awk -v p="$v6prefix" '{ a = $4; sub(/\/.*/, "", a); if (index(a, p) == 1) { print a; exit } }')
        fi
        if [ -n "$v4" ] && [ -n "$v6" ]; then
          break
        fi
        if [ "$tries" -ge 60 ]; then
          echo "k3s-node-ip: no global IPv4 matching '$v4prefix' and no primary non-deprecated non-tentative global IPv6 matching '$v6prefix' after 60s; refusing to start k3s without a node-ip" >&2
          $ip -4 -o addr show scope global >&2 || true
          $ip -6 -o addr show scope global >&2 || true
          exit 1
        fi
        tries=$((tries + 1))
        $sleep 1
      done

      $mkdir -p "$dir"
      tmp=$($mktemp "$dir/.10-node-ip.XXXXXX")
      printf 'node-ip: "%s,%s"\n' "$v4" "$v6" > "$tmp"
      # World-readable like config.yaml: the k3s kubectl wrapper reads every drop-in
      # and warns "permission denied" for non-root users on a 0600 file.
      $chmod 0644 "$tmp"
      $mv -f "$tmp" "$dir/10-node-ip.yaml"
      echo "k3s-node-ip: node-ip $v4,$v6 -> $dir/10-node-ip.yaml"
    '';

  common =
    ["--kubelet-arg=allowed-unsafe-sysctls=net.ipv4.ip_forward,net.ipv6.conf.all.forwarding"]
    ++ lib.optional (cfg.systemReserved != null) "--kubelet-arg=system-reserved=${cfg.systemReserved}"
    ++ map (l: "--node-label=${l}") cfg.nodeLabels
    ++ lib.optional (cfg.ipv4 != null) "--node-ip=${cfg.ipv4},${ipv6}";

  server =
    [
      "--disable=servicelb"
      "--cluster-cidr=${cfg.clusterCidr}"
      "--service-cidr=${cfg.serviceCidr}"
      "--flannel-ipv6-masq"
      "--etcd-expose-metrics"
      "--kube-apiserver-arg=default-not-ready-toleration-seconds=40"
      "--kube-apiserver-arg=default-unreachable-toleration-seconds=40"
      "--kube-controller-manager-arg=node-monitor-grace-period=20s"
      "--kube-controller-manager-arg=node-monitor-period=2s"
      "--kube-controller-manager-arg=node-cidr-mask-size-ipv4=24"
      "--kube-controller-manager-arg=node-cidr-mask-size-ipv6=64"
    ]
    ++ map (n: "--tls-san=${n}") (lib.unique (
      ["${config.networking.hostName}.local" cfg.apiVip]
      ++ lib.optional (cfg.ipv4 != null) cfg.ipv4
      ++ map (n: "${n}.local") cfg.serverNames
      ++ cfg.extraTlsSans
    ));
in {
  options.custom.k3sNet = {
    ipv4 = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      description = "LAN IPv4 of this node, or null to leave --node-ip unset (k3s autodetects; agents only).";
    };
    ipv6 = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      description = "Explicit IPv6 node address. Alternative to ipv6Mac.";
    };
    ipv6Mac = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      description = "NIC MAC whose EUI-64 form under ipv6Prefix becomes the IPv6 node address.";
    };
    ipv6Prefix = lib.mkOption {
      type = lib.types.str;
      default = "fd00:1::";
      description = "Prefix the router advertises; the EUI-64 IID is appended to it. With autoNodeIp it also selects which global IPv6 counts as the node address (the trailing \"::\" is stripped for the match).";
    };
    ipv4Prefix = lib.mkOption {
      type = lib.types.str;
      default = "192.168.5.";
      description = "With autoNodeIp, the prefix of the LAN IPv4 that counts as the node address.";
    };
    autoNodeIp = lib.mkOption {
      type = lib.types.bool;
      default = false;
      description = ''
        Pick --node-ip at k3s start from this host's current addresses: the first
        global IPv4 starting with ipv4Prefix, and the first primary
        (non-temporary), non-deprecated, non-tentative global IPv6 starting with
        ipv6Prefix. Nothing host-specific is hard-coded; mutually exclusive with
        setting ipv4/ipv6/ipv6Mac explicitly.
      '';
    };
    apiVip = lib.mkOption {
      type = lib.types.str;
      default = "192.168.5.10";
      description = "MetalLB VIP the API server is reached on.";
    };
    serverNames = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = ["closet" "arch" "nas"];
      description = "Control-plane hostnames; each becomes a tls-san.";
    };
    clusterCidr = lib.mkOption {
      type = lib.types.str;
      default = "10.42.0.0/16,fd42:42:42::/56";
    };
    serviceCidr = lib.mkOption {
      type = lib.types.str;
      default = "10.43.0.0/16,fd42:42:43::/112";
    };
    systemReserved = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      description = "kubelet system-reserved, e.g. \"cpu=2,memory=3Gi\".";
    };
    nodeLabels = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [];
      description = "Registration-time node labels.";
    };
    extraTlsSans = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [];
    };
  };

  config = lib.mkMerge [
    {
      assertions = [
        {
          assertion = cfg.ipv4 == null || ipv6 != null;
          message = "custom.k3sNet: ipv4 is set without ipv6 or ipv6Mac — a dual-stack node needs both";
        }
        {
          assertion = !cfg.autoNodeIp || (cfg.ipv4 == null && cfg.ipv6 == null && cfg.ipv6Mac == null);
          message = "custom.k3sNet: autoNodeIp discovers node-ip at start, so it cannot be combined with a static ipv4, ipv6 or ipv6Mac — drop the static address(es)";
        }
      ];
      services.k3s.serverAddr = lib.mkDefault "https://${cfg.apiVip}:6443";
      services.k3s.extraFlags =
        common ++ lib.optionals (config.services.k3s.role == "server") server;
    }
    (lib.mkIf cfg.autoNodeIp {
      # Written imperatively at start (the addresses are not known at build
      # time) and left in place across restarts; k3s re-reads it each start.
      systemd.services.k3s.serviceConfig.ExecStartPre = lib.mkAfter [nodeIp];
    })
  ];
}

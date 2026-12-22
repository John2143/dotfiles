# btproxy — ESPHome-compatible Bluetooth proxy on a Linux host.
#
# Home Assistant talks to it through the ESPHome integration on the proxy port,
# so the HA pod keeps its own network namespace: no hostNetwork, no /run/dbus
# mount, and no second driver contending for the adapter. Connections (GATT
# read/write/notify) are proxied, which is what BLE mesh integrations such as
# amaran need.
#
# Backend "auto" runs the kernel backend unless bluetoothd is running, in which
# case it uses BlueZ over D-Bus and leaves BlueZ in charge of the adapter. That
# is the only option on arch and office, where BlueFerry needs bluetoothd.
{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.services.btproxy;

  args =
    [
      "-listen"
      ":${toString cfg.port}"
      "-backend"
      cfg.backend
    ]
    # Left out when the adapter is pinned by address: the wrapper supplies the
    # resolved index.
    ++ lib.optionals (cfg.adapterMac == "") [
      "-adapter"
      cfg.adapter
    ]
    ++ [
      "-name"
      cfg.name
    ]
    ++ lib.optionals (cfg.area != null) [
      "-area"
      cfg.area
    ]
    ++ lib.optionals (!cfg.mdns) [ "-mdns=false" ]
    # Only meaningful for the BlueZ backend; the kernel backend has no daemon
    # to restart.
    ++ lib.optionals (cfg.backend != "kernel") [
      "-bluetoothd-restart"
      "systemctl restart bluetooth"
    ];

  # btproxy takes an hciN index, not an address, and the index shifts when a
  # second radio is present, so resolve the configured address at start. Same
  # btmgmt lookup shared-configuration.nix uses to power a controller off.
  resolveAdapter = pkgs.writeShellApplication {
    name = "btproxy-adapter";
    runtimeInputs = [
      pkgs.bluez
      pkgs.gawk
    ];
    text = ''
      want="$1"
      shift
      idx=$(btmgmt info | awk -v want="$want" '
        /^hci[0-9]+:/ { i = $1; sub(/^hci/, "", i); sub(/:$/, "", i); next }
        /^[ \t]+addr / { if (toupper($2) == toupper(want)) { print i; exit } }
      ')
      if [ -z "$idx" ]; then
        echo "btproxy: no Bluetooth adapter with address $want" >&2
        exit 1
      fi
      exec ${cfg.package}/bin/btproxy -adapter "hci$idx" "$@"
    '';
  };

  # The wrapper takes the address, resolves it, and forwards the rest.
  execStart =
    if cfg.adapterMac == ""
    then "${cfg.package}/bin/btproxy ${lib.escapeShellArgs args}"
    else "${resolveAdapter}/bin/btproxy-adapter ${
      lib.escapeShellArgs ([ cfg.adapterMac ] ++ args)
    }";

  # Same shape as matter-server on big: allow only cluster sources, so the
  # proxy API is not reachable from the LAN.
  firewallRules = lib.concatMapStrings (src: ''
    iptables -w -A nixos-fw -p tcp -m tcp --dport ${toString cfg.port} -s ${src} -j nixos-fw-accept
  '') cfg.allowedSources;
in {
  options.services.btproxy = {
    enable = lib.mkEnableOption "btproxy, an ESPHome-compatible Bluetooth proxy";

    package = lib.mkPackageOption pkgs "btproxy" { };

    backend = lib.mkOption {
      type = lib.types.enum [
        "auto"
        "kernel"
        "bluez"
      ];
      default = "auto";
      description = ''
        Bluetooth backend. `auto` picks `kernel` unless `bluetoothd` is
        running, in which case it picks `bluez` and shares the adapter with it.
        `kernel` takes the adapter exclusively and refuses to start while
        `bluetoothd` runs.
      '';
    };

    adapter = lib.mkOption {
      type = lib.types.str;
      default = "hci0";
      description = ''
        Adapter to serve, or a comma-separated list. Ignored when `adapterMac`
        is set.
      '';
    };

    adapterMac = lib.mkOption {
      type = lib.types.str;
      default = "";
      example = "04:D3:B0:87:47:8A";
      description = ''
        Pin the adapter by Bluetooth address instead of by `hciN`. btproxy
        takes an index, and the index shifts when a second radio is present,
        so the address is resolved to an index with `btmgmt` at start. When
        set, this replaces `adapter`.
      '';
    };

    port = lib.mkOption {
      type = lib.types.port;
      default = 6053;
      description = "ESPHome API port Home Assistant connects to.";
    };

    name = lib.mkOption {
      type = lib.types.str;
      default = "btproxy-${config.networking.hostName}";
      description = ''
        Node name. Kept distinct from the host name so it does not collide with
        the host's own mDNS record.
      '';
    };

    area = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      description = "Suggested area Home Assistant assigns to the proxy.";
    };

    mdns = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = ''
        Advertise over mDNS. Harmless when Home Assistant runs in a pod, where
        mDNS discovery is unavailable and the proxy is added by address.
      '';
    };

    allowedSources = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ "10.42.0.0/16" ];
      description = ''
        Source CIDRs allowed to reach the proxy port. The k3s pod network is the
        default; add the node addresses when pod traffic arrives masqueraded.
      '';
    };
  };

  config = lib.mkIf cfg.enable {
    assertions = [
      {
        assertion = !(cfg.backend == "kernel" && config.hardware.bluetooth.enable);
        message = ''
          services.btproxy with backend = "kernel" needs the adapter to itself,
          but hardware.bluetooth.enable starts bluetoothd. Use backend = "auto"
          or "bluez" to share it, or disable hardware.bluetooth.
        '';
      }
    ];

    systemd.services.btproxy = {
      description = "btproxy, ESPHome-compatible Bluetooth proxy";
      documentation = [ "https://github.com/yuzi-co/btproxy" ];
      wantedBy = [ "multi-user.target" ];
      wants = [ "network-online.target" ];
      after = [
        "network-online.target"
        "bluetooth.service"
      ];
      serviceConfig = {
        ExecStart = execStart;
        Restart = "always";
        RestartSec = 5;

        # Mirrors the hardening of the upstream unit. The process stays root
        # because it needs the management socket (CAP_NET_ADMIN/CAP_NET_RAW)
        # and, on the BlueZ backend, D-Bus access.
        ConfigurationDirectory = "btproxy";
        ConfigurationDirectoryMode = "0700";
        ReadWritePaths = [ "/etc/btproxy" ];
        NoNewPrivileges = true;
        ProtectSystem = "strict";
        ProtectHome = true;
        PrivateTmp = true;
        ProtectKernelTunables = true;
        ProtectKernelModules = true;
        ProtectKernelLogs = true;
        ProtectControlGroups = true;
        RestrictNamespaces = true;
        RestrictRealtime = true;
        RestrictSUIDSGID = true;
        LockPersonality = true;
        MemoryDenyWriteExecute = true;
        SystemCallArchitectures = "native";
        # AF_UNIX: D-Bus. AF_NETLINK: interfaces, for mDNS. AF_BLUETOOTH: the
        # kernel's Bluetooth stack and the HCI monitor.
        RestrictAddressFamilies = [
          "AF_UNIX"
          "AF_INET"
          "AF_INET6"
          "AF_NETLINK"
          "AF_BLUETOOTH"
        ];
      };
    };

    networking.firewall.extraCommands = lib.mkAfter firewallRules;
  };
}

# CIFS mounts for the NAS, reached over Tailscale MagicDNS.
# Shares are lazy via x-systemd.automount so a missing NAS never blocks boot.
# Assumes agenix is loaded and secrets/smb-credentials.age is decryptable by this host.
#
# Ordering matters: `_netdev` puts these units after network-online.target, which
# during `nixos-rebuild switch` is reached while NetworkManager and tailscaled are
# being restarted — MagicDNS is not resolvable yet, the CIFS mount fails on
# "could not resolve address for nas.ts.2143.me", and switch-to-configuration
# counts that as a hard failure (exit 4). Ordering on tailscaled.service instead,
# plus `nofail`, makes a transient failure a warning rather than a failed switch.
#
# The mirror-image hazard is unmount, not mount. `x-systemd.idle-timeout=60`
# makes the automount stop the CIFS mount after 60 s idle; if any process still
# holds a file open there, umount fails "target is busy" (status 32) and the
# unit is left failed. The next switch-to-configuration then tries to stop that
# failed unit, waits out the 90 s stop timeout, and exits 4 — an activation
# failure caused by workload, not by configuration. Seen 2026-11-10 (odoo test
# runs with a cwd inside the shares): `nos` aborted after activating. If it
# recurs, drop or lengthen the idle timeout, or unmount before long runs.
{
  config,
  pkgs,
  lib,
  ...
}: let
  # Only hosts that actually run Tailscale or tailmix can order on them.
  tailscaledOrder = lib.optionals config.services.tailscale.enable [
    "x-systemd.requires=tailscaled.service"
    "x-systemd.after=tailscaled.service"
  ];
  tailmixOrder = lib.optionals (config.services.tailmix.enable or false) [
    "x-systemd.requires=tailmixd.service"
    "x-systemd.after=tailmixd.service"
  ];
  mountOpts = [
    "x-systemd.automount"
    "noauto"
    "x-systemd.idle-timeout=60"
    # 10s is too tight for CIFS when the NAS is under heavy IO (e.g. a zpool
    # scrub on the SMR array): the handshake exceeded it and the unit timed out.
    # Mounts are lazy (automount), so a generous timeout costs nothing at boot.
    "x-systemd.device-timeout=60s"
    "x-systemd.mount-timeout=60s"
    # No `_netdev`: it orders the mount after network-online.target, which is
    # reached mid-activation while NetworkManager is restarting. The tailscaled
    # ordering below is the dependency that actually matters here.
    "credentials=${config.age.secrets.smb-credentials.path}"
    "uid=1000"
    "gid=1000"
    "forceuid"
    "forcegid"
    "file_mode=0644"
    "dir_mode=0755"
    "nofail"
  ] ++ tailscaledOrder ++ tailmixOrder;
in {
  environment.systemPackages = [pkgs.cifs-utils];

  age.secrets.smb-credentials = {
    file = ../../secrets/smb-credentials.age;
    mode = "0400";
    owner = "root";
    group = "root";
  };

  age.secrets.gocryptfs-passphrase =
    lib.mkIf
    (builtins.elem config.networking.hostName ["arch" "office" "closet"])
    {
      file = ../../secrets/gocryptfs-passphrase.age;
      mode = "0400";
      owner = "john";
      group = "root";
    };

  fileSystems."/mnt/nas/share" = {
    device = "//nas.ts.2143.me/share";
    fsType = "cifs";
    options = mountOpts;
  };

  fileSystems."/mnt/nas/scratch" = {
    device = "//nas.ts.2143.me/scratch";
    fsType = "cifs";
    options = mountOpts;
  };

  fileSystems."/mnt/nas/media" = {
    device = "//nas.ts.2143.me/media";
    fsType = "cifs";
    options = mountOpts;
  };

  fileSystems."/mnt/nas/private" = {
    device = "//nas.ts.2143.me/private";
    fsType = "cifs";
    options = mountOpts;
  };

  # Second gocryptfs root, same master key as `private` (gocryptfs.conf copied,
  # not re-initialised). Holds the vault directories that must never leave the
  # building: tank/private is sent offsite weekly, tank/private-local is not.
  fileSystems."/mnt/nas/private-local" = {
    device = "//nas.ts.2143.me/private-local";
    fsType = "cifs";
    options = mountOpts;
  };
}

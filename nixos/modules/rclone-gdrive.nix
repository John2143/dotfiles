# Google Drive as a FUSE mount, backed by rclone and an agenix-held OAuth token.
#
# A system unit running as `john`, not a user unit: the token comes from an agenix
# secret, and those are root-owned 0400 in /run/agenix. systemd reads
# EnvironmentFile as root before dropping to User=, so this keeps the token out of
# the user session.
#
# The mount shells out to the setuid fusermount3 helper, and system units get no
# ambient PATH (rclone then falls back to /bin:/usr/bin, neither of which exists on
# NixOS), so /run/wrappers/bin is put on PATH explicitly.
#
# Mount failures are soft: rclone exits nonzero on an expired OAuth token or a
# network error, but switch-to-configuration treats a failed/auto-restarting unit
# as an activation failure. The wrapper logs the error and exits 0, and a timer
# retries the mount, so a broken Drive token cannot abort `nixos-rebuild switch`.
{
  config,
  lib,
  pkgs,
  ...
}: let
  cfg = config.services.rclone-gdrive;

  mountArgs = [
    "${pkgs.rclone}/bin/rclone"
    "mount"
    cfg.remote
    cfg.mountPoint
    "--vfs-cache-mode=writes"
    "--dir-cache-time=1000h"
    "--cache-dir=/home/${cfg.user}/.cache/rclone"
    "--umask=002"
    "--log-level=INFO"
  ] ++ cfg.extraArgs;

  mountScript = pkgs.writeShellScript "rclone-gdrive-mount" ''
    set -u
    rc=0
    ${lib.escapeShellArgs mountArgs} || rc=$?
    if [ "$rc" -ne 0 ] && [ "$rc" -ne 143 ]; then
      echo "rclone-gdrive: mount exited with status $rc; will retry on the next timer tick" >&2
    fi
    exit 0
  '';
in {
  options.services.rclone-gdrive = {
    enable = lib.mkEnableOption "rclone Google Drive mount";

    user = lib.mkOption {
      type = lib.types.str;
      default = "john";
      description = "User the mount belongs to and runs as.";
    };

    mountPoint = lib.mkOption {
      type = lib.types.str;
      default = "/home/${cfg.user}/gdrive";
      description = "Where the Drive root is mounted.";
    };

    remote = lib.mkOption {
      type = lib.types.str;
      default = "gdrive:";
      description = "rclone remote and path; the remote itself comes from RCLONE_CONFIG_* in the env file.";
    };

    extraArgs = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [];
      description = "Extra arguments appended to `rclone mount`.";
    };
  };

  config = lib.mkIf cfg.enable {
    # The setuid fusermount3 wrapper only exists while something enables fuse. Several
    # nixpkgs modules do it today (xdg portal, gvfs, flatpak); state the dependency
    # here instead of inheriting it.
    programs.fuse.enable = true;

    age.secrets.rclone-gdrive-env = {
      file = ../../secrets/rclone-gdrive.env.age;
      mode = "0400";
      owner = "root";
      group = "root";
    };

    systemd.tmpfiles.rules = [
      "d ${cfg.mountPoint} 0755 ${cfg.user} users -"
      "d /home/${cfg.user}/.cache/rclone 0700 ${cfg.user} users -"
    ];

    systemd.services.rclone-gdrive = {
      description = "Google Drive mount (rclone) at ${cfg.mountPoint}";
      wantedBy = ["multi-user.target"];
      wants = ["network-online.target"];
      after = ["network-online.target"];
      path = [pkgs.rclone pkgs.coreutils];
      # `path` above only contributes <pkg>/bin entries (makeBinPath appends /bin to
      # every item, so a bare "/run/wrappers/bin" there would become
      # /run/wrappers/bin/bin and fusermount3 would still be missing). NixOS also always
      # defines environment.PATH from enableDefaultPath, hence mkForce rather than mkBefore.
      # /run/wrappers/bin must come first: that is where the setuid fusermount3 lives, and
      # without it on PATH rclone falls back to /bin:/usr/bin, neither of which exists here.
      environment.PATH = lib.mkForce "/run/wrappers/bin:${lib.makeBinPath [pkgs.rclone pkgs.coreutils]}";
      serviceConfig = {
        User = cfg.user;
        Group = "users";
        # rclone 1.76.0 has no sd_notify support (no NOTIFY_SOCKET anywhere in the
        # binary), so Type=notify would sit until TimeoutStartSec on every boot. `exec`
        # still fails the unit immediately if the binary or PATH is wrong; readiness is
        # checked by polling `mountpoint` after start.
        Type = "exec";
        EnvironmentFile = config.age.secrets.rclone-gdrive-env.path;
        ExecStart = mountScript;
        # Do not use Restart=on-failure here: a unit in auto-restart is still
        # reported as failed by switch-to-configuration. The timer below retries
        # an unmounted/failed mount without leaving the unit in failed state.
        Restart = "no";
        # rclone catches SIGTERM, unmounts cleanly, then exits with status 143 instead of
        # dying from the signal. Without this, every clean `systemctl stop` is recorded as
        # "Failed with result 'exit-code'" and lands the unit in systemctl --failed.
        SuccessExitStatus = "143";
      };
    };

    # Retry the mount when it is not running: after a failure, after the token is
    # re-authenticated, or after rclone stops for any reason. While the mount is
    # active, starting it again is a no-op.
    systemd.timers.rclone-gdrive = {
      description = "Retry the Google Drive rclone mount";
      wantedBy = ["timers.target"];
      timerConfig = {
        OnBootSec = "30s";
        OnUnitInactiveSec = "5min";
        AccuracySec = "30s";
      };
    };
  };
}

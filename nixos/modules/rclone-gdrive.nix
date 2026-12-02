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
{
  config,
  lib,
  pkgs,
  ...
}: let
  cfg = config.services.rclone-gdrive;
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
        ExecStart = lib.concatStringsSep " " ([
            "${pkgs.rclone}/bin/rclone"
            "mount"
            cfg.remote
            cfg.mountPoint
            "--vfs-cache-mode=writes"
            "--dir-cache-time=1000h"
            "--cache-dir=/home/${cfg.user}/.cache/rclone"
            "--umask=002"
            "--log-level=INFO"
          ]
          ++ cfg.extraArgs);
        Restart = "on-failure";
        RestartSec = 5;
        # rclone catches SIGTERM, unmounts cleanly, then exits with status 143 instead of
        # dying from the signal. Without this, every clean `systemctl stop` is recorded as
        # "Failed with result 'exit-code'" and lands the unit in systemctl --failed.
        SuccessExitStatus = "143";
      };
    };
  };
}

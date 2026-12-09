# Restic backup module — pushes encrypted, deduplicated backups to the NAS
# over SFTP (Tailscale) as the restricted `backup` user. Each host gets its
# own repo under /tank/backups/<hostname>. The backup user is chrooted to
# /tank/backups with ForceCommand internal-sftp — no shell access.
#
# === ONE-TIME SETUP (after first deploy) ===
#
# 1. Generate a dedicated backup SSH keypair (NOT john's personal keys):
#      ssh-keygen -t ed25519 -f /tmp/backup-key -N "" -C "backup@nas"
#    Paste the PUBLIC key into nas-configuration.nix (backup user authorizedKeys).
#    Encrypt the PRIVATE key with agenix:
#      cd secrets && agenix -e backup-ssh-key.age -i ~/.ssh/age
#      (paste contents of /tmp/backup-key, then save)
#    Delete the temp files: rm /tmp/backup-key /tmp/backup-key.pub
#
# 2. Create the restic-password secret (from the secrets/ directory):
#      agenix -e restic-password.age -i ~/.ssh/age
#    Enter a strong random passphrase (e.g. `openssl rand -base64 32`).
#
# 3. Re-encrypt after adding new machine keys to agenix-rules.nix:
#      agenix -r -i ~/.ssh/age
#
# 4. Set up backup directories on the NAS. ChrootDirectory requires
#    /tank/backups to be root-owned; per-host subdirs are owned by backup:
#      sudo chown root:root /tank/backups && sudo chmod 755 /tank/backups
#      for h in arch office closet secu big; do
#        sudo zfs create tank/backups/$h          # or: sudo mkdir /tank/backups/$h
#        sudo chown backup:backup /tank/backups/$h
#      done
#
# 5. Deploy each machine:
#      sudo nixos-rebuild switch --flake ~/dotfiles#<hostname>
#
# The restic NixOS module initializes the repository automatically on the
# first backup run.
#
{
  config,
  lib,
  pkgs,
  ...
}: let
  cfg = config.custom.backup;
  hostname = config.networking.hostName;
in {
  options.custom.backup = {
    enable = lib.mkEnableOption "restic backup to NAS";

    extraPaths = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [];
      description = "Additional paths to back up beyond /home/john.";
    };

    extraExcludes = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [];
      description = "Additional exclude patterns.";
    };

    prepareCommand = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      description = "Command to run before backup (e.g. pg_dumpall).";
    };

    timerOnCalendar = lib.mkOption {
      type = lib.types.str;
      default = "*-*-* 03:00:00";
      description = "systemd OnCalendar expression for the backup timer.";
    };
  };

  config = lib.mkIf cfg.enable {
    age.secrets.restic-password = {
      file = ../../secrets/restic-password-${hostname}.age;
      mode = "0400";
      owner = "root";
      group = "root";
    };

    age.secrets.backup-ssh-key = {
      file = ../../secrets/backup-ssh-key.age;
      mode = "0400";
      owner = "root";
      group = "root";
    };

    services.restic.backups.nas = {
      repository = "sftp:backup@nas.ts.2143.me:/${hostname}";
      passwordFile = config.age.secrets.restic-password.path;

      paths = ["/home/john"] ++ cfg.extraPaths;

      exclude =
        [
          # gocryptfs FUSE mount: the backup service runs as root, which cannot
          # stat the mount point (mounted without allow_other), failing the
          # whole run with restic exit 3 and skipping prune. The plaintext data
          # lives in the NAS `private` share, which sanoid already snapshots
          # (daily 30 / monthly 12 / yearly 1) — see nas-configuration.nix.
          "/home/john/private"
          # Second gocryptfs mount, on office only (fuse.gocryptfs on
          # /mnt/nas/private-local, user_id=1000): same failure, and it has been
          # costing office every nightly run since at least 2026-11-19 —
          # `lstat /home/john/private-local: permission denied`, restic exit 3,
          # unit failed, `forget --prune` skipped.
          "/home/john/private-local"
          # Google Drive rclone FUSE mount (services.rclone-gdrive, on arch and office;
          # fuse.rclone, user_id=1000, no allow_other): same failure, every nightly
          # run since it landed on 2026-11-30 — `lstat /home/john/gdrive: permission
          # denied`, exit 3, unit failed, prune skipped. Drive is its own copy, and
          # the mount point was never readable to restic, so nothing is lost.
          "/home/john/gdrive"
          "/home/john/.cache"
          "/home/john/.local/share"
          # Re-downloadable bulk under the one-big-root layout (office migration):
          # ollama models and the Steam game library would otherwise add ~300G
          # to every nightly snapshot.
          "/home/john/share/ollama"
          "/home/john/share/SteamLibrary"
          "/home/john/.mozilla/firefox"
          "/home/john/.config"
          "/home/john/.npm"
          "/home/john/.cargo/registry"
          "/home/john/.rustup/toolchains"
          "**/.direnv"
          "**/node_modules"
          "**/target/debug"
          "**/target/release"
          "**/.git/objects"
          "**/result"
          "**/*.qcow2"
          "**/*.img"
          "**/*.iso"
        ]
        ++ cfg.extraExcludes;

      pruneOpts = [
        "--keep-daily 7"
        "--keep-weekly 4"
        "--keep-monthly 6"
        "--keep-yearly 1"
      ];

      timerConfig = {
        OnCalendar = cfg.timerOnCalendar;
        Persistent = true;
        RandomizedDelaySec = "1h";
      };

      initialize = true;

      # `restic unlock` in the generated unit is the third of three sequential
      # ExecStart commands, so it never runs when the backup fails: one exclusive
      # lock created 2026-10-20 03:17 on big blocked every nightly run (58
      # failures) until it was cleared by hand on 2026-11-20. Clear stale locks
      # before the backup instead. Plain `unlock` only removes locks whose owner
      # is gone, so a concurrent run is never disturbed, and `|| true` keeps a
      # transient repo error from failing the run before it starts.
      backupPrepareCommand =
        "${config.services.restic.backups.nas.package}/bin/restic -o sftp.command='ssh backup@nas.ts.2143.me -i ${config.age.secrets.backup-ssh-key.path} -o StrictHostKeyChecking=accept-new -s sftp' unlock || true"
        + lib.optionalString (cfg.prepareCommand != null) "\n${cfg.prepareCommand}";

      extraOptions = [
        "sftp.command='ssh backup@nas.ts.2143.me -i ${config.age.secrets.backup-ssh-key.path} -o StrictHostKeyChecking=accept-new -s sftp'"
      ];
    };

    # Publish whether the backup ran and when it last succeeded, so a silent
    # failure is visible: big's unit failed all 58 nights from 2026-10-20 and
    # nothing said so. ExecStopPost rather than ExecStartPost because it must
    # report failures too — a series that never appears cannot alert, and a
    # failed unit writes no success timestamp. `|| true` via the `-` prefix: a
    # metric write must never fail a backup.
    systemd.services."restic-backups-nas".serviceConfig.ExecStopPost = [
      "-${pkgs.writeShellScript "restic-freshness" ''
        set -eu
        d=/var/lib/node_exporter/textfile
        ${pkgs.coreutils}/bin/mkdir -p "$d"
        tmp=$(${pkgs.coreutils}/bin/mktemp "$d/.restic.XXXXXX")
        if [ "''${EXIT_STATUS:-0}" -eq 0 ]; then
          ts=$(${pkgs.coreutils}/bin/date +%s); failed=0
        else
          # Keep the last known success so staleness stays meaningful after a
          # failure; 0 when there never was one.
          ts=$(${pkgs.gnused}/bin/sed -n 's/^restic_last_success_timestamp_seconds //p' "$d/restic.prom" 2>/dev/null | ${pkgs.coreutils}/bin/head -1)
          ts=''${ts:-0}; failed=1
        fi
        ${pkgs.coreutils}/bin/printf 'restic_last_success_timestamp_seconds %s\nrestic_last_run_failed %s\n' \
          "$ts" "$failed" > "$tmp"
        ${pkgs.coreutils}/bin/chmod 0644 "$tmp"
        ${pkgs.coreutils}/bin/mv "$tmp" "$d/restic.prom"
      ''}"
    ];
  };
}

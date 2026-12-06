# Kernel crash capture, archival and self-recovery.
#
# Written after the 2026-11-07 office oops: free_pages_and_swap_cache() faulted
# on a wild stack index while media-player-status exec'd (see the EFI pstore
# record under /var/lib/systemd/pstore). The kernel does not always survive an
# mm oops, it panicked two seconds later, and with kernel.panic = 0 the box sat
# dead until it was power-cycled ~10 minutes after the fact.
#
# Three gaps this closes:
#
#  1. Nothing durable. journald's SyncIntervalSec defaults to 5 minutes, so the
#     last minutes before a panic or power cut are lost; userspace context
#     survived here only by luck. Set to 1s.
#  2. Nothing archived or announced. systemd-pstore already moves EFI records to
#     /var/lib/systemd/pstore and stops there (firmware truncates them — parts
#     1-6 of the follow-up panic record were dropped). pstore-archive copies
#     each new record to a stable tree and pushes the identifying lines to ntfy,
#     so a crash is both preserved and noticed.
#  3. No recovery. panic=0 hangs forever; a wedged CPU hangs silently. panic=<n>
#     reboots n seconds after a panic, hardlockup_panic turns a wedged CPU into
#     a panic, and RuntimeWatchdogSec resets the box when PID 1 stops petting
#     the hardware watchdog.
#
# panic_on_oops is 1 at runtime (set outside this module) and must stay 1: an
# oops then becomes a panic, which is exactly what ramoops captures. Setting it
# to 0 would make oops-class faults reboot silently and leave no record.
{config, lib, pkgs, ...}: let
  cfg = config.custom.crashCapture;

  pstore-archive = pkgs.writeShellApplication {
    name = "pstore-archive";
    runtimeInputs = with pkgs; [coreutils gnugrep curl];
    text = ''
      PSTOREDIR=/var/lib/systemd/pstore
      ARCHIVE_DIR=${cfg.archiveDir}
      NOTIFY=${if cfg.notify then "1" else "0"}
    '' + builtins.readFile ./crash-capture.sh;
  };
in {
  options.custom.crashCapture = {
    enable = lib.mkEnableOption "kernel crash capture, pstore archival and self-recovery";

    panicTimeout = lib.mkOption {
      type = lib.types.int;
      default = 10;
      description = "Seconds between a kernel panic and the automatic reboot (kernel.panic / panic=).";
    };

    watchdogSec = lib.mkOption {
      type = lib.types.str;
      default = "60s";
      description = "systemd runtime watchdog: hard-reset the box when PID 1 stops petting the hardware watchdog.";
    };

    notify = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = "Push a one-line crash signature to ntfy (uses the ntfy-topic-url age secret).";
    };

    archiveDir = lib.mkOption {
      type = lib.types.str;
      default = "/var/lib/crash-archive";
      description = "Where pstore records are copied after a crash.";
    };

    ramoops = {
      enable = lib.mkEnableOption "capture kernel panics in a reserved RAM region instead of EFI variables";

      memAddress = lib.mkOption {
        type = lib.types.str;
        default = "0x10000000";
        description = ''
          Physical address of the 4 MiB ramoops region. Must lie inside a usable
          RAM range in the firmware memory map and be 4 MiB aligned.
        '';
      };
    };
  };

  config = lib.mkIf cfg.enable {
    # --- self-recovery ---------------------------------------------------
    # EFI pstore cannot hold a dump on these boards (efivarfs is 128-192K with
    # 45-136K free; dumps are 112-180K). A reserved RAM region has no such limit
    # and survives the warm reset that panic= performs. The default 0x10000000
    # (256 MiB, 4 MiB long) lies inside the first large usable range on office,
    # arch, closet and nas (checked against /proc/iomem on each); override
    # ramoops.memAddress for a board whose map differs. ecc=1 protects against
    # a reset that leaves RAM partly corrupt.
    #
    # Only one pstore backend may register. efi_pstore is built in and probes at
    # 0.6s, so it wins by default and ramoops then fails with -EBUSY ("backend
    # 'efi_pstore' already in use: ignoring 'ramoops'"); disabling the EFI
    # backend is what makes the reserved region usable. Records then land in
    # /sys/fs/pstore as dmesg-ramoops-N. There is no /dev/pmsg0: this kernel is
    # built without CONFIG_PSTORE_PMSG (nor CONFIG_PSTORE_CONSOLE), so nothing
    # can write a record except a real panic.
    boot.kernelParams =
      ["panic=${toString cfg.panicTimeout}"]
      ++ lib.optionals cfg.ramoops.enable [
        # GRUB expands `$` in grub.cfg: "$0x…" is read as the empty positional
        # parameter $0 followed by "x…", so memmap=nn$ss reaches the kernel as
        # memmap=nn, which means mem=nn: RAM capped at 4 MiB and a hang before
        # the console (big, 2026-12-02). A backslash makes GRUB pass `$`
        # through; systemd-boot passes the line verbatim and needs no escape.
        ("memmap=4096K" + (if config.boot.loader.grub.enable then "\\$" else "$") + cfg.ramoops.memAddress)
        "efi_pstore.pstore_disable=1"
        "ramoops.mem_address=${cfg.ramoops.memAddress}"
        "ramoops.mem_size=0x400000"
        "ramoops.record_size=0x100000"
        "ramoops.console_size=0x100000"
        "ramoops.ecc=1"
      ];
    boot.kernelModules = lib.optionals cfg.ramoops.enable ["ramoops"];
    boot.kernel.sysctl = {
      "kernel.panic" = cfg.panicTimeout;
      "kernel.hardlockup_panic" = 1;
    };
    systemd.settings.Manager.RuntimeWatchdogSec = lib.mkDefault cfg.watchdogSec;

    # --- durable logging -------------------------------------------------
    # Journald syncs its files every 5 minutes by default; a panic or power cut
    # otherwise discards exactly the lines that explain it.
    services.journald.settings.Journal = {
      SyncIntervalSec = "1s";
    };

    systemd.tmpfiles.rules = ["d ${cfg.archiveDir} 0755 root root -"];

    systemd.services.pstore-archive = {
      description = "Archive new pstore crash records and announce them";
      wantedBy = ["multi-user.target"];
      after = ["systemd-pstore.service" "network-online.target"];
      wants = ["network-online.target"];
      serviceConfig = {
        Type = "oneshot";
        ExecStart = "${pstore-archive}/bin/pstore-archive";
      };
    };
  };
}

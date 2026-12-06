# micring: an always-on five-minute ring buffer of the microphone plus chosen
# app playback, holds, and transcription into voxtype meetings. Desktops only:
# it needs a PipeWire session and is pointless on a headless host.
{pkgs, lib, compName, ...}: let
  isDesk = builtins.elem compName ["arch" "office"];
in {
  config = lib.mkIf isDesk {
    home.packages = [pkgs.micring pkgs.quickshell];

    # The recorder: pw-record plus the pw-link reconciler. It is a normal
    # recording stream that nothing can select as a default device.
    systemd.user.services.micring = {
      Unit = {
        Description = "micring: rolling 5-minute mic + app audio buffer";
        PartOf = ["graphical-session.target"];
        After = ["graphical-session.target" "pipewire.service" "wireplumber.service"];
      };
      Service = {
        ExecStart = "${pkgs.micring}/bin/micring daemon";
        Restart = "always";
        RestartSec = 2;
      };
      Install.WantedBy = ["graphical-session.target"];
    };

    # Retention: only micring's own meetings (by its index), its clips and
    # leftover hold directories. voxtype dictation history is never touched.
    systemd.user.services.micring-prune = {
      Unit.Description = "micring: delete transcripts, clips and hold leftovers older than 30 days";
      Service = {
        Type = "oneshot";
        ExecStart = "${pkgs.micring}/bin/micring prune --days 30";
      };
    };

    systemd.user.timers.micring-prune = {
      Unit.Description = "Daily micring prune";
      Timer = {
        OnCalendar = "daily";
        Persistent = true;
      };
      Install.WantedBy = ["timers.target"];
    };
  };
}

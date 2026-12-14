# vban-send — a PipeWire output sink that streams its audio as a VBAN UDP
# stream. Selecting the sink in pavucontrol / the desktop sound dialog routes
# that application's audio (or the whole system) to the network instead of a
# local speaker.
#
# The destination is Music Assistant's VBAN Receiver plugin. VBAN packets are
# unauthenticated/unencrypted on the LAN, so only enable this on the home LAN.
# Music Assistant registers one sender IP per receiver instance: each sender
# needs its own UDP port (arch 6980, office 6981) and a matching MA VBAN
# Receiver instance; see argo docs/music-assistant.md.
{
  config,
  lib,
  ...
}: let
  cfg = config.services.vbanSend;
in {
  options.services.vbanSend = {
    enable = lib.mkEnableOption "PipeWire VBAN sender sink";

    destinationAddress = lib.mkOption {
      type = lib.types.str;
      default = "192.168.5.36";
      description = "IP address of the Music Assistant / VBAN receiver host (closet).";
    };

    destinationPort = lib.mkOption {
      type = lib.types.port;
      default = 6980;
      description = ''
        UDP port the VBAN receiver listens on. Music Assistant accepts only one
        sender IP per VBAN Receiver instance, so give each sending host its own
        port and a matching receiver instance.
      '';
    };

    streamName = lib.mkOption {
      type = lib.types.str;
      default = "public";
      description = ''
        VBAN session name (up to 16 ASCII letters/digits). Must match the
        Music Assistant VBAN Receiver's "Sender: VBAN Stream Name".
      '';
    };

    sinkName = lib.mkOption {
      type = lib.types.str;
      default = "Public (VBAN)";
      description = "Description shown for the virtual audio output in desktop sound settings.";
    };
  };

  config = lib.mkIf cfg.enable {
    assertions = [
      {
        assertion = builtins.match "[A-Za-z0-9]{1,16}" cfg.streamName != null;
        message = "services.vbanSend.streamName must be 1-16 ASCII letters or digits (VBAN limit)";
      }
    ];

    # Audio settings are fixed to the Music Assistant VBAN Receiver defaults:
    # S16LE, 44.1 kHz, stereo. Change both sides together if you need another format.
    services.pipewire.extraConfig.pipewire."60-vban-send" = {
      "context.modules" = [
        {
          name = "libpipewire-module-vban-send";
          args = {
            "source.ip" = "0.0.0.0";
            "destination.ip" = cfg.destinationAddress;
            "destination.port" = cfg.destinationPort;
            "sess.name" = cfg.streamName;
            "audio.format" = "S16LE";
            "audio.rate" = 44100;
            "audio.channels" = 2;
            "stream.props" = {
              "media.class" = "Audio/Sink";
              "node.name" = "vban-sender-${cfg.streamName}";
              "node.description" = cfg.sinkName;
            };
          };
        }
      ];
    };
  };
}

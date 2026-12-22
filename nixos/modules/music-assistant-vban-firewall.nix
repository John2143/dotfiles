# Music Assistant VBAN Receiver firewall allowlist.
#
# VBAN is unauthenticated UDP PCM, so admit packets on the VBAN ports only
# from the desktop senders that feed Music Assistant. This replaces opening
# UDP 6980/6981 to the whole LAN/tailnet. Remove this import (and the module)
# when Music Assistant moves to a dedicated Pi; see argo docs/music-assistant.md.
{lib, ...}: {
  networking.firewall.extraCommands = lib.mkAfter ''
    # Music Assistant VBAN Receiver: source-restricted to arch and office.
    iptables -w -A nixos-fw -p udp -m udp --dport 6980 -s 192.168.5.76 -j nixos-fw-accept
    iptables -w -A nixos-fw -p udp -m udp --dport 6981 -s 192.168.5.209 -j nixos-fw-accept
  '';
}

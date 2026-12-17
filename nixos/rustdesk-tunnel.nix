# `rd mirror`: open an SSH tunnel to the mirror kiosk's loopback-only wayvnc
# (5900) and hand it to a VNC client. SSH is the gate. Imported by
# darwin-macbook.nix; the file keeps its old name because smart-mirror.nix
# points at it. Runbook: docs/remote-desktop.md.
{pkgs}: let
  # The only host key rd accepts. Collected over the tailnet with ssh-keyscan
  # on 2026-11-24. A reinstalled host fails closed here: update its line, never
  # disable the check.
  knownHosts = pkgs.writeText "rd-known-hosts" ''
    mirror.ts.2143.me ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIDNhW7W6JJH5ZF24KkaAKZT5zcaxAnq74BQJNDYtjOYE
  '';
in
  pkgs.writeShellApplication {
    name = "rd";
    runtimeInputs = [pkgs.openssh pkgs.netcat];
    text = ''
      usage() {
        echo "usage: rd mirror [--stop]" >&2
        echo "  rd mirror         open the SSH tunnel if needed and start a VNC session" >&2
        echo "  rd mirror --stop  close the tunnel" >&2
      }

      # MagicDNS names, not short ones: /etc/hosts maps a host's own name to
      # 127.0.0.2 on that host.
      target="''${1-}"
      remote_port=5900
      case $target in
        mirror) host=mirror.ts.2143.me; port=21205 ;;
        *)      usage; exit 2 ;;
      esac

      if [ "$(hostname -s)" = "$target" ]; then
        echo "rd: $target is this machine" >&2
        exit 2
      fi

      peer="127.0.0.1:$port"
      forward="$peer:127.0.0.1:$remote_port"

      if [ "''${2-}" = "--stop" ]; then
        pkill -f -- "-L $forward" 2>/dev/null || true
        echo "tunnel to $target closed"
        exit 0
      fi

      # Detached and idempotent: the tunnel outlives the session, and the probe
      # keeps a second call from opening a second listener. -f returns only once
      # the forward exists (ExitOnForwardFailure), and set -e stops here if not.
      if ! nc -z -w 2 127.0.0.1 "$port" 2>/dev/null; then
        ssh -N -f -o ExitOnForwardFailure=yes -o ServerAliveInterval=15 \
          -o ServerAliveCountMax=3 \
          -o StrictHostKeyChecking=yes -o UserKnownHostsFile=${knownHosts} \
          -o GlobalKnownHostsFile=/dev/null \
          -L "$forward" -- "$host"
      fi

      # /usr/bin/open is addressed absolutely because this file is also built on
      # aarch64-darwin, where it is the one viewer everyone has.
      if [ -x /usr/bin/open ]; then
        /usr/bin/open "vnc://127.0.0.1:$port"
      elif command -v vncviewer >/dev/null 2>&1; then
        # "::port", not ":port": TigerVNC (like vncdotool) reads a single
        # colon as a display number and dials 5900+21205 instead.
        vncviewer "127.0.0.1::$port" &
      else
        echo "rd: connect a VNC client to 127.0.0.1:$port (TigerVNC/vncdotool: 127.0.0.1::$port)"
      fi
    '';
  }

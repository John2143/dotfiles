# Keeps the MacBook's Deskflow client on the direct cable when it is plugged in.
#
# Deskflow tries the hosts in `remoteHost` in order and starts from the first
# after every disconnect, so "thunderbolt,<LAN IP>" already falls back to the
# LAN when the cable goes. Two things are left for this script:
#
#   - pick the LAN IP of the desktop that has the cable (both serve 10.66.0.1,
#     so only the router MAC tells them apart);
#   - after a re-plug, restart Deskflow, because a live LAN connection never
#     moves. It has to be the whole app: in 1.27.0 the GUI does not start a core
#     again that was stopped with SIGTERM, and `open` on a running GUI does not
#     either.
#
# It only reads local state. macOS Local Network privacy can block connections
# from a launchd agent, so do not add a reachability probe.
{writeShellApplication}:
writeShellApplication {
  name = "deskflow-wire-switch";
  text = ''
    conf="$HOME/Library/Deskflow/Deskflow.conf"
    wire=10.66.0.1

    log() { echo "$(/bin/date '+%F %T') $*"; }

    # MAC of the desktop on the cable; empty when the cable is out.
    wire_mac() {
      echo 'show State:/Network/Service/[^/]+/IPv4 pattern' \
        | /usr/sbin/scutil \
        | /usr/bin/sed -n 's/.*NetworkSignature : IPv4\.Router=10\.66\.0\.1;IPv4\.RouterHardwareAddress=\([0-9a-f:]*\).*/\1/p'
    }

    lan_ip() {
      case "$1" in
        70:85:c2:a5:07:ce | 70:85:c2:a5:07:cc | 98:b7:85:23:48:91) echo 192.168.5.76 ;; # arch
        c8:7f:54:c7:cb:f8) echo 192.168.5.209 ;; # office
      esac
    }

    running() { /usr/bin/pgrep -x "$1" >/dev/null; }

    hosts() { /usr/bin/sed -n 's/^remoteHost=//p' "$conf" | /usr/bin/tr -d '" '; }

    # Address the core is connected to; empty when it is not connected.
    peer() {
      /usr/sbin/lsof -nP -a -c deskflow-core -iTCP:24800 -sTCP:ESTABLISHED -Fn \
        | /usr/bin/sed -n 's/^n.*->\(.*\):24800$/\1/p'
    }

    # The GUI writes its own copy of remoteHost back at each core start, so the
    # file is only edited while the GUI is down. SIGTERM, not a Quit event: that
    # may only hide the app. GUI first, or it could restart the core.
    restart_app() {
      local was_running=
      if running Deskflow || running deskflow-core; then was_running=1; fi
      /usr/bin/pkill -TERM -x Deskflow || true
      /usr/bin/pkill -TERM -x deskflow-core || true
      for _ in 1 2 3 4 5 6 7 8 9 10; do
        if ! running Deskflow && ! running deskflow-core; then break; fi
        /bin/sleep 0.5
      done
      if running Deskflow || running deskflow-core; then
        log "Deskflow did not exit; config left alone"
        return 1
      fi
      # The quotes matter: Qt reads an unquoted comma as a list and
      # Deskflow then sees no host at all.
      /usr/bin/sed -i "" "s/^remoteHost=.*/remoteHost=\"$1\"/" "$conf"
      if [ -n "$was_running" ]; then /usr/bin/open -gja Deskflow; fi
    }

    log "started"
    tried=
    kicks=0
    last_kick=-15
    while true; do
      /bin/sleep 2

      mac=$(wire_mac || true)
      if [ -z "$mac" ]; then
        # Cable out: Deskflow falls back by itself. Start afresh on re-plug.
        tried=
        kicks=0
        continue
      fi

      lan=$(lan_ip "$mac")
      if [ -z "$lan" ]; then
        if [ "$tried" != "$mac" ]; then log "unknown desktop $mac on the cable"; fi
        tried=$mac
        continue
      fi

      want="thunderbolt,$lan"
      have=$(hosts || true)
      if [ "$have" != "$want" ]; then
        # Once per plug, so a host typed by hand stays until the next plug. No
        # remoteHost line means Deskflow was never set up as a client. An open
        # GUI with a stopped core means the user stopped it: wait.
        if [ -z "$have" ] || [ "$tried" = "$want" ]; then continue; fi
        if running Deskflow && ! running deskflow-core; then continue; fi
        log "remoteHost $have -> $want"
        tried=$want
        restart_app "$want" || true
        continue
      fi

      case "$(peer || true)" in
        "$wire") kicks=0 ;;
        "$lan")
          # Capped, in case the cable address keeps failing.
          if [ "$kicks" -lt 3 ] && [ $((SECONDS - last_kick)) -ge 15 ]; then
            kicks=$((kicks + 1))
            last_kick=$SECONDS
            log "cable is up but Deskflow is on $lan; restarting it ($kicks/3)"
            restart_app "$want" || true
          fi
          ;;
      esac
    done
  '';
}

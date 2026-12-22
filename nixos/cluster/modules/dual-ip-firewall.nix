# Dual-IP Firewall — per-IP iptables rules for DDoS blast radius containment
#
# Each node may have two IPs, both detected at runtime:
#   Primary IP (cloud DHCP):  SSH + Tailscale only — locked down
#   Floating IP (cloud assigned): DNS, HTTP/HTTPS, k3s API, CNPG, game servers
#
# Detection: primary = IP with default route; floating = the other IP on same interface.
# Falls back gracefully on single-IP nodes (one chain, SSH+Tailscale only).
# Interface detection is dynamic — works on Hetzner (enp1s0), DO (eth0), AWS (ens5), etc.
{
  config,
  lib,
  pkgs,
  rawIP ? null,  # deprecated — detected at runtime; kept for backward compat
  ...
}: {
  systemd.services.split-ip-firewall = {
    description = "Split-IP iptables firewall (Primary vs Floating IP)";
    after = ["network-online.target"];
    wants = ["network-online.target"];
    wantedBy = ["multi-user.target"];
    path = [pkgs.iptables pkgs.iproute2];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
    };
    script = ''
      set -euo pipefail

      # ── IP Detection ──
      # Primary IP: the one with the default route
      PRIMARY_IP=$(ip -4 route get 8.8.8.8 2>/dev/null | grep -oP 'src \K[\d.]+' | head -1)
      # Find the interface with the default route (works on Hetzner enp1s0, DO eth0, AWS ens5...)
      IFACE=$(ip -4 route get 8.8.8.8 2>/dev/null | grep -oP 'dev \K\S+')
      # All IPs on the primary interface
      ALL_IPS=$(ip -4 addr show "$IFACE" 2>/dev/null | grep -oP 'inet \K[\d.]+' || true)
      # Floating IP: the IP on the same interface that is NOT the primary
      FLOATING_IP=$(echo "$ALL_IPS" | grep -v "$PRIMARY_IP" | head -1 || true)

      if [ -z "$PRIMARY_IP" ]; then
        echo "WARNING: Could not detect primary IP, skipping firewall"
        exit 0
      fi

      echo "Primary IP:  $PRIMARY_IP"
      echo "Floating IP: ''${FLOATING_IP:-none (single-IP mode)}"

      # ── Primary IP chain ──
      # On Hetzner, floating IP traffic arrives on the primary interface (not a secondary IP).
      # On clouds with true dual-IP (AWS, DO), FLOATING_IN handles the secondary IP.
      # All service ports allowed here so FIP -> primary IP works transparently.
      iptables -w -N PRIMARY_IN 2>/dev/null || iptables -w -F PRIMARY_IN

      iptables -w -A PRIMARY_IN -m conntrack --ctstate ESTABLISHED,RELATED -j ACCEPT
      iptables -w -A PRIMARY_IN -i lo -j ACCEPT
      iptables -w -A PRIMARY_IN -i tailscale0 -j ACCEPT
      iptables -w -A PRIMARY_IN -p tcp --dport 22 -j ACCEPT

      # Service ports (arrive via FIP on primary interface on Hetzner)
      iptables -w -A PRIMARY_IN -p tcp --dport 80 -j ACCEPT
      iptables -w -A PRIMARY_IN -p tcp --dport 443 -j ACCEPT
      iptables -w -A PRIMARY_IN -p udp --dport 53 -j ACCEPT
      iptables -w -A PRIMARY_IN -p tcp --dport 53 -j ACCEPT
      iptables -w -A PRIMARY_IN -p udp --dport 3478 -j ACCEPT
      iptables -w -A PRIMARY_IN -p tcp --dport 8080 -j ACCEPT

      iptables -w -A PRIMARY_IN -j DROP

      iptables -w -D INPUT -d "$PRIMARY_IP" -j PRIMARY_IN 2>/dev/null || true
      iptables -w -I INPUT -d "$PRIMARY_IP" -j PRIMARY_IN

      # ── Floating IP chain (only if dual-IP) ──
      if [ -n "$FLOATING_IP" ]; then
        iptables -w -N FLOATING_IN 2>/dev/null || iptables -w -F FLOATING_IN

        iptables -w -A FLOATING_IN -m conntrack --ctstate ESTABLISHED,RELATED -j ACCEPT
        iptables -w -A FLOATING_IN -i lo -j ACCEPT
        iptables -w -A FLOATING_IN -i tailscale0 -j ACCEPT

        # SSH (management)
        iptables -w -A FLOATING_IN -p tcp --dport 22 -j ACCEPT


        # HTTP/HTTPS (k3s ingress via Traefik)
        iptables -w -A FLOATING_IN -p tcp --dport 80  -j ACCEPT
        iptables -w -A FLOATING_IN -p tcp --dport 443 -j ACCEPT

        # ── Service ports (6443 closed — API access via Tailscale now) ──
        # DNS (k8gb GSLB — authoritative for *.9s.pics)
        iptables -w -A FLOATING_IN -p udp --dport 53 -j ACCEPT
        iptables -w -A FLOATING_IN -p tcp --dport 53 -j ACCEPT


        # Game servers / DERP / TeamSpeak
        iptables -w -A FLOATING_IN -p udp --dport 3478  -j ACCEPT  # STUN/DERP
        iptables -w -A FLOATING_IN -p udp --dport 9987  -j ACCEPT  # TeamSpeak voice
        iptables -w -A FLOATING_IN -p tcp --dport 30033 -j ACCEPT  # TeamSpeak file
        iptables -w -A FLOATING_IN -p tcp --dport 8080  -j ACCEPT  # DERP/other

        # SYN rate limiting for HTTP/HTTPS on floating IP
        iptables -w -A FLOATING_IN -p tcp --dport 80  --syn -m limit --limit 100/s --limit-burst 200 -j ACCEPT
        iptables -w -A FLOATING_IN -p tcp --dport 443 --syn -m limit --limit 100/s --limit-burst 200 -j ACCEPT

        iptables -w -A FLOATING_IN -j DROP
        iptables -w -D INPUT -d "$FLOATING_IP" -j FLOATING_IN 2>/dev/null || true
        iptables -w -I INPUT -d "$FLOATING_IP" -j FLOATING_IN
      fi

      echo "Split-IP firewall applied."
    '';
  };
}

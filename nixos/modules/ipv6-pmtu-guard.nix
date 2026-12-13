# IPv6 MTU guard for the whole fleet.
#
# The cluster's IPv6 VXLAN (flannel-v6.1, outer header IPv6) is MTU 1430 while
# pod veths are handed 1450 from FLANNEL_MTU, so a segment at 1378 B (the MSS
# the pods advertise) makes a 1438 B packet, and 1438 + 70 B of outer header
# exceeds the 1500 B LAN MTU. The node drops it and no usable ICMPv6
# Packet-Too-Big reaches the sender, so peers retry the same over-size segment
# until the connection dies at ~60 s: TCP connects, TLS never completes
# (measured: the pod's ServerHello/certificate stream is what stalls, which is
# why `curl` reports `unexpected eof while reading` and small bodies survive).
#
# The clamp that fixes this is the one on traffic *into* the pod /56: kube-proxy
# DNATs a Gateway VIP to a pod address in PREROUTING, so the client's SYN
# arrives in FORWARD already addressed to the pod, and rewriting its MSS option
# to 1360 caps what the pod may send. 1360 + 60 (IPv6/TCP) = 1420 B inner,
# 1490 B on the wire. Verified by A/B on the six k3s nodes: with this rule 10/10
# TLS handshakes and 10/10 8 kB bodies, without it 1-5/10.
#
# The source-side direction is deliberately not installed: the SYN-ACK a pod
# sends already advertises the pod's own MSS and the client keeps sending 1378
# either way (measured), and pod-to-pod legs match on the destination as well,
# so a `-s` rule changed no outcome and only widened the match set.
#
# LAN clients are why this cannot live on the router alone: the VIP, the pod and
# the client share an L2 segment, so the pod's SYN-ACK reaches the client
# without crossing the MikroTik (on the router those flows show
# orig-packets>0, repl-packets=0). The RouterOS rules still cover the paths that
# do cross it, i.e. internet clients; neither side alone is sufficient.
#
# Scoped to the pod /56 rather than every forwarded IPv6 packet: nothing else
# the host forwards (tailnet, future routing) loses 80 B of MSS for a cluster
# problem. Local traffic is never in FORWARD, so a workstation's own
# connections are untouched.
{lib, ...}: {
  # A sender that never receives Packet-Too-Big black-holes every full segment
  # instead of failing fast. Mode 1 probes the path down only after a black hole
  # is detected; mode 2 would probe every connection.
  boot.kernel.sysctl."net.ipv4.tcp_mtu_probing" = lib.mkDefault 1;

  networking.firewall.extraCommands = ''
    # -C first: this script runs on every firewall start, and mangle/FORWARD may
    # outlive a stop, so a bare -A would stack duplicates.
    ip6tables -w -t mangle -C FORWARD -p tcp --tcp-flags SYN,RST SYN -d fd42:42:42::/56 -j TCPMSS --set-mss 1360 2>/dev/null ||
      ip6tables -w -t mangle -A FORWARD -p tcp --tcp-flags SYN,RST SYN -d fd42:42:42::/56 -j TCPMSS --set-mss 1360
  '';
  networking.firewall.extraStopCommands = ''
    ip6tables -w -t mangle -D FORWARD -p tcp --tcp-flags SYN,RST SYN -d fd42:42:42::/56 -j TCPMSS --set-mss 1360 2>/dev/null || true
  '';
}

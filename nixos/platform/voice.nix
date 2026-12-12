# LiveKit voice servers (cloud-argo platform/livekit): one per platform node.
# 7881/tcp and 7882/udp are WebRTC media and must be public; 7880 is plain-HTTP
# signalling and is reachable only over wg-plat, where Traefik on either edge
# proxies it. rmem_max: LiveKit warns below 5 MB (Fluxer operator docs).
{...}: {
  boot.kernel.sysctl."net.core.rmem_max" = 5000000;
  networking.firewall.allowedTCPPorts = [7881];
  networking.firewall.allowedUDPPorts = [7882];
  networking.firewall.interfaces.wg-plat.allowedTCPPorts = [7880];
}

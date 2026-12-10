{...}: {
  services.tailscale = {
    enable = true;
    # TS_NO_LOGS_NO_SUPPORT: no debug-log upload to log.tailscale.com, which
    # would pair each node with the home IP. headscale needs none of it.
    disableUpstreamLogging = true;
  };
}

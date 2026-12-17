{pkgs, ...}: {
  # Sandbox desktop apps with large attack surfaces (browser content, chat
  # network input). Firejail's pre-built profiles handle the integration
  # plumbing (DBus, portals, GPU, audio) that a hand-rolled bwrap recipe
  # would have to enumerate. Setuid-root tradeoff accepted on workstations.
  #
  # PATH order on NixOS: /run/wrappers/bin (where these wrappers live) comes
  # before /etc/profiles/per-user/john/bin, so the home-manager-installed
  # firefox/chromium/discord stay installed but are shadowed by the
  # firejailed wrappers at runtime.
  programs.firejail = {
    enable = true;

    wrappedBinaries = {
      # The stock profile's `dbus-user filter` hides the whole desktop portal
      # from the sandboxed browser (measured 2026-12-12: 8 portal services on
      # the session bus outside the jail, 0 inside it). Anything Firefox hands
      # to another app goes through org.freedesktop.portal.Desktop, so with the
      # portal invisible `xdg-open` does nothing and the launch dies silently.
      # Fluxer's desktop sign-in is the case that exposed it: its web page
      # returns the session with `location.assign("fluxer://handoff?code=…&grant=…")`,
      # the link never left the jail, and the app sat on "logging in" polling a
      # handoff code forever. Same permission Discord needed for screen share.
      firefox = {
        executable = "${pkgs.firefox}/bin/firefox";
        profile = "${pkgs.firejail}/etc/firejail/firefox.profile";
        extraArgs = ["--dbus-user.talk=org.freedesktop.portal.Desktop"];
      };

      # If chromium fails to start ("Failed to move to new namespace" /
      # chrome-sandbox seccomp clash), drop a local override at
      # ~/.config/firejail/chromium.local with `ignore seccomp` and
      # `ignore noroot`, or temporarily comment this entry while diagnosing.
      chromium = {
        executable = "${pkgs.ungoogled-chromium}/bin/chromium";
        profile = "${pkgs.firejail}/etc/firejail/chromium.profile";
      };

      # Discord renders on Wayland, so screen sharing captures through the
      # XDG ScreenCast portal. The stock profile filters the sandboxed session
      # bus down to org.freedesktop.Notifications, which leaves the portal
      # invisible and screen share silently returns no sources.
      discord = {
        executable = "${pkgs.discord}/bin/discord";
        profile = "${pkgs.firejail}/etc/firejail/discord.profile";
        extraArgs = ["--dbus-user.talk=org.freedesktop.portal.Desktop"];
      };
    };
  };
}

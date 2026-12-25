{pkgs, ...}: let
  pin = names: key: {
    hostNames = names;
    publicKey = "ssh-ed25519 ${key}";
  };
in {
  # scripts/fleet-deploy.sh, run by hand, uses StrictHostKeyChecking=yes: an unknown or changed
  # host key is a hard failure. Keys collected 2026-10-30, cross-checked LAN vs tailnet.
  programs.ssh.knownHosts = {
    big = pin ["big" "192.168.5.68"] "AAAAC3NzaC1lZDI1NTE5AAAAIDTQYNKdAp9+7zT/R5kC8QlzowHqrNss6iQNOi7xnGhF";
    pite = pin ["pite" "192.168.5.9"] "AAAAC3NzaC1lZDI1NTE5AAAAID1rtTicPGEiIp+A6/cYEJLK6LBdAyPl+ks2IZmkO9Xr";
    github = pin ["github" "192.168.5.108"] "AAAAC3NzaC1lZDI1NTE5AAAAIAl8MEtiXc7gINAJioWGAKExtBn6oMsAfMnG45WGD1vA";
    steam = pin ["steam" "steam.local" "192.168.5.122"] "AAAAC3NzaC1lZDI1NTE5AAAAIEBiCzwwquvaj3Uc+ubd5mtab/GgxpfbUHzkCyfxeWJN";
    mirror = pin ["mirror" "192.168.5.123"] "AAAAC3NzaC1lZDI1NTE5AAAAIDNhW7W6JJH5ZF24KkaAKZT5zcaxAnq74BQJNDYtjOYE";
    vpin = pin ["vpin" "mullvad-us-vpin-deccam" "192.168.5.118"] "AAAAC3NzaC1lZDI1NTE5AAAAIKWjl1w13Nce4AQ2oEl/QjyBImVROff3mafjLNhL5uEq";
    secu = pin ["secu" "192.168.5.140"] "AAAAC3NzaC1lZDI1NTE5AAAAIMu+LVq4TXVmHfWQm0ilbcBKFuk/Gc5PatuvZwKT4UEQ";
    arch = pin ["arch" "192.168.5.76"] "AAAAC3NzaC1lZDI1NTE5AAAAIBZx+UeGOlNlL08WTwYps1TkGZkedaEmUuZ3Iy4O5gK2";
    closet = pin ["closet" "192.168.5.36"] "AAAAC3NzaC1lZDI1NTE5AAAAIDo8+Ir6w4D3PKauYj+GYPb4CMRh8oSwqslhiyzJqIEN";
    nas = pin ["nas" "192.168.5.175"] "AAAAC3NzaC1lZDI1NTE5AAAAIMvQyGzoOh27IaKrCVPamoObXNdk0RweJ6IBx9kN0kQJ";
    bigp = pin ["bigp" "192.168.5.19"] "AAAAC3NzaC1lZDI1NTE5AAAAIM4mwRPSzY5t7ysDC/E6CEBjyYBpK8bNYN/re61Z7Hbi";
    unifi-os = pin ["unifi-os" "192.168.5.30"] "AAAAC3NzaC1lZDI1NTE5AAAAIN00L1wDmCH1slyib2hW9YA3KNJAGd+kov3fCAgmqII6";
  };

  # Generic "unit failed" push. Used by nas's units (onFailure = notify-failure@%n.service).
  systemd.services."notify-failure@" = {
    description = "ntfy alert for failed unit %i";
    path = [pkgs.curl];
    scriptArgs = "%i";
    serviceConfig = {
      Type = "oneshot";
      User = "john";
    };
    script = ''
      set -a; . /run/agenix/ntfy-topic-url; set +a
      curl -fsS -m 20 -H "Title: $1 failed on office" -H "Priority: high" -H "Tags: rotating_light" \
        -d "journalctl -u $1 -n 200 on office" "$NTFY_TOPIC_URL"
    '';
  };
}

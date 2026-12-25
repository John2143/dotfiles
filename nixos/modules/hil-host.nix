# A machine with Sunspot boards plugged in (tests/hil in 2143-Labs/sunspot):
# USB access to debug probes for `plugdev`, and the bench's tools without
# `nix develop`, which is too heavy for a 1 GB Pi.
{pkgs, ...}: {
  services.udev.extraRules = builtins.readFile ../udev_embedded.rules;
  environment.systemPackages = with pkgs; [
    probe-rs-tools
    esptool
    dfu-util
    picocom
    (python3.withPackages (ps: [ps.argcomplete ps.paho-mqtt ps.pyserial]))
  ];
}

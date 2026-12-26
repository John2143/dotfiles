# A machine with Sunspot boards plugged in (tests/hil in 2143-Labs/sunspot):
# USB access to debug probes for `plugdev`, and the bench's tools without
# `nix develop`, which is too heavy for a 1 GB Pi.
{pkgs, ...}: let
  hilPython = pkgs.python3.withPackages (ps: [ps.argcomplete ps.paho-mqtt ps.pyserial]);
in {
  services.udev.extraRules = builtins.readFile ../udev_embedded.rules;
  environment.systemPackages = with pkgs; [
    probe-rs-tools
    esptool
    dfu-util
    picocom
    # system-path installs the doc output of every package; this env's doc
    # points at python3-doc, which does not build with the locked nixpkgs.
    # The tools remain installed; only the docs output is skipped.
    (builtins.removeAttrs hilPython ["doc"])
  ];
}

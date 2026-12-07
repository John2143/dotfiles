# btproxy — ESPHome-compatible Bluetooth proxy that runs on a Linux host.
#
# Not in nixpkgs. Home Assistant adds it through the ESPHome integration on
# port 6053, exactly like an ESP32 proxy, so the HA pod keeps its own network
# namespace and never needs the host's Bluetooth stack.
{
  lib,
  buildGoModule,
  fetchFromGitHub,
}:

buildGoModule rec {
  pname = "btproxy";
  version = "0.10.0";

  src = fetchFromGitHub {
    owner = "yuzi-co";
    repo = "btproxy";
    tag = "v${version}";
    hash = "sha256-raqQIOC1JzOiYqhJB6MRYm42DTUZ5CofUIn0sJSO9CM=";
  };

  vendorHash = "sha256-0CvWnhT4uH5x2Ka7bxQIVWcT6lLNlPNdKqMSA4EPbkY=";

  subPackages = ["cmd/btproxy"];

  # The upstream deb/rpm recipes build with -trimpath; keep the binary small and
  # reproducible the same way.
  ldflags = [
    "-s"
    "-w"
    "-X"
    "main.version=${version}"
  ];

  meta = {
    description = "ESPHome-compatible Bluetooth proxy for Linux, Windows and OpenWrt";
    homepage = "https://github.com/yuzi-co/btproxy";
    license = lib.licenses.mit;
    mainProgram = "btproxy";
  };
}

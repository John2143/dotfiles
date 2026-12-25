# tailmix — connect one machine to multiple Tailscale tailnets.
#
# Not in nixpkgs. Pinned to the v0.1.25 release commit; Nix owns the binary and
# the service, and the daemon is started with auto-updates and log upload off.
{
  lib,
  buildGoModule,
  fetchFromGitHub,
}:

buildGoModule rec {
  pname = "tailmix";
  version = "0.1.25";
  commit = "14c5df7de3bc1d2f5d1e7749d09c64e818f2ac33";

  src = fetchFromGitHub {
    owner = "maisem";
    repo = "tailmix";
    tag = "v${version}";
    hash = "sha256-VUgoqkjjB57Q3zEG5Mha+hVhvpZ9ktby2fSDaWKTv/w=";
  };

  vendorHash = "sha256-VILCbUHiQlDEQJIRAOSr6BLW4+EFb7zzeM8/kr7dGrA=";

  subPackages = ["cmd/tailmix" "cmd/tailmixd"];
  env.CGO_ENABLED = 0;
  doCheck = false;

  ldflags = [
    "-s"
    "-w"
    "-X"
    "github.com/maisem/tailmix/version.shortStamp=v${version}"
    "-X"
    "github.com/maisem/tailmix/version.longStamp=v${version}-t${builtins.substring 0 9 commit}"
    "-X"
    "github.com/maisem/tailmix/version.gitCommitStamp=${commit}"
  ];

  meta = {
    description = "Connect one machine to multiple Tailscale tailnets";
    homepage = "https://github.com/maisem/tailmix";
    license = lib.licenses.bsd3;
    mainProgram = "tailmix";
  };
}

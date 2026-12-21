# gVisor (runsc) as an extra containerd runtime, so tenant pods can run in a
# user-space kernel: cloud-argo's RuntimeClass `gvisor` (handler runsc) and
# its admission policies force it for every namespace labelled
# 2143.me/tenant. Platform pods keep runc.
#
# k3s renders containerd's config from this template; `template "base"` keeps
# the stock k3s config and only appends the runtime (docs.k3s.io/advanced,
# "Base template"), so nothing k3s generates is copied here. All three nodes
# get it, so the config is identical even though tenants never run on
# plat-home.
{pkgs, ...}: let
  # gVisor 20260714.0, built from the unstable recipe. Two constraints pin it:
  # - >= 20260609: older runsc (e.g. nixos-26.05's 20260406.0) has no ambient
  #   capabilities, so prctl(PR_CAP_AMBIENT, PR_CAP_AMBIENT_CLEAR_ALL) returns
  #   EINVAL and Fluxer's fluxerd exits ("clear ambient capabilities: invalid
  #   argument"). gVisor added them in 4886c6690 (2026-06-09).
  # - before 20260731: later releases run the sentry and other helpers as
  #   separate gvisor-bin/ sidecars, which nixpkgs does not install, so every
  #   sandbox fails with: sidecar "gvisor_sentry" not usable. That is why
  #   unstable's 20261116.0 cannot be used yet.
  # rev is the go-branch merge of release-20260714.0-19 (the branch nixpkgs
  # builds from). Move back to pkgs.gvisor once nixpkgs ships the sidecars.
  #
  # nixpkgs 20261207.4 does ship them: its recipe builds runsc/cmd/sentry and
  # the other gvisor-bin/ helpers, which this source does not have ("stat
  # /build/source/runsc/cmd/sentry: directory not found"). Until the sidecar
  # release is tested against the tenants, keep the pin and restore the
  # pre-sidecar build (subPackages + postInstall from nixpkgs c555305).
  gvisor = pkgs.gvisor.overrideAttrs (_: {
    version = "20260714.0";
    src = pkgs.fetchFromGitHub {
      owner = "google";
      repo = "gvisor";
      rev = "59b60cdf8c45b9ac74058d59a989dac4fd7fa611";
      hash = "sha256-lBhWYuitInZa9/vr+KpOnXfEN1dL5fNtkr0xg7kG8ZE=";
    };
    vendorHash = "sha256-5k2fJofQ1Wu3WVorGBuolvW2dgHPuQFErONCwQuAves=";
    subPackages = [
      "runsc"
      "shim"
    ];
    postInstall = ''
      # Needed for the 'runsc do' subcommand
      wrapProgram $out/bin/runsc \
        --prefix PATH : ${pkgs.lib.makeBinPath [pkgs.iproute2 pkgs.iptables pkgs.procps]}
      mv $out/bin/shim $out/bin/containerd-shim-runsc-v1
    '';
  });
in {
  # containerd runs as a child of k3s and finds containerd-shim-runsc-v1 (and
  # the shim finds runsc) on the k3s service's PATH.
  systemd.services.k3s.path = [gvisor];
  environment.systemPackages = [gvisor];

  services.k3s.containerdConfigTemplateV3 = ''
    {{ template "base" . }}

    [plugins.'io.containerd.cri.v1.runtime'.containerd.runtimes.runsc]
      runtime_type = "io.containerd.runsc.v1"
  '';
}

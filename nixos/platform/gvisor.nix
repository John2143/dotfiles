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
{
  pkgs,
  inputs,
  ...
}: let
  # gVisor from nixos-26.05, not unstable. Unstable's gvisor 20261116.0 runsc
  # starts a separate gvisor_sentry binary that the package does not install,
  # so every sandbox fails with: sidecar "gvisor_sentry" not usable: stat
  # .../bin/gvisor-bin/gvisor_sentry: no such file or directory. Move back to
  # pkgs.gvisor once nixpkgs ships the sentry.
  gvisor = inputs.nixpkgs-stable.legacyPackages.${pkgs.stdenv.hostPlatform.system}.gvisor;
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

# John's VM on Ewan's tailnet, reached through the subnet route `jonathan`
# advertises. By IP: tailmix does not serve Headscale extra_records.
{pkgs, ...}: {
  programs.ssh.extraConfig = ''
    Host jonathan-vm john2143.vm.tailnet.internal
      HostName 10.249.52.10
      User john2143
      IdentityFile ~/.ssh/id_mldsa44-ed25519_ewan
      IdentitiesOnly yes
  '';
  programs.ssh.knownHosts.jonathan-vm = {
    hostNames = ["10.249.52.10"];
    publicKey = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIMoH+rqdnnC/JmakdQJuXXY5VoRc1r4NVXZ8vtyrl5Mx";
  };

  # Podman's own SSH client cannot read ML-DSA keys, in the identity file or in
  # known_hosts, so OpenSSH forwards the socket for the length of each command.
  environment.systemPackages = [
    (pkgs.writeShellScriptBin "podman-jonathan" ''
      dir=$(mktemp -d /tmp/podman-jonathan.XXXXXX) || exit
      trap 'ssh -S "$dir/ctl" -O exit jonathan-vm 2>/dev/null; rm -rf "$dir"' EXIT
      ssh -fNM -S "$dir/ctl" -o ExitOnForwardFailure=yes \
        -L "$dir/podman.sock:/run/compute/podman.sock" jonathan-vm || exit
      podman --remote --url "unix://$dir/podman.sock" "$@"
    '')
  ];
}

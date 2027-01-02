# John's VM on Ewan's tailnet, reached through the subnet route `jonathan`
# advertises. By IP: tailmix does not serve Headscale extra_records.
{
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
}

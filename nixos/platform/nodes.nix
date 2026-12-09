# The voters of the US platform cluster (plan: us-platform-cluster-plan.md,
# phases 1-2 in ~/repos/bigp-tofu and argo/platform-argo).
#
# One place for every per-node fact: the flake turns each entry into a host,
# bigp-tofu/platform describes the VM at home, and the k3s flags in phase 2
# read wgAddress. Addresses are static; none of the three uses DHCP for its
# real configuration (the installers do, briefly).
#
#   provider    Hosting provider, rendered as the 2143.me/provider label.
#   atHome      Runs on the home hypervisor (bigp): labelled 2143.me/site=home,
#               tainted so cloud workloads stay off it, and its API reachable
#               from the LAN.
#   qemuGuest   Enable the QEMU guest agent. Only plat-home, whose hypervisor
#               is ours, is verified from outside.
#   topologyRegion/topologyZone  Standard topology.kubernetes.io labels: the
#               coarse group all three share, and each node's failure domain.
#
#   publicIPv4  null unless the node is a public edge (the two cloud voters).
#   wgAddress   wg-plat mesh address: k3s --node-ip/--advertise-address and
#               the flannel VXLAN interface live here, so this is the node's
#               identity inside the cluster.
#   wgAddress6  wg-plat ULA. Static on purpose: k3s --node-ip takes both
#               families and flannel's IPv6 VXLAN device uses this address,
#               so every peer lists it in allowedIPs.
#   wgPublicKey wg-plat public key. The private key is generated on the node
#               (/var/lib/wireguard/wg-plat.key) and never leaves it; a
#               reinstalled node gets a new key and this value must be updated.
#   wgHomeAddress  wg-home address on the pite link (10.97.0.11/.12). Only the
#               two cloud voters have this interface; plat-home is scraped by
#               the single Alloy over wg-plat instead.
#   wgHomePublicKey wg-home public key. Same rule as wgPublicKey: generated on
#               the node (/var/lib/wireguard/wg-home.key); null until the first
#               deploy prints it.
#   mac         must match the NIC exactly; the network config matches on the
#               MAC, never on the interface name (it is not stable across
#               kernels or providers).
#   address6    Static IPv6 in CIDR form. The cloud voters get their public
#               address (they may later front IPv6); plat-home gets the home
#               ULA, because the LAN has no public prefix.
#   gateway6    IPv6 default gateway, or absent. plat-home has none: a ULA is
#               link-local to the home LAN only.
{
  plat-bos = {
    provider = "hostinger";
    topologyRegion = "us-east";
    topologyZone = "bos";
    publicIPv4 = "2.25.220.79";
    wgAddress = "10.98.1.11";
    wgAddress6 = "fd00:98::11";
    wgPublicKey = "Kfe6vAY6ypBtYDj4GjceIZt6B69LNs0eDKhy+R9smCk=";
    wgHomeAddress = "10.97.0.11";
    wgHomePublicKey = "FrJZVzXw2aN6NvZs2cyatvXfNkzQjem++SsvdNx+zzU=";
    voter = true;
    edge = true;
    diskDevice = "/dev/sda";
    useEFI = false;
    registryTenants = ["hamfie" "timestone"];
    mac = "e2:e8:d4:c6:53:d2";
    address = "2.25.220.79/24";
    gateway = "2.25.220.254";
    # Keep the /48: the gateway sits inside it, so it stays on-link. Narrowing
    # to /64 breaks the default route unless GatewayOnLink=true or a /128 link
    # route is added.
    address6 = "2a02:4780:95:7d58::1/48";
    gateway6 = "2a02:4780:95::1";
    nameservers = ["1.1.1.1" "9.9.9.9"];
  };

  plat-home = {
    provider = "proxmox";
    atHome = true;
    qemuGuest = true;
    topologyRegion = "us-east";
    topologyZone = "dc";
    publicIPv4 = null;
    wgAddress = "10.98.1.13";
    wgAddress6 = "fd00:98::13";
    wgPublicKey = "ZCQPELIDE26ESiiIMsipXqgXrjHilxG9I/TbDEAa71Q=";
    voter = true;
    edge = false;
    diskDevice = "/dev/sda";
    useEFI = false;
    mac = "bc:24:11:00:00:50";
    address = "192.168.5.50/24";
    gateway = "192.168.5.1";
    address6 = "fd00:1::50/64";
    nameservers = ["192.168.5.1"];
  };

  # Captured from the running Ubuntu 2026-11-26 (cloud-init netplan, lsblk,
  # lspci): KVM, virtio-scsi + virtio-net, legacy BIOS (no /sys/firmware/efi),
  # one 100 GB disk. The 00:50:56 MAC prefix is Contabo's allocation, not
  # VMware. The IPv6 address is the one Contabo's panel assigns; the gateway
  # fe80::1 comes from the cloud-init netplan captured at install, not a live
  # probe, so N2's dead-man timer is what proves it.
  plat-nyc = {
    provider = "contabo";
    topologyRegion = "us-east";
    topologyZone = "nyc";
    publicIPv4 = "31.132.60.154";
    wgAddress = "10.98.1.12";
    wgAddress6 = "fd00:98::12";
    wgPublicKey = "ledWE/cBJzBtW0tpJnjUC8IC77/zEsnBBF8N9bciRSA=";
    wgHomeAddress = "10.97.0.12";
    wgHomePublicKey = "PmdpJU7YIwiEc9A82Tex5YagFJ7Hwv2bXHcw6PcTfw8=";
    voter = true;
    edge = true;
    diskDevice = "/dev/sda";
    useEFI = false;
    registryTenants = ["ewan" "demo" "slapp"];
    mac = "00:50:56:69:f8:c7";
    address = "31.132.60.154/22";
    gateway = "31.132.60.1";
    address6 = "2605:a144:2378:9787::1/64";
    gateway6 = "fe80::1";
    nameservers = ["209.126.15.53" "195.179.224.53"];
  };
}

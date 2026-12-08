# Home OpenBao static seal keys, decrypted to real files (not the usual
# /run/agenix symlinks) because the OpenBao pods mount /run/openbao-seal as a
# hostPath directory: a symlink into /run/agenix.d/<generation> would point at
# nothing inside the container. gid 64100 is fixed because the pods name it
# numerically (supplementalGroups); root owns the files and the pods only read.
#
# These keep the key out of Kubernetes entirely — no Secret, nothing in etcd or
# in the etcd snapshots. Rotation adds the next file as the seal's current_key
# and demotes the old one to previous_key (apps/openbao.yaml); never re-encrypt
# in place. seal-v1 is retired: the rollout that dropped previous_key unsealed
# every server with seal-v2 alone, so the entry keys are wrapped under v2.
{...}: {
  users.groups.openbao-seal.gid = 64100;

  age.secrets.home-openbao-seal-v2 = {
    file = ../../secrets/home-openbao-seal-v2.age;
    path = "/run/openbao-seal/seal-v2";
    symlink = false;
    mode = "0440";
    owner = "root";
    group = "openbao-seal";
  };
}

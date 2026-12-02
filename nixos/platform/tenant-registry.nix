# Data volume for a tenant's platform registry (cloud-argo charts/tenant
# `registry.*`): a fixed-size ext4 image, loop-mounted at
# /var/lib/tenant-registry/<tenant> and bound to the registry as a static
# local PersistentVolume.
#
# Why a loop image: the cluster's only storage class, local-path, does not
# enforce size, and the registry must not be able to fill the node's root
# disk. An ext4 image of a fixed size is a hard cap that needs no quota
# support from the root filesystem.
#
# The image is created once and never reformatted: the oneshot only runs
# mkfs when the file does not exist yet. Growing it is a manual job.
#
# `nofail` is safe: if the mount fails, the mountpoint is an empty root-owned
# directory on /, so zot (which runs as 65532) cannot write there and
# crash-loops instead of filling the root disk.
{
  config,
  lib,
  pkgs,
  ...
}: let
  cfg = config.custom.platform;
  imageDir = "/var/lib/tenant-registry/images";

  forTenant = t: let
    img = "${imageDir}/${t}.img";
    mountPoint = "/var/lib/tenant-registry/${t}";
    # systemd's escaping of mountPoint; exact only for [a-z0-9] names,
    # which the assertion below enforces.
    mountUnit = "var-lib-tenant\\x2dregistry-${t}.mount";
  in {
    assertions = [
      {
        # The ext4 label "treg-<t>" may be at most 16 characters.
        assertion = builtins.match "[a-z0-9]{1,10}" t != null;
        message = "custom.platform.registryTenants: \"${t}\" must be 1-10 characters of [a-z0-9]";
      }
    ];

    systemd.services."tenant-registry-image-${t}" = {
      description = "Create the ${t} registry image";
      unitConfig = {
        DefaultDependencies = false;
        RequiresMountsFor = imageDir;
      };
      before = [mountUnit];
      requiredBy = [mountUnit];
      serviceConfig = {
        Type = "oneshot";
        RemainAfterExit = true;
      };
      script = ''
        set -eu
        img=${img}
        if [ ! -e "$img" ]; then
          ${pkgs.coreutils}/bin/mkdir -p ${imageDir}
          ${pkgs.coreutils}/bin/rm -f "$img.tmp"
          ${pkgs.coreutils}/bin/truncate -s 5G "$img.tmp"
          ${pkgs.e2fsprogs}/bin/mkfs.ext4 -q -F -m 0 -L "treg-${t}" "$img.tmp"
          ${pkgs.coreutils}/bin/mv "$img.tmp" "$img"
        fi
      '';
    };

    fileSystems.${mountPoint} = {
      device = img;
      fsType = "ext4";
      options = ["loop" "nofail" "x-systemd.requires=tenant-registry-image-${t}.service"];
    };

    # zot and its cleaner run as 65532. lost+found too: zot's GC walks the
    # whole storage root and stops at a directory it cannot open.
    systemd.services."tenant-registry-perms-${t}" = {
      description = "Hand the ${t} registry volume to UID 65532";
      after = [mountUnit];
      requires = [mountUnit];
      wantedBy = ["multi-user.target"];
      serviceConfig = {
        Type = "oneshot";
        RemainAfterExit = true;
      };
      script = ''
        ${pkgs.coreutils}/bin/chown 65532:65532 ${mountPoint}
        ${pkgs.coreutils}/bin/chmod 0700 ${mountPoint}
        if [ -d ${mountPoint}/lost+found ]; then
          ${pkgs.coreutils}/bin/chown 65532:65532 ${mountPoint}/lost+found
        fi
      '';
    };
  };
  tenants = map forTenant cfg.registryTenants;
in {
  # Merged per option: a top-level mkMerge over a list computed from config
  # would make the module system recurse into its own definitions.
  config = {
    assertions = lib.concatMap (x: x.assertions) tenants;
    systemd.services = lib.mkMerge (map (x: x.systemd.services) tenants);
    fileSystems = lib.mkMerge (map (x: x.fileSystems) tenants);
    systemd.tmpfiles.rules = lib.optionals (tenants != []) [
      "d /var/lib/tenant-registry 0755 root root - -"
      "d ${imageDir} 0700 root root - -"
    ];
  };
}

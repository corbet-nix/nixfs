# SPDX-License-Identifier: MIT OR Apache-2.0
#
# nixfs.zfs -- ZFS datasets as a declared fact, on NixOS.
#
# The shared option surface, manifest and converge units live in ./zfs-common.nix (also behind
# the system-manager backend in ./zfs-arch.nix). This file is only the NixOS backend: it says
# where the `zfs` userland comes from (the package that provides the loaded kernel module, so
# the two can never drift apart), that the host must have ZFS enabled, and that pools are
# imported by NixOS's own `zfs-import.target` before convergence runs.
{
  config,
  lib,
  pkgs,
  ...
}:

let
  cfg = config.nixfs.zfs;
  zfsPackage = config.boot.zfs.package;
in
{
  imports = [ ./zfs-common.nix ];

  config = lib.mkIf cfg.enable {
    assertions = [
      {
        assertion = config.boot.zfs.enabled;
        message = "nixfs.zfs needs ZFS on this host (boot.supportedFilesystems = [ \"zfs\" ] or a ZFS file system).";
      }
    ];

    nixfs.zfs = {
      zfsBin = lib.mkDefault "${zfsPackage}/bin/zfs";
      zpoolBin = lib.mkDefault "${zfsPackage}/bin/zpool";
      systemctlBin = lib.mkDefault "${config.systemd.package}/bin/systemctl";
    };

    systemd.services.nixfs-zfs-converge = {
      after = [ "zfs-import.target" ] ++ cfg.after;
      wants = [ "zfs-import.target" ];
      # Ordered before the mount pass, the unit sits in early boot and must not carry the default
      # dependencies (After=basic.target would close an ordering cycle through local-fs.target, which
      # systemd breaks by deleting other jobs -- found by the VM test, which now watches for it).
      before = lib.optionals cfg.beforeMount [
        "zfs-mount.service"
        "shutdown.target"
      ];
      conflicts = lib.optional cfg.beforeMount "shutdown.target";
      unitConfig = lib.mkIf cfg.beforeMount { DefaultDependencies = false; };
      path = [
        zfsPackage
        pkgs.util-linux
      ];
    };
  };
}

# SPDX-License-Identifier: MIT OR Apache-2.0
#
# nixfs.zfs -- ZFS datasets as a declared fact, on a non-NixOS host under system-manager.
#
# The shared option surface, manifest and converge units live in ./zfs-common.nix (also behind
# the NixOS backend in ./zfs.nix). This file is only the system-manager backend. It touches no
# `config.boot.zfs` and no `config.systemd.package` -- those options do not exist here -- and
# instead points the converge tool at the host's own distro userland (`/usr/bin/zfs`,
# `/usr/bin/zpool`, `/usr/bin/systemctl`), so the userland always matches the loaded kernel
# module the distribution ships. Pool import is the host's own affair: it names the importing
# units in `nixfs.zfs.after` (for example `[ "zfs-mount.service" ]`), and this backend adds no
# NixOS-only target of its own.
#
# Defaults differ from NixOS in two deliberate ways: nothing is ordered before a mount pass
# this backend cannot see (`beforeMount` and `mountCreated` default off), and the converge unit
# is wanted by no boot target (`wantedBy` defaults to `[ ]`) -- on these hosts it is driven by
# its timer, or queued by the kick unit when `kick` is set, unless the host opts into a target.
{
  config,
  lib,
  ...
}:

let
  cfg = config.nixfs.zfs;
in
{
  imports = [ ./zfs-common.nix ];

  config = lib.mkIf cfg.enable {
    nixfs.zfs = {
      beforeMount = lib.mkDefault false;
      mountCreated = lib.mkDefault false;
      wantedBy = lib.mkDefault [ ];
      zfsBin = lib.mkDefault "/usr/bin/zfs";
      zpoolBin = lib.mkDefault "/usr/bin/zpool";
      systemctlBin = lib.mkDefault "/usr/bin/systemctl";
    };

    systemd.services.nixfs-zfs-converge = {
      after = cfg.after;
    };
  };
}

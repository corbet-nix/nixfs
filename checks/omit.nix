# SPDX-License-Identifier: MIT OR Apache-2.0
# checks/omit.nix
#
# Claim 7 (verbatim from checks/default.nix results): omit removes, says so,
# and cannot rot. Includes the stale-entry and typo negative fixtures (both
# must fail the build).
{
  lib,
  cfg-omit,
  cfg-everything,
  fsNames,
  nixosBuildFails,
  check,
}:
[
  # --- 7. omit removes, says so, and cannot rot ---------------------------------------
  (check "omit/removes-the-package" (
    !(lib.elem "hfsprogs" cfg-omit.nixfs.packageNames)
    && lib.elem "udftools" cfg-omit.nixfs.packageNames
  ) "got: ${builtins.toJSON cfg-omit.nixfs.packageNames}")

  (check "omit/warns-that-the-host-diverges" (lib.any (
    w: lib.hasInfix "hfsprogs" w
  ) cfg-omit.warnings) "warnings: ${builtins.toJSON cfg-omit.warnings}")

  (check "omit/silent-when-empty" (
    cfg-everything.warnings == [ ]
  ) "warnings: ${builtins.toJSON cfg-everything.warnings}")

  # An omission for something this host was never going to install is a stale or typo'd entry;
  # either way it removes nothing while looking like it does.
  # Control for the refusals below: the same helper accepts a valid configuration, so they do not pass on a typo.
  (check "omit/valid-configuration-builds" (!(nixosBuildFails {
    nixfs.filesystems = fsNames;
    nixfs.omit = [ "hfsprogs" ];
  })) "expected a valid omit entry to build, but it failed")

  (check "omit/stale-entry-fails-the-build" (nixosBuildFails
    {
      nixfs.filesystems = [ "btrfs" ];
      nixfs.omit = [ "hfsprogs" ];
    }
  ) "expected an omission for a package this host never installs to fail the build, but it succeeded")

  (check "omit/typo-fails-the-build" (nixosBuildFails {
    nixfs.filesystems = fsNames;
    nixfs.omit = [ "hfsprog" ];
  }) "expected a typo'd omit entry to fail the build, but it succeeded")
]

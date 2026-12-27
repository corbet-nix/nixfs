# SPDX-License-Identifier: MIT OR Apache-2.0
# Every release in ../pins.json is really downloaded and compared with its checksum: the dependency bot writes both, and a
# wrong one must turn this repository red before the proposal can merge. The name carries the version, so a new release is
# always fetched. The released property policy (the one compiled into nixfs-zfs) must be, byte for byte, the file that
# lib/zfs.nix reads here: two copies of one contract, and the tool changes live datasets by it.
{ pkgs }:
let
  pins = builtins.fromJSON (builtins.readFile ../pins.json);
  files = builtins.mapAttrs (name: pin: pkgs.fetchurl { name = "${name}-${pin.version}"; inherit (pin) url sha256; }) pins;
in
assert pkgs.lib.assertMsg (pins.nixfs-zfs.version == pins.nixfs-zfs-policy.version)
  "pins.json: nixfs-zfs and nixfs-zfs-policy come from one release and must have one version";
pkgs.runCommand "released-pins" { files = builtins.attrValues files; } ''
  cmp ${files.nixfs-zfs-policy} ${../lib/zfs-policy.json} || {
    echo "lib/zfs-policy.json differs from the policy compiled into the released nixfs-zfs" >&2
    exit 1
  }
  touch $out
''

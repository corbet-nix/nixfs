# SPDX-License-Identifier: MIT OR Apache-2.0
#
# The converge tool: the released static binary of nixfs-zfs, built in corbet-infra/chqf, fetched by version and
# checksum; nothing is compiled here. Both are in pins.json at the repository root, which the dependency bot writes;
# checks/pins.nix downloads and compares them. The package takes the consumer's own `pkgs` (R9: a module never
# brings its own nixpkgs).
{ lib, stdenvNoCC, fetchurl }:
let
  pin = (builtins.fromJSON (builtins.readFile ../pins.json)).nixfs-zfs;
in
stdenvNoCC.mkDerivation {
  pname = "nixfs-zfs";
  inherit (pin) version;

  src = fetchurl { inherit (pin) url sha256; };

  dontUnpack = true;
  dontBuild = true;
  # the binary stays byte-identical to the release (static: nothing to patch, already stripped)
  dontFixup = true;

  installPhase = ''
    runHook preInstall
    install -Dm755 $src $out/bin/nixfs-zfs
    runHook postInstall
  '';

  doInstallCheck = true;
  installCheckPhase = ''
    runHook preInstallCheck
    test "$($out/bin/nixfs-zfs --version)" = "nixfs-zfs ${pin.version}"
    runHook postInstallCheck
  '';

  meta = {
    description = "Create-only convergence of ZFS datasets against a declared catalog";
    license = [
      lib.licenses.mit
      lib.licenses.asl20
    ];
    mainProgram = "nixfs-zfs";
    platforms = [ "x86_64-linux" ];
    sourceProvenance = [ lib.sourceTypes.binaryNativeCode ];
  };
}

# SPDX-License-Identifier: MIT OR Apache-2.0
# modules/content-integrity.nix: every package still evaluates in this nixpkgs (a rename, a removal or a
# new "insecure" mark fails here, not on the consumer), and the redundant PDF engines are all present.
{
  lib,
  pkgs,
  check,
}:

let
  packages = (import ../modules/content-integrity.nix { inherit pkgs; }).environment.systemPackages;
  names = map lib.getName packages;
  engines = [
    "poppler-utils"
    "ghostscript"
    "qpdf"
    "mupdf"
  ];
in
[
  (check "content-integrity: every package evaluates" (lib.all (p: p.drvPath != "") packages) (
    toString names
  ))
  (check "content-integrity: the redundant PDF engines" (lib.all (
    e: lib.any (lib.hasPrefix e) names
  ) engines) (toString names))
]

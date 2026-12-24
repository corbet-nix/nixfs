# SPDX-License-Identifier: MIT OR Apache-2.0
# checks/volume-guard.nix
#
# EVAL-TIME tests of modules/volume-guard.nix, evaluated through BOTH NixOS's
# eval-config and system-manager's makeSystemConfig. Nothing here boots or
# mounts anything; the claims under test are about the unit that is rendered
# and about the paths that are refused at evaluation time.
{
  lib,
  nixpkgs,
  system,
  systemManagerLib,
  volumeGuardModule,
  check,
}:

let
  # ── NixOS backend ──────────────────────────────────────────────────────────
  evalNixos =
    extraConfig:
    (import (nixpkgs + "/nixos/lib/eval-config.nix") {
      inherit system;
      modules = [
        volumeGuardModule
        extraConfig
        {
          boot.loader.grub.enable = false;
          fileSystems."/" = {
            device = "none";
            fsType = "tmpfs";
          };
          system.stateVersion = "25.05";
        }
      ];
    }).config;

  nixosBuildFails =
    extraConfig:
    !(builtins.tryEval (builtins.seq (evalNixos extraConfig).system.build.toplevel.drvPath true)).success;

  # ── system-manager backend ─────────────────────────────────────────────────
  evalSm =
    extraConfig:
    (systemManagerLib.makeSystemConfig {
      modules = [
        volumeGuardModule
        extraConfig
        { nixpkgs.hostPlatform = system; }
      ];
    }).config;

  # system-manager may either leave a failing assertion in the list or throw
  # the assertion failure while the config is forced; either is a refusal.
  smAssertionFails =
    extraConfig:
    let
      attempted = builtins.tryEval (builtins.deepSeq (evalSm extraConfig).assertions true);
    in
    !attempted.success || lib.any (a: !a.assertion) (evalSm extraConfig).assertions;

  disabledNixos = evalNixos { };
  disabledSm = evalSm { };

  emptyNixos = evalNixos { nixfs.volumeGuard.enable = true; };
  emptySm = evalSm { nixfs.volumeGuard.enable = true; };

  enabledNixos = evalNixos {
    nixfs.volumeGuard = {
      enable = true;
      paths = [
        "/tank"
        "/cold"
      ];
      directPaths = [ "/tank/containers/box/cold" ];
    };
  };
  svcNixos = enabledNixos.systemd.services.volume-guard;
  execNixos = svcNixos.serviceConfig.ExecStart;

  enabledSm = evalSm {
    nixfs.volumeGuard = {
      enable = true;
      paths = [
        "/tank"
        "/vault"
      ];
    };
  };
  svcSm = enabledSm.systemd.services.volume-guard;
  execSm = svcSm.serviceConfig.ExecStart;

  # Order of the paths in ExecStart: each needle must appear, and each pair
  # must appear in the listed order. lib.indexOf is not in this nixpkgs, so
  # the order is proven by splitting on the later needle and checking the
  # earlier one survives in the head.
  words = lib.splitString " " execNixos;
  tokens = lib.drop 1 words;
  # lib.findFirst returns the element here, not its index, so positions come
  # from imap0 instead; an absent needle reports the list length.
  posOf =
    needle:
    let
      hits = lib.filter (i: i != null) (lib.imap0 (i: w: if w == needle then i else null) tokens);
    in
    if hits == [ ] then builtins.length tokens else builtins.head hits;
  before = a: b: posOf a < posOf b;
in
[
  # 1. Disabled by default: no unit on either backend.
  (check "volume-guard: disabled by default emits no unit on NixOS" (
    disabledNixos.nixfs.volumeGuard.enable == false && !(disabledNixos.systemd.services ? volume-guard)
  ) "enable=${toString disabledNixos.nixfs.volumeGuard.enable}")
  (check "volume-guard: disabled by default emits no unit on system-manager" (
    disabledSm.nixfs.volumeGuard.enable == false && !(disabledSm.systemd.services ? volume-guard)
  ) "enable=${toString disabledSm.nixfs.volumeGuard.enable}")

  # 2. Enabled with no paths: no unit on either backend.
  (check "volume-guard: enabled with no paths emits no unit on NixOS" (
    !(emptyNixos.systemd.services ? volume-guard)
  ) "paths=${toString emptyNixos.nixfs.volumeGuard.paths}")
  (check "volume-guard: enabled with no paths emits no unit on system-manager" (
    !(emptySm.systemd.services ? volume-guard)
  ) "paths=${toString emptySm.nixfs.volumeGuard.paths}")

  # 3. Enabled on NixOS with paths and directPaths.
  (check "volume-guard: NixOS unit is a oneshot that remains after exit and restarts on change" (
    svcNixos.serviceConfig.Type == "oneshot"
    && svcNixos.serviceConfig.RemainAfterExit == true
    && svcNixos.restartIfChanged == true
  ) "Type=${svcNixos.serviceConfig.Type}")
  (check "volume-guard: NixOS unit is wanted by multi-user.target and ordered after local-fs.target" (
    lib.elem "multi-user.target" svcNixos.wantedBy && lib.elem "local-fs.target" svcNixos.after
  ) "wantedBy=${toString svcNixos.wantedBy}, after=${toString svcNixos.after}")
  (check "volume-guard: NixOS ExecStart carries the paths and --direct in order" (
    posOf "/tank" != builtins.length tokens
    && posOf "/cold" != builtins.length tokens
    && posOf "--direct" != builtins.length tokens
    && posOf "/tank/containers/box/cold" != builtins.length tokens
    && before "/tank" "/cold"
    && before "/cold" "--direct"
    && before "--direct" "/tank/containers/box/cold"
  ) "ExecStart=${execNixos}")
  (check "volume-guard: NixOS ExecStart names the guard script"
    (lib.hasInfix "volume-guard" execNixos)
    "ExecStart=${execNixos}"
  )

  # 4. Enabled on system-manager with paths only.
  (check "volume-guard: system-manager unit is a oneshot that remains after exit" (
    svcSm.serviceConfig.Type == "oneshot" && svcSm.serviceConfig.RemainAfterExit == true
  ) "Type=${svcSm.serviceConfig.Type}")
  (check "volume-guard: system-manager ExecStart carries its paths and no --direct" (
    lib.hasInfix "/tank" execSm && lib.hasInfix "/vault" execSm && !(lib.hasInfix "--direct" execSm)
  ) "ExecStart=${execSm}")

  # 5. Invalid paths are refused at evaluation time, on both backends.
  # Control for the refusals below: the same helper accepts a valid configuration, so they do not pass on a typo.
  (check "volume-guard: a valid configuration builds on NixOS" (!(nixosBuildFails {
    nixfs.volumeGuard = {
      enable = true;
      paths = [ "/tank" ];
    };
  })) "paths=[ /tank ]")
  (check "volume-guard: a relative path is refused on NixOS" (nixosBuildFails {
    nixfs.volumeGuard = {
      enable = true;
      paths = [ "relative/path" ];
    };
  }) "paths=[ relative/path ]")
  (check "volume-guard: \"/\" is refused on NixOS" (nixosBuildFails {
    nixfs.volumeGuard = {
      enable = true;
      paths = [ "/" ];
    };
  }) "paths=[ / ]")
  (check "volume-guard: a relative directPath is refused on NixOS" (nixosBuildFails {
    nixfs.volumeGuard = {
      enable = true;
      directPaths = [ "relative" ];
    };
  }) "directPaths=[ relative ]")
  (check "volume-guard: \"/\" as a directPath is refused on NixOS" (nixosBuildFails {
    nixfs.volumeGuard = {
      enable = true;
      directPaths = [ "/" ];
    };
  }) "directPaths=[ / ]")
  (check "volume-guard: a relative path leaves a failing system-manager assertion" (smAssertionFails {
    nixfs.volumeGuard = {
      enable = true;
      paths = [ "relative/path" ];
    };
  }) "paths=[ relative/path ]")
  (check "volume-guard: \"/\" leaves a failing system-manager assertion" (smAssertionFails {
    nixfs.volumeGuard = {
      enable = true;
      paths = [ "/" ];
    };
  }) "paths=[ / ]")
  (check "volume-guard: a relative directPath leaves a failing system-manager assertion" (
    smAssertionFails
      {
        nixfs.volumeGuard = {
          enable = true;
          directPaths = [ "relative" ];
        };
      }
  ) "directPaths=[ relative ]")
  (check "volume-guard: \"/\" as a directPath leaves a failing system-manager assertion" (
    smAssertionFails
      {
        nixfs.volumeGuard = {
          enable = true;
          directPaths = [ "/" ];
        };
      }
  ) "directPaths=[ / ]")
  (check "volume-guard: valid paths leave no failing system-manager assertion" (
    !(lib.any (a: !a.assertion) enabledSm.assertions)
  ) "assertions=${builtins.toJSON (map (a: a.assertion) enabledSm.assertions)}")
]

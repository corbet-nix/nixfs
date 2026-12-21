# SPDX-License-Identifier: MIT OR Apache-2.0
#
# nixfs.volumeGuard -- keep an absent volume's mount point unwritable.
#
# A volume root (the directory a volume mounts on) is normally empty. While
# the volume is absent, anything can write into that empty directory -- so
# data meant for the volume silently lands on the underlying filesystem
# instead, and is then hidden when the volume is mounted over it.
#
# This module sets the immutable attribute (`chattr +i`) on the empty
# directory underneath each declared volume root. Writes to it then fail
# with `EPERM` while the volume is absent, but a mount over it still works:
# mounting does not write into the directory, it covers it.
#
# Reaching the directory underneath needs care: after the volume is mounted,
# the path shows the volume's contents. The helper therefore binds `/` onto
# a private view with a plain (non-recursive) `mount --bind`, in which no
# mounted filesystem appears, and operates on the directories in that view.
# Entries in `directPaths` are the exception: they are reached directly,
# without the bind view, because they live inside a tree that is itself
# reached directly (for example a directory inside a container's root tree).
#
# The helper creates missing directories (mode 0755). It skips anything that
# is not a plain directory (a symlink, a regular file, ...) and any directory
# that is not empty, logging the skip to stderr and to
# `/run/volume-guard.status`. It always exits 0, so a stray file or a failed
# `chattr` is reported but never fails a switch or an activation.
#
# The mechanism is only standard tools from nixpkgs: `mount`/`umount` and
# `lsattr`/`chattr` (util-linux and e2fsprogs), plus coreutils. There is no
# compiled helper and no daemon; the guard runs once per boot and per switch.
{
  config,
  lib,
  pkgs,
  ...
}:

let
  cfg = config.nixfs.volumeGuard;

  isValidPath = p: lib.hasPrefix "/" p && p != "/";
  invalidPaths = lib.filter (p: !(isValidPath p));
  invalidDirectPaths = lib.filter (p: !(isValidPath p));

  guard = pkgs.writeShellScript "volume-guard" ''
    set -u
    export PATH=${
      lib.makeBinPath [
        pkgs.coreutils
        pkgs.gnugrep
        pkgs.util-linux
        pkgs.e2fsprogs
      ]
    }:$PATH
    : > /run/volume-guard.status
    view=$(mktemp -d /run/volume-guard.XXXXXX)
    mount --bind / "$view" || { echo "volume-guard: cannot bind /" >&2; rmdir "$view"; exit 0; }
    trap 'umount "$view"; rmdir "$view"' EXIT
    base=$view
    for p in "$@"; do
      if [ "$p" = --direct ]; then base=; continue; fi
      d=$base$p
      if [ ! -e "$d" ]; then mkdir -m 0755 -p "$d" && echo "$p: did not exist, created"; fi
      if [ ! -d "$d" ] || [ -L "$d" ]; then echo "$p: not a plain directory under the mount: NOT guarded" | tee -a /run/volume-guard.status >&2; continue; fi
      if lsattr -d "$d" 2>/dev/null | cut -d' ' -f1 | grep -q i; then echo "$p: guarded"; continue; fi
      if [ -n "$(ls -A "$d")" ]; then
        echo "$p: the directory under the mount holds $(ls -A "$d" | wc -l) entries: NOT guarded (look at them first)" | tee -a /run/volume-guard.status >&2; continue
      fi
      chattr +i "$d" && echo "$p: made immutable while unmounted" || echo "$p: chattr failed: NOT guarded" | tee -a /run/volume-guard.status >&2
    done
    exit 0
  '';
in
{
  options.nixfs.volumeGuard = {
    enable = lib.mkEnableOption "making empty volume-root mount points immutable while their volume is absent";

    paths = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ ];
      example = [
        "/tank"
        "/cold"
      ];
      description = ''
        Absolute paths of volume roots, reached through a plain (non-recursive) bind of `/`,
        so the directory underneath a mounted volume is the one that is guarded. The empty
        directory under each path receives the immutable attribute, so writes fail while the
        volume is absent but a mount over it still works. `"/"` and relative paths are refused.
      '';
    };

    directPaths = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ ];
      example = [ "/tank/containers/work/cold" ];
      description = ''
        Absolute paths of volume roots reached directly, without the bind view -- for mount
        points inside a tree that is itself reached directly, such as a directory inside a
        container's root tree. Guarded exactly like entries in `paths`. `"/"` and relative
        paths are refused.
      '';
    };
  };

  config = lib.mkIf cfg.enable {
    assertions = [
      {
        assertion = invalidPaths cfg.paths == [ ];
        message = ''
          nixfs.volumeGuard.paths entries must be absolute paths other than "/":
          ${lib.concatStringsSep ", " (invalidPaths cfg.paths)}. Making "/" immutable would
          break the host, and a relative path would guard the wrong directory.
        '';
      }
      {
        assertion = invalidDirectPaths cfg.directPaths == [ ];
        message = ''
          nixfs.volumeGuard.directPaths entries must be absolute paths other than "/":
          ${lib.concatStringsSep ", " (invalidDirectPaths cfg.directPaths)}. Making "/" immutable
          would break the host, and a relative path would guard the wrong directory.
        '';
      }
    ];

    systemd.services.volume-guard = lib.mkIf (cfg.paths != [ ] || cfg.directPaths != [ ]) {
      description = "Volume roots are unwritable while their volume is absent (immutable empty mount points)";
      wantedBy = [ "multi-user.target" ];
      after = [ "local-fs.target" ];
      restartIfChanged = true;
      serviceConfig = {
        Type = "oneshot";
        RemainAfterExit = true;
        ExecStart = "${guard} ${
          lib.escapeShellArgs (
            cfg.paths ++ lib.optional (cfg.directPaths != [ ]) "--direct" ++ cfg.directPaths
          )
        }";
      };
    };
  };
}

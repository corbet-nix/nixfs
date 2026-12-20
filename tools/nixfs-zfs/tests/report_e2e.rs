// SPDX-License-Identifier: MIT OR Apache-2.0
//! End to end: the built binary with `--zfs`/`--zpool` pointing at stubs that ANSWER the reads
//! (pool ONLINE with only the root present, every `get` answered) and log every mutating argv.
//! `converge --report` (with `--mount-created`, which a converging run honours) must leave the
//! log empty, while a converging counter-run with the same stub DOES log the creates — so the
//! log is not vacuously empty and the old code (which created under `--report`) would fail here.
//!
//! This is an integration test, not a unit test, so Cargo sets `CARGO_BIN_EXE_nixfs-zfs`
//! to the built binary. A unit test cannot name that path, and building the binary from
//! inside a test needs a nested cargo that the nix sandbox does not provide.
//!
//! The stubs use POSIX shell builtins only (printf/echo/case): the runner job's PATH holds
//! only the declared tools and `/usr/bin` holds nothing but `env`, so no cat/sed/awk/grep/jq.

use std::os::unix::fs::PermissionsExt;

const MANIFEST: &str = r#"{
  "schema": 1, "id": "abc", "mode": "report", "create": true, "failOnDrift": false,
  "pools": ["tank"],
  "catalog": ["tank","tank/a","tank/a/b"],
  "runtime": [],
  "datasets": [
    {"name":"tank","type":"filesystem","create":"auto","children":"managed","airbag":false,"demanded":false,
     "own":{"casesensitivity":"mixed","normalization":"formC","utf8only":"on","acltype":"nfsv4","recordsize":"1M"},
     "effective":{"casesensitivity":"mixed","normalization":"formC","utf8only":"on","acltype":"nfsv4","recordsize":"1M","mountpoint":"/tank"}},
    {"name":"tank/a","type":"filesystem","create":"auto","children":"managed","airbag":false,"demanded":false,
     "own":{},
     "effective":{"casesensitivity":"mixed","normalization":"formC","utf8only":"on","acltype":"nfsv4","recordsize":"1M","mountpoint":"/tank/a"}},
    {"name":"tank/a/b","type":"filesystem","create":"auto","children":"managed","airbag":false,"demanded":true,
     "own":{"recordsize":"128K"},
     "effective":{"casesensitivity":"mixed","normalization":"formC","utf8only":"on","acltype":"nfsv4","recordsize":"128K","mountpoint":"/tank/a/b"}}
  ]}"#;

// One `zfs get` row per property the manifest asks for on the pool root (tank). The pool root
// exists; tank/a and tank/a/b do not (empty listing below), so they are what would be created.
// Values match the manifest's effective values for tank, so tank itself drifts on nothing.
const ROOT_PROPS: &[(&str, &str)] = &[
    ("casesensitivity", "mixed"),
    ("normalization", "formC"),
    ("utf8only", "on"),
    ("acltype", "nfsv4"),
    ("recordsize", "1M"),
    ("mountpoint", "/tank"),
    ("canmount", "on"),
    ("mounted", "yes"),
    ("used", "0"),
    ("available", "1099511627776"),
];

fn zfs_stub_body(log: &std::path::Path) -> String {
    let mut props = String::new();
    for (k, v) in ROOT_PROPS {
        props.push_str(&format!(
            "printf '%s\\t%s\\t%s\\tlocal\\n' \"$ds\" {k:?} {v:?}\n"
        ));
    }
    // `get`: the code asks various (names, props) combos:
    //  - supported(): `get -H -o value <prop> tank`   -> one value line (non-empty = known)
    //  - gather():   `get -H -p -o name,property,value,source -t filesystem,volume <props> tank`
    //  - oversubscription(): used/available and reservation/refreservation on the live names
    //  - parent_is_mounted()/unmounted_path_ancestor(): canmount/mounted on a name
    //  - after-create verify: the explicit-at-create props of the created name
    //  - final gather may ask for a created name (after a real create in the counter-run the
    //    stub still lists only tank, so created names are normally never `get`-ed; if asked,
    //    answer with the requested properties, derived from the props argument).
    format!(
        "#!/bin/sh\n\
case \"${{1:-}}\" in\n\
create|set|inherit|mount|unmount|rename|destroy|snapshot) echo \"$@\" >> {log:?} ;;\n\
get)\n\
  case \"$*\" in\n\
    *\"value tank\"*) printf 'x\\n' ;;\n\
    *\"-o value\"*) printf 'x\\n' ;;\n\
    *)\n\
      for ds; do :; done\n\
      case \"$*\" in *\" tank\"|*\" tank \"*) ds=tank ;;\n\
      esac\n\
      case \"$ds\" in tank)\n\
{props}\
        ;; *)\n\
          for a in \"$@\"; do case \"$a\" in *,*) props_list=$a ;; esac; done\n\
          oldifs=$IFS; IFS=,; set -- $props_list; IFS=$oldifs\n\
          for p in \"$@\"; do printf '%s\\t%s\\t%s\\tlocal\\n' \"$ds\" \"$p\" \"-\"; done\n\
        ;;\n\
      esac ;;\n\
  esac ;;\n\
list)\n\
  case \"$*\" in\n\
    *\"-d 1\"*) printf 'tank\\tfilesystem\\n' ;;\n\
    *) printf 'tank\\tfilesystem\\n' ;;\n\
  esac ;;\n\
esac\nexit 0\n"
    )
}

#[test]
fn converge_report_never_calls_a_mutating_zfs() {
    let dir = std::env::temp_dir().join(format!("nixfs-zfs-report-e2e-{}", std::process::id()));
    std::fs::create_dir_all(&dir).unwrap();
    let log = dir.join("mutating.log");
    let _ = std::fs::remove_file(&log);
    let zfs_stub = dir.join("zfs-stub");
    std::fs::write(&zfs_stub, zfs_stub_body(&log)).unwrap();
    std::fs::set_permissions(&zfs_stub, std::fs::Permissions::from_mode(0o755)).unwrap();
    let zpool_stub = dir.join("zpool-stub");
    std::fs::write(
        &zpool_stub,
        "#!/bin/sh\nprintf 'tank\\tONLINE\\n'\nexit 0\n",
    )
    .unwrap();
    std::fs::set_permissions(&zpool_stub, std::fs::Permissions::from_mode(0o755)).unwrap();
    let manifest = dir.join("manifest.json");
    std::fs::write(&manifest, MANIFEST).unwrap();
    let exe = env!("CARGO_BIN_EXE_nixfs-zfs");
    let run = |report: bool, status: &std::path::Path| {
        let mut cmd = std::process::Command::new(exe);
        cmd.args(["converge", "--manifest", manifest.to_str().unwrap()]);
        if report {
            cmd.args(["--report", "--mount-created"]);
        }
        cmd.args([
            "--zfs",
            zfs_stub.to_str().unwrap(),
            "--zpool",
            zpool_stub.to_str().unwrap(),
            "--status",
            status.to_str().unwrap(),
        ]);
        cmd.output().unwrap()
    };

    // The dry run: reads succeed (pool ONLINE, empty dataset list), so the old code WOULD
    // reach `create` here. The report path must not.
    let status = dir.join("status.json");
    let out = run(true, &status);
    // Assert on the log BEFORE the exit code: on the old code the reads succeed and the run
    // reaches `create` (then fails the after-create verify against the stateless stub, exit 2),
    // so the logged create is the failure that matters, not the exit code.
    let logged_pre = std::fs::read_to_string(&log).unwrap_or_default();
    assert!(
        logged_pre.is_empty(),
        "mutating zfs calls were made:\n{logged_pre}"
    );
    assert_eq!(
        out.status.code(),
        Some(0),
        "stdout: {}\nstderr: {}",
        String::from_utf8_lossy(&out.stdout),
        String::from_utf8_lossy(&out.stderr)
    );
    let logged = std::fs::read_to_string(&log).unwrap_or_default();
    assert!(logged.is_empty(), "mutating zfs calls were made:\n{logged}");
    let doc = std::fs::read_to_string(&status).unwrap_or_default();
    assert!(
        doc.contains("\"mode\": \"report\"") || doc.contains("\"mode\":\"report\""),
        "{doc}"
    );
    assert!(doc.contains("\"dryRun\": true"), "{doc}");
    assert!(doc.contains("\"wouldCreate\""), "{doc}");
    assert!(doc.contains("\"tank/a\""), "{doc}");

    // Counter-run: the same stub WITHOUT `--report` (manifest mode=report, create=true) DOES
    // log the creates, proving the log is not empty because the stub cannot be reached.
    let _ = std::fs::remove_file(&log);
    let status2 = dir.join("status2.json");
    let out2 = run(false, &status2);
    let logged2 = std::fs::read_to_string(&log).unwrap_or_default();
    assert!(
        logged2.contains("create"),
        "counter-run logged no create (stdout: {}, stderr: {}, log: {logged2})",
        String::from_utf8_lossy(&out2.stdout),
        String::from_utf8_lossy(&out2.stderr)
    );
    let _ = std::fs::remove_dir_all(&dir);
}

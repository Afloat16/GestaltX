#!/usr/bin/env python3
"""Run the same stream cases against the original loop and the candidate parser."""
import argparse
import hashlib
import json
import subprocess
from pathlib import Path


def digest(path):
    return hashlib.sha256(path.read_bytes()).hexdigest()


def git(root, *args):
    return subprocess.check_output(["git", "-C", str(root), *args], text=True).strip()


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--baseline", type=Path, required=True)
    parser.add_argument("--candidate", type=Path, required=True)
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--rustc", default="rustc")
    args = parser.parse_args()
    args.output.mkdir(parents=True, exist_ok=True)
    baseline = args.baseline.resolve()
    candidate = args.candidate.resolve()
    output = args.output.resolve()
    source_path = "Native/DeviceConsole/src/device/mod.rs"
    source = (baseline / source_path).read_text()
    start = source.index("                for &b in &buf[..n] {")
    end = source.index("\n            }\n            Ok::<(), String>(())", start)
    loop = source[start:end]
    assert "line_buf.clear(); // over-length record" in loop
    candidate_parser = candidate / "Native/DeviceConsole/src/syslog_lines.rs"
    candidate_text = candidate_parser.read_text()
    tests = candidate_text[candidate_text.index("#[cfg(test)]"):]
    prefix = '''use std::ffi::{c_char,c_void,CStr,CString};
const MAX_LINE_BYTES: usize = 65536;
#[derive(Default)]
struct SyslogLines { pending: Vec<u8> }
struct LineCbs { cb: Option<extern "C" fn(*mut c_void,*const c_char)>,ctx:*mut c_void }
extern "C" fn collect_line(ctx:*mut c_void,line:*const c_char) {
    unsafe { (&mut *(ctx as *mut Vec<Vec<u8>>)).push(CStr::from_ptr(line).to_bytes().to_vec()); }
}
impl SyslogLines {
    fn push(&mut self, bytes:&[u8], mut on_line:impl FnMut(&[u8])) {
        let mut received:Vec<Vec<u8>>=Vec::new();
        let cbs=LineCbs{cb:Some(collect_line),ctx:(&mut received as *mut Vec<Vec<u8>>).cast()};
        let buf=bytes;
        let n=buf.len();
        let line_buf=&mut self.pending;
'''
    baseline_harness = output / "baseline.rs"
    baseline_harness.write_text(prefix + loop + "\n        for line in received { on_line(&line); }\n    }\n}\n" + tests)
    results = {}
    for name, path in [
        ("baseline", baseline_harness),
        ("candidate", candidate / "Native/DeviceConsole/src/lib.rs"),
    ]:
        binary = output / name
        command = [args.rustc, "--edition", "2021", "--test", str(path), "-o", str(binary)]
        with (output / f"{name}-compile.log").open("w") as log:
            subprocess.run(command, stdout=log, stderr=subprocess.STDOUT, check=True)
        run = subprocess.run([str(binary), "--test-threads=1"], text=True, capture_output=True)
        (output / f"{name}.log").write_text(run.stdout + run.stderr)
        results[name] = {"compile_command": command, "exit_code": run.returncode, "binary_sha256": digest(binary)}
        print(name, run.returncode)
        print(run.stdout)
    expected_failures = [
        "tests::discards_the_entire_oversized_record",
        "tests::drops_consecutive_overlong_records_and_recovers",
        "tests::keeps_discarding_across_socket_reads",
    ]
    baseline_log = (output / "baseline.log").read_text()
    assert results["baseline"]["exit_code"] == 101
    assert "3 passed; 3 failed" in baseline_log
    assert all(f"test {name} ... FAILED" in baseline_log for name in expected_failures)
    assert results["candidate"]["exit_code"] == 0
    assert "9 passed; 0 failed" in (output / "candidate.log").read_text()
    results["provenance"] = {
        "baseline_commit": git(baseline, "rev-parse", "HEAD"),
        "candidate_commit": git(candidate, "rev-parse", "HEAD"),
        "candidate_tree": git(candidate, "rev-parse", "HEAD^{tree}"),
        "baseline_source_sha256": digest(baseline / source_path),
        "verbatim_loop_sha256": hashlib.sha256(loop.encode()).hexdigest(),
        "candidate_parser_sha256": digest(candidate_parser),
        "baseline_method": "Original complete for-loop copied verbatim; C callback bytes collected by a host harness. No tunnel or device capture is simulated.",
        "candidate_method": "Compile and run the actual candidate lib.rs test target, including session tests.",
    }
    (output / "results.json").write_text(json.dumps(results, indent=2) + "\n")


if __name__ == "__main__":
    main()

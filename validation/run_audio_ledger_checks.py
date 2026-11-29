#!/usr/bin/env python3
"""Compile unmodified production files with native macOS regression executables."""
import argparse
import hashlib
import json
import shutil
import subprocess
from pathlib import Path

CASES = ["group-selection", "group-restore", "group-backup-keeps-ledger",
         "main-fallback", "main-marker", "group-backup-only", "unowned-main"]
BASE_FAILURES = {"group-selection", "group-restore", "group-backup-keeps-ledger"}
PACKAGE = '''// swift-tools-version: 5.9
import PackageDescription
let package = Package(name: "CustomizationRegression", platforms: [.macOS(.v13)],
    dependencies: [.package(url: "https://github.com/weichsel/ZIPFoundation.git", exact: "0.9.20")],
    targets: [.executableTarget(name: "CustomizationRegression",
        dependencies: [.product(name: "ZIPFoundation", package: "ZIPFoundation")], path: "Sources")])
'''


def command(args, log, **kwargs):
    result = subprocess.run(args, text=True, stdout=subprocess.PIPE,
                            stderr=subprocess.STDOUT, timeout=240, **kwargs)
    log.write_text(result.stdout)
    print(f"{log.name}: exit={result.returncode}", flush=True)
    if result.returncode:
        print("\n".join(result.stdout.splitlines()[:12]), flush=True)
    return result


def compile_target(source, test, directory, extra=()):
    sources = directory / "Sources"
    sources.mkdir(parents=True)
    (directory / "Package.swift").write_text(PACKAGE)
    production = [source / ("GestaltX/" + name + ".swift") for name in
                  ["AppSoundStore", "AppSoundFiles", "AppSoundCodec", "ContainerOriginals",
                   "CustomizationFiles", "LaunchArtworkStore", "LaunchArtworkFiles", "LaunchArtworkImages"]]
    provenance = []
    for path in [*production, test]:
        shutil.copy2(path, sources / path.name)
        provenance.append({"path": str(path), "sha256": hashlib.sha256(path.read_bytes()).hexdigest()})
    # Localization only: the production file and all I/O/backup code stay intact.
    (sources / "Localization.swift").write_text('func L(_ key: String) -> String { key }\n')
    (directory / "provenance.json").write_text(json.dumps(provenance, indent=2) + "\n")
    result = command(["swift", "build", "--package-path", str(directory), "-c", "debug"],
                     directory / "build.log")
    if result.returncode:
        raise RuntimeError("Native Swift build failed")
    binary_dir = subprocess.check_output(["swift", "build", "--package-path", str(directory),
                                          "-c", "debug", "--show-bin-path"], text=True).strip()
    return Path(binary_dir) / "CustomizationRegression"


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--baseline", required=True, type=Path)
    parser.add_argument("--candidate", required=True, type=Path)
    parser.add_argument("--output", required=True, type=Path)
    args = parser.parse_args()
    output = args.output.resolve()
    output.mkdir(parents=True, exist_ok=True)
    baseline, candidate = args.baseline.resolve(), args.candidate.resolve()
    test = candidate / "tests/AppSoundLedgerScopeTests.swift"
    results = {}
    for label, source in [("baseline", baseline), ("candidate", candidate)]:
        directory = output / label
        binary = compile_target(source, test, directory)
        results[label] = {}
        for case in CASES:
            result = command([str(binary), case], directory / (case + ".log"))
            results[label][case] = result.returncode
        failures = {case for case, code in results[label].items() if code}
        expected = BASE_FAILURES if label == "baseline" else set()
        if failures != expected:
            (output / "results.json").write_text(json.dumps(results, indent=2) + "\n")
            raise RuntimeError(f"{label}: observed failures {failures}, expected {expected}")
    for label, source in [("baseline", baseline), ("candidate", candidate)]:
        directory = output / (label + "-existing")
        binary = compile_target(source, candidate / "tests/AppSoundTests.swift", directory)
        result = command([str(binary)], directory / "existing-suite.log")
        results[label + "-existing"] = result.returncode
        if result.returncode:
            print(result.stdout, flush=True)
    (output / "results.json").write_text(json.dumps(results, indent=2) + "\n")
    if results["baseline-existing"] or results["candidate-existing"]:
        raise RuntimeError("Existing app-sound suite failures recorded for both source versions")
    print("Baseline: 3 regression failures, 4 controls passed; candidate: all 7 passed; existing suite passed on both.")


if __name__ == "__main__":
    main()

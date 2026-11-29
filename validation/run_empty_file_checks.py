#!/usr/bin/env python3
"""Compile unmodified production files with native macOS regression executables."""
import argparse
import hashlib
import json
import plistlib
import shutil
import stat
import struct
import subprocess
import zipfile
from pathlib import Path

CASES = ["empty-read", "nonempty-read", "empty-tree", "empty-original",
         "empty-replacement", "empty-added", "empty-rollback", "missing",
         "directory", "symlink", "oversize"]
BASE_FAILURES = {"empty-read", "empty-tree", "empty-original", "empty-replacement",
                 "empty-added", "empty-rollback"}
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
    if result.returncode and log.name.endswith("build.log"):
        print(result.stdout, flush=True)
    return result


def compile_target(source, test, directory, extra=()):
    sources = directory / "Sources"
    sources.mkdir(parents=True)
    (directory / "Package.swift").write_text(PACKAGE)
    production = [source / "GestaltX/CustomizationFiles.swift", *[source / x for x in extra]]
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


def fixtures(folder):
    folder.mkdir(parents=True)
    def archive(name, entries):
        with zipfile.ZipFile(folder / (name + ".zip"), "w", zipfile.ZIP_STORED) as output:
            for path, data in entries:
                output.writestr(path, data)
    prefix = "descriptors/example/"
    archive("valid", [(prefix + "com.apple.posterkit.provider.descriptor.identifier", b"123"),
                      (prefix + "Wallpaper.plist", plistlib.dumps({"identifier": "123"}))])
    archive("traversal", [("../escaped", b"x")])
    archive("absolute", [("/escaped", b"x")])
    archive("backslash", [("folder\\escaped", b"x")])
    archive("case-collision", [("a.bin", b"a"), ("A.bin", b"b")])
    link = zipfile.ZipInfo("link")
    link.create_system = 3
    link.external_attr = (stat.S_IFLNK | 0o777) << 16
    archive("symlink", [(link, b"../escaped")])
    for name, local_offset, central_offset, value in [
        ("oversize", 22, 24, 256 * 1024 * 1024 + 1), ("bad-crc", 14, 16, 0),
    ]:
        archive(name, [("resource.bin", b"payload")])
        path = folder / (name + ".zip")
        data = bytearray(path.read_bytes())
        central = data.index(b"PK\x01\x02")
        struct.pack_into("<I", data, local_offset, value)
        struct.pack_into("<I", data, central + central_offset, value)
        path.write_bytes(data)


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--baseline", required=True, type=Path)
    parser.add_argument("--candidate", required=True, type=Path)
    parser.add_argument("--output", required=True, type=Path)
    args = parser.parse_args()
    output = args.output.resolve()
    output.mkdir(parents=True, exist_ok=True)
    baseline, candidate = args.baseline.resolve(), args.candidate.resolve()
    test = candidate / "tests/EmptyCustomizationFileTests.swift"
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
    fixture_dir = output / "fixtures"
    fixtures(fixture_dir)
    for label, source in [("baseline", baseline), ("candidate", candidate)]:
        directory = output / (label + "-existing")
        binary = compile_target(source, candidate / "tests/CustomizationTests.swift", directory,
                                extra=["GestaltX/CustomizationThemes.swift", "GestaltX/CustomizationStore.swift"])
        result = command([str(binary), str(fixture_dir)], directory / "existing-suite.log")
        results[label + "-existing"] = result.returncode
        if result.returncode:
            print(result.stdout, flush=True)
            raise RuntimeError(f"{label}: existing customization suite failed")
    (output / "results.json").write_text(json.dumps(results, indent=2) + "\n")
    print("Baseline: 6 regression failures, 5 controls passed; candidate: all 11 passed; existing suite passed on both.")


if __name__ == "__main__":
    main()

import argparse
from pathlib import Path
from run_audio_ledger_checks import command, compile_target

parser = argparse.ArgumentParser()
parser.add_argument("--baseline", type=Path, required=True)
parser.add_argument("--candidate", type=Path, required=True)
parser.add_argument("--output", type=Path, required=True)
args = parser.parse_args()
output = args.output.resolve()
output.mkdir(parents=True, exist_ok=True)
test = args.candidate.resolve() / "tests/AppSoundTests.swift"
lines = []
for number, line in enumerate(test.read_text().splitlines(), 1):
    if "try await reject {" in line:
        indent = line[:len(line) - len(line.lstrip())]
        lines.append(indent + f'FileHandle.standardError.write(Data("EXPECT_REJECTION AppSoundTests.swift:{number}\\n".utf8))')
    lines.append(line)
diagnostic = output / "AppSoundTestsDiagnostic.swift"
diagnostic.write_text("\n".join(lines) + "\n")
failed = False
for label, source in [("baseline", args.baseline), ("candidate", args.candidate)]:
    directory = output / label
    binary = compile_target(source.resolve(), diagnostic, directory)
    result = command([str(binary)], directory / "existing-diagnostic.log")
    print(label, result.stdout, flush=True)
    failed = failed or bool(result.returncode)
# This diagnostic intentionally retains the original failing suite result.
raise SystemExit(1 if failed else 0)

"""Check the immutable character benchmark and, optionally, its older production contract."""

import argparse
import hashlib
import json
from pathlib import Path


HERE = Path(__file__).resolve().parent
FREEZE = HERE / "frozen-v1.json"
ORIGINAL_CONTRACT = "5110820c710fd239558b35b3898d70eac22cf28cc8391312493213b5cf096f2b"


def fingerprint(path):
    content = path.read_bytes()
    if path.suffix in {".json", ".txt", ".py"}:
        content = content.replace(b"\r\n", b"\n")
    return hashlib.sha256(content).hexdigest()


def snapshot():
    inputs = (
        list(HERE.glob("*.py"))
        + list(HERE.glob("*.json"))
        + [HERE / "requirements.txt"]
    )
    for directory in ("fixtures", "baselines"):
        inputs.extend(path for path in (HERE / directory).rglob("*") if path.is_file())
    files = {
        path.relative_to(HERE).as_posix(): fingerprint(path)
        for path in sorted(inputs)
        if path != FREEZE
    }
    return {
        "version": "dpsk-character-v1",
        "text_hashing": "SHA-256 with CRLF normalized to LF; binary files byte-exact",
        "production_contract_raw_sha256": ORIGINAL_CONTRACT,
        "files": files,
    }


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "--write", action="store_true", help="Create the first v1 manifest"
    )
    parser.add_argument(
        "--legacy-contract",
        type=Path,
        help="Original production contract.json from the release",
    )
    args = parser.parse_args()
    expected = snapshot()
    if args.legacy_contract:
        actual = hashlib.sha256(args.legacy_contract.read_bytes()).hexdigest()
        if actual != ORIGINAL_CONTRACT:
            parser.exit(1, "Original production contract SHA-256 mismatch\n")
    if args.write:
        with FREEZE.open("x", encoding="utf8", newline="\n") as output:
            json.dump(expected, output, ensure_ascii=False, indent=2)
            output.write("\n")
    frozen = json.loads(FREEZE.read_bytes())
    if frozen != expected:
        files = frozen["files"]
        current = expected["files"]
        for name in sorted(files.keys() | current.keys()):
            if files.get(name) != current.get(name):
                print("Fingerprint mismatch:", name)
        return 1
    print("Verified", len(expected["files"]), "frozen benchmark files")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())

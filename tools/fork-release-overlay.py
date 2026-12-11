#!/usr/bin/env python3
"""Build a fork ZIP from a checksummed release and a release-based source commit."""

import argparse
import copy
import hashlib
import os
from pathlib import Path
import re
import stat
import subprocess
import tempfile
from zipfile import ZIP_DEFLATED, ZipFile, ZipInfo


def git(*args):
    return subprocess.check_output(["git", *args])


def digest(data):
    return hashlib.sha256(data).hexdigest()


def file_digest(path):
    checksum = hashlib.sha256()
    with path.open("rb") as stream:
        for chunk in iter(lambda: stream.read(1024 * 1024), b""):
            checksum.update(chunk)
    return checksum.hexdigest()


def validate_name(name):
    parts = name.rstrip("/").split("/")
    if (
        not re.fullmatch(r"Polestar(?:_[A-Za-z0-9_]+)?", parts[0])
        or "\\" in name
        or any(part in {"", ".", ".."} for part in parts)
        or (len(parts) < 2 and not name.endswith("/"))
    ):
        raise ValueError(f"Unexpected addon archive path: {name}")


def changes(base, candidate):
    raw = git("diff", "--raw", "-z", "--no-renames", base, candidate, "--", "addon/")
    fields = raw.split(b"\0")
    if fields[-1] or len(fields) % 2 != 1:
        raise ValueError("Unexpected Git diff output")
    result = {}
    for header, path in zip(fields[0:-1:2], fields[1:-1:2]):
        before, after, _, _, action = header[1:].decode().split()
        if action not in {"A", "M", "D"} or not {before, after} <= {"000000", "100644", "100755"}:
            raise ValueError(f"Unsupported addon change: {header.decode()} {path.decode()}")
        source_path = path.decode()
        archive_path = source_path.removeprefix("addon/")
        validate_name(archive_path)
        if archive_path in result:
            raise ValueError(f"Duplicate addon change: {archive_path}")
        old = None if action == "A" else git("show", f"{base}:{source_path}")
        new = None if action == "D" else git("show", f"{candidate}:{source_path}")
        result[archive_path] = (old, new, after)
    return result


def pack(release_zip, output_zip, overlay):
    expected = {}
    counts = {"added": 0, "replaced": 0, "removed": 0}
    with tempfile.TemporaryDirectory(prefix=".polestar-overlay-", dir=output_zip.parent) as temp:
        staged = Path(temp, output_zip.name)
        with ZipFile(release_zip) as stock, ZipFile(staged, "w", ZIP_DEFLATED) as output:
            output.comment = stock.comment
            names = set()
            for item in stock.infolist():
                name = item.filename
                validate_name(name)
                folded = name.rstrip("/").casefold()
                if folded in names or stat.S_ISLNK(item.external_attr >> 16):
                    raise ValueError(f"Duplicate or symlink in the upstream ZIP: {name}")
                names.add(folded)
                data = stock.read(item)
                if name in overlay:
                    old, new, _ = overlay.pop(name)
                    if old is None or old != data:
                        raise ValueError(f"Upstream archive differs from the release source for {name}")
                    if new is None:
                        counts["removed"] += 1
                        continue
                    data = new
                    counts["replaced"] += 1
                output.writestr(copy.copy(item), data)
                expected[name] = digest(data)
            for name, (old, new, mode) in overlay.items():
                if old is not None or new is None or name.casefold() in names:
                    raise ValueError(f"Cannot apply addon change to the upstream ZIP: {name}")
                names.add(name.casefold())
                item = ZipInfo(name)
                item.create_system = 3
                item.external_attr = int(mode, 8) << 16
                item.compress_type = ZIP_DEFLATED
                output.writestr(item, new)
                expected[name] = digest(new)
                counts["added"] += 1
        with ZipFile(staged) as check:
            actual = {item.filename: digest(check.read(item)) for item in check.infolist()}
            if actual != expected:
                raise ValueError("Reopened ZIP does not match the verified inputs")
        os.link(staged, output_zip)
    return counts, len(expected)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("release_tag")
    parser.add_argument("candidate")
    parser.add_argument("release_zip", type=Path)
    parser.add_argument("checksums", type=Path)
    parser.add_argument("output_zip", type=Path)
    args = parser.parse_args()
    version = re.fullmatch(r"v(\d+\.\d+\.\d+(?:\.\d+)?)", args.release_tag)
    if version is None or args.release_zip.name != f"Polestar-{version[1]}.zip":
        raise ValueError("Expected the official addon ZIP named for the release tag")
    if args.output_zip.exists():
        raise ValueError(f"Output already exists: {args.output_zip}")
    base = git("rev-parse", "--verify", f"refs/tags/{args.release_tag}^{{commit}}").decode().strip()
    candidate = git("rev-parse", "--verify", "--end-of-options", f"{args.candidate}^{{commit}}").decode().strip()
    subprocess.run(["git", "merge-base", "--is-ancestor", base, candidate], check=True)

    sums = re.findall(r"^([a-fA-F0-9]{64}) [ *](.+)$", args.checksums.read_text(), re.MULTILINE)
    declared = [value.lower() for value, name in sums if name == args.release_zip.name]
    input_sha = file_digest(args.release_zip)
    if declared != [input_sha]:
        raise ValueError(f"Official ZIP failed SHA256SUMS verification: {args.release_zip}")

    overlay = changes(base, candidate)
    counts, members = pack(args.release_zip, args.output_zip, overlay)
    print(f"Release {args.release_tag} ({base}), source {candidate}")
    print(f"Official ZIP SHA-256 {input_sha}")
    print(f"Verified {members} ZIP entries ({counts['added']} added, {counts['replaced']} replaced, {counts['removed']} removed)")
    print(f"Fork ZIP SHA-256 {file_digest(args.output_zip)}")


if __name__ == "__main__":
    try:
        main()
    except (OSError, ValueError, subprocess.CalledProcessError) as error:
        raise SystemExit(f"fork release: {error}") from None

#!/usr/bin/env python3
"""Overlay only the tested fork delta on a verified official Polestar release."""

import argparse
import json
import os
from pathlib import Path
import re
import subprocess
import tempfile

from sync import GIT_AUTHOR, UPSTREAM, ancestor, command, git, github, output, push_to_fork, sha, summary


TAG = re.compile(r"v(\d+\.\d+\.\d+(?:\.\d+)?)")


def releases():
    pages = github("--paginate", "--slurp", f"repos/{UPSTREAM}/releases?per_page=100")
    for page in json.loads(pages):
        for release in page:
            tag = release["tag_name"]
            version = TAG.fullmatch(tag)
            if not version or release["draft"] or release["prerelease"]:
                continue
            names = {asset["name"] for asset in release["assets"] if asset["state"] == "uploaded"}
            if {"SHA256SUMS", f"Polestar-{version[1]}.zip"} <= names:
                yield release["published_at"], tag


def discover(upstream, passing):
    if passing:
        git("fetch", "--no-tags", "origin", passing)
    available = sorted(releases())
    if not available:
        raise ValueError("No official upstream addon releases with a ZIP and SHA256SUMS")
    # Start with the latest release available at installation. Subsequently catch up in release order.
    candidates = [(date, tag) for date, tag in available if date >= "2026-12-11T00:00:00Z"]
    if not candidates:
        candidates = available[-1:]
    for _, tag in candidates:
        if git("ls-remote", "--tags", "origin", f"refs/tags/polestar-windows-{tag}"):
            continue
        git("fetch", "--no-tags", f"https://github.com/{UPSTREAM}.git", f"refs/tags/{tag}:refs/tags/{tag}")
        stock = sha(f"refs/tags/{tag}")
        marker = f"polestar-windows-source-{tag}"
        ref = f"refs/tags/{marker}"
        if git("ls-remote", "--tags", "origin", ref):
            git("fetch", "--no-tags", "origin", f"{ref}:{ref}")
            metadata = json.loads(git("for-each-ref", "--format=%(contents:subject)", ref))
            upstream = metadata["upstream"]
            passing = sha(ref)
            if not (ancestor(stock, passing) and ancestor(upstream, passing)):
                raise ValueError(f"Recorded source for {tag} does not contain its pinned release and upstream base")
        elif not passing or not ancestor(stock, passing):
            summary(f"Official release `{tag}` is pending until it reaches a passing fork commit.")
            return
        else:
            git(*GIT_AUTHOR, "tag", "--annotate", "--message", json.dumps({"upstream": upstream}), marker, passing)
            push_to_fork(f"{ref}:{ref}")
        output("release", tag)
        output("source", passing)
        output("upstream", upstream)
        return
    summary("No new upstream addon release to package.")


def build(upstream, passing, tag):
    version = TAG.fullmatch(tag)
    if not version:
        raise ValueError("Invalid upstream release tag")
    official = f"Polestar-{version[1]}.zip"
    stock = sha(f"refs/tags/{tag}")
    if not (ancestor(stock, upstream) and ancestor(upstream, passing)):
        raise ValueError("Source must be a passing fork on upstream next containing the release tag")
    root = Path.cwd()
    output_dir = Path(os.environ["RUNNER_TEMP"], "polestar-windows")
    output_dir.mkdir()
    with tempfile.TemporaryDirectory() as temp:
        temp = Path(temp)
        release = temp / "source"
        command("gh", "release", "download", tag, "--repo", UPSTREAM, "--dir", str(temp),
                "--pattern", official, "--pattern", "SHA256SUMS", "--pattern", f"Polestar_Recorder-{version[1]}.zip")
        git("worktree", "add", "--detach", str(release), stock)
        try:
            delta = subprocess.check_output(["git", "diff", "--binary", upstream, passing, "--", "addon/"])
            if delta:
                command("git", "-C", str(release), "apply", "--3way", "--index", input=delta)
            tree = git("-C", str(release), "write-tree")
            candidate = git(*GIT_AUTHOR, "commit-tree", tree, "-p", stock, "-m", f"Overlay fork customizations on {tag}")
            package = output_dir / f"Polestar-{version[1]}-custom.zip"
            command("python3", str(root / "tools/fork-release-overlay.py"), tag, candidate,
                    str(temp / official), str(temp / "SHA256SUMS"), str(package))
            addons = temp / "AddOns"
            command("unzip", "-q", str(package), "-d", str(addons))
            recorder = temp / f"Polestar_Recorder-{version[1]}.zip"
            if recorder.exists():
                command("unzip", "-q", str(recorder), "-d", str(addons))
            command("find", str(addons), "-name", "*.lua", "-exec", "luac5.1", "-p", "{}", "+")
            command("cargo", "test", "--manifest-path", str(release / "rust/Cargo.toml"), "--profile", "quick", "--locked",
                    "-p", "forge-addontest", "--test", "addontest", "release::",
                    env={**os.environ, "POLESTAR_ADDON_DIR": str(addons)})
            with (output_dir / "SHA256SUMS").open("w") as checksums:
                command("sha256sum", package.name, cwd=output_dir, stdout=checksums)
            (output_dir / "SOURCE.txt").write_text(f"Upstream release {tag} {stock}\nUpstream next {upstream}\nPassing fork {passing}\nRelease source {candidate}\n")
        finally:
            git("worktree", "remove", "--force", str(release))
    output("packages", f"polestar-windows-{tag}")
    summary(f"Verified `{package.name}` from official `{tag}` plus the customization delta of `{passing}`.")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("stage", choices=["discover", "build", "record"])
    args = parser.parse_args()
    passing = os.environ["PASSING_FORK"]
    if args.stage == "discover":
        discover(json.loads(os.environ["SYNC_PLAN"])["upstream"], passing)
    elif args.stage == "build":
        build(os.environ["PASSING_UPSTREAM"], passing, os.environ["ADDON_RELEASE"])
    else:
        name = os.environ["PACKAGE"]
        if not name.startswith("polestar-windows-") or not TAG.fullmatch(name.removeprefix("polestar-windows-")):
            raise ValueError("Invalid packaged release marker")
        git("fetch", "--no-tags", "origin", passing)
        commit = sha(passing)
        push_to_fork(f"{commit}:refs/tags/{name}")


if __name__ == "__main__":
    try:
        main()
    except (ValueError, KeyError, subprocess.CalledProcessError) as error:
        raise SystemExit(str(error)) from None

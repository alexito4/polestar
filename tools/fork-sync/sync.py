#!/usr/bin/env python3
"""Pin, test and advance a Polestar fork without rewriting published history."""

import argparse
import hashlib
import hmac
import json
import os
import re
import shlex
from pathlib import Path
import subprocess
import time
import tempfile
import urllib.error
import urllib.request


UPSTREAM = "Polestar-Guides/polestar"
FORK = "alexito4/polestar"
CONTROL_PATHS = ("tools/fork-sync", "tools/fork-release-overlay.py", "docs/FORK-WORKFLOW.md",
                 "docs/FORK-CUSTOMIZATIONS.md", ".github/workflows/fork-sync.yml", ".github/actions/fork-addon-suites")
BRANCHES = json.loads(Path(__file__).with_name("branches.json").read_text())
GIT_AUTHOR = ["-c", "user.name=Polestar fork sync", "-c", "user.email=41898282+github-actions[bot]@users.noreply.github.com"]


def command(*args, check=True, **kwargs):
    return subprocess.run(args, check=check, **kwargs)


def git(*args, check=True, **kwargs):
    return command("git", *args, check=check, stdout=subprocess.PIPE, text=True, **kwargs).stdout.strip()


def sha(ref):
    return git("rev-parse", "--verify", f"{ref}^{{commit}}")


def ancestor(base, head):
    result = command("git", "merge-base", "--is-ancestor", base, head, check=False)
    if result.returncode not in (0, 1):
        result.check_returncode()
    return result.returncode == 0


def github(*args):
    return command("gh", "api", *args, capture_output=True, text=True).stdout.strip()


def output(name, value):
    with open(os.environ["GITHUB_OUTPUT"], "a") as stream:
        print(f"{name}={value}", file=stream)


def summary(message):
    print(message)
    if path := os.environ.get("GITHUB_STEP_SUMMARY"):
        with open(path, "a") as stream:
            print(message, file=stream)


def fork_head(branch):
    return sha(f"refs/remotes/origin/{branch}")


def fetch_fork():
    names = ["next", "fork", *BRANCHES]
    git("fetch", "--no-tags", "origin", *(f"+refs/heads/{name}:refs/remotes/origin/{name}" for name in names))


def push_to_fork(*refs):
    result = command("git", "push", "--atomic", "origin", *refs, check=False,
                     capture_output=True, text=True)
    if result.stdout:
        print(result.stdout, end="")
    if result.stderr:
        print(result.stderr, end="")
    if result.returncode == 0:
        return
    # The built-in token has no Workflows permission. Keep the dedicated key
    # out of checkout credentials and use it only for upstream workflow edits.
    if not re.search(r"without `?workflows`? permission", result.stderr):
        result.check_returncode()
    private_key = os.environ.get("FORK_PUBLISH_SSH_KEY")
    if not private_key:
        raise ValueError("An upstream workflow changed. The fork publisher deploy key is missing.")
    with urllib.request.urlopen("https://api.github.com/meta", timeout=20) as response:
        hosts = [f"github.com {key}" for key in json.load(response)["ssh_keys"]]
    if not hosts:
        raise ValueError("GitHub published no SSH host keys")
    with tempfile.TemporaryDirectory() as temp:
        key_file = Path(temp, "identity")
        fd = os.open(key_file, os.O_CREAT | os.O_EXCL | os.O_WRONLY, 0o600)
        with os.fdopen(fd, "w") as stream:
            stream.write(private_key.rstrip() + "\n")
        known_hosts = Path(temp, "known_hosts")
        known_hosts.write_text("\n".join(hosts) + "\n")
        ssh = shlex.join(["ssh", "-o", "BatchMode=yes", "-o", "IdentitiesOnly=yes", "-o",
                          "StrictHostKeyChecking=yes", "-o", f"UserKnownHostsFile={known_hosts}", "-i", str(key_file)])
        command("git", "push", "--atomic", f"ssh://git@github.com/{FORK}.git", *refs,
                env={**os.environ, "GIT_SSH_COMMAND": ssh})


def push_branches(refs):
    if not refs:
        return
    for branch, (old, new) in refs.items():
        if not ancestor(old, new):
            raise ValueError(f"Refusing a non-fast-forward update of {branch}")
    push_to_fork(
        *(f"--force-with-lease=refs/heads/{name}:{old}" for name, (old, _) in refs.items()),
        *(f"{new}:refs/heads/{name}" for name, (_, new) in refs.items()))


def merge(left, right, message):
    if ancestor(right, left):
        return {"sha": left}
    if ancestor(left, right):
        return {"sha": right}
    result = command("git", "merge-tree", "--write-tree", "--name-only", left, right,
                     check=False, capture_output=True, text=True)
    tree, _, rest = result.stdout.partition("\n")
    if result.returncode == 1:
        return {"conflicts": rest.split("\n\n", 1)[0].splitlines()}
    result.check_returncode()
    commit = git(*GIT_AUTHOR, "commit-tree", tree, "-p", left, "-p", right, "-m", message)
    return {"sha": commit}


def assemble(upstream, old_fork, branches):
    if any("sha" not in branch for branch in branches.values()):
        return {}
    combined = {"sha": upstream}
    for name, branch in branches.items():
        combined = merge(combined["sha"], branch["sha"], f"Integrate {name}")
        if "conflicts" in combined:
            combined["during"] = name
            return combined

    integrated = combined["sha"]
    with tempfile.TemporaryDirectory() as temp:
        env = {**os.environ, "GIT_INDEX_FILE": str(Path(temp) / "index")}
        git("read-tree", integrated, env=env)
        conflicts = git("ls-tree", "-r", "--name-only", integrated, "--", *CONTROL_PATHS)
        if conflicts:
            return {"conflicts": conflicts.splitlines(), "during": "fork automation files"}
        records = subprocess.check_output(["git", "ls-tree", "-rz", old_fork, "--", *CONTROL_PATHS])
        entries = []
        for record in records.rstrip(b"\0").split(b"\0"):
            metadata, path = record.split(b"\t", 1)
            mode, kind, object_id = metadata.split()
            if kind != b"blob":
                raise ValueError(f"Automation path {path!r} is not a file")
            entries.append(mode + b" " + object_id + b"\t" + path + b"\0")
        command("git", "update-index", "-z", "--index-info", input=b"".join(entries), env=env)
        tree = git("write-tree", env=env)
    if tree == git("rev-parse", f"{old_fork}^{{tree}}") and all(ancestor(b["sha"], old_fork) for b in branches.values()) and ancestor(upstream, old_fork):
        return {"sha": old_fork}
    return {"sha": git(*GIT_AUTHOR, "commit-tree", tree, "-p", old_fork, "-p", integrated,
                       "-m", f"Integrate fork customizations on {upstream}")}


def plan():
    fetch_fork()
    mirror = fork_head("next")
    if repair_pin := os.environ.get("REPAIR_UPSTREAM"):
        if not re.fullmatch(r"[0-9a-f]{40}", repair_pin) or repair_pin != mirror:
            raise ValueError("The repair's pinned upstream revision was superseded. Dispatch without the repair pin.")
        upstream = mirror
    else:
        upstream = git("ls-remote", f"https://github.com/{UPSTREAM}.git", "refs/heads/next").split()[0]
        if mirror != upstream:
            git("fetch", "--no-tags", f"https://github.com/{UPSTREAM}.git", upstream)
            push_branches({"next": (mirror, upstream)})
    old_fork = fork_head("fork")
    if old_fork != os.environ["GITHUB_SHA"]:
        raise ValueError("The fork branch advanced before this run started. Dispatch from the new head.")

    branches = {}
    for name in BRANCHES:
        head = fork_head(name)
        branches[name] = {"head": head, **merge(head, upstream, "Merge upstream next")}

    combined = assemble(upstream, old_fork, branches)

    prefix = f"fork-sync-candidates/{os.environ['GITHUB_RUN_ID']}/{os.environ['GITHUB_RUN_ATTEMPT']}"
    candidates = {name: data["sha"] for name, data in branches.items() if "sha" in data}
    if "sha" in combined:
        candidates["combined"] = combined["sha"]
    if candidates:
        push_to_fork(*(f"{commit}:refs/heads/{prefix}/{name}" for name, commit in candidates.items()))

    for name, branch in BRANCHES.items():
        if pr := branch.get("pr"):
            try:
                merged = github(f"repos/{UPSTREAM}/pulls/{pr}", "--jq", ".merged") == "true"
            except subprocess.CalledProcessError:
                summary(f"- Could not check upstream PR #{pr} for retirement review.")
                continue
            if merged:
                summary(f"- Review upstream [PR #{pr}](https://github.com/{UPSTREAM}/pull/{pr}) before retiring `{name}`.")
    payload = {"upstream": upstream, "fork": old_fork, "branches": branches, "combined": combined, "prefix": prefix}
    output("plan", json.dumps(payload, separators=(",", ":")))
    output("combined", combined.get("sha", ""))
    output("upstream", upstream)
    summary(f"Pinned upstream `next` at `{upstream}`.")


def run_checks(spec):
    if tests := spec.get("node"):
        command("node", "--test", *(f"tests/{name}.test.js" for name in tests))
    for name in spec.get("forge", []):
        listed = command("cargo", "test", "--manifest-path", "rust/Cargo.toml", "--profile", "quick", "--locked",
                         "-p", "forge-addontest", "--test", "addontest", name, capture_output=True, text=True)
        print(listed.stdout, end="")
        print(listed.stderr, end="")
        listed.check_returncode()
        if "running 0 tests" in listed.stdout:
            raise ValueError(f"Forge test filter {name!r} no longer matches any tests")


def targeted(plan_data, workspace):
    statuses = {}
    for name, branch in plan_data["branches"].items():
        if not branch.get("sha"):
            continue
        if branch["sha"] == branch["head"]:
            # This job only gates a proposed branch update. The combined suite
            # still tests the full resulting tree, including unchanged branches.
            statuses[name] = True
            continue
        print(f"::group::{name} at {branch['sha']}", flush=True)
        git("-C", workspace, "checkout", "--detach", "--force", branch["sha"])
        git("-C", workspace, "clean", "-fdx")
        try:
            os.chdir(workspace)
            git("diff", "--check", plan_data["upstream"], branch["sha"])
            run_checks(BRANCHES[name])
            statuses[name] = True
        except (ValueError, subprocess.CalledProcessError) as error:
            print(error)
            statuses[name] = False
        finally:
            print("::endgroup::", flush=True)
    output("statuses", json.dumps(statuses, separators=(",", ":")))


def publish(data, checks, combined_result):
    fetch_fork()
    mirror = fork_head("next")
    stale = [name for name, item in data["branches"].items() if fork_head(name) != item["head"]]
    if mirror != data["upstream"] or fork_head("fork") != data["fork"] or stale:
        summary("A pinned branch changed during verification. A fresh run will test its new head.")
        output("retry", mirror)
        return

    refs = {}
    owners = []
    failures = {}
    for name, item in data["branches"].items():
        if checks.get(name) is True and item["sha"] != item["head"]:
            git("fetch", "--no-tags", "origin", item["sha"])
            refs[name] = (item["head"], item["sha"])
        if "conflicts" in item or checks.get(name) is False:
            owners.append(name)
            failures[name] = item.get("conflicts", "targeted tests")

    combined = data["combined"]
    passing = combined_result == "success" and all(checks.get(name) is True for name in BRANCHES)
    if passing:
        git("fetch", "--no-tags", "origin", combined["sha"])
        if combined["sha"] != data["fork"]:
            refs["fork"] = (data["fork"], combined["sha"])
    push_branches(refs)
    for name, (_, commit) in refs.items():
        summary(f"- Advanced `{name}` to `{commit}`.")
    output("passing", combined["sha"] if passing else "")
    if passing:
        return

    if "conflicts" in combined:
        failures["combined"] = combined["conflicts"]
    elif combined_result == "failure":
        failures["combined"] = "hosted addon suites"
    for name, failure in failures.items():
        summary(f"- `{name}` blocked: {failure}.")
    summary(f"`fork` remains at `{data['fork']}`.")
    # Missing outcomes and cancelled jobs provide no positive repair evidence.
    if owners or (failures.get("combined") and all(checks.get(name) is True for name in BRANCHES)):
        output("baseline_needed", "true" if any(isinstance(problem, str) for problem in failures.values()) else "false")
        repair_heads = {name: new for name, (_, new) in refs.items() if name != "fork"}
        repair_heads.update({name: item["head"] for name, item in data["branches"].items() if name not in repair_heads})
        output("repair", json.dumps({"heads": repair_heads, "owners": owners, "failures": failures}, separators=(",", ":")))


def dispatch_verification(upstream):
    github("-X", "POST", f"repos/{FORK}/actions/workflows/fork-sync.yml/dispatches",
           "-f", "ref=fork", "-f", f"inputs[upstream_sha]={upstream}")


def resolve(data, diagnosis):
    if retry := os.environ.get("RETRY_UPSTREAM"):
        dispatch_verification(retry)
        return 0
    if not diagnosis:
        summary("No reproducible customization failure was established. See the failed jobs for details.")
        return 1
    owners = diagnosis["owners"]
    if os.environ.get("BASELINE_NEEDED") == "true" and os.environ.get("BASELINE") != "success":
        summary("Plain upstream did not pass the hosted suites. See the upstream baseline job. The mirror is current and fork is held.")
        owners = [name for name in owners if isinstance(diagnosis["failures"][name], list)]
        if not owners:
            return 1
    if not os.environ.get("T3_WEBHOOK_URL") or not os.environ.get("T3_SIGNING_KEY"):
        raise ValueError("Configure the signed KeylessPro repair webhook in the polestar-fork-repair environment")
    heads = diagnosis["heads"]
    batches = [[name] for name in owners] or [[]]
    pending = {}
    for owners in batches:
        key = {"upstream": data["upstream"], "owners": owners,
               "heads": {name: heads[name] for name in owners} if owners else heads,
               "fork": None if owners else data["fork"]}
        repair_id = hashlib.sha256(json.dumps(key, sort_keys=True).encode()).hexdigest()
        marker = f"refs/tags/polestar-sync-blocked/{repair_id}"
        if git("ls-remote", "--tags", "origin", marker):
            summary(f"The unresolved failure for {', '.join(owners) or 'the combined branch'} was already reported.")
            continue
        pending[marker] = owners
        payload = {"protocol": "polestar-fork-repair-v1", "repository": FORK, "repair_id": repair_id,
                   "upstream": data["upstream"], "fork": data["fork"], "heads": heads, "owners": owners,
                   "run_id": os.environ["GITHUB_RUN_ID"]}
        body = json.dumps(payload).encode()
        signature = hmac.new(os.environ["T3_SIGNING_KEY"].encode(), body, hashlib.sha256).hexdigest()
        request = urllib.request.Request(os.environ["T3_WEBHOOK_URL"], data=body,
                                         headers={"Content-Type": "application/json", "User-Agent": "PolestarForkSync/1.0",
                                                  "X-Hub-Signature-256": f"sha256={signature}"})
        try:
            with urllib.request.urlopen(request, timeout=30) as response:
                if response.status != 202:
                    raise ValueError(f"T3 Connect returned HTTP {response.status}")
                delivery = json.load(response)["deliveryId"]
        except urllib.error.HTTPError as error:
            raise ValueError(f"T3 Connect returned HTTP {error.code}") from None
        except urllib.error.URLError:
            raise ValueError("T3 Connect could not be reached") from None
        summary(f"T3 delivery `{delivery}` for {', '.join(owners) or 'the combined failure'}.")
    if not pending:
        return 0
    deadline = time.monotonic() + 7200
    owners = {name for group in pending.values() for name in group}
    watched = {name: heads[name] for name in (owners or BRANCHES)}
    watched["next"] = data["upstream"]
    if not owners:
        watched["fork"] = data["fork"]
    while time.monotonic() < deadline:
        live = dict(line.split()[::-1] for line in git("ls-remote", "origin", *(f"refs/heads/{name}" for name in watched)).splitlines())
        if any(live.get(f"refs/heads/{name}") != commit for name, commit in watched.items()):
            dispatch_verification(live.get("refs/heads/next", ""))
            summary("A relevant head changed. A new integration run will verify the updated commit.")
            return 0
        time.sleep(20)
    git("push", "--atomic", "origin", *(f"{data['fork']}:{marker}" for marker in pending))
    summary("The repair window expired. Check the KeylessPro repair thread for its outcome.")
    return 1


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("stage", choices=["plan", "targeted", "check", "publish", "resolve"])
    parser.add_argument("arg", nargs="?")
    args = parser.parse_args()
    if args.stage == "check":
        run_checks(BRANCHES[args.arg])
        return 0
    if args.stage == "plan":
        plan()
        return 0
    data = json.loads(os.environ["SYNC_PLAN"])
    if args.stage == "targeted":
        targeted(data, args.arg)
    elif args.stage == "publish":
        publish(data, json.loads(os.environ.get("TARGETED") or "{}"), os.environ["COMBINED_RESULT"])
    elif args.stage == "resolve":
        return resolve(data, json.loads(os.environ.get("DIAGNOSIS") or "{}"))
    return 0


if __name__ == "__main__":
    try:
        raise SystemExit(main())
    except (ValueError, KeyError, subprocess.CalledProcessError) as error:
        raise SystemExit(str(error)) from None

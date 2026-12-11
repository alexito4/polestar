# Polestar fork automation

`next` mirrors upstream. The [fork integration workflow](https://github.com/alexito4/polestar/actions/workflows/fork-sync.yml) runs daily at 05:37 UTC and can also be started after pushing a ready customization:

```sh
gh workflow run fork-sync.yml --repo alexito4/polestar --ref fork
```

Keep experimental work in a separate branch or worktree. Register a ready, standalone customization in [`branches.json`](../tools/fork-sync/branches.json) with its behavior and focused checks. Upstream PRs target upstream `next`. The registry deliberately keeps customizations after their PRs merge until someone verifies the upstream behavior and settings cover the fork. See [FORK-CUSTOMIZATIONS.md](FORK-CUSTOMIZATIONS.md) for the existing feature and deployment history.

The workflow pins one upstream revision, refreshes the mirror, and creates merge candidates for each registered branch. Targeted Node and Forge tests run without write credentials. Independently passing updates advance their respective branches. The `fork` candidate combines the tested branches and the fork's automation files. It advances only after the combined Node and Forge addon suites pass. Stale heads invalidate the run. The publisher uses the Actions token for ordinary changes and a deploy key scoped to this fork when upstream changes workflow files.

Actions checks upstream by itself on a test failure. A merge conflict already identifies the branch being refreshed. The workflow sends an HMAC-signed repair request through T3 Connect. KeylessPro runs one isolated T3 repair thread per pinned failure using the project's configured provider and model. The repair worker can push a tested fast-forward of the responsible customization. Actions watches the implicated head during the two-hour repair window and explicitly dispatches a new verification run against the same upstream revision if it moves. An expired request, upstream baseline failure, or unresolved ownership leaves `fork` at its last passing commit. GitHub Actions reports unresolved failures.

The packaging job looks for official addon releases with the matching ZIP and SHA256SUMS. For a passing `fork` that contains the release tag, it reapplies only the customization delta onto the exact release source. It verifies the official archive hash, overlays only changed source files, parses the resulting Lua, and runs Forge's release smoke tests on the unpacked archive. The ZIP, checksum, and source receipt appear as an Actions artifact. A previously qualified source can finish packaging while the next integration is blocked. An overlapping release edit that cannot be applied holds packaging for that release. Installation on Windows is a separate step.

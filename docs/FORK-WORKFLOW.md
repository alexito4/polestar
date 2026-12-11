# Polestar fork workflow

The combined Windows branch and the customization inventory live in
[FORK-CUSTOMIZATIONS.md](FORK-CUSTOMIZATIONS.md). Use that inventory to look up
each customization, its implementation commits, related upstream PRs, and
deployment status.

1. Work on one customization at a time in a separate branch or worktree
   based on upstream `next`. Keep the feature, its tests, and its canonical
   settings control independently reviewable and ready for an upstream PR
   to `next`. Open a PR when Alex asks. Record related upstream issues and PRs
   in the inventory as soon as they exist.
2. Give every customization an enable/disable setting. Disabling restores
   stock behavior for the feature and stops any active work it owns. Put the
   canonical control on the appropriate settings page and expose the same
   saved key under **Settings → Setup → Customizations** in the combined
   fork. Keep the fork overview and inventory out of upstream PRs.
3. Integrate every completed change into the combined fork, whether or not
   it has an upstream PR. The Windows integration thread owns the combined
   branch, its settings page, and the PC install. Give that thread the
   standalone change, test evidence, inventory update, and any conflicts.
   Verify the merged feature with the other customizations present.
4. Deploy every completed change from the combined fork so the PC gets all
   current customizations together. Use the existing Windows deployment
   workflow, preserve SavedVariables, keep a rollback, and verify the
   installed revision and files. Record the combined revision and receipt in
   the inventory. Coordinate with the integration thread to avoid overlapping
   installs or dropping work from the combined build.
5. After verifying the install, tell Alex whether to run **`/reload`** or
   restart WoW. Use **`/reload`** for a normal addon update when it is
   sufficient, and explain when a full restart is needed. Report any in-game
   check that still needs his input. If deployment is blocked, report the
   blocker and keep the change pending in the inventory.
6. When syncing with upstream, match each fork feature against its PR and
   the new `next` tip. Preserve remaining fork behavior and toggle coverage
   when replacing a local change with its upstream counterpart. Reverify and
   deploy the combined result.

## Build a customized release ZIP

Use the published Polestar addon ZIP and its `SHA256SUMS`. For the source
candidate, start at that exact release tag and apply the addon delta between
the combined branch and its recorded upstream base. Resolve overlaps with the
release in that checkout and verify the resulting customization behavior.

Run the overlay from the repository with the verified candidate commit:

```sh
python3 tools/fork-release-overlay.py vVERSION CANDIDATE_SHA \
  /path/to/Polestar-VERSION.zip /path/to/SHA256SUMS \
  /path/to/Polestar-VERSION-custom.zip
```

The overlay checks the official ZIP hash and matches every changed stock file
against the release tag. It preserves the other ZIP entries. Test the unpacked
result with the candidate's Forge addon tests and the release smoke test before
using it on Windows.

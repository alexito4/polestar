# Polestar fork customizations

The combined Windows playtest branch is [windows-playtest-all-open-guides](https://github.com/alexito4/polestar/tree/windows-playtest-all-open-guides). It includes upstream [`b2c24d5574e571568a0faa07aa25f00d90629730`](https://github.com/fitzforge/polestar/commit/b2c24d5574e571568a0faa07aa25f00d90629730) on `next`, which reports version 0.4.5.

| Customization | Fork changes | Upstream relationship |
|---|---|---|
| Guide rows on the world map | `14dc553f3` | [PR #5206](https://github.com/fitzforge/polestar/pull/5206) |
| More guide tabs with overflow | `ef0e5b9b7`, `199174575`, `28eb7ad30`, `944f4787c` | [PR #5433](https://github.com/fitzforge/polestar/pull/5433) |
| Observed quest drops, chart, and completion summary | Starts at `a98c2e909`, with the tooltip and summary follow-ups through `5b7249794` | [PR #5431](https://github.com/fitzforge/polestar/pull/5431) |
| Hand in quests in this zone | `751de7a47` | [PR #4313](https://github.com/fitzforge/polestar/pull/4313) was closed in favor of stock nearest-first hand-ins. The fork retains the zone filter. |
| Review and guide quests from bag items | `002d70907`, `4152175bd`, `739b939b2` | Uses the stock Lookup and hand-in planners. No upstream PR yet. |
| While you're here across open guides | `c1f862652`, `6062e9a48` | [PR #5129](https://github.com/fitzforge/polestar/pull/5129) merged and covers item drops from the live steps of open tabs. The fork's Full mode checks eligible work beyond those steps. Related to [#2783](https://github.com/fitzforge/polestar/issues/2783) and [#4701](https://github.com/fitzforge/polestar/issues/4701). |
| Protect open-guide quests during cleanup | `a7fdc6ee6`, `aea558a4a` | Upstream [#4012](https://github.com/fitzforge/polestar/pull/4012) covers side guides in cleanup. The fork's protections also apply to single and bulk abandonment in the quest room. No fork PR yet. |
| Profession farming in Lookup | Original `06e09f628` integrated as `669426a51`. The catalog expansion is on `farming-lookup-catalog` at `e50b31415`, based on upstream `18d07bdd3`, and integrated as `8b2f6fb6d` and `a6e2e1600`. Includes six cloth loops, disenchant sources, native gathering areas, and mapped herb and ore nodes. | No upstream PR yet. |
| Dungeon Guide from pickup through turn-ins | Standalone `203299fe6` on upstream `0648033b8`, integrated as `3599571a5`. | No upstream PR yet. |
| Customizations settings page | [Settings registration](../addon/Polestar_Options/UI/Options.lua) | Fork only. The page links to the existing settings and feature actions. |

The [fork workflow](FORK-WORKFLOW.md) covers standalone changes, PR tracking, settings, and combined deployment.

Settings → Setup → Customizations shows the fork controls together. Each switch edits the same saved value as its canonical control. PRs include the canonical controls with their features. Carry the Customizations page as a separate fork commit.

## Feature switches

| Customization | Saved setting | Follow-up |
|---|---|---|
| While you're here across open guides | `behavior.whileHereAllGuides` | Available on both pages. |
| Observed quest drops | `qol.targetDropStats` | Available on both pages. |
| Protect open-guide quests during cleanup | `behavior.protectOpenGuideQuests` | Available on both pages. |
| Profession farming in Lookup | `lookup.farming` | Available on both pages. |
| Dungeon Guide from pickup through turn-ins | `dungeons.guide` | Available on both pages. |
| Show on map | Pending | Add a canonical switch for the guide-row and step-map actions. |
| More guide tabs with overflow | Pending | Add a canonical switch for the expanded tab behavior. Define how to preserve saved tabs when restoring the stock limit. |
| Hand in quests in this zone | Pending | Add a canonical switch for the zone action. Preserve access to existing saved routes when it is off. |
| Review and guide quests from bag items | Pending | Add a canonical switch for the review entry points and bag-guide generation. Define how existing bag-guide tabs behave when it is off. |

The pending features currently have action shortcuts in Customizations. Customizations itself is the fork's settings page.

## Windows deployment

Latest verified install: `7c0cc8ab1f97352a88e3497d099168d4d176bc42` (0.4.5), on December 9, 2026. Windows readback matched all 2,085 product files, 27 TOCs, and 219 SavedVariables files. The [install and rollback receipt](<C:/Users/Usuario/Documents/WowForEverBrain/tools/backups/polestar-045-7c0cc8ab1/install-AiyjgW/receipt.json>) records the previous `dd9519a18` product backup and the rollback command. The new files retain their access rules, and 118 paths formerly owned by Administrators are now owned by `Usuario`. The backup retains the original owners and access rules. WoW stayed running during the swap and needs a full relaunch to load the new addons and scripts.

Farming Lookup candidate: `751e239e04a82ed8654afc4cca97309d20f92e3f`. The combined build passed its focused tests and a Lua smoke test with the official data packs. Deployment is pending because the Windows T3 link was unreachable and the recorded SSH route timed out. The deployment request never ran on the PC. After installing and verifying this revision, fully relaunch WoW to load the new Lua file referenced by Lookup's XML manifest.

Combined candidate: `3d67f66d9c46799a35d98993f950a5d99ca3bdcd` includes Dungeon Guide and Farming Lookup. The Dungeon Guide smoke test covered quest protection, the in-instance tracker, and same-tab hand-ins with the official data packs. Two Stratholme pickup tests failed identically on the previous build with those packs. The Windows T3 link remained unreachable and the recorded SSH route timed out. Install this combined candidate when the PC is reachable, then fully relaunch WoW so it loads Farming Lookup's new Lua file.

The installed build overlays the synced source changes on the verified official 0.4.5 release, including that release's Codex and QuestDB. The SHA-256 of its sorted per-file checksum list is `15a24c9c5caf58a27b04a7279756a72113395460aa342fca83265f55a78bd883`. All 421 focused Forge addon tests and 115 Node tests passed against the staged package, along with Lua syntax checks and the English and Spanish settings smoke tests.

When syncing with upstream, compare each customization with its PR and the new `next` tip before carrying it forward. Keep one commit or a named series per customization, and record the commit verified on the PC in the deployment receipt.

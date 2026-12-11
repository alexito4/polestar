# Polestar fork customizations

The combined Windows playtest branch is [windows-playtest-all-open-guides](https://github.com/alexito4/polestar/tree/windows-playtest-all-open-guides). It includes upstream [`b034219781c17ed265aca0d2a73171450a1d8124`](https://github.com/fitzforge/polestar/commit/b034219781c17ed265aca0d2a73171450a1d8124) on `next`, which reports version 0.4.5.

| Customization | Fork changes | Upstream relationship |
|---|---|---|
| Guide rows on the world map | `14dc553f3` | Open [PR #5206](https://github.com/fitzforge/polestar/pull/5206), synced to `next` at [`bb57584135`](https://github.com/alexito4/polestar/commit/bb57584135524d97f44e35f0ac37e22b26782ffa) |
| More guide tabs with overflow | `ef0e5b9b7`, `199174575`, `28eb7ad30`, `944f4787c` | Draft [PR #5433](https://github.com/fitzforge/polestar/pull/5433), synced to `next` at [`34746daf9f`](https://github.com/alexito4/polestar/commit/34746daf9f8b451b00d5ca078d475c2253338005) |
| Observed quest drops, chart, and completion summary | Starts at `a98c2e909`, with the tooltip and summary follow-ups through `5b7249794` | Open [PR #5431](https://github.com/fitzforge/polestar/pull/5431), synced to `next` at [`5a6394dbf5`](https://github.com/alexito4/polestar/commit/5a6394dbf5cf2af602728b5291d6430010b05bac) |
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

On December 10, 2026, the latest verified Windows install was `1fc90ef483d8a366ecb2f6e09e3f948840efe566` (0.4.5). The update replaced 16 existing Lua files. A separate readback verified all 2,085 product files, all 27 TOCs, and the 16 rollback originals. The replacements retained their original access rules, owners, and groups. All 219 SavedVariables matched their pre-install hashes, and the five Polestar SavedVariables backups verified. WoW was closed during the swap and is ready to launch.

The [install and rollback receipt](<C:/Users/Usuario/Documents/WowForEverBrain/tools/backups/polestar-045-1fc90ef48-9tJFvtPL/receipt-verified.json>) has SHA-256 `3af62212625662024ec83111109b16acb666dbe8712c2fc37d625f99f6f3357a`. It records the previous `7c0cc8ab1` build and how to restore its changed files. The [December 9 installation receipt](<C:/Users/Usuario/Documents/WowForEverBrain/tools/backups/polestar-045-7c0cc8ab1/install-AiyjgW/receipt.json>) covers the earlier full swap from `dd9519a18`.

The installed package overlays the synced source on the verified official 0.4.5 release and uses that release's Codex and QuestDB. Its sorted per-file checksum list hashes to `08c342e4ccf2d46100eebf56c86d3be292d46575ec89f329c619718a1dfbd5d2`. This revision passed 550 focused Forge tests from source and 67 Node tests against the staged package, with one Node test skipped because built reference data was unavailable. All packaged Lua files passed Lua 5.1 syntax checks. Simulated logins in English and both Spanish locales loaded official Codex and QuestDB, Farming Lookup, Free mode, and Options.

When syncing with upstream, compare each customization with its PR and the new `next` tip before carrying it forward. Keep one commit or a named series per customization, and record the commit verified on the PC in the deployment receipt.

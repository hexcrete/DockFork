# DockFork Build and Release Guide

DockFork is a GPL-3.0 fork of [DockDoor](https://github.com/ejbills/DockDoor). Application features remain in the existing source tree; this directory contains fork-only packaging, optional presets and publication records. Exclude `fork/` and fork-specific root documentation from upstream PRs. Follow the [upstream contribution checklist](docs/UPSTREAM_CONTRIBUTIONS.md).

## Start Here

For downloads, permissions, updates and the optional settings preset, see [Installation and showcase settings](packaging/INSTALL.md). Explore the additions in [DockFork: Features and Improvements](showcase/README.md).

The latest stable release is [DockFork 0.5.3](https://github.com/hexcrete/DockFork/releases/tag/v0.5.3). Its [release record](docs/RELEASE_NOTES_0.5.3.md) distinguishes artifact checks from installation and interaction testing. Older release notes remain with their [published releases](https://github.com/hexcrete/DockFork/releases).

## Developer Records

Unpublished 0.6.0 candidate: [draft release notes](docs/RELEASE_BODY_0.6.0.md) and [verification record](docs/RELEASE_NOTES_0.6.0.md).

These documents support maintenance and upstream contribution work; they are not introductory user guides.

- [Internal development history](docs/CHANGES_AND_SHOWCASE.md): dated implementation, integration and validation notes, including superseded stages.
- [Complete commit ledger](docs/COMMIT_LEDGER.md): exact commit attribution and coverage boundaries.
- [Internal showcase capture checklist](docs/SHOWCASE_CHECKLIST.md): media planning and setup references.
- [Resource lifecycle audit](docs/RESOURCE_LIFECYCLE_AUDIT.md): resource ownership and cleanup.
- [Upstream contribution checklist](docs/UPSTREAM_CONTRIBUTIONS.md): focused contribution boundaries.

## Build a DockFork Package

Requires macOS 27 and Xcode 27 or later, with Xcode selected as the developer directory. Initial dependency resolution needs network access. From the repository root:

```sh
# Committed-source, ad-hoc-signed Release package; does not install or launch:
./fork/package.sh --clean-old-builds
# Inspect the isolated distribution snapshot without compiling:
./fork/package.sh --prepare-only --clean-old-builds
# Optional per-build version override:
./fork/package.sh --version 1.0.0 --clean-old-builds
```

Release mode uses committed HEAD. Commit reviewed source, version, preset and packaging inputs before building. `--include-working-tree` is a local-test exception: it includes tracked app changes in DockDoor, Assets, BuildTools and DockDoorTests, records WORKING-TREE.patch and labels output working. It excludes untracked files and project changes. Never distribute working-tree or development builds.

The script creates a unique output directory under gitignored `fork/dist/`, builds in a temporary isolated snapshot and leaves the original Xcode project unchanged. Temporary sources/derived data are deleted. Release packaging does not install, launch, import settings, tag, upload or publish. Fork identity and updater changes are applied only to the snapshot.

Routine builds use `--clean-old-builds`. After success, guarded cleanup removes recognized old development/local-test outputs in the selected directory. It preserves the current output, installed app, Release ZIP/checksum directories, active builds, symlinks and unrelated entries. Without the flag, outputs are retained. Safety checks: `ruby fork/packaging/tests/build_cleanup_test.rb`.

### Stable Local Development Build

```sh
./fork/package.sh --dev --clean-old-builds
# Optional optimized Debug comparison; not a distribution package:
./fork/package.sh --dev --optimized --clean-old-builds
```

Development builds use the existing local Apple Development certificate, preserve the DockFork identity/preferences, gracefully replace the running instance and launch `fork/dist/dev/DockFork.app`. Once the previous instance has exited, the script requests a fresh launch and checks for a single process at that exact executable path before reporting success or cleaning up old builds. With multiple certificates, select one using `--signing-identity CERTIFICATE_SHA1`; do not commit private identity details. Development builds are not release assets.

The optional optimized mode retains Debug configuration and code paths but uses Swift `-O` with coverage disabled. `DockForkOptimizedDevelopment` identifies the mode in the installed Info.plist. Normal Debug uses the same identity and path. User comparison found optimized DockFork and upstream similarly smooth; this is not a matched two-source benchmark or measured FPS result.

The development snapshot includes tracked source changes but excludes untracked files and project changes. New source registration must be committed before relying on this command. Builds do not run the regression suites automatically.

### Fork and Upstream Versions

`version.json` records DockFork **0.6.0**, stable upstream **1.42.7** at 70ecc701966819693a1c6bd5509a657d2a07a829, plus upstream main through `68e8202ffbb446b5bf2d0baa848c41988566a7b5` (includes 1.42.8 beta changes; not a new stable release). The 0.6.0 package was built from `f3241789` using `--version 0.6.0`. The repository default now matches that build. See [Minimized Native Tabs](docs/CHANGES_AND_SHOWCASE.md#minimized-native-tabs) for the intentional difference from upstream.

After a future merge, fetch upstream tags and select the newest published stable release contained in the merged history. Never label an unmerged release as the base or infer it from Xcode's project version. Run `ruby fork/packaging/tests/version_metadata_test.rb`. Packaging validates ancestry/tag identity and embeds version/base metadata in the isolated app and BUILD-METADATA.json for Support > Updates.

### Release Assets and Validation

Only these ten files are eligible for upload after candidate testing and approval:

- `DockFork-<version>-<commit>-arm64.zip`
- `DockFork-<commit>-source.tar.gz`
- `DockFork.patch`
- `SOURCE-COMMIT.txt`
- `BUILD-METADATA.json`
- `INSTALL.md`
- `LICENSE`
- `DockFork-Showcase.json`
- `PACKAGING-PATCH-SHA256.txt`
- `SHA256SUMS.txt`

Keep `build.log`, the unpacked app, test logs, development outputs and private notes local. Do not upload an entire output directory. Audit ZIP integrity, extracted app correspondence, nested ad-hoc signatures, exact committed source, applied overlay, updater isolation, sidecar correspondence and every checksum. Release builds disable coverage and strip debug maps before signing to avoid distributing local build-path data; inspect the actual artifacts rather than assuming flags provide privacy.

Application identity is DockFork.app, executable DockFork, bundle/preference domain `io.github.hexcrete.DockFork`. Diagnostics use `~/Library/Application Support/DockFork/Diagnostics`. The source module and compatible AppleScript commands retain DockDoor naming. Automatic upstream updates are disabled; downloads are manual. Distribution source/issue links target DockFork; intentional upstream attribution, donation, Pro, community and translation links remain.

See [installation and signing limitations](packaging/INSTALL.md). Ad-hoc signing is not notarization or Developer ID approval. A rebuilt ad-hoc app can require re-adding permissions even at the same path. Browser quarantine/Gatekeeper, first launch, permissions and preset import must be tested on the exact candidate; build checks do not establish them. Never disable Gatekeeper globally.

## Optional Showcase Preset

[DockFork-Showcase.json](presets/DockFork-Showcase.json) is based on the sanitized December 11 export used for 0.5.2 and 0.5.3. The 0.6.0 candidate enables **Keep preview layout while open**, sets Dock **Mouse follows focus** to **Only when switching displays** and removes the obsolete `instantWindowSwitcher` entry. The preset retains its original export version (0.5.1), not the version of the app package. It has 272 preferences and 15 shortcut rows with generic IDs. It enables the global no-highlight option and keeps the auto-hidden Dock visible during previews; shortcut assignments are unchanged from 0.5.0. Debug logging is off, and export timestamps, file-dialog state, cached permissions and the restart flag are omitted.

Import is optional and replaces settings: export a backup first. The original export and the presets attached to published releases are unchanged. No import or installation validation is implied.

Fresh defaults and supplied showcase choices are distinct; no application defaults change during release preparation.

## Maintaining Publication Records

Follow the fork-only maintenance instructions in [AGENTS.md](../AGENTS.md#fork-documentation-maintenance-required). Keep the guide, release status, capture checklist, resource/contribution notes and ledger consistent. The roadmap was removed by request. Preserve dated audit evidence and do not present old development stages as current limitations or tests.

Ledger entries record exact hashes/category/purpose/file counts once each, through an explicit tip. A documentation commit cannot include its own final hash; record it in the next update. Published [0.2.0](docs/RELEASE_NOTES_0.2.0.md) and [0.3.0](docs/RELEASE_NOTES_0.3.0.md) records remain historical evidence, not verification of a new package.

## Development Validation

`./fork/package.sh --dev --clean-old-builds` builds, signs, installs and relaunches; it does **not** run the Ruby regression suites. Run focused checks separately when testing is authorized. A feature being complete does not make its regressions obsolete.

| Changed behavior | Focused checks under `fork/tests/` |
|---|---|
| Preview hover transitions, publication scope, outgoing-card exits or resting fade | `preview_publications.rb` with optional `--native` offscreen SwiftUI observation check; `preview_hover.rb`, `preview_keyboard.rb`, `preview_focus_fade.rb` |
| Window-cache reconciliation, batching, image-only delivery or suppression | `cache_reconciliation.rb`, `frame_placement.rb`; `space_presentation.rb --refresh-only` for refresh scheduling without unrelated native layout/drag fixtures |
| Wake/unlock/display recovery, readiness or keyboard-resource health | `wake_recovery.rb`, `preview_keyboard.rb`, `frame_placement.rb` |
| Full-size preview geometry, request lifetime, idle cleanup or cache refresh | `preview_idle.rb`, `full_preview_geometry.rb`, `frame_placement.rb`, `preview_window_notifications.rb`, `preview_focus_fade.rb` |
| Preview panel notifications, companion geometry or input snapshots | `preview_window_notifications.rb`, `preview_keyboard.rb`, `frame_placement.rb`, `preview_focus_fade.rb` |
| Cache batches applied to preview rows, standalone additions/removals | `preview_batch_reconciliation.rb`, `cache_reconciliation.rb`, `selection_ranges.rb`, `linked_tiling.rb` |
| Space-filter candidate preparation, ordering or invalidation | `switcher_filter_candidates.rb`, `cache_reconciliation.rb`, `selection_ranges.rb`, `preview_keyboard.rb`; `space_presentation.rb --refresh-only` for topology lifecycle |
| Spaces Bar content publication, icon fitting or pill presentation | `spaces_bar_presentation.rb` (add `--model-only` to skip its native animation panel); `space_presentation.rb --model-only` for model/prepared sizing; `--viewport-compile-only` additionally compiles the existing native viewport fixture without running its drag checks |
| Spaces Bar refresh-cost measurement | `space_refresh_costs.rb` counts production refresh/sort/resident-model operations with inert OS/cache providers; optional, no native latency/FPS claim or app instrumentation |
| Regular switcher sample/chrome sizing or final panel-fitting safety | `preview_chrome_measurements.rb`, `preview_keyboard.rb`, `selection_ranges.rb`; `space_presentation.rb --model-only` for related layout/filter behavior |
| Card layout, drag ghosts, Spaces presentation | `preview_layout.rb`, `space_presentation.rb` |
| Selection or keyboard/session routing | `selection_ranges.rb`, `preview_keyboard.rb` |
| Ownership, worker scheduling or frame transactions | `action_ownership.rb`, `action_responsiveness.rb`, `frame_placement.rb` |
| Space-move foreground/follow policy | `space_move_policy.rb` for the production completion matrix; `action_responsiveness.rb`, `quit_actions.rb`, `linked_tiling.rb`, `script_actions.rb` for callers, ownership and explicit script behavior |
| Auto Tile, linked resize or tiling settings | `linked_tiling.rb`, `tiling_settings.rb` |
| Native-tab discovery or Close | `native_tab_grouping.rb`, `native_tab_close.rb` |
| Resting fade and native mouse targeting | `preview_focus_fade.rb` uses a disposable panel; no working windows or pointer movement |
| Popup execution, styling or lifetime | `action_feedback.rb` |
| Cmd+Tab app actions, Quit or scripting | `cmd_tab_close.rb`, `quit_actions.rb`, `script_actions.rb` |
| Writing Tools overlay detection | `writing_tools_discovery.rb` |
| Title-bar hit classification or Wine discovery | `window_gesture_zones.rb`, `wine_discovery.rb` |
| Pinned Settings examples, sample hover, checkbox presentation or isolation | `settings_mock_preview.rb`, `settings_merge.rb`, `upstream_integration.rb`; `preview_idle.rb`, `preview_publications.rb`, `selection_ranges.rb` for shared boundaries |
| Curated preset changes | `showcase_preset.rb` |

Use `ruby fork/tests/<name>.rb` for an applicable check; include related rows when shared behavior changes. Packaging/version/preset asset validation remains separate from application regressions. Full-suite runs are appropriate for broad shared-operation changes, merges with a broad impact, or release preparation, not every cosmetic rebuild. Builds and source assertions do not replace manual interaction or downloaded-installation testing.

October 24 source-only test audit: all eighteen suites still cover active behavior. None is deleted solely because its feature shipped. Obsolete source-location assertions were updated for the shared drop-intent resolver and the new single-window card-shadow policy. Test execution is explicitly skipped in this pass. The previously intermittent native popup fade-in assertion remains unresolved; do not remove it or declare it fixed to obtain a passing run. Native render/timing fixtures need WindowServer access and can be affected by machine load; retain those limits when reporting results.

For the measurement-only cache-invalidation checkpoint, run `ruby fork/tests/cache_reconciliation.rb --measure-invalidation`. This uses inert synthetic targets and production-source writers, printing revision counts and synthetic comparison timings. It does not profile the running app or change cache policy. Run without the flag for normal cache regressions.

## Settings Example Previews

The fork intentionally allows appearance-only hover in the pinned Dock, Cmd+Tab and Window Switcher examples. They use the live cards' shared appearance resolver, traffic-light dimming and checkbox visibility. The two examples stay in one SwiftUI layout so scaling transforms their visible controls and hover targets together; live previews retain the native virtualized grid. With multi-window selection enabled, checkbox clicks change only the two sample entries. Activation, window actions, native menus, file spring-loading and window dragging are excluded; no real windows or selection are affected. Sample coordinators do not query active-window Accessibility state or consume live window-cache replacements. The pinned/scaled bounds remain clipped so settings below stay reachable.

Run `ruby fork/tests/settings_mock_preview.rb` for source-derived mock isolation/dimming checks. Add `--native` for opt-in scaled-control click checks in a disposable nonactivating panel, with an unlocked display; these do not move the pointer or target working windows. Visual parity, pointer interaction and the controls below the examples require manual verification; automated checks do not imply a UI capture or approval.

The corrected examples are user-verified and committed as `e21fe4a2`; the shared resolver, local-state isolation and single-hierarchy scaling are one focused change. This does not certify every appearance/display/accessibility combination.

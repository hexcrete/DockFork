# DockFork 0.6.0 release record

[DockFork 0.6.0 - Dock Previews and Window Switcher Improvements](https://github.com/hexcrete/DockFork/releases/tag/v0.6.0) is a stable release. [Release notes](RELEASE_BODY_0.6.0.md).

- Source `f324178980f3bf237524703488576c9daf908e34`, compared with v0.5.3 at `f6992bb67b9b3ec42ab490d34e37464b6014bcd8`.
- DockDoor 1.42.7 at `70ecc701966819693a1c6bd5509a657d2a07a829` plus upstream changes through `68e8202ffbb446b5bf2d0baa848c41988566a7b5`. The notes exclude fixes already shipped separately in 0.5.3.
- Built with `./fork/package.sh --version 0.6.0 --clean-old-builds` from committed application source. The separately committed development relaunch fix only runs under `--dev`.
- Apple Silicon ZIP `fork/dist/DockFork-f324178-pSAdI3/DockFork-0.6.0-f324178-arm64.zip`. SHA-256 `ec7384cae98fc91008d672c465656c98e9991221ddb86f609639ba9962fe6640`.
- Optional showcase preset updated separately from the app ZIP. Compared with 0.5.3, Dock previews now follow focus only when switching displays, open previews retain their layout, and the obsolete instantWindowSwitcher entry is omitted. SHA-256 `25ad0dedb2e1abb41d5a818a072a343e01e5d4b9c1c55c130406f7e4fc46f546`. No settings were imported.

## Verification

The Release build, ZIP integrity and all nine manifest checks passed. The source archive, packaging patch, installation guide and license matched the packaged commit. The separate preset matches the updated repository file, not the older preset in the source archive. Verified the three changes against 0.5.3 and checked all 272 preferences and 15 shortcut rows. Only the preset checksum changed; all nine checksums and ZIP integrity passed again. All 252 extracted app entries matched the build, including file contents, modes and symlink targets. Verified strict deep signature, Apple Silicon architecture, identity, version, source and upstream metadata, and removal of the upstream update feed. A scan of the extracted app found no matches for the tested local build or home paths. The package is ad-hoc signed, not notarized.

Focused checks passed for upstream integration, keyboard routing, settings, Space move policy, linked tiling, switcher filter candidates, batch updates, preview layout through placeholder sizing, Writing Tools, Wine discovery, native tabs and Spaces refresh. Cleanup, development options and launch scenarios, version metadata and preset checks passed. The signed development build relaunched on the first attempt and matched the app source snapshot, installed executable and debug library. That is not a first-launch test of the packaged app.

The compiler reported ten warnings. Nine match the 0.5.3 Release log after ignoring source line numbers. The new warning is an unnecessary `await` on `completion(moved)` in WindowUtil.swift:1866. The repository default was advanced to 0.6.0 after packaging. No application code was changed after verification.

## Manual test checklist

1. Quit the development instance before trying the extracted app. Verify version 0.6.0 and DockDoor 1.42.7 plus later changes under Support > Updates. Check permissions, existing settings and relaunch.
2. On macOS 27.3 or later, use an app with **only disposable windows** across Desktops. Try a Space menu move and a drop on the Spaces Bar. Expect other windows of that app to move too. Check that a swap with conflicting destinations skips that app. Earlier systems should move only the targeted window.
3. Try Dock click previews with an app with windows and one without. Switch back to hover and check the previous click action. Try an alternate switcher shortcut scoped to minimized and hidden windows.
4. Cross a Compact Mode threshold with the layout lock enabled, then change the Space filter or reopen. Check small Dock and Cmd+Tab placeholders with Dynamic Image Sizing, and select text with small-window detection enabled.

The packaged app has not been installed or launched. Browser quarantine, first launch, permissions, optional preset import, Stage Manager and multiple displays are not certified on this package.

## Publication

Published the verified candidate without rebuilding. The annotated tag `v0.6.0` resolves to the packaged source. All ten uploaded file sizes and SHA-256 digests, the release title and notes matched before and after publication. GitHub reported 0.6.0 as the latest stable release. The public ZIP, preset and checksum file downloaded byte for byte as verified locally. The separately updated preset is recorded in `4f05777b`.

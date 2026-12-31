# DockFork 0.5.3 release record

[DockFork 0.5.3 - Cmd+Tab Search and Dock Refinements](https://github.com/hexcrete/DockFork/releases/tag/v0.5.3) is a stable release. [Release notes](RELEASE_BODY_0.5.3.md).

- Source `f6992bb67b9b3ec42ab490d34e37464b6014bcd8`, compared with v0.5.2 at `efa103bc8d06a1fe574463703bb74616f4e7f0d3`.
- Upstream base DockDoor 1.42.7 at `70ecc701966819693a1c6bd5509a657d2a07a829`. DockFork separately adapted 057de09d, 15bd903b and 1213e694.
- Built from committed source with `./fork/package.sh --version 0.5.3 --clean-old-builds`. The version override applies to the packaged app.
- Apple Silicon ZIP `fork/dist/DockFork-f6992bb-0WyMhM/DockFork-0.5.3-f6992bb-arm64.zip`. SHA-256 `3d400ea4c5298d917e15d6a950e355567a93d1d851bf57705b097aa5464470d1`.
- The optional sanitized preset matches the published 0.5.2 asset byte for byte. Its SHA-256 is `ac1ae8d8c4ef83935aa7a7bf23127055667434f436a58f713f59929a6bfb176c`. No settings were imported.

## Verification

The Release build passed. Verified ZIP integrity, all nine manifest checksums, the source archive against Git, the packaging patch, version metadata and disabled upstream updates. All 253 extracted app entries matched the signed build, including modes and symlink targets. Strict deep signature verification passed. The app is ad-hoc signed and has no Apple notarization. The preset, cleanup, development option and version metadata checks passed.

The user tested the development build. The packaged app has not been launched or installed. Downloaded-file quarantine, first launch, macOS 26 Dock behavior and macOS 27.3 permissions and movement still need native verification.

## Candidate checks

1. Verify the extracted app reports DockFork 0.5.3 and DockDoor 1.42.7 in Support > Updates. Keep existing settings.
2. Try Cmd+Tab while hovering a Dock preview. Search across apps, cancel with Escape, then repeat and release Command to select. Check backward opening with Second/Last.
3. Try Control-click on the Dock, then compare one tabbed window and two windows with tab collapsing and single-window exclusion enabled. Check minimized controls independently of state indicators.
4. On macOS 27.3 or later, use disposable windows to check that a refused individual move leaves other windows alone. Only the explicit app-wide action should move all windows.

## Publication

Published the verified candidate without rebuilding. The annotated tag resolves to the exact packaged source. All ten GitHub asset digests matched their local files, and the draft notes matched the approved text before publication. GitHub lists 0.5.3 as the latest stable release. No earlier release assets were modified.

The published notes were later updated to disclose that macOS 27.3.1 refused individual window moves. This was a notes-only edit. The packaged behavior, tag and assets were unchanged.

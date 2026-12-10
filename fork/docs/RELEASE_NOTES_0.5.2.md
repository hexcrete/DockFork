# DockFork 0.5.2 release record

Published as the latest stable release on December 11, 2026 (Europe/Prague). [Release notes](RELEASE_BODY_0.5.2.md).

- Source: `efa103bc8d06a1fe574463703bb74616f4e7f0d3`; comparison tag: `v0.5.1` (`fd6989d1`).
- Recorded upstream: 1.42.5 plus changes through `7d19f06b75604ac74112f82d6d867d46a456ac73`.
- Build command: `./fork/package.sh --version 0.5.2 --clean-old-builds`. The override changes the packaged version, not the source commit.
- Preset: sanitized December 11 export; SHA-256: `ac1ae8d8c4ef83935aa7a7bf23127055667434f436a58f713f59929a6bfb176c`. Only the Dock and Cmd+Tab app-name styles changed, both from Shadowed to Default. The separate preset asset and checksum manifest were refreshed after packaging; the app ZIP and committed source archive are unchanged. No import was performed.
- Package: `fork/dist/DockFork-efa103b-JhtZkK/DockFork-0.5.2-efa103b-arm64.zip`; SHA-256: `e922b090ff73a013c566a0fd689896a09e046e70f1769fdcee351e32fc461838`.

The Apple Silicon Release build passed. All nine manifest checksums and ZIP integrity passed. The extracted app matched all 220 entries of the signed build (paths, modes, file contents and symlink targets), passed strict signature verification, and reported the intended source and version. Signing is ad hoc, not notarized. The source archive matched Git's archive of the commit.

Focused Wine, hover, native-tab grouping, Space-move policy, Space model/presentation, upstream integration, preset and packaging checks passed. No full-suite run or separate packaged-app installation/launch test. The user approved publication after reviewing the candidate and preset.

## Manual checks on the packaged app

1. Quit the development instance. Open the app extracted from the candidate ZIP. In Support > Updates, confirm 0.5.2 and upstream 1.42.5 plus changes. Confirm Dock previews and keyboard switching work with existing settings. Reauthorize only if macOS asks; do not reset preferences.
2. With an app running through a supported Wine-based launcher, leave the pointer on its Dock tile past the entrance animation. Expect a preview that stays open and no duplicate overlay helper windows. Compare an ordinary native app and move the pointer away to confirm normal dismissal.
3. Use disposable Finder windows on two Desktops, including a tabbed window. With native-tab collapsing, keep-open cycling and auto-hidden Dock retention enabled, repeat Dock clicks. Expect one cycle stop per window group, no duplicate first activation, same-Desktop previews and Dock retained, cross-Desktop previews dismissed. On dismissal the Dock should hide normally.
4. Move a disposable window to a different Desktop, first with follow off and foreground on (stay on the source Desktop), then follow on and foreground off (navigate without explicitly restoring/raising). With both on, expect follow and foreground. Check Bring to Current Space with foreground off and on.
5. Exit fullscreen on a disposable window, leave its previews open, then close it once after the transition. Verify that only the target closes.
6. Highlight an empty Space in automatic and manual filter modes: no filter control, no restriction on the grid. A populated Space should still filter. Take a screen-region recording of action feedback and a drag preview; both overlays should appear.

These are pending native checks, not results from the development binary. Local extraction does not test downloaded-file quarantine or Gatekeeper on another Mac.

## Publication

[Stable 0.5.2](https://github.com/hexcrete/DockFork/releases/tag/v0.5.2) publishes the verified ZIP without rebuilding. The annotated tag resolves to the exact packaged source. All ten draft assets were downloaded and their manifest/notes verified before publication. The release is public and neither draft nor prerelease. The December 11 preset is a separate reviewed asset; the older source archive retains its original preset. No earlier release assets were modified.

# Installing DockFork and Trying the Showcase Settings

Download the Apple Silicon ZIP from the [latest DockFork release](https://github.com/hexcrete/DockFork/releases/latest). Packages are ad-hoc signed, not Developer ID signed or notarized. Updates are manual; DockFork does not install upstream DockDoor updates.

## Install

1. Download the app ZIP and compare its SHA-256 with the release's `SHA256SUMS.txt`. A checksum checks integrity, not trust in its publisher.
2. Quit any running DockDoor or DockFork instance, unzip the package and move `DockFork.app` to Applications. Running both apps can cause competing shortcuts and Dock monitoring.
3. Open DockFork. If macOS blocks it and you trust the release, follow [Apple's Privacy & Security approval procedure](https://support.apple.com/en-us/102445). Do not disable Gatekeeper globally. Managed devices may prohibit approval.
4. Complete onboarding and grant Accessibility and Screen Recording permissions, then restart when prompted. Calendar and Automation access may be requested when those features are used.
5. Configure your preferences, or try the optional showcase preset below.

A successful signature check is not Apple approval or malware scanning. Stable release status does not establish compatibility with every app, macOS version or display setup. Release records distinguish build and artifact checks from installation and interaction testing.

## Optional Showcase Settings

The preset demonstrates a configuration used for the [visual showcase](https://github.com/hexcrete/DockFork/blob/better_dd_merged/fork/showcase/README.md). It enables optional features such as the Spaces Bar, multi-selection and action/cursor feedback, along with supplied appearance and shortcut choices. These are not the application's defaults.

1. Export a backup of your current settings.
2. Download `DockFork-Showcase.json` from the same release as your app.
3. Import it using DockFork's settings import control.
4. Review the assigned shortcuts and trackpad gestures for conflicts with your own setup.

**Import replaces settings rather than merging them.** Omitted values use defaults. The preset is never imported automatically.

The supplied preset is sanitized: debug logging is off, shortcut IDs are generic, and export timestamps, file-dialog state and cached permissions are omitted. Use the preset attached to your release rather than one from an older version.

## Updating

Download new versions manually from [DockFork releases](https://github.com/hexcrete/DockFork/releases). Export a settings backup and quit running instances before replacing the app. Keep its name and installation path consistent.

Ad-hoc signing ties permissions to a particular build. After an update, you may need to remove and re-add DockFork in Accessibility or Screen Recording permissions, then restart it, even when its name and installation path are unchanged. Packaging does not reset preferences. No Apple developer account is required to use these packages.

Support > Updates shows DockFork's version separately from its incorporated DockDoor release and commit. `+ upstream changes` means the build contains commits after that upstream release; it does not mean upstream updates are installed automatically.

## Feature Notes

- Spaces Bar and multi-selection default Off. Enable them individually or use the optional preset.
- Alternate Shortcuts combines Persistent and Quick Switch in one editor. **Window Switcher > Behavior > Start persistent switchers with no window highlighted** controls the initial highlight for persistent sessions.
- When upgrading from older fork versions, retired fork-only shortcut stores are not migrated; recreate those assignments if needed.
- Desktop-content dragging moves windows between existing Desktops, not native Desktop identities, wallpapers or app assignments. Desktop creation/deletion is not supported.

## Identity and Source

DockFork uses `DockFork.app` and the bundle/preference domain `io.github.hexcrete.DockFork`. Existing DockDoor preferences and diagnostics are not migrated or modified by packaging. DockFork diagnostics are stored in `~/Library/Application Support/DockFork/Diagnostics`.

The source project, Swift module and compatible AppleScript commands retain DockDoor naming. Scripts can address the installed app as `tell application "DockFork"`. Some inherited UI, donation links and acknowledgments still refer to upstream.

DockFork is GPL-3.0 software based on [DockDoor](https://github.com/ejbills/DockDoor). Release assets include the license, committed source archive, source commit, packaging patch and build metadata. For rebuilding and contribution guidance, see the [build and release guide](https://github.com/hexcrete/DockFork/blob/better_dd_merged/fork/README.md).

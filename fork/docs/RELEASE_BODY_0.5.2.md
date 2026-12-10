## DockFork 0.5.2: Dock cycling and window detection

### DockFork changes

- Clicking a Dock icon to cycle windows now keeps a stable order across Desktops and counts collapsed native tabs as one window. Same-Desktop cycling respects **Keep previews open when cycling** and, when enabled, keeps the auto-hidden Dock revealed until the previews close.
- Fallout 76 and other compatible games launched through NotProton can appear in previews. Keeping the pointer on the launcher icon no longer makes its preview fade away, and Steam's overlay helper is not listed as a second Steam window.
- Moving windows to another Desktop now separates two choices: whether to follow them and whether to bring them forward. Without following, DockFork does not switch Desktops to raise a window. **Bring to Current Space** also respects the foreground preference.
- After exiting fullscreen, you can close the same window without dismissing and reopening its preview.
- Empty Spaces no longer offer or apply a Window Switcher filter. Populated Spaces still support manual and automatic filtering.
- Action feedback and window or Space drag previews can now appear in screen recordings and screenshots. The feedback placement setting is labeled **Action feedback position**.

The [visual showcase](https://github.com/hexcrete/DockFork/blob/better_dd_merged/fork/showcase/README.md) tours the fork as a whole, not just this update.

### Incorporated from DockDoor

Includes upstream 1.42.5 and subsequent website and Pro-link changes through `7d19f06b`. Upstream improved permission recovery, minimized native-tab grouping and Dock magnification while keeping an auto-hidden Dock revealed, updated translations, and added foregrounding to Bring to Current Space. DockFork retains its own tab-grouping safeguards and makes foregrounding configurable.

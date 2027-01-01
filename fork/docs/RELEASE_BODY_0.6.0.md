## DockFork 0.6.0: Dock previews and Window Switcher improvements

**Updated 0.6.0 build:** Switching to an empty Desktop works again on macOS 27.3 and later. If you downloaded the earlier `f324178` ZIP, download `DockFork-0.6.0-19b8d31-arm64.zip` below. The version number is unchanged.

### Important: Moving windows between Spaces on macOS 27.3 and later

**Moving one window can also move unselected windows of the same app.** macOS 27.3 can refuse individual window moves. Where 0.5.3 reported a failure, DockFork now uses DockDoor's temporary workaround, which moves the app's windows together.

This applies to **Bring to Current Space**, the Space indicator menu, numbered shortcuts, drag-and-drop, Space contents actions and AppleScript. If a swap or shift would send the same app to different Desktops, DockFork skips that app. Other apps can still move. Earlier macOS versions retain individual window moves.

### DockFork changes

- **Keep preview layout while open.** Turn this on under **Appearance > Window Threshold** to stop Dock previews, Cmd+Tab and the Window Switcher from jumping into or out of Compact Mode as windows open or close. Reopening previews, changing apps or changing the Space filter recalculates the layout. Off by default.
- **Small placeholders** now sit at the correct distance from the Dock and Cmd+Tab when **Dynamic Image Sizing** is on and full-size placeholders are off.
- The macOS **Writing Tools** popup that appears beside selected text no longer shows up as an extra window. Other small windows remain eligible.

### Incorporated from DockDoor

- **Click a Dock icon to see its windows** instead of bringing them all forward. Apps without a preview still open normally. Dock click and quit actions are also available with Dock previews turned off.
- **Window Switcher:** adjust the opening delay, exclude the active app or assign an alternate shortcut that shows only minimized or hidden windows. Small pointer movements are less likely to override keyboard selection.
- **Compact Mode:** match the preview width or set a separate width, adjust row spacing and optionally hide app icons. You can also hide app names in the Window Switcher.
- Dock previews gain **Mouse follows focus** and an option to disable dragging previews to move windows. More settings take effect without restarting.
- Improved Stage Manager window detection and full-size previews, Dock hover recovery, vertical edge scrolling and embedded title readability.
- Calendar previews can show upcoming events, and folder previews can show folder sizes.

### DockFork-specific adaptations

- Click-to-preview takes precedence over cycling or hiding windows without erasing your saved Dock click action.
- Quick Switch picks the first eligible window when the active app is excluded. Hide and New Window continue to use your configured shortcuts rather than reserving H and N.

The **optional showcase preset** now keeps the preview layout stable while open. When you click a Dock preview, the pointer follows the window only if you switch displays. These are preset choices, not new app defaults.

See the [visual showcase](https://github.com/hexcrete/DockFork/blob/better_dd_merged/fork/showcase/README.md) for a tour of DockFork.

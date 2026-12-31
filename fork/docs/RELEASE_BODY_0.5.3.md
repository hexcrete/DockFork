## DockFork 0.5.3: Cmd+Tab search and Dock refinements

### Incorporated from DockDoor

Includes DockDoor 1.42.6 and 1.42.7, plus three selected fixes from later upstream commits.

- **Search across apps in Cmd+Tab.** With Cmd+Tab enhancements and Window Switcher search enabled, open Cmd+Tab, keep holding Command, press your **Search Trigger Key** and type an app or window name.
- **Open on the last window.** Choose **Second/Last** under **Window Switcher > Behavior > Initial window selection**. Opening normally selects the second window. Holding the backward key with your shortcut selects the last.
- **Hide controls on minimized or hidden windows.** Turn off **Show window controls on minimized/hidden windows** under **Appearance > General Appearance**. It is on by default.
- Control-click opens the native Dock menu, and Cmd+Tab and Cmd+Shift+Tab work while a Dock preview is open.
- **Ignore apps with one window** counts collapsed native tabs as one window. With collapsing off, previews can include tabs you haven't focused yet.
- Improved tab closing, fullscreen window detection and active app indicators. Added a step-by-step permission guide for macOS 27.3 and later and updated translations.

### DockFork-specific adaptations

- Cmd+Tab search uses DockFork's shortcut conflict warnings. While typing in search, window actions and Space shortcuts do not intercept keystrokes.
- The new controls toggle works independently of DockFork's existing dimming, window state indicators and Space numbers.
- If a Dock icon could refer to more than one running copy of an app, DockFork requires a confirmed match before running a window or app action. A native Dock click can resolve the ambiguity.
- On macOS 27.3 and later, **Bring to Current Space** reports a failure if the selected window cannot move on its own. Whole-app moves require an explicit app-wide action, such as **Bring App Windows to Current Space** in the Dock scroll settings.

See the [visual showcase](https://github.com/hexcrete/DockFork/blob/better_dd_merged/fork/showcase/README.md) for a tour of DockFork.

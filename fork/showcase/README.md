# DockFork: Features and Improvements

Jump to: 
- [Spaces and their windows](#spaces-and-their-windows)
- [Shortcuts and selection](#configure-more-shortcuts)
- [Persistent Window Switcher and quick switching](#browse-without-holding-a-modifier)
- [Dock cycling](#cycle-an-apps-windows-from-its-dock-icon)
- [Feedback](#see-what-an-action-did)
- [Full-size previews](#inspect-a-window-before-switching)
- [App badges](#app-badges-in-window-switcher)
- [Fixes](#fixes-and-reliability)

## Spaces and their windows

The **[Spaces Bar][spaces-bar-settings]** sits above the Window Switcher. [Each pill][spaces-bar-appearance] represents a Space (a Desktop or a fullscreen window); its app icons tell you what lives there, and a small count distinguishes several windows of the same app. Click the pill to visit the Space, or enable [icon clicks][spaces-bar-settings] to go directly to a resident window.

Use the [Space-cycle keys][spaces-keybinds] to browse Desktops from the keyboard. With two-axis trackpad navigation enabled, swipe along one axis to browse windows and the other to browse Spaces in the same switcher.

**[Find a window by Desktop.][spaces-bar-settings]** Filter by a Desktop (press the filter button or make it [automatic on hover][spaces-bar-settings]). You can control another Desktop's windows without switching to it.

<a href="media/spaces-bar-filtering.mp4"><img src="media/spaces-bar-filtering.gif" alt="Filtering the Window Switcher by Space" width="677"></a>

**[Act on the windows on a Space.][spaces-bar-settings]** Right-clicking a pill opens a menu for that Space. Its window actions save you from finding and checking every resident individually. App-wide commands such as Quit still affect the app on other Spaces.

<a href="media/spaces-bar-context-menu.png"><img src="media/spaces-bar-context-menu.png" alt="Context menu for a Space pill in the Window Switcher" width="680"></a>

**[Move a window or a whole work set.][spaces-bar-settings]** Drop a preview onto a Desktop pill to send it there. Dragging the pill itself picks up its eligible windows instead. In [sequential order][spaces-bar-settings], the gaps between pills let you shift contents between Desktop slots. DockFork shifts windows between existing Desktops, skipping fullscreen Spaces. It doesn't create, delete, or reorder the Spaces themselves.

> **macOS 27.3 and later:** In DockFork 0.6.0, moving a single window between Spaces can also move unselected windows of the same app. This applies to menus and shortcuts as well as dragging.

<a href="media/spaces-bar-dragging.mp4"><img src="media/spaces-bar-dragging.gif" alt="Dragging windows and Desktop contents in the Spaces Bar" width="677"></a>

**[Combine two Desktops' windows.][spaces-bar-settings]** Here one pill is dropped onto another. You can set that gesture to move the source's windows or swap the two sets.

<a href="media/spaces-bar-merging.mp4"><img src="media/spaces-bar-merging.gif" alt="Dropping one Desktop pill onto another to combine their windows" width="677"></a>

**[The same destination menu, without opening the switcher.][spaces-keybinds]** In a Dock preview, the [Space number][space-and-state-controls-settings] doubles as a way to send that window to another Desktop.

<a href="media/dock-space-indicator.mp4"><img src="media/dock-space-indicator.gif" alt="Moving a window between Spaces from its Dock preview" width="680"></a>

**[Window state and Space indicators.][space-and-state-controls-settings]** Move minimized and hidden status indicators, along with the [Space number][space-and-state-controls-settings], next to the traffic light buttons to keep them visible without covering the preview. Enable **Highlight Current Space** to easily distinguish windows on your current Desktop.

<a href="media/compact-space-and-state-controls.png"><img src="media/compact-space-and-state-controls.png" alt="Space and window-state indicators in a Compact Mode row" width="365"></a>

Enable the bar in **[Window Switcher > Spaces Bar][spaces-bar-settings]**. Filtering can follow the highlight or wait for a click on the magnifier. An empty Space remains a destination but won't replace the window list with an empty one.

<table>
  <tr>
    <td valign="top"><strong>Window Switcher &gt; Spaces Bar</strong><br><a href="media/spaces-bar-settings.png"><img src="media/spaces-bar-settings.png" alt="Window Switcher &gt; Spaces Bar" width="326"></a><br>A highlight can filter the list without switching Desktops. Empty Spaces remain destinations.</td>
    <td valign="top"><strong>Appearance &gt; Spaces Bar</strong><br><a href="media/spaces-bar-appearance.png"><img src="media/spaces-bar-appearance.png" alt="Appearance &gt; Spaces Bar" width="325"></a><br>Hiding app icons changes the pill layout, not which windows belong to the Space.</td>
  </tr>
  <tr>
    <td valign="top"><strong>Keybinds &gt; Spaces</strong><br><a href="media/spaces-keybinds.png"><img src="media/spaces-keybinds.png" alt="Keybinds &gt; Spaces" width="325"></a><br>Cycle keys browse the bar. Number keys move a focused window, or switch Desktops when no preview is focused.</td>
    <td valign="top"><strong>Dock Previews / Cmd+Tab / Window Switcher &gt; Window State Indicator</strong><br><a href="media/space-and-state-controls-settings.png"><img src="media/space-and-state-controls-settings.png" alt="Dock Previews / Cmd+Tab / Window Switcher &gt; Window State Indicator" width="326"></a><br>Placement is independent in each mode. The Space number can open a destination menu.</td>
  </tr>
</table>

## Configure more shortcuts

**[Window Preview Keyboard Shortcuts][preview-shortcuts-settings]** - DockDoor gives you three configurable shortcut slots. DockFork replaces them with an [editable list][preview-shortcuts-settings] with room for every assignable action (currently 24), so adding Auto Tile or [Bring to Current Space][preview-shortcuts-settings] doesn't mean giving up Close or Minimize. Shortcuts, preview menus, and [Spaces Bar][spaces-bar-settings] actions draw from the same action catalog. The modifier adapts to the current session type: Cmd+Tab uses Cmd; if an [Alternate Shortcut][alternate-shortcuts-settings] is set up with a different modifier, that modifier works with [Window Preview Keyboard Shortcuts][preview-shortcuts-settings].

## One selection for several actions

[Check windows][batch-selection-settings] across apps in Dock previews, Cmd+Tab, or Window Switcher. Shift-click a [checkbox][batch-selection-settings] to add a range, drag from one to sweep across previews, or hold **[Toggle Window Selection][preview-shortcuts-settings]** and extend with the arrows. Highlighting another window and checking it are separate operations.

**Tile the windows you choose.** Auto Tile connects the result to DockDoor's existing linked resizing, so you can adjust neighboring windows together afterward. Set a grid limit and choose whether extra windows stack or stay where they are.

<a href="media/batch-selection-tiling.mp4"><img src="media/batch-selection-tiling.gif" alt="Checking Compact Mode rows and tiling the selected windows" width="677"></a>

The optional [selection summary][batch-selection-settings] appears at the bottom of the switcher, letting you clear the selection, select all filtered windows, or quickly tile selected windows. If a search or a filter hides one of two [checked windows][batch-selection-settings], the [selection summary][batch-selection-settings] still accounts for both.

**Close the group, not the app.** In this Dock example, one Close acts on the [checked windows][batch-selection-settings]. There's no need to quit the app or close the windows one at a time.

<a href="media/batch-selection-close.mp4"><img src="media/batch-selection-close.gif" alt="Closing checked windows together from Dock previews" width="677"></a>

**Tile by choosing a neighbor.** Drag the selection onto another preview to tile with that window. Before you release, the symbol on the drag preview tells you what the drop will do: place the windows at the pointer, tile them with another window, or send them to a Desktop.

<a href="media/drag-to-tile.mp4"><img src="media/drag-to-tile.gif" alt="Dragging multiple windows and dropping onto a preview to tile" width="677"></a>

**[Group actions][batch-selection-settings] use the same selection rules.** DockFork extended [multi-selection][batch-selection-settings] to more actions and made existing group commands consistent across shortcuts, menus, and preview controls. Close, Minimize, Auto Tile, and [Space moves][spaces-keybinds] act on eligible [checked windows][batch-selection-settings]; targeting an unchecked window leaves the group alone. Hide and Quit run once per represented app, even if several of its windows are checked. Open Window still focuses just one window.

Compare the right-click menus in the recording: their labels tell you whether an action targets this window, the [checked windows][batch-selection-settings], or their apps. A mixed selection doesn't make the whole command fail: Auto Tile, for example, skips fullscreen windows and arranges the eligible ones.

<a href="media/context-aware-window-actions.mp4"><img src="media/context-aware-window-actions.gif" alt="Window action menus for different window types and checked groups" width="677"></a>

Enable **[Keybinds > Window Selection][batch-selection-settings]** to try this workflow. Drag-to-tile is under **Gestures > Mouse Actions**; Auto Tile limits and overflow behavior are under **Keybinds > Tiling**.

<table>
  <tr>
    <td valign="top"><strong>Keybinds &gt; Window Selection</strong><br><a href="media/batch-selection-settings.png"><img src="media/batch-selection-settings.png" alt="Keybinds &gt; Window Selection" width="325"></a><br>Filtering the list does not discard checked windows outside the current view.</td>
    <td valign="top"><strong>Keybinds &gt; Window Preview Keyboard Shortcuts</strong><br><a href="media/preview-shortcuts-settings.png"><img src="media/preview-shortcuts-settings.png" alt="Keybinds &gt; Window Preview Keyboard Shortcuts" width="325"></a><br>One assignment works with the modifier of the active session; Cmd+Tab uses Command.</td>
  </tr>
  <tr>
    <td valign="top"><strong>Keybinds &gt; Keep previews open after action</strong><br><a href="media/keep-previews-open-settings.png"><img src="media/keep-previews-open-settings.png" alt="Keybinds &gt; Keep previews open after action" width="326"></a><br>Keeping previews open and bringing the affected window forward are independent choices.</td>
  </tr>
</table>

## Browse without holding a modifier

DockDoor's [Alternate Shortcuts][alternate-shortcuts-settings] already let you bind different window scopes. DockFork adds two ways to use the same scope: choose **[Quick Switch][alternate-shortcuts-settings]** to go straight back to its last-focused window without opening a list, or **[Persistent][alternate-shortcuts-settings]** to open the list, release the keys, and take your time choosing a window.

**[Open, then close, with the same click.][menu-bar-settings]** The [menu-bar icon][menu-bar-settings] can toggle a [persistent][alternate-shortcuts-settings] Window Switcher, leaving the other click for the app menu. This gives a mouse user the same time to search or select several windows as a [persistent][alternate-shortcuts-settings] shortcut.

<a href="media/menu-bar-switcher.mp4"><img src="media/menu-bar-switcher.gif" alt="Toggling the persistent Window Switcher from the menu-bar icon" width="661"></a>

Under **[Keybinds > Alternate Shortcuts][alternate-shortcuts-settings]**, choose a scope and trigger for each row. A shortcut can inherit the [main modifier and side][switcher-modifier-side-settings]; [Double-tap][alternate-shortcuts-settings] uses a single modifier twice. **Window Switcher > Behavior** lets all [persistent][alternate-shortcuts-settings] launches start with no window highlighted.

<table>
  <tr>
    <td valign="top"><strong>Keybinds &gt; Alternate Shortcuts</strong><br><a href="media/alternate-shortcuts-settings.png"><img src="media/alternate-shortcuts-settings.png" alt="Keybinds &gt; Alternate Shortcuts" width="326"></a><br>Quick Switch skips the window list; Persistent leaves it open after release.</td>
    <td valign="top"><strong>Keybinds &gt; Window Switcher Shortcuts</strong><br><a href="media/switcher-modifier-side-settings.png"><img src="media/switcher-modifier-side-settings.png" alt="Keybinds &gt; Window Switcher Shortcuts" width="326"></a><br>Alternate bindings can inherit the initializer. Ignoring its side for preview actions does not change the main launcher.</td>
  </tr>
  <tr>
    <td valign="top"><strong>Keybinds &gt; Menu Bar Icon</strong><br><a href="media/menu-bar-settings.png"><img src="media/menu-bar-settings.png" alt="Keybinds &gt; Menu Bar Icon" width="326"></a><br>The switcher opened here stays available after the click, like a persistent keyboard session.</td>
  </tr>
</table>

## Cycle an app's windows from its Dock icon

Native Dock clicks can switch between Spaces containing an app's windows; DockFork's optional cycling steps through the windows themselves, including multiple windows on the same Space.

Click the active app's Dock icon repeatedly to bring its windows forward in turn. With **Keep previews open when cycling** enabled, you can follow the cycle in the preview strip without moving the pointer off the icon.

<a href="media/dock-cycle-single.mp4"><img src="media/dock-cycle-single.gif" alt="Dock window cycling on one screen with previews kept open" width="677"></a>

**Across Spaces.** When the next window is on another Space, DockFork closes the previews before switching, even with **Keep previews open when cycling** enabled.

<a href="media/dock-cycle-across.mp4"><img src="media/dock-cycle-across.gif" alt="Dock previews close automatically before cycling to a window on another Space" width="677"></a>

The cycle also keeps its place across Desktops and counts a collapsed native-tab group as one window.

## See what an action did

Optional [action feedback][action-feedback-settings] is useful when a shortcut acts on several windows or [dismisses the previews][keep-previews-open-settings] before the work finishes. The two clips show the same choice from opposite sides: put the result where the windows are, or where the pointer is.

**Keyboard: [feedback on the previews][action-feedback-settings].** Each affected preview gets its own indicator, so you can see which windows the shortcut targeted.

<a href="media/action-feedback-on-previews.mp4"><img src="media/action-feedback-on-previews.gif" alt="Group shortcut with feedback on the affected previews" width="677"></a>

**Traffic-light button: [feedback at the pointer][action-feedback-settings].** One popup summarizes the group instead. [Pending actions][action-feedback-settings] can show a spinner; a partial failure is distinguished from a completed group.

<a href="media/action-feedback-at-cursor.mp4"><img src="media/action-feedback-at-cursor.gif" alt="Group action from a traffic-light button with aggregate feedback at the pointer" width="677"></a>

<table>
  <tr>
    <td valign="top"><strong>Appearance &gt; Action Feedback</strong><br><a href="media/action-feedback-settings.png"><img src="media/action-feedback-settings.png" alt="Appearance &gt; Action Feedback" width="326"></a><br>Preview feedback follows individual targets. Pointer feedback combines their results in one popup.</td>
  </tr>
</table>

## Inspect a window before switching

**[Full-size previews beyond the Dock.][full-size-preview-settings]** DockDoor already offered full-size previews on Dock hover. DockFork brings that hover action to the Cmd+Tab overlay and Window Switcher (even for [Compact Mode][compact-mode-settings]), so you can inspect a window before switching to it. The fork also adds shared controls for [opacity, backdrop blur, borders, and fade timing][full-size-preview-settings].

**Resting fade.** Keep the pointer on a preview and the switcher and [Spaces Bar][spaces-bar-settings] fade out of the way. Move the pointer or use the keyboard to bring the controls back without reopening the switcher.

<a href="media/full-size-preview-resting-fade.mp4"><img src="media/full-size-preview-resting-fade.gif" alt="Switcher resting fade during full-size preview" width="677"></a>

<table>
  <tr>
    <td valign="top"><strong>Appearance &gt; Full Size Previews</strong><br><a href="media/full-size-preview-settings.png"><img src="media/full-size-preview-settings.png" alt="Appearance &gt; Full Size Previews" width="326"></a><br>Backdrop blur affects what lies behind the preview, not the captured window image.</td>
    <td valign="top"><strong>Appearance &gt; Compact list appearance</strong><br><a href="media/compact-mode-settings.png"><img src="media/compact-mode-settings.png" alt="Appearance &gt; Compact list appearance" width="326"></a><br>Compact row width is independent of regular preview width.</td>
  </tr>
</table>

## App Badges in Window Switcher

App badges mirror the native macOS app's notification badges. Badge visibility and size are under **Window Switcher > Appearance**.

<table>
  <tr>
    <td valign="top"><strong>Highlighted</strong><br><a href="media/app-badge-highlighted.png"><img src="media/app-badge-highlighted.png" alt="Highlighted window with a two-digit solid badge" width="298"></a></td>
    <td valign="top"><strong>Unhighlighted</strong><br><a href="media/app-badge-unhighlighted.png"><img src="media/app-badge-unhighlighted.png" alt="Unhighlighted window with a single-digit badge" width="284"></a></td>
  </tr>
</table>

## Fixes and reliability

**Drag boundaries and [Compact Mode][compact-mode-settings].** A dragged window stays within the usable screen area. A [Compact row][compact-mode-settings] can be dragged by its body, while its buttons keep their own actions and dragging a [checkbox][batch-selection-settings] selects rather than moves windows.

<a href="media/window-drag-boundaries.mp4"><img src="media/window-drag-boundaries.gif" alt="Window drag boundaries and Compact Mode dragging" width="677"></a>

**Clear search and keep typing.** The search field retains DockDoor's styling. Clearing it leaves it ready for another query; the fork also keeps the field's spacing and fade in step with the switcher.

<a href="media/search-clear.mp4"><img src="media/search-clear.gif" alt="Clearing the switcher search field" width="677"></a>

### Smaller interface fixes worth calling out

**What stays visible on a narrow preview?** Watch the app header and [selection summary][batch-selection-settings]: their buttons switch from labels to symbols as the container narrows. Then watch the preview itself. When the selection [checkbox][batch-selection-settings] needs the space, the [Space indicator][space-and-state-controls-settings] moves into **More**. You can still reach both without widening the preview.

<a href="media/preview-control-overflow.mp4"><img src="media/preview-control-overflow.gif" alt="Header and selection buttons adapt to a narrow container; the Space indicator moves into More to leave room for selection" width="650"></a>

- **Try hover settings on the sample itself:** DockDoor's static examples become interactive in Dock, Cmd+Tab, and Window Switcher settings. Hover a sample card, then a traffic-light button, to see the two visibility states; check a sample window to try selection. No real window is selected or acted on, and the pinned sample doesn't block the settings below.
- **Traffic lights that actually hide:** DockDoor's hover modes left faint buttons visible before the pointer reached the preview. In DockFork they stay hidden until card hover. In the dimmed variant they only brighten on button hover, without dimming the surrounding pill. The transition respects Reduce Motion.
- **Button strip animations:** Traffic-light buttons and selection [checkboxes][batch-selection-settings] animate as they appear or disappear. Under **Appearance > General Appearance**, set Traffic Light Buttons Transition Animation Speed to zero to disable the traffic-light transition. Reduce Motion takes precedence.
- **Window Switcher titles:** Moving a title to the opposite edge mirrors its alignment and app icon together. In regular previews, titles drawn over the window image use a dark shadow behind light text in dark mode and a light shadow behind dark text in light mode, so they're readable over varied window contents.
- **[Compact Mode][compact-mode-settings] readability:** Dimming an inactive row dims its contents, not the card material behind them. Calendar and media widgets line up with the row edges and clip to the same rounded corners.
- **Keep the layout steady:** Turn on **Appearance > Window Threshold > Keep preview layout while open** to keep the grid or list steady as windows open or close. DockFork checks the threshold again when you reopen previews, switch apps or change the Space filter, but not when you type in search.
- **Focus and selection cues:** Hiding card backgrounds no longer hides the active-window cue. Filtering a [checked group][batch-selection-settings] still indicates when some selected windows are outside the current view.
- **Horizontal scrolling and keyboard order:** DockFork restored horizontal scrolling in overflowing Window Switcher grids. In that layout, forward and backward cycling follow the windows down and up each column rather than jumping sideways first.
- **Scroll fades and rounded edges:** The trailing fade clears when you reach the last card, so it no longer suggests there are more windows beyond the edge. Scrolling content is clipped to the container's rounded corners, and Compact rows no longer get a second layer of inset padding.
- **Scrolling and hit targets:** Two-finger scrolling takes priority over edge auto-scroll, including during momentum. After the list changes size, pointer targets stay aligned with the visible cards. Keyboard navigation can center an offscreen card or scroll just enough to reveal it with its padding.
- **Control sizing and alignment:** Traffic lights and [indicators][space-and-state-controls-settings] line up with the preview edges in regular and Compact layouts. Revealing hover-only buttons no longer compresses a wide [Space indicator][space-and-state-controls-settings]. The preview image stays centered even when the controls on one side take up more room.
- **Headers and hit targets:** A header that protrudes beyond its preview still accepts clicks. Near the top of the screen, shadowed headers stay below the menu bar; in narrow headers, action labels give way to symbols before controls need to scroll.
- **[Custom shortcut assignments][preview-shortcuts-settings]:** Recording or cancelling a binding no longer triggers the action you're trying to assign. The A key (macOS key code zero) displays as a valid binding, and [Alternate Shortcuts][alternate-shortcuts-settings] no longer fire with an extra Shift held. Search and [Space-cycle bindings][spaces-keybinds] warn when they clash with another shortcut.
- **Cmd+Tab focus hint:** Highlighting a preview with the mouse acknowledges DockDoor's first-use hint, just as keyboard interaction does, so it doesn't appear again.
- **Drag and hover:** During a file drag, hovering over a Dock preview brings the target window forward without losing the drag. Moving away before the spring-loading delay cancels activation. With resting fade enabled, moving between neighboring cards no longer leaves the highlight on the old one.
- **Gestures alongside macOS:** Stricter title-bar detection helps keep scrolling a Firefox or Brave tab strip from triggering a window action. You can also reserve swipe-up for Mission Control without losing upward navigation once the switcher is open.
- **Fullscreen and Spaces:** Fullscreen previews omit controls that can't act there, such as Minimize. Moving a window to another Desktop and [following it there][spaces-keybinds] are separate choices, so sending a window away needn't interrupt what you're doing.
- **Automate new actions with AppleScript.** Existing single-window commands now use the same action handling as interactive controls.
- **[Group actions][batch-selection-settings]:** An unrelated single-window action doesn't interrupt an accepted batch. Fullscreen windows are skipped when tiling a mixed selection rather than reported as failed tiles.

### Window handling and reliability

- **Closing windows:** Close still works after leaving fullscreen with previews open. Closing an app's last window from a preview also respects its Automatic Quit exclusion.
- **Quit versus [Force Quit][preview-shortcuts-settings]:** Holding Option to use the switcher no longer turns an ordinary Quit into [Force Quit][preview-shortcuts-settings]. [Force Quit][preview-shortcuts-settings] is a separate action you can assign explicitly.
- **Native tabs:** Close acts on the whole collapsed tab group, even when tabs have different titles. Inactive tabs stay out of the preview list when the group is minimized.
- **Window detection:** DockFork recognizes floating windows like Calendar's Info panel. It can also find fullscreen Wine and CrossOver games without a standard macOS Close button. Even with **Show small windows (under 100px)** on, selecting text won't add the Writing Tools button to your window list.
- **Keyboard input:** Holding a [preview action key][preview-shortcuts-settings] doesn't repeatedly issue Close or Minimize. Navigation keys can still repeat.
- **Windowless apps:** [Compact placeholders][compact-mode-settings] skip the app header and sit close to the Dock or Cmd+Tab strip even with **Dynamic image sizing** on. When the first window opens, the preview expands to fit it. Full-size placeholders can keep the header without offering Close All or Minimize All.
- **Responsiveness:** A slow app can take its time entering fullscreen or changing window size without holding up keyboard and pointer input in the switcher.

The [full change history](../docs/CHANGES_AND_SHOWCASE.md) has the implementation and testing notes.

[spaces-bar-settings]: media/spaces-bar-settings.png
[spaces-bar-appearance]: media/spaces-bar-appearance.png
[spaces-keybinds]: media/spaces-keybinds.png
[space-and-state-controls-settings]: media/space-and-state-controls-settings.png
[batch-selection-settings]: media/batch-selection-settings.png
[preview-shortcuts-settings]: media/preview-shortcuts-settings.png
[keep-previews-open-settings]: media/keep-previews-open-settings.png
[alternate-shortcuts-settings]: media/alternate-shortcuts-settings.png
[switcher-modifier-side-settings]: media/switcher-modifier-side-settings.png
[menu-bar-settings]: media/menu-bar-settings.png
[action-feedback-settings]: media/action-feedback-settings.png
[full-size-preview-settings]: media/full-size-preview-settings.png
[compact-mode-settings]: media/compact-mode-settings.png

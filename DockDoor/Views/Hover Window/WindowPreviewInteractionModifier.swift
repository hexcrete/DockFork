import Carbon.HIToolbox.Events
import Defaults
import SwiftUI
import UniformTypeIdentifiers

struct PreviewDragTargetHighlight: View {
    let uniformCardRadius: Bool
    let paddingMultiplier: CGFloat
    let expansionEdges: Edge.Set

    var body: some View {
        RoundedRectangle(cornerRadius: CardRadius.previewCard(uniform: uniformCardRadius, paddingMultiplier: paddingMultiplier))
            .fill(Color(nsColor: .controlAccentColor).opacity(0.3))
            .padding(expansionEdges, -CardRadius.innerPadding)
            .allowsHitTesting(false)
    }
}

private struct InternalDragTargetHighlight: View {
    @ObservedObject var selection: SwitcherSelectionState
    let identity: PreviewWindowIdentity
    let externalTargeted: Bool
    let uniformCardRadius: Bool
    let paddingMultiplier: CGFloat
    let expansionEdges: Edge.Set

    var body: some View {
        if externalTargeted || selection.previewDragTarget == identity {
            PreviewDragTargetHighlight(uniformCardRadius: uniformCardRadius, paddingMultiplier: paddingMultiplier,
                                       expansionEdges: expansionEdges)
        }
    }
}

private struct ExternalDragSpringLoadingModifier: ViewModifier {
    let windowInfo: WindowInfo
    let index: Int
    let uniformCardRadius: Bool
    let paddingMultiplier: CGFloat
    let expansionEdges: Edge.Set
    let windowSwitcherActive: Bool
    let keepPreviewOnHoverActivation: Bool
    let handleWindowAction: (WindowAction) -> Void
    let onTap: (() -> Void)?
    let onDragHoverIndexChange: ((Int?) -> Void)?
    let dragSelection: SwitcherSelectionState?

    @State private var isTargeted = false
    @State private var springLoadTask: Task<Void, Never>?
    @State private var releaseActivationTask: Task<Void, Never>?
    @State private var externalDragTargetToken: UUID?

    private var windowIdentity: String {
        "\(windowInfo.app.processIdentifier)-\(windowInfo.id)"
    }

    func body(content: Content) -> some View {
        content
            .overlay {
                if let dragSelection {
                    InternalDragTargetHighlight(selection: dragSelection, identity: PreviewWindowIdentity(windowInfo),
                                                externalTargeted: isTargeted, uniformCardRadius: uniformCardRadius,
                                                paddingMultiplier: paddingMultiplier, expansionEdges: expansionEdges)
                } else if isTargeted {
                    PreviewDragTargetHighlight(uniformCardRadius: uniformCardRadius, paddingMultiplier: paddingMultiplier,
                                               expansionEdges: expansionEdges)
                }
            }
            .onDrop(of: [UTType.item], isTargeted: $isTargeted) { _ in
                guard isTargeted, !windowInfo.isWindowlessApp else { return false }
                cancelSpringLoading()
                performReleaseFallback()
                return true
            }
            .onChange(of: isTargeted) { isOver in
                if isOver {
                    beginSpringLoading()
                } else {
                    cancelSpringLoading()
                }
            }
            .onChange(of: windowIdentity) { _ in
                cancelSpringLoading()
                releaseActivationTask?.cancel()
                releaseActivationTask = nil
                if isTargeted {
                    beginSpringLoading()
                }
            }
            .onDisappear {
                cancelSpringLoading()
                releaseActivationTask?.cancel()
                releaseActivationTask = nil
            }
    }

    private func beginSpringLoading() {
        guard Defaults[.enableSpringLoading], !windowInfo.isWindowlessApp else { return }

        releaseActivationTask?.cancel()
        releaseActivationTask = nil
        springLoadTask?.cancel()
        if windowSwitcherActive {
            onDragHoverIndexChange?(index)
        }

        let coordinator = SharedPreviewWindowCoordinator.activeInstance
        let sessionID = coordinator?.windowSwitcherCoordinator.pointerInteractionSessionID
        externalDragTargetToken = coordinator?.beginExternalDragTarget()
        springLoadTask = Task { @MainActor [weak coordinator] in
            do {
                try await Task.sleep(nanoseconds: UInt64(effectiveSpringLoadingDelay * 1_000_000_000))
            } catch {
                return
            }
            guard !Task.isCancelled, isTargeted else { return }

            SharedPreviewWindowCoordinator.activeInstance?.releaseDockReveal()
            let activated = await WindowUtil.springLoadWindow(windowInfo)
            guard !Task.isCancelled, isTargeted,
                  coordinator?.windowSwitcherCoordinator.pointerInteractionSessionID == sessionID,
                  coordinator?.isVisible != false
            else { return }
            guard activated else {
                NSSound.beep()
                cancelSpringLoading()
                return
            }

            springLoadTask = nil
            onTap?()
        }
    }

    private var effectiveSpringLoadingDelay: TimeInterval {
        let fallback = TimeInterval(Defaults.Keys.springLoadingDelay.defaultValue)
        let delay: TimeInterval = if Defaults[.useSystemSpringLoadingSpeed] {
            // AppKit does not expose this preference through a public API.
            (UserDefaults.standard.object(forKey: "com.apple.springing.delay") as? NSNumber)?.doubleValue ?? fallback
        } else {
            TimeInterval(Defaults[.springLoadingDelay])
        }

        return delay.isFinite && delay > 0 && delay <= 60 ? delay : fallback
    }

    private func performReleaseFallback() {
        releaseActivationTask?.cancel()
        releaseActivationTask = nil
        SharedPreviewWindowCoordinator.activeInstance?.releaseDockReveal()
        if windowInfo.isMinimized {
            ActionFeedbackController.withoutFeedback { handleWindowAction(.minimize) }
        } else if windowInfo.isEffectivelyHiddenForUI {
            ActionFeedbackController.withoutFeedback { handleWindowAction(.hide) }
        } else {
            let coordinator = SharedPreviewWindowCoordinator.activeInstance
            let sessionID = coordinator?.windowSwitcherCoordinator.pointerInteractionSessionID
            releaseActivationTask = Task { @MainActor [weak coordinator] in
                let activated = await windowInfo.bringToFrontConfirmed()
                guard !Task.isCancelled,
                      coordinator?.windowSwitcherCoordinator.pointerInteractionSessionID == sessionID,
                      coordinator?.isVisible != false
                else { return }
                releaseActivationTask = nil
                if activated, !keepPreviewOnHoverActivation { onTap?() }
            }
        }
    }

    private func cancelSpringLoading() {
        springLoadTask?.cancel()
        springLoadTask = nil
        SharedPreviewWindowCoordinator.activeInstance?.endExternalDragTarget(externalDragTargetToken)
        externalDragTargetToken = nil
    }
}

/// Shared interaction modifier for window preview views (both standard and compact)
/// Provides: middle click, trackpad gestures, context menu, and tap handling
struct WindowPreviewInteractionModifier: ViewModifier {
    let windowInfo: WindowInfo
    let windowSwitcherActive: Bool
    let dockPosition: DockPosition
    let useCompactMode: Bool
    let pointerHoverActive: Bool
    let handleWindowAction: (WindowAction) -> Void
    let onTap: (() -> Void)?

    // Middle click
    @Default(.middleClickAction) private var middleClickAction

    // Dock Preview Gestures
    @Default(.enableDockPreviewGestures) private var enableDockPreviewGestures
    @Default(.dockSwipeTowardsDockAction) private var dockSwipeTowardsDockAction
    @Default(.dockSwipeAwayFromDockAction) private var dockSwipeAwayFromDockAction

    // Dragging
    @Default(.enableDockPreviewDragging) private var enableDockPreviewDragging
    @Default(.aeroShakeAction) private var aeroShakeAction

    @State private var suppressTap = false
    @State private var activationTask: Task<Void, Never>?

    private var forgivesClickMovement: Bool {
        !windowSwitcherActive && !enableDockPreviewDragging && aeroShakeAction == .none
    }

    func body(content: Content) -> some View {
        content
            .onMiddleClick {
                if middleClickAction != .none {
                    performAction(middleClickAction)
                }
            }
            .onTrackpadSwipe(
                isActive: pointerHoverActive,
                onScrollingChanged: { scrolling in suppressTap = scrolling },
                onSwipeUp: { handleSwipe(.up) },
                onSwipeDown: { handleSwipe(.down) },
                onSwipeLeft: { handleSwipe(.left) },
                onSwipeRight: { handleSwipe(.right) }
            )
            .onTapGesture {
                guard !suppressTap else { return }
                handleWindowTap()
            }
            .gesture(
                DragGesture(minimumDistance: 3)
                    .onEnded { value in
                        guard !suppressTap, hypot(value.translation.width, value.translation.height) < 30 else { return }
                        handleWindowTap()
                    },
                including: forgivesClickMovement ? .all : .subviews
            )
            .previewContextMenu(
                windowInfo: windowInfo,
                handleWindowAction: handleWindowAction,
                dismissPreviews: onTap
            )
            .onChange(of: windowInfo.id) { _ in
                activationTask?.cancel()
                activationTask = nil
            }
            .onChange(of: windowInfo.app.processIdentifier) { _ in
                activationTask?.cancel()
                activationTask = nil
            }
            .onDisappear {
                activationTask?.cancel()
                activationTask = nil
            }
    }

    // MARK: - Swipe Handling

    private enum SwipeDirection {
        case up, down, left, right
    }

    private func handleSwipe(_ direction: SwipeDirection) {
        guard !windowSwitcherActive else { return }
        guard enableDockPreviewGestures else { return }
        // In compact mode, use horizontal gestures (left/right) since vertical is for scrolling
        if useCompactMode {
            switch direction {
            case .left:
                performAction(dockSwipeTowardsDockAction)
            case .right:
                performAction(dockSwipeAwayFromDockAction)
            case .up, .down:
                break
            }
        } else {
            if isSwipeTowardsDock(direction) {
                performAction(dockSwipeTowardsDockAction)
            } else if isSwipeAwayFromDock(direction) {
                performAction(dockSwipeAwayFromDockAction)
            }
        }
    }

    private func isSwipeTowardsDock(_ direction: SwipeDirection) -> Bool {
        switch dockPosition {
        case .bottom: direction == .down
        case .top: direction == .up
        case .left: direction == .left
        case .right: direction == .right
        case .cmdTab, .cli, .unknown: direction == .down
        }
    }

    private func isSwipeAwayFromDock(_ direction: SwipeDirection) -> Bool {
        switch dockPosition {
        case .bottom: direction == .up
        case .top: direction == .down
        case .left: direction == .right
        case .right: direction == .left
        case .cmdTab, .cli, .unknown: direction == .up
        }
    }

    private func performAction(_ action: WindowAction) {
        guard action != .none else { return }
        handleWindowAction(action)
    }

    // MARK: - Tap Handling

    private func handleWindowTap() {
        if Defaults[.enableMultiWindowSelection],
           !windowInfo.isWindowlessApp || (windowSwitcherActive && Defaults[.enableWindowlessAppSelection]),
           NSEvent.modifierFlags.intersection([.command, .option, .control, .shift]) == .command,
           SharedPreviewWindowCoordinator.activeInstance?.permitsCommandClickSelection == true
        {
            performAction(.toggleWindowSelection)
            return
        }
        activationTask?.cancel()
        activationTask = nil
        SharedPreviewWindowCoordinator.activeInstance?.releaseDockReveal()

        if NSEvent.modifierFlags.contains(.shift) {
            let feedback = ActionFeedbackController.begin(.openNewWindow, windows: [windowInfo])
            WindowUtil.activateAndOpenNewWindow(app: windowInfo.app)
            feedback?.finishRemaining(.requested)
            onTap?()
            return
        }

        if windowInfo.isWindowlessApp {
            WindowUtil.activateWindowlessApp(app: windowInfo.app)
            onTap?()
        } else {
            let coordinator = SharedPreviewWindowCoordinator.activeInstance
            let sessionID = coordinator?.windowSwitcherCoordinator.pointerInteractionSessionID
            activationTask = Task { @MainActor [weak coordinator] in
                if windowInfo.isMinimized || windowInfo.isHidden || windowInfo.app.isHidden {
                    let revealed = await WindowUtil.revealWindowConfirmed(windowInfo)
                    guard revealed, !Task.isCancelled,
                          coordinator?.windowSwitcherCoordinator.pointerInteractionSessionID == sessionID,
                          coordinator?.isVisible != false
                    else { return }
                }
                let activated = await windowInfo.bringToFrontConfirmed()
                guard !Task.isCancelled,
                      coordinator?.windowSwitcherCoordinator.pointerInteractionSessionID == sessionID,
                      coordinator?.isVisible != false
                else { return }
                activationTask = nil
                if activated {
                    if windowSwitcherActive { windowInfo.warpMouseToCenterIfNeeded() }
                    else { warpMouseIfNeeded() }
                }
                onTap?()
            }
        }
    }

    private func warpMouseIfNeeded() {
        guard !windowSwitcherActive, dockPosition != .cmdTab else { return }
        windowInfo.warpMouseToCenterIfNeeded(mode: Defaults[.dockPreviewMouseFollowsFocusMode])
    }
}

extension View {
    func externalDragSpringLoading(
        windowInfo: WindowInfo,
        index: Int,
        uniformCardRadius: Bool,
        appearance: PreviewAppearanceSettings,
        windowSwitcherActive: Bool,
        handleWindowAction: @escaping (WindowAction) -> Void,
        onTap: (() -> Void)?,
        onDragHoverIndexChange: ((Int?) -> Void)?,
        dragSelection: SwitcherSelectionState? = nil,
        expansionEdges: Edge.Set = .all
    ) -> some View {
        modifier(ExternalDragSpringLoadingModifier(
            windowInfo: windowInfo,
            index: index,
            uniformCardRadius: uniformCardRadius,
            paddingMultiplier: appearance.globalPaddingMultiplier,
            expansionEdges: expansionEdges,
            windowSwitcherActive: windowSwitcherActive,
            keepPreviewOnHoverActivation: appearance.keepPreviewOnHoverActivation,
            handleWindowAction: handleWindowAction,
            onTap: onTap,
            onDragHoverIndexChange: onDragHoverIndexChange,
            dragSelection: dragSelection
        ))
    }

    /// Applies shared window preview interactions (middle click, gestures, context menu, tap)
    func windowPreviewInteractions(
        windowInfo: WindowInfo,
        windowSwitcherActive: Bool,
        dockPosition: DockPosition,
        useCompactMode: Bool = false,
        pointerHoverActive: Bool,
        handleWindowAction: @escaping (WindowAction) -> Void,
        onTap: (() -> Void)?
    ) -> some View {
        modifier(WindowPreviewInteractionModifier(
            windowInfo: windowInfo,
            windowSwitcherActive: windowSwitcherActive,
            dockPosition: dockPosition,
            useCompactMode: useCompactMode,
            pointerHoverActive: pointerHoverActive,
            handleWindowAction: handleWindowAction,
            onTap: onTap
        ))
    }
}

@MainActor
final class WindowActionMenuBuilder: NSObject {
    static let shared = WindowActionMenuBuilder()

    final class ActionRequest: NSObject {
        let action: WindowAction
        let handler: (WindowAction) -> Void

        init(action: WindowAction, handler: @escaping (WindowAction) -> Void) {
            self.action = action
            self.handler = handler
        }
    }

    func makeMenu(
        for window: WindowInfo,
        shortcutKeybind: UserKeyBind? = nil,
        showShortcutHints: Bool,
        handleWindowAction: @escaping (WindowAction) -> Void,
        dismissPreviews: (() -> Void)? = nil,
        overflow: PreviewControlOverflow? = nil
    ) -> (menu: NSMenu, shortcuts: [UInt16: WindowAction]) {
        let keybind = shortcutKeybind ?? Defaults[.UserKeybind]
        var shortcutByAction: [WindowAction: CmdShortcut] = [:]
        if showShortcutHints {
            let shortcuts = WindowSwitcherShortcutResolver.resolvedPreviewShortcuts(
                Defaults[.cmdShortcuts],
                previewKeybind: keybind,
                mainKeybind: SharedPreviewWindowCoordinator.activeInstance?.effectivePreviewShortcutKeybind(forSpaces: true)
                    ?? Defaults[.UserKeybind]
            )
            for shortcut in shortcuts where shortcutByAction[shortcut.action] == nil {
                shortcutByAction[shortcut.action] = shortcut
            }
        }
        var displayedShortcuts: [UInt16: WindowAction] = [:]
        let menu = buildMenu(
            for: window,
            shortcutKeybind: keybind,
            showShortcutHints: showShortcutHints,
            shortcutByAction: shortcutByAction,
            displayedShortcuts: &displayedShortcuts,
            handleWindowAction: handleWindowAction,
            dismissPreviews: dismissPreviews,
            overflow: overflow
        )
        return (menu, displayedShortcuts)
    }

    private func buildMenu(
        for window: WindowInfo,
        shortcutKeybind: UserKeyBind,
        showShortcutHints: Bool,
        shortcutByAction: [WindowAction: CmdShortcut],
        displayedShortcuts: inout [UInt16: WindowAction],
        handleWindowAction: @escaping (WindowAction) -> Void,
        dismissPreviews: (() -> Void)?,
        overflow: PreviewControlOverflow?
    ) -> NSMenu {
        let menu = NSMenu()
        let coordinator = SharedPreviewWindowCoordinator.activeInstance?.windowSwitcherCoordinator
        let batchTargets = showShortcutHints ? coordinator?.checkedActionTargets(for: window, includingWindowlessApps: true) : nil
        let includeSelectionActions = showShortcutHints && (!window.isWindowlessApp || coordinator?.canSelectWindow(window) == true)

        if let overflow {
            if overflow.includesSelection, includeSelectionActions, WindowAction.toggleWindowSelection.isAvailable(for: window) {
                add([.toggleWindowSelection], for: window, batchTargets: batchTargets, to: menu,
                    shortcutKeybind: shortcutKeybind, shortcutByAction: shortcutByAction,
                    displayedShortcuts: &displayedShortcuts, handler: handleWindowAction)
            }
            let actions = TrafficLightButtons.actionOrder.filter {
                overflow.actions.contains($0) && $0.isAvailable(for: window, batchTargets: batchTargets)
            }
            .flatMap { $0 == .quit ? [.quit, .forceQuit] : [$0] }
            if !actions.isEmpty {
                addSeparatorIfNeeded(to: menu)
                add(actions, for: window, batchTargets: batchTargets, to: menu,
                    shortcutKeybind: shortcutKeybind, shortcutByAction: shortcutByAction,
                    displayedShortcuts: &displayedShortcuts, handler: handleWindowAction)
            }
            if overflow.includesIndicator {
                addSeparatorIfNeeded(to: menu)
                addSpaceControls(for: window, spaceNumber: overflow.spaceNumber,
                                 allowsSpaceMoving: overflow.allowsSpaceMoving, to: menu,
                                 dismissPreviews: dismissPreviews, showShortcutHints: showShortcutHints, batchTargets: batchTargets)
            }
            return menu
        }

        let groups = WindowAction.availableGroups(for: window, batchTargets: batchTargets, includeSelectionActions: includeSelectionActions)

        if let actions = groups.first(where: { $0.id == .window })?.actions {
            add(
                actions,
                for: window,
                batchTargets: batchTargets,
                to: menu,
                shortcutKeybind: shortcutKeybind,
                shortcutByAction: shortcutByAction,
                displayedShortcuts: &displayedShortcuts,
                handler: handleWindowAction
            )
        }

        if !window.isWindowlessApp {
            addSeparatorIfNeeded(to: menu)
            addSpaceControls(for: window, spaceNumber: window.spaceNumber, allowsSpaceMoving: true,
                             to: menu, dismissPreviews: dismissPreviews, showShortcutHints: showShortcutHints, batchTargets: batchTargets)
            if let actions = groups.first(where: { $0.id == .arrange })?.actions {
                let arrangeItem = NSMenuItem(
                    title: WindowAction.Group.arrange.localizedName,
                    action: nil,
                    keyEquivalent: ""
                )
                arrangeItem.image = NSImage(
                    systemSymbolName: "rectangle.split.2x2",
                    accessibilityDescription: nil
                )
                forceImageVisibility(for: arrangeItem)
                let arrangeMenu = NSMenu(title: WindowAction.Group.arrange.localizedName)
                add(
                    actions,
                    for: window,
                    batchTargets: batchTargets,
                    to: arrangeMenu,
                    shortcutKeybind: shortcutKeybind,
                    shortcutByAction: shortcutByAction,
                    displayedShortcuts: &displayedShortcuts,
                    handler: handleWindowAction
                )
                arrangeItem.submenu = arrangeMenu
                menu.addItem(arrangeItem)
            }
        }

        if let actions = groups.first(where: { $0.id == .app })?.actions {
            addSeparatorIfNeeded(to: menu)
            add(
                actions,
                for: window,
                batchTargets: batchTargets,
                to: menu,
                shortcutKeybind: shortcutKeybind,
                shortcutByAction: shortcutByAction,
                displayedShortcuts: &displayedShortcuts,
                handler: handleWindowAction
            )
        }

        return menu
    }

    private func addSpaceControls(for window: WindowInfo, spaceNumber: Int?, allowsSpaceMoving: Bool,
                                  to menu: NSMenu, dismissPreviews: (() -> Void)?, showShortcutHints: Bool, batchTargets: [WindowInfo]?)
    {
        if let spaceNumber {
            let item = NSMenuItem(title: String(localized: "Space \(spaceNumber)"), action: nil, keyEquivalent: "")
            item.isEnabled = false
            menu.addItem(item)
        }
        for label in WindowStateSymbolResolver.labels(for: window) {
            let item = NSMenuItem(title: label, action: nil, keyEquivalent: "")
            item.isEnabled = false
            menu.addItem(item)
        }
        guard allowsSpaceMoving, !window.isWindowlessApp else { return }
        let selected = WindowAction.bringToCurrentSpace.selectedPreviewTargets(for: window, from: batchTargets)
        let targets = WindowAction.bringToCurrentSpace.previewTargets(from: selected ?? [window])
        let spaceMenu = SpaceMoveMenuController.shared.makeMenu(
            for: window, dismissPreviews: dismissPreviews, showShortcutHints: showShortcutHints
        )
        if targets.isEmpty {
            if actionRequest(for: .toggleFullScreen, in: menu) == nil {
                for item in spaceMenu.items {
                    spaceMenu.removeItem(item)
                    menu.addItem(item)
                }
            }
            return
        }
        let moveItem = NSMenuItem(
            title: WindowAction.spaceMoveMenuTitle(for: window, batchTargets: batchTargets),
            action: nil,
            keyEquivalent: ""
        )
        moveItem.image = NSImage(
            systemSymbolName: "rectangle.on.rectangle",
            accessibilityDescription: nil
        )
        forceImageVisibility(for: moveItem)
        moveItem.submenu = spaceMenu
        menu.addItem(moveItem)
    }

    private func add(
        _ actions: [WindowAction],
        for window: WindowInfo,
        batchTargets: [WindowInfo]?,
        to menu: NSMenu,
        shortcutKeybind: UserKeyBind,
        shortcutByAction: [WindowAction: CmdShortcut],
        displayedShortcuts: inout [UInt16: WindowAction],
        handler: @escaping (WindowAction) -> Void
    ) {
        add(actions, to: menu, shortcutKeybind: shortcutKeybind, shortcutByAction: shortcutByAction,
            displayedShortcuts: &displayedShortcuts, handler: handler,
            title: { $0.menuTitle(for: window, batchTargets: batchTargets) },
            icon: { $0.menuIcon(for: window, batchTargets: batchTargets) })
    }

    func addSpaceActions(for space: ManagedSpacePresentation.Entry, residents: [WindowInfo], to menu: NSMenu,
                         shortcutKeybind: UserKeyBind, handler: @escaping (WindowAction) -> Void) -> [UInt16: WindowAction]
    {
        menu.title = space.title(mode: Defaults[.spacesBarLabels])
        let targets = Dictionary(uniqueKeysWithValues: WindowAction.spaceMenuActions.map { ($0, $0.spaceTargets(from: residents)) })
        let actions = WindowAction.spaceMenuActions.filter { action in
            let candidates = targets[action] ?? []
            return !candidates.isEmpty && candidates.contains { action.isAvailable(for: $0) }
        }
        let shortcuts = WindowSwitcherShortcutResolver.resolvedPreviewShortcuts(
            Defaults[.cmdShortcuts], previewKeybind: shortcutKeybind,
            mainKeybind: SharedPreviewWindowCoordinator.activeInstance?.effectivePreviewShortcutKeybind(forSpaces: true) ?? Defaults[.UserKeybind]
        )
        var shortcutByAction: [WindowAction: CmdShortcut] = [:]
        for shortcut in shortcuts where shortcutByAction[shortcut.action] == nil {
            shortcutByAction[shortcut.action] = shortcut
        }
        var displayedShortcuts: [UInt16: WindowAction] = [:]
        for group in WindowAction.Group.allCases {
            let groupedActions = group.actions.filter { actions.contains($0) }
            guard !groupedActions.isEmpty else { continue }
            if group != .arrange { addSeparatorIfNeeded(to: menu) }
            add(groupedActions, to: menu, shortcutKeybind: shortcutKeybind, shortcutByAction: shortcutByAction,
                displayedShortcuts: &displayedShortcuts, handler: handler,
                title: { $0.spaceMenuTitle(for: targets[$0] ?? []) },
                icon: { action in
                    guard let first = targets[action]?.first else { return action.iconName }
                    return action.menuIcon(for: first, batchTargets: targets[action])
                }, help: { action in
                    let sharedWindows = (targets[action] ?? []).contains { WindowSpaces.sourceSpaceIDs(for: $0).count > 1 }
                    return [action.spaceMenuHelp, sharedWindows ? String(localized: "Windows available on multiple Spaces may also be affected elsewhere.") : nil]
                        .compactMap { $0 }.joined(separator: " ")
                })
        }
        var routing: [UInt16: WindowAction] = [:]
        for shortcut in shortcuts where routing[shortcut.keyCode] == nil {
            routing[shortcut.keyCode] = shortcut.action
        }
        return routing
    }

    private func add(_ actions: [WindowAction], to menu: NSMenu, shortcutKeybind: UserKeyBind,
                     shortcutByAction: [WindowAction: CmdShortcut], displayedShortcuts: inout [UInt16: WindowAction],
                     handler: @escaping (WindowAction) -> Void, title: (WindowAction) -> String,
                     icon: (WindowAction) -> String, help: (WindowAction) -> String? = { _ in nil })
    {
        for action in actions {
            let item = NSMenuItem(
                title: title(action),
                action: #selector(performAction(_:)),
                keyEquivalent: ""
            )
            item.target = self
            item.representedObject = ActionRequest(action: action, handler: handler)
            item.image = NSImage(
                systemSymbolName: icon(action),
                accessibilityDescription: nil
            )
            forceImageVisibility(for: item)
            item.toolTip = help(action)
            if let shortcut = shortcutByAction[action],
               let keyEquivalent = KeyboardLabel.menuKeyEquivalent(for: shortcut.keyCode)
            {
                item.keyEquivalent = keyEquivalent
                item.keyEquivalentModifierMask = WindowSwitcherShortcutResolver.appKitModifierMask(for: shortcutKeybind)
                displayedShortcuts[shortcut.keyCode] = action
            }
            if action.isQuitAction {
                item.attributedTitle = NSAttributedString(
                    string: item.title,
                    attributes: [.foregroundColor: NSColor.systemRed]
                )
                item.image = item.image?.tint(color: .systemRed)
                item.image?.isTemplate = false
            }
            menu.addItem(item)
        }
    }

    func actionRequest(for action: WindowAction, in menu: NSMenu?) -> ActionRequest? {
        guard let menu else { return nil }
        for item in menu.items {
            if let request = item.representedObject as? ActionRequest,
               request.action == action
            {
                return request
            }
            if let request = actionRequest(for: action, in: item.submenu) {
                return request
            }
        }
        return nil
    }

    func forceImageVisibility(for item: NSMenuItem) {
        if #available(macOS 27.0, *) {
            item.preferredImageVisibility = .visible
        }
    }

    private func addSeparatorIfNeeded(to menu: NSMenu) {
        guard let lastItem = menu.items.last, !lastItem.isSeparatorItem else { return }
        menu.addItem(.separator())
    }

    @objc private func performAction(_ sender: NSMenuItem) {
        guard let request = sender.representedObject as? ActionRequest else { return }
        request.handler(request.action)
    }
}

@MainActor
final class PreviewContextMenuController: NSObject {
    static let shared = PreviewContextMenuController()

    private var activeMenu: NSMenu?
    private var activeRoutingToken: UUID?

    func present(
        for window: WindowInfo,
        event: NSEvent,
        sourceView: NSView,
        handleWindowAction: @escaping (WindowAction) -> Void,
        dismissPreviews: (() -> Void)?
    ) {
        let shortcutKeybind = effectiveShortcutKeybind()
        let builtMenu = WindowActionMenuBuilder.shared.makeMenu(
            for: window,
            shortcutKeybind: shortcutKeybind,
            showShortcutHints: true,
            handleWindowAction: handleWindowAction,
            dismissPreviews: dismissPreviews
        )
        present(builtMenu, keybind: shortcutKeybind, event: event, sourceView: sourceView)
    }

    func presentOverflow(for window: WindowInfo, overflow: PreviewControlOverflow,
                         handleWindowAction: @escaping (WindowAction) -> Void, dismissPreviews: (() -> Void)?)
    {
        let event = NSApp.currentEvent
        let keybind = effectiveShortcutKeybind()
        let menu = WindowActionMenuBuilder.shared.makeMenu(for: window, shortcutKeybind: keybind,
                                                           showShortcutHints: true, handleWindowAction: handleWindowAction,
                                                           dismissPreviews: dismissPreviews, overflow: overflow)
        present(menu, keybind: keybind, event: event, sourceView: event?.window?.contentView)
    }

    func present(_ builtMenu: (menu: NSMenu, shortcuts: [UInt16: WindowAction]), keybind: UserKeyBind,
                 event: NSEvent?, sourceView: NSView?, spaceID: CGSSpaceID? = nil)
    {
        let menu = builtMenu.menu
        guard !menu.items.isEmpty else { return }

        dismiss()
        activeMenu = menu
        let routingToken = SharedPreviewWindowCoordinator.activeInstance?.beginContextMenuShortcutRouting(
            keybind: keybind,
            actionsByKeyCode: builtMenu.shortcuts, spaceID: spaceID
        )
        activeRoutingToken = routingToken
        if let event, let sourceView {
            NSMenu.popUpContextMenu(menu, with: event, for: sourceView)
        } else {
            menu.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
        }
        if activeMenu === menu {
            activeMenu = nil
        }
        if activeRoutingToken == routingToken {
            activeRoutingToken = nil
        }
        if let routingToken {
            SharedPreviewWindowCoordinator.activeInstance?.endContextMenuShortcutRouting(token: routingToken)
        }
    }

    func dismiss() {
        activeMenu?.cancelTracking()
        activeMenu = nil
        if let activeRoutingToken {
            SharedPreviewWindowCoordinator.activeInstance?.endContextMenuShortcutRouting(token: activeRoutingToken)
            self.activeRoutingToken = nil
        }
    }

    func performShortcut(_ action: WindowAction, token: UUID) {
        if activeRoutingToken == token,
           let coordinator = SharedPreviewWindowCoordinator.activeInstance,
           let routing = coordinator.contextMenuShortcutRoutingSnapshot(), routing.token == token,
           let spaceID = routing.spaceID
        {
            dismiss()
            ActionFeedbackController.performKeyboardMenuAction { _ = coordinator.performSpaceWindowAction(action, spaceID: spaceID, keyboard: true) }
            return
        }
        guard activeRoutingToken == token,
              let request = WindowActionMenuBuilder.shared.actionRequest(for: action, in: activeMenu)
        else { return }

        dismiss()
        ActionFeedbackController.performKeyboardMenuAction { request.handler(request.action) }
    }

    private func effectiveShortcutKeybind() -> UserKeyBind {
        SharedPreviewWindowCoordinator.activeInstance?.effectivePreviewShortcutKeybind()
            ?? WindowSwitcherShortcutResolver.dependentShortcutKeybind(Defaults[.UserKeybind])
    }
}

struct NativeContextMenuCapture: NSViewRepresentable {
    let present: (NSEvent, NSView) -> Void

    func makeNSView(context: Context) -> ContextMenuView { ContextMenuView() }

    func updateNSView(_ nsView: ContextMenuView, context: Context) {
        nsView.present = present
    }

    final class ContextMenuView: NSView {
        var present: ((NSEvent, NSView) -> Void)?

        override func hitTest(_ point: NSPoint) -> NSView? {
            guard bounds.contains(point), NSApp.currentEvent?.type == .rightMouseDown else { return nil }
            return self
        }

        override func rightMouseDown(with event: NSEvent) {
            present?(event, self)
        }
    }
}

extension View {
    func previewContextMenu(
        windowInfo: WindowInfo,
        handleWindowAction: @escaping (WindowAction) -> Void,
        dismissPreviews: (() -> Void)? = nil
    ) -> some View {
        overlay {
            NativeContextMenuCapture { event, sourceView in
                PreviewContextMenuController.shared.present(
                    for: windowInfo, event: event, sourceView: sourceView,
                    handleWindowAction: handleWindowAction, dismissPreviews: dismissPreviews
                )
            }
        }
    }
}

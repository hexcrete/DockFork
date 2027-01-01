import AppKit
import Defaults
import ScreenCaptureKit
import SwiftUI

enum FlowItem: Hashable, Identifiable {
    case embedded
    case window(Int)

    var id: String {
        switch self {
        case .embedded:
            "embedded"
        case let .window(index):
            "window-\(index)"
        }
    }
}

class MockPreviewWindow: WindowPropertiesProviding {
    var windowID: CGWindowID
    var frame: CGRect
    var title: String?
    var owningApplicationBundleIdentifier: String?
    var owningApplicationProcessID: pid_t?
    var isOnScreen: Bool
    var windowLayer: Int

    init(windowID: CGWindowID, frame: CGRect, title: String?, owningApplicationBundleIdentifier: String?, owningApplicationProcessID: pid_t?, isOnScreen: Bool, windowLayer: Int) {
        self.windowID = windowID
        self.frame = frame
        self.title = title
        self.owningApplicationBundleIdentifier = owningApplicationBundleIdentifier
        self.owningApplicationProcessID = owningApplicationProcessID
        self.isOnScreen = isOnScreen
        self.windowLayer = windowLayer
    }
}

/// Observes selection in isolation so index changes re-evaluate only the wrapped card, not the container body.
private struct SelectionReader<Content: View>: View {
    @ObservedObject var selection: SwitcherSelectionState
    @ViewBuilder let content: (Int) -> Content

    var body: some View {
        content(selection.currIndex)
    }
}

struct WindowPreviewHoverContainer: View {
    private struct DeferredActionWatcher {
        let token: UUID
        let task: Task<Void, Never>
    }

    private struct DeferredRefreshTask {
        let token: UUID
        let task: Task<Void, Never>
    }

    let appName: String
    let onWindowTap: (() -> Void)?
    let dockPosition: DockPosition
    let mouseLocation: CGPoint?
    let bestGuessMonitor: NSScreen
    let dockItemElement: AXUIElement?
    let dockItemFrameOverride: CGRect?
    var mockPreviewActive: Bool
    let updateAvailable: Bool
    let embeddedContentType: EmbeddedContentType
    let hasScreenRecordingPermission: Bool
    let appearanceOverride: PreviewAppearanceSettings?

    @ObservedObject var previewStateCoordinator: PreviewStateCoordinator

    @Default(.uniformCardRadius) var uniformCardRadius

    // MARK: - Dock Preview Header Settings

    @Default(.showAppName) var showAppTitleData
    @Default(.showAppIconOnly) var showAppIconOnly
    @Default(.appNameStyle) var appNameStyle

    // MARK: - Cmd+Tab Header Settings

    @Default(.cmdTabShowAppName) var cmdTabShowAppName
    @Default(.cmdTabAppNameStyle) var cmdTabAppNameStyle
    @Default(.cmdTabShowAppIconOnly) var cmdTabShowAppIconOnly

    @Default(.windowTitlePosition) var windowTitlePosition
    @Default(.aeroShakeAction) var aeroShakeAction
    @Default(.enableDockPreviewDragging) var enableDockPreviewDragging
    @Default(.previewMaxColumns) var previewMaxColumns
    @Default(.previewMaxRows) var previewMaxRows
    @Default(.switcherMaxRows) var switcherMaxRows
    @Default(.gradientColorPalette) var gradientColorPalette
    @AnimationsEnabled var showAnimations
    @Default(.enableMouseHoverInSwitcher) var enableMouseHoverInSwitcher
    @Default(.enableWindowSwitcherEdgeAutoScroll) var enableWindowSwitcherEdgeAutoScroll
    @Default(.mouseHoverAutoScrollSpeed) var mouseHoverAutoScrollSpeed
    @Default(.enableDockPreviewEdgeAutoScroll) var enableDockPreviewEdgeAutoScroll
    @Default(.dockPreviewEdgeAutoScrollSpeed) var dockPreviewEdgeAutoScrollSpeed
    @Default(.enableCmdTabEdgeAutoScroll) var enableCmdTabEdgeAutoScroll
    @Default(.cmdTabEdgeAutoScrollSpeed) var cmdTabEdgeAutoScrollSpeed
    @Default(.windowSwitcherLivePreviewScope) var windowSwitcherLivePreviewScope

    // Live preview settings for compact fallback computation
    @Default(.enableLivePreview) var enableLivePreview
    @Default(.enableLivePreviewForDock) var enableLivePreviewForDock
    @Default(.enableLivePreviewForWindowSwitcher) var enableLivePreviewForWindowSwitcher

    // Compact mode thresholds (0 = disabled, 1+ = enable when window count >= threshold)
    @Default(.windowSwitcherCompactThreshold) var windowSwitcherCompactThreshold
    @Default(.dockPreviewCompactThreshold) var dockPreviewCompactThreshold
    @Default(.cmdTabCompactThreshold) var cmdTabCompactThreshold

    // Force list view settings
    @Default(.showMassActionButtons) var showMassActionButtons
    @Default(.disableImagePreview) var disableImagePreview
    @Default(.previewWidth) var previewWidth
    private var compactModeWidth: CGFloat { resolvedAppearance.compactModeWidth }
    @Default(.enableHoverActionsInCompactMode) var enableHoverActionsInCompactMode

    private struct PreviewDragSession {
        let token = UUID()
        let identity: PreviewWindowIdentity
        let window: WindowInfo
        let targets: [PreviewDragTarget]
        let draggedIdentities: Set<PreviewWindowIdentity>
        var consumedByShake = false
    }

    private enum PreviewDropIntent {
        case desktop
        case space(ManagedSpaceDestination)
        case tile(WindowInfo)
        case invalid

        var symbol: String {
            switch self {
            case .desktop: "arrow.up.and.down.and.arrow.left.and.right"
            case .space: WindowAction.bringToCurrentSpace.iconName
            case .tile: WindowAction.autoTileSelectedWindows.iconName
            case .invalid: "nosign"
            }
        }
    }

    private func previewDropIntent(_ session: PreviewDragSession, at location: CGPoint) -> PreviewDropIntent {
        let movable = session.targets.filter {
            !$0.window.isWindowlessApp && !$0.window.app.isTerminated && $0.window.isFullscreen != true &&
                WindowAction.bringToCurrentSpace.isSupported(for: $0.window)
        }
        guard !movable.isEmpty else { return .invalid }
        if let panel = SharedPreviewWindowCoordinator.activeInstance, panel.containsSpacesBar(location) {
            guard let destination = panel.spaceDropDestination(at: location),
                  movable.contains(where: { $0.window.spaceID.map { CGSSpaceID(exactly: $0) != destination.space.id } ?? true })
            else { return .invalid }
            return .space(destination)
        }
        if Defaults[.enableWindowDragTiling], let target = previewStateCoordinator.dragTargetGrid?.windowForDrop(at: location) {
            guard !target.isWindowlessApp, !target.app.isTerminated, target.isFullscreen != true,
                  !session.draggedIdentities.contains(PreviewWindowIdentity(target)) else { return .invalid }
            return .tile(target)
        }
        return .desktop
    }

    @State private var dragSession: PreviewDragSession?
    @State private var isDragging = false

    @State private var hasAppeared: Bool = false
    @State private var appIcon: NSImage? = nil
    @State private var hoveringAppIcon: Bool = false

    @State private var dragPoints: [CGPoint] = []
    @State private var lastShakeCheck: Date = .init()
    @State private var edgeScrollRequest: CardGridScrollView.EdgeScrollRequest?
    @State private var edgeScrollHoverSize: CGSize = .zero
    @State private var scrolledFromStart = false
    @State private var scrolledToEnd = true
    @State private var dynamicFadeEnabled = false
    @State private var cachedAppearance: PreviewAppearanceSettings? = nil
    @State private var backgroundAppearance: BackgroundAppearance = .resolve()
    @State private var dockHighlightActionTimer: Timer?
    @State private var dockHighlightActionID: UUID?
    @State private var fullPreviewHoverID: UUID?
    @State private var deferredActionWatchersByKey: [String: DeferredActionWatcher] = [:]
    @State private var deferredRefreshTasksByKey: [String: DeferredRefreshTask] = [:]

    init(appName: String,
         onWindowTap: (() -> Void)?,
         dockPosition: DockPosition,
         mouseLocation: CGPoint?,
         bestGuessMonitor: NSScreen,
         dockItemElement: AXUIElement?,
         dockItemFrameOverride: CGRect? = nil,
         windowSwitcherCoordinator: PreviewStateCoordinator,
         mockPreviewActive: Bool,
         updateAvailable: Bool,
         embeddedContentType: EmbeddedContentType = .none,
         hasScreenRecordingPermission: Bool,
         appearanceOverride: PreviewAppearanceSettings? = nil)
    {
        self.appName = appName
        self.onWindowTap = onWindowTap
        self.dockPosition = dockPosition
        self.mouseLocation = mouseLocation
        self.bestGuessMonitor = bestGuessMonitor
        self.dockItemElement = dockItemElement
        self.dockItemFrameOverride = dockItemFrameOverride
        previewStateCoordinator = windowSwitcherCoordinator
        self.mockPreviewActive = mockPreviewActive
        self.updateAvailable = updateAvailable
        self.embeddedContentType = embeddedContentType
        self.hasScreenRecordingPermission = hasScreenRecordingPermission
        self.appearanceOverride = appearanceOverride
    }

    private var embeddedContentWidth: CGFloat {
        let calculatedDimensionsMap = previewStateCoordinator.dimensionState.windowDimensionsMap

        guard !calculatedDimensionsMap.isEmpty else {
            let fallback = MediaControlsLayout.embeddedArtworkSize + MediaControlsLayout.artworkTextSpacing + 165
            return usesCompactRows ? compactModeWidth + compactEmbeddedContentOverflow : fallback
        }

        var minWidth = 0.0

        for dimension in calculatedDimensionsMap {
            let width = dimension.value.size.width
            if minWidth == 0 || width < minWidth {
                minWidth = width
            }
        }

        if usesCompactRows {
            return compactModeWidth + compactEmbeddedContentOverflow
        }

        return minWidth
    }

    private var compactEmbeddedContentOverflow: CGFloat {
        2 * CardRadius.innerPadding
    }

    private var usesCompactRows: Bool {
        Self.usesCompactRows(
            isMockPreviewActive: mockPreviewActive,
            forceCompact: disableImagePreview || !hasScreenRecordingPermission,
            windowCount: previewStateCoordinator.compactThresholdCount,
            threshold: compactModeThreshold
        )
    }

    private var compactModeThreshold: Int {
        if previewStateCoordinator.windowSwitcherActive {
            windowSwitcherCompactThreshold
        } else if dockPosition == .cmdTab {
            cmdTabCompactThreshold
        } else {
            dockPreviewCompactThreshold
        }
    }

    // MARK: - Context-based header settings

    private var effectiveShowAppName: Bool {
        if dockPosition == .cmdTab {
            cmdTabShowAppName
        } else {
            showAppTitleData
        }
    }

    private var effectiveAppNameStyle: AppNameStyle {
        if dockPosition == .cmdTab {
            cmdTabAppNameStyle
        } else {
            appNameStyle
        }
    }

    private var effectiveShowAppIconOnly: Bool {
        if dockPosition == .cmdTab {
            cmdTabShowAppIconOnly
        } else {
            showAppIconOnly
        }
    }

    private var effectiveShouldShowHeader: Bool {
        if previewStateCoordinator.windowSwitcherActive {
            return false
        }
        return effectiveShowAppName && (previewStateCoordinator.hasRealWindows ||
            (!usesCompactRows && resolvedAppearance.showFullSizeWindowlessPreviews))
    }

    var appHeaderStyleForPlacement: AppNameStyle? {
        effectiveShouldShowHeader ? effectiveAppNameStyle : nil
    }

    private var resolvedAppearance: PreviewAppearanceSettings {
        appearanceOverride ?? cachedAppearance ?? PreviewAppearanceSettings.resolve(
            windowSwitcherActive: previewStateCoordinator.windowSwitcherActive,
            dockPosition: dockPosition
        )
    }

    private var usesHighlightAction: Bool {
        !mockPreviewActive && hoverActionEnabled
    }

    private var hoverActionEnabled: Bool {
        let action = resolvedAppearance.previewHoverAction
        let isCompact = usesCompactRows
        let permissionAllowsIt = !isCompact || hasScreenRecordingPermission
        return action != .none &&
            (!isCompact || enableHoverActionsInCompactMode) &&
            permissionAllowsIt
    }

    private func cancelDockHighlightAction() {
        dockHighlightActionTimer?.invalidate()
        dockHighlightActionTimer = nil
        dockHighlightActionID = nil
        if let fullPreviewHoverID {
            SharedPreviewWindowCoordinator.activeInstance?.cancelFullPreviewHover(fullPreviewHoverID)
            self.fullPreviewHoverID = nil
        } else {
            SharedPreviewWindowCoordinator.activeInstance?.hideFullPreviewWindow()
        }
    }

    @MainActor
    private func deferredWatcherKey(pid: pid_t, action: WindowAction, purpose: String = "dismiss") -> String {
        "\(pid)-\(action.rawValue)-\(purpose)"
    }

    @MainActor
    private func deferredRefreshKey(pid: pid_t, purpose: String) -> String {
        "\(pid)-\(purpose)"
    }

    @MainActor
    private var shouldRunDeferredWatchers: Bool {
        !Task.isCancelled && hasAppeared
    }

    @MainActor
    private func cancelAllDeferredActionWatchers() {
        for watcher in deferredActionWatchersByKey.values {
            watcher.task.cancel()
        }
        deferredActionWatchersByKey.removeAll()
    }

    @MainActor
    private func startDeferredRefreshTask(
        pid: pid_t,
        purpose: String,
        operation: @escaping () async -> Void
    ) {
        let key = deferredRefreshKey(pid: pid, purpose: purpose)
        deferredRefreshTasksByKey[key]?.task.cancel()

        let token = UUID()
        let task = Task {
            await operation()
            await MainActor.run {
                if deferredRefreshTasksByKey[key]?.token == token {
                    deferredRefreshTasksByKey.removeValue(forKey: key)
                }
            }
        }
        deferredRefreshTasksByKey[key] = DeferredRefreshTask(token: token, task: task)
    }

    @MainActor
    private func startDeferredActionWatcher(
        pid: pid_t,
        action: WindowAction,
        purpose: String = "dismiss",
        operation: @escaping @MainActor () async -> Void
    ) {
        let key = deferredWatcherKey(pid: pid, action: action, purpose: purpose)
        deferredActionWatchersByKey[key]?.task.cancel()

        let token = UUID()
        let task = Task { @MainActor in
            await operation()
            if deferredActionWatchersByKey[key]?.token == token {
                deferredActionWatchersByKey.removeValue(forKey: key)
            }
        }
        deferredActionWatchersByKey[key] = DeferredActionWatcher(token: token, task: task)
    }

    private func performHighlightActionIfNeeded() {
        guard usesHighlightAction, dragSession == nil, !previewStateCoordinator.hasSelectionRange, !previewStateCoordinator.isPointerSelecting else {
            cancelDockHighlightAction()
            return
        }

        let appearance = resolvedAppearance
        let selectedIndex = previewStateCoordinator.currIndex
        let selectionInputSource = previewStateCoordinator.selectionInputSource
        guard selectedIndex >= 0, selectedIndex < previewStateCoordinator.windows.count else {
            cancelDockHighlightAction()
            return
        }
        guard selectionInputSource != .programmatic else {
            cancelDockHighlightAction()
            return
        }

        cancelDockHighlightAction()
        let selectedWindow = previewStateCoordinator.windows[selectedIndex]
        guard !selectedWindow.isWindowlessApp else {
            cancelDockHighlightAction()
            return
        }
        let selectedWindowID = selectedWindow.id
        let actionID = UUID()
        dockHighlightActionID = actionID

        let performAction: () -> Void = {
            guard dockHighlightActionID == actionID, !previewStateCoordinator.hasSelectionRange, !previewStateCoordinator.isPointerSelecting else { return }
            guard let resolvedIndex = previewStateCoordinator.windows.firstIndex(where: { $0.id == selectedWindowID }) else {
                cancelDockHighlightAction()
                return
            }
            let resolvedWindow = previewStateCoordinator.windows[resolvedIndex]

            switch appearance.previewHoverAction {
            case .none:
                cancelDockHighlightAction()
            case .tap:
                if resolvedWindow.isMinimized {
                    ActionFeedbackController.withoutFeedback { handleWindowAction(.minimize, at: resolvedIndex) }
                } else if resolvedWindow.isEffectivelyHiddenForUI {
                    ActionFeedbackController.withoutFeedback { handleWindowAction(.hide, at: resolvedIndex) }
                } else {
                    resolvedWindow.bringToFront()
                    onWindowTap?()
                }
            case .previewFullSize:
                guard let coordinator = SharedPreviewWindowCoordinator.activeInstance,
                      let hoverID = coordinator.beginFullPreviewHover()
                else { return }
                fullPreviewHoverID = hoverID
                coordinator.showWindow(
                    appName: resolvedWindow.app.localizedName ?? "Unknown",
                    windows: [resolvedWindow],
                    mouseScreen: bestGuessMonitor,
                    dockItemElement: nil,
                    overrideDelay: true,
                    centeredHoverWindowState: .fullWindowPreview,
                    fullPreviewHoverID: hoverID
                )
            }
        }

        dockHighlightActionTimer?.invalidate()
        dockHighlightActionTimer = nil

        if appearance.tapEquivalentInterval == 0 {
            performAction()
        } else {
            dockHighlightActionTimer = Timer.scheduledTimer(withTimeInterval: appearance.tapEquivalentInterval, repeats: false) { _ in
                performAction()
            }
        }
    }

    private var hasPendingHighlightAction: Bool {
        dockHighlightActionTimer != nil || dockHighlightActionID != nil
    }

    private func refreshHighlightActionIfNeeded() {
        guard usesHighlightAction || hasPendingHighlightAction else { return }
        performHighlightActionIfNeeded()
    }

    private func handleHoverIndexChange(_ hoveredIndex: Int, _ location: CGPoint?) -> Bool {
        if mockPreviewActive {
            if location != nil {
                if hoveredIndex != previewStateCoordinator.currIndex {
                    previewStateCoordinator.setIndex(to: hoveredIndex, shouldScroll: false, source: .mouse)
                }
                return true
            }
            if previewStateCoordinator.currIndex == hoveredIndex { previewStateCoordinator.setIndex(to: -1, shouldScroll: false, source: .mouse) }
            return false
        }
        guard !previewStateCoordinator.isDraggingPreview, !previewStateCoordinator.isPointerSelecting else { return false }
        let isWindowSwitcher = previewStateCoordinator.windowSwitcherActive
        let isCmdTabPreview = !isWindowSwitcher && dockPosition == .cmdTab
        let isDockPreview = !isWindowSwitcher && !isCmdTabPreview
        guard isWindowSwitcher || isDockPreview || isCmdTabPreview else { return false }
        if isWindowSwitcher, !enableMouseHoverInSwitcher { return false }
        guard edgeScrollRequest == nil else { return false }

        guard location != nil else {
            // An outgoing card's exit can arrive after the next card's entry.
            if hoveredIndex == previewStateCoordinator.currIndex {
                previewStateCoordinator.clearSelectionIfMouseSource(shouldScroll: false)
                refreshHighlightActionIfNeeded()
            }
            return false
        }

        if !previewStateCoordinator.registerMouseMovementSinceOpen() {
            return false
        }
        guard hoveredIndex != previewStateCoordinator.currIndex else { return true }

        previewStateCoordinator.setIndex(to: hoveredIndex, shouldScroll: false, source: .mouse)
        return true
    }

    private func handleDragHoverIndexChange(_ hoveredIndex: Int?) {
        guard enableMouseHoverInSwitcher else { return }
        guard let hoveredIndex else { return }
        guard hoveredIndex != previewStateCoordinator.currIndex else { return }

        guard previewStateCoordinator.registerMouseMovementSinceOpen() else { return }

        previewStateCoordinator.setIndex(to: hoveredIndex, shouldScroll: false)
    }

    private func handleAppHeaderHover(_ hovering: Bool) {
        let shouldShowHover = hovering && previewStateCoordinator.registerMouseMovementSinceOpen()
        if hoveringAppIcon != shouldShowHover {
            hoveringAppIcon = shouldShowHover
        }
    }

    private var radii: CardRadius.Resolved {
        (appearanceOverride ?? cachedAppearance)?.radii ?? .current()
    }

    private var showsSelectionSummary: Bool {
        !mockPreviewActive && resolvedAppearance.showWindowSelectionSummary && previewStateCoordinator.checkedWindowCount > 0
    }

    private var selectionSummary: some View {
        PreviewSelectionStrip(coordinator: previewStateCoordinator,
                              style: previewStateCoordinator.selectionSummaryStyle,
                              backgroundAppearance: backgroundAppearance)
            .fixedSize(horizontal: false, vertical: true)
    }

    var body: some View {
        BaseHoverContainer(
            bestGuessMonitor: bestGuessMonitor,
            mockPreviewActive: mockPreviewActive,
            maxHeight: previewStateCoordinator.panelHeightBudget,
            content: { windowGridContent() },
            backgroundAppearance: backgroundAppearance,
            cornerRadius: radii.container
        )
        .padding(.bottom, showsSelectionSummary && previewStateCoordinator.selectionSummaryStyle == .popover
            ? PreviewHeaderLayout.contentReservation(for: .popover) : 0)
        .contentShape(Rectangle())
        .onTapGesture {
            if !mockPreviewActive { activateApp() }
        }
        .padding(.top, (effectiveShouldShowHeader && effectiveAppNameStyle == .popover) ? PreviewHeaderLayout.contentReservation(for: .popover) : 0)
        .overlay {
            if !mockPreviewActive, !isDragging, !previewStateCoordinator.isDraggingPreview {
                WindowDismissalContainer(appName: appName,
                                         bestGuessMonitor: bestGuessMonitor,
                                         dockPosition: dockPosition,
                                         dockItemElement: dockItemElement,
                                         applicationProcessIdentifier: previewStateCoordinator.windows.first?.app.processIdentifier,
                                         applicationBundleIdentifier: previewStateCoordinator.windows.first?.app.bundleIdentifier,
                                         dockItemFrameOverride: dockItemFrameOverride,
                                         originalMouseLocation: mouseLocation,
                                         reportsInteractionBounds: true,
                                         minimizeAllWindowsCallback: { wasAppActiveBeforeClick in
                                             minimizeAllWindows(wasAppActiveBeforeClick: wasAppActiveBeforeClick)
                                         })
                                         .padding(PreviewHeaderLayout.dismissalInsets(
                                             appHeaderStyle: !previewStateCoordinator.windowSwitcherActive && effectiveShouldShowHeader ? effectiveAppNameStyle : nil,
                                             selectionSummaryStyle: showsSelectionSummary ? previewStateCoordinator.selectionSummaryStyle : nil
                                         ))
                                         .allowsHitTesting(false)
            }
        }
        .onAppear {
            hasAppeared = true
            loadAppIcon()
            if !mockPreviewActive, Defaults[.enableLivePreview], Defaults[.livePreviewStreamKeepAlive] != 0 {
                LiveCaptureManager.shared.panelOpened()
            }
            if #available(macOS 15.0, *) {
                dynamicFadeEnabled = true
            }
            if !mockPreviewActive { previewStateCoordinator.scheduleActiveFocusedWindowRefresh() }
            refreshHighlightActionIfNeeded()
        }
        .onDisappear {
            hasAppeared = false
            previewStateCoordinator.endSelectionRange()
            previewStateCoordinator.endPointerSelectionRange()
            cancelPreviewDrag()
            if !mockPreviewActive, Defaults[.enableLivePreview], Defaults[.livePreviewStreamKeepAlive] != 0 {
                Task { await LiveCaptureManager.shared.panelClosed() }
            }
            edgeScrollRequest = nil
            cancelDockHighlightAction()
            cancelAllDeferredActionWatchers()
        }
        .onChange(of: previewStateCoordinator.windows.map(PreviewWindowIdentity.init)) { identities in
            if let dragSession, !identities.contains(dragSession.identity) {
                cancelPreviewDrag()
            }
        }
        .onChange(of: previewStateCoordinator.windowSwitcherActive) { isActive in
            if !isActive {
                previewStateCoordinator.searchQuery = ""
                edgeScrollRequest = nil
            }
            refreshHighlightActionIfNeeded()
        }
        .onChange(of: previewStateCoordinator.pointerInteractionSessionID) { _ in
            hoveringAppIcon = false
            cancelPreviewDrag()
        }
        .onChange(of: previewStateCoordinator.selectionSummaryStyle) { _ in
            if showsSelectionSummary { previewStateCoordinator.refreshSelectionLayout() }
        }
        .task(id: [previewStateCoordinator.windowSwitcherActive, cachedAppearance?.enableMultiWindowSelection ?? Defaults[.enableMultiWindowSelection]]) {
            let keys = PreviewAppearanceSettings.observedKeys + BackgroundAppearance.observedKeys
            for await _ in Defaults.updates(keys, initial: true) {
                let previousAppearance = cachedAppearance
                let updated = PreviewAppearanceSettings.resolve(
                    windowSwitcherActive: previewStateCoordinator.windowSwitcherActive,
                    dockPosition: dockPosition
                )
                if updated != cachedAppearance { cachedAppearance = updated }
                if mockPreviewActive, let previousAppearance, previousAppearance != updated {
                    previewStateCoordinator.recomputeAndPublishDimensions(dockPosition: dockPosition, bestGuessMonitor: bestGuessMonitor, isMockPreviewActive: true)
                }
                if let previousAppearance, previousAppearance.showWindowSelectionSummary != updated.showWindowSelectionSummary,
                   previewStateCoordinator.checkedWindowCount > 0
                {
                    previewStateCoordinator.refreshSelectionLayout()
                }
                if !updated.enableMultiWindowSelection, previewStateCoordinator.checkedWindowCount > 0 {
                    previewStateCoordinator.clearCheckedWindows(resetOwnership: true)
                }
                if !updated.enableWindowDragTiling { previewStateCoordinator.setPreviewDragTarget(nil) }
                let updatedBg = BackgroundAppearance.resolve()
                if updatedBg != backgroundAppearance { backgroundAppearance = updatedBg }

                let didHoverActionChange = previousAppearance?.previewHoverAction != updated.previewHoverAction
                let didDelayChange = previousAppearance?.tapEquivalentInterval != updated.tapEquivalentInterval
                let didActiveBorderVisibilityChange = previousAppearance?.showActiveWindowBorder != updated.showActiveWindowBorder
                if didHoverActionChange || didDelayChange {
                    refreshHighlightActionIfNeeded()
                }
                if didActiveBorderVisibilityChange {
                    previewStateCoordinator.scheduleActiveFocusedWindowRefresh()
                }
            }
        }
        .background {
            SelectionReader(selection: previewStateCoordinator.selection) { currIndex in
                Color.clear
                    .onChange(of: currIndex) { _ in
                        refreshHighlightActionIfNeeded()
                    }
            }
        }
        .onChange(of: previewStateCoordinator.selectionInputSource) { _ in
            if previewStateCoordinator.selectionInputSource == .keyboard {
                edgeScrollRequest = nil
            }
            refreshHighlightActionIfNeeded()
        }
        .onChange(of: scrolledFromStart) { hasScrolled in
            if !hasScrolled, edgeScrollRequest == .backward {
                edgeScrollRequest = nil
            }
        }
        .onChange(of: scrolledToEnd) { reachedEnd in
            if reachedEnd, edgeScrollRequest == .forward {
                edgeScrollRequest = nil
            }
        }
        .onChange(of: edgeAutoScrollEnabled) { isEnabled in
            if !isEnabled {
                edgeScrollRequest = nil
            }
        }
        .onChange(of: usesCompactRows) { _ in
            refreshHighlightActionIfNeeded()
        }
        .onChange(of: enableHoverActionsInCompactMode) { _ in
            refreshHighlightActionIfNeeded()
        }
        .onChange(of: hasScreenRecordingPermission) { _ in
            refreshHighlightActionIfNeeded()
        }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didActivateApplicationNotification)) { _ in
            previewStateCoordinator.scheduleActiveFocusedWindowRefresh()
        }
    }

    @ViewBuilder
    private func windowGridContent() -> some View {
        let calculatedMaxDimension = previewStateCoordinator.dimensionState.overallMaxPreviewDimension
        let calculatedDimensionsMap = previewStateCoordinator.dimensionState.windowDimensionsMap
        let gridFlow = GridFlow.resolve(
            compact: usesCompactRows,
            windowSwitcherActive: previewStateCoordinator.windowSwitcherActive,
            dockPosition: dockPosition
        )
        let scrollAxis: Axis.Set = gridFlow.scrollsVertically ? .vertical : .horizontal

        buildFlowStack(
            gridFlow: gridFlow,
            currentMaxDimensionForPreviews: calculatedMaxDimension,
            currentDimensionsMapForPreviews: calculatedDimensionsMap
        )
        .fadeOnEdges(
            axis: scrollAxis == .horizontal ? .horizontal : .vertical,
            fadeLength: HoverContainerPadding.edgeFadeLength,
            disableLeading: dynamicFadeEnabled && !scrolledFromStart,
            disableTrailing: scrolledToEnd
        )
        .padding(.top, previewStateCoordinator.spaceFilterAccessoryHeight +
            ((effectiveShouldShowHeader && effectiveAppNameStyle == .default) ? PreviewHeaderLayout.contentReservation(for: .default) : 0))
        .padding(.bottom, showsSelectionSummary && previewStateCoordinator.selectionSummaryStyle == .default ? PreviewHeaderLayout.contentReservation(for: .default) : 0)
        .clipShape(CardRadius.containerContentClip(cornerRadius: radii.container))
        .overlay(alignment: PreviewHeaderLayout.alignment(for: effectiveAppNameStyle, edge: .top)) {
            hoverTitleBaseView(labelSize: measureString(appName, fontSize: 14))
        }
        .overlay(alignment: .topLeading) {
            if !mockPreviewActive, previewStateCoordinator.windowSwitcherActive,
               let filter = previewStateCoordinator.activeSpaceFilterHeader
            {
                PreviewSpaceFilterHeader(label: filter.label, number: filter.number, backgroundAppearance: backgroundAppearance) {
                    SharedPreviewWindowCoordinator.activeInstance?.clearSpaceFilter()
                }
                .transition(.opacity)
            }
        }
        .overlay(alignment: PreviewHeaderLayout.alignment(for: previewStateCoordinator.selectionSummaryStyle, edge: .bottom)) {
            if showsSelectionSummary { selectionSummary.transition(.opacity) }
        }
        .overlay {
            SelectionReader(selection: previewStateCoordinator.selection) { currIndex in
                Group {
                    if dockPosition == .cmdTab,
                       Defaults[.enableCmdTabEnhancements],
                       !Defaults[.hasSeenCmdTabFocusHint],
                       !previewStateCoordinator.windowSwitcherActive,
                       currIndex < 0
                    {
                        CmdTabFocusFullOverlayView()
                            .transition(.opacity)
                            .allowsHitTesting(false)
                            .clipShape(RoundedRectangle(cornerRadius: radii.container, style: .continuous))
                    }
                }
                .onAppear { recordCmdTabFocusHintUsage(at: currIndex) }
                .onChange(of: currIndex) { recordCmdTabFocusHintUsage(at: $0) }
            }
        }
        .measure($edgeScrollHoverSize)
        .onContinuousHover { phase in
            guard edgeAutoScrollEnabled else {
                edgeScrollRequest = nil
                return
            }

            switch phase {
            case let .active(location):
                handleEdgeScrollHover(at: location, isHorizontal: scrollAxis == .horizontal)
            case .ended:
                edgeScrollRequest = nil
            }
        }
        .onDisappear { edgeScrollRequest = nil }
    }

    private func recordCmdTabFocusHintUsage(at index: Int) {
        guard !mockPreviewActive, dockPosition == .cmdTab,
              Defaults[.enableCmdTabEnhancements], !previewStateCoordinator.windowSwitcherActive,
              previewStateCoordinator.windows.indices.contains(index),
              !Defaults[.hasSeenCmdTabFocusHint]
        else { return }
        Defaults[.hasSeenCmdTabFocusHint] = true
    }

    private func beginPreviewDrag(for window: WindowInfo, at location: CGPoint) {
        guard dragSession == nil, !mockPreviewActive, !window.isWindowlessApp else { return }
        previewStateCoordinator.endSelectionRange()
        let checked = previewStateCoordinator.checkedActionTargets(for: window) ?? []
        let windows = checked.count > 1 ? checked : [window]
        let session = PreviewDragSession(
            identity: PreviewWindowIdentity(window),
            window: window,
            targets: windows.map {
                PreviewDragTarget(window: $0, originalFrame: $0.frame)
            },
            draggedIdentities: Set(windows.map(PreviewWindowIdentity.init))
        )
        dragSession = session
        previewStateCoordinator.isDraggingPreview = true
        cancelDockHighlightAction()
        isDragging = true
        dragPoints.removeAll(keepingCapacity: true)
        lastShakeCheck = .distantPast
        let logicalWindowSize = window.frame.size
        DragPreviewCoordinator.shared.startDragging(
            image: window.image,
            fallbackIcon: window.app.icon,
            logicalWindowSize: logicalWindowSize,
            group: session.targets.map(\.window),
            cardStyle: .compact(appearance: resolvedAppearance, uniformCardRadius: uniformCardRadius, backgroundAppearance: backgroundAppearance),
            at: location,
            token: session.token
        )
    }

    private func updatePreviewDrag(
        for window: WindowInfo,
        cursorLocation: CGPoint,
        shakeLocation: CGPoint
    ) {
        if dragSession == nil {
            beginPreviewDrag(for: window, at: cursorLocation)
        }

        guard var session = dragSession,
              session.identity == PreviewWindowIdentity(window),
              DragPreviewCoordinator.shared.isActive(token: session.token),
              !session.consumedByShake
        else { return }

        if !previewStateCoordinator.windowSwitcherActive,
           aeroShakeAction != .none,
           checkForShakeGesture(currentPoint: shakeLocation)
        {
            session.consumedByShake = true
            dragSession = session
            previewStateCoordinator.setPreviewDragTarget(nil)
            previewStateCoordinator.spaceDragViewport?.updateDrag(at: nil)
            previewStateCoordinator.isDraggingPreview = false
            isDragging = false
            DragPreviewCoordinator.shared.endDragging(token: session.token)

            performAeroShake(for: session.window, targets: session.targets.map(\.window))
            return
        }

        let hasSpaceTargets = session.targets.contains { !$0.window.isWindowlessApp && $0.window.isFullscreen != true && WindowAction.bringToCurrentSpace.isSupported(for: $0.window) }
        previewStateCoordinator.spaceDragViewport?.updateDrag(at: hasSpaceTargets ? cursorLocation : nil)
        let intent = previewDropIntent(session, at: cursorLocation)
        if case let .tile(target) = intent {
            previewStateCoordinator.setPreviewDragTarget(PreviewWindowIdentity(target))
        } else { previewStateCoordinator.setPreviewDragTarget(nil) }
        DragPreviewCoordinator.shared.updateWindowSymbol(intent.symbol, token: session.token)
        DragPreviewCoordinator.shared.updatePreviewPosition(to: cursorLocation)
    }

    private func finishPreviewDrag(for window: WindowInfo, at location: CGPoint) {
        guard let session = dragSession,
              session.identity == PreviewWindowIdentity(window)
        else { return }

        DragPreviewCoordinator.shared.endDragging(token: session.token)
        previewStateCoordinator.setPreviewDragTarget(nil)
        if !session.consumedByShake,
           !window.app.isTerminated
        {
            edgeScrollRequest = nil
            switch previewDropIntent(session, at: location) {
            case let .space(destination): completeSpaceDrop(session, to: destination)
            case let .tile(target): completeTileDrop(session, on: target)
            case .desktop: completeGroupDrop(session, at: location)
            case .invalid:
                NSSound.beep()
                cancelPreviewDrag(token: session.token)
            }

        } else {
            cancelPreviewDrag(token: session.token)
        }
    }

    private func completeSpaceDrop(_ session: PreviewDragSession, to destination: ManagedSpaceDestination) {
        let targets = WindowAction.bringToCurrentSpace.previewTargets(from: session.targets.map(\.window))
            .filter { !$0.app.isTerminated && $0.isFullscreen != true }
        guard !targets.isEmpty else { NSSound.beep(); cancelPreviewDrag(token: session.token); return }
        let request = WindowUtil.beginPreviewActionRequest(.bringToCurrentSpace, windows: targets, resolvedTargets: targets)
        let feedback = ActionFeedbackController.begin(.bringToCurrentSpace, windows: targets, title: String(localized: "Move to Space \(destination.space.number)"))
        let coordinator = DragPreviewCoordinator.shared
        let pointerSessionID = previewStateCoordinator.pointerInteractionSessionID
        let followsDestination = Defaults[.switchToDestinationSpaceAfterMoving]
        cancelPreviewDrag(token: session.token)
        coordinator.completeDrop(token: session.token, operation: {
            defer { request.finish() }
            return await WindowActionRequest.$current.withValue(request) {
                await WindowUtil.movePreviewWindows(targets, to: destination, request: request,
                                                    followsDestination: followsDestination,
                                                    dismissPreviews: {
                                                        if previewStateCoordinator.pointerInteractionSessionID == pointerSessionID {
                                                            SharedPreviewWindowCoordinator.activeInstance?.hideWindow()
                                                        }
                                                    },
                                                    mayFollow: { true },
                                                    isRequestActive: { coordinator.isCompletingDrop(token: session.token) }, feedback: feedback)
            }
        }, completion: { result in
            if !result.failed.isEmpty {
                DebugLogger.log("PreviewSpaceDrop", details: "Failed: " + result.failed.map { "\($0.pid):\($0.windowID)" }.joined(separator: ", "))
                NSSound.beep()
            }
        })
    }

    private func completeTileDrop(_ session: PreviewDragSession, on target: WindowInfo) {
        let identity = PreviewWindowIdentity(target)
        let checked = previewStateCoordinator.checkedActionTargets(for: target) ?? []
        let targetGroup = checked.contains(where: { PreviewWindowIdentity($0) == identity }) ? checked : [target]
        let dragged = session.targets.map(\.window)
        let order = PreviewDragLayout.tilingOrder(target: identity, targetGroup: targetGroup.map(PreviewWindowIdentity.init),
                                                  dragged: dragged.map(PreviewWindowIdentity.init))
        guard !order.isEmpty else { cancelPreviewDrag(token: session.token); return }

        let displays = WindowSpaces.managedDisplays()
        let memberships = WindowSpaces.sourceSpaceIDs(for: target)
        let desktops = displays.flatMap(\.spaces).filter { $0.kind == .desktop && memberships.contains($0.id) }
        guard !target.app.isTerminated, WindowSpaces.validateMoveSource(target, in: displays) == nil,
              desktops.count == 1,
              let destination = WindowSpaces.destination(forSpaceID: desktops[0].id, in: displays)
        else { NSSound.beep(); cancelPreviewDrag(token: session.token); return }
        // Shared Spaces identify a Desktop, not the target window's physical display.
        let targetScreen = NSScreen.screensHaveSeparateSpaces
            ? WindowSpaces.screen(forDisplayIdentifier: destination.display.identifier)
            : target.screenIdentifier.flatMap { NSScreen.findScreen(byIdentifier: $0) }
            ?? (NSScreen.screens.count == 1 ? NSScreen.screens.first : nil)
        guard let targetScreen else { NSSound.beep(); cancelPreviewDrag(token: session.token); return }

        let byIdentity = Dictionary((targetGroup + dragged).map { (PreviewWindowIdentity($0), $0) }, uniquingKeysWith: { first, _ in first })
        let windows = order.compactMap { byIdentity[$0] }
        let feedback = ActionFeedbackController.begin(.autoTileSelectedWindows, windows: windows)
        let coordinator = DragPreviewCoordinator.shared
        let pointerSessionID = previewStateCoordinator.pointerInteractionSessionID
        cancelPreviewDrag(token: session.token)
        coordinator.completeDrop(token: session.token, operation: {
            await WindowUtil.tilePreviewWindows(windows, direction: .neutral, bringToFront: true,
                                                destination: destination, on: targetScreen,
                                                isRequestActive: { coordinator.isCompletingDrop(token: session.token) }, feedback: feedback)
        }, completion: { result in
            if !result.failed.isEmpty {
                DebugLogger.log("PreviewTileDrop", details: "Failed: " + result.failed.map { "\($0.pid):\($0.windowID)" }.joined(separator: ", "))
                NSSound.beep()
            } else if !result.succeeded.isEmpty, previewStateCoordinator.pointerInteractionSessionID == pointerSessionID { onWindowTap?() }
        })
    }

    private func completeGroupDrop(_ session: PreviewDragSession, at location: CGPoint) {
        let displays = WindowSpaces.managedDisplays()
        guard let screen = location.screen(),
              let spaceID = WindowSpaces.currentManagedSpaceID(mouseLocation: location),
              let destination = WindowSpaces.destination(forSpaceID: spaceID, in: displays),
              destination.space.kind == .desktop
        else { NSSound.beep(); cancelPreviewDrag(token: session.token); return }

        let feedback = ActionFeedbackController.begin(.bringToCurrentSpace, windows: session.targets.map(\.window), title: String(localized: "Move windows"))
        let coordinator = DragPreviewCoordinator.shared
        let pointerSessionID = previewStateCoordinator.pointerInteractionSessionID
        cancelPreviewDrag(token: session.token)
        coordinator.completeDrop(token: session.token, operation: {
            await WindowUtil.placeDraggedWindows(session.targets, at: location, on: screen,
                                                 destination: destination,
                                                 isRequestActive: { coordinator.isCompletingDrop(token: session.token) }, feedback: feedback)
        }, completion: { result in
            if !result.failed.isEmpty {
                DebugLogger.log("PreviewGroupDrop", details: "Failed: " + result.failed.map { "\($0.pid):\($0.windowID)" }.joined(separator: ", "))
                NSSound.beep()
            } else if !result.succeeded.isEmpty, previewStateCoordinator.pointerInteractionSessionID == pointerSessionID { onWindowTap?() }
        })
    }

    private func performAeroShake(for window: WindowInfo, targets: [WindowInfo]) {
        switch aeroShakeAction {
        case .all:
            minimizeAllWindows()
        case .except:
            if targets.count > 1 {
                _ = WindowUtil.minimizeAllWindowsExcept(targets)
                onWindowTap?()
            } else { minimizeAllWindows(window) }
        case .none:
            break
        }
    }

    private func previewDragGesture(for window: WindowInfo) -> AnyGesture<DragGesture.Value>? {
        if !previewStateCoordinator.windowSwitcherActive, !enableDockPreviewDragging {
            guard aeroShakeAction != .none else { return nil }
            return AnyGesture(DragGesture(minimumDistance: 3, coordinateSpace: .global)
                .onChanged { value in
                    guard !isDragging, checkForShakeGesture(currentPoint: value.location) else { return }
                    isDragging = true
                    performAeroShake(for: window, targets: previewStateCoordinator.checkedActionTargets(for: window) ?? [])
                }
                .onEnded { _ in
                    isDragging = false
                    dragPoints.removeAll(keepingCapacity: true)
                    lastShakeCheck = .distantPast
                })
        }
        return AnyGesture(DragGesture(minimumDistance: 3, coordinateSpace: .global)
            .onChanged { value in
                updatePreviewDrag(
                    for: window,
                    cursorLocation: NSEvent.mouseLocation,
                    shakeLocation: value.location
                )
            }
            .onEnded { _ in
                finishPreviewDrag(for: window, at: NSEvent.mouseLocation)
            })
    }

    private func selectionInteraction(for window: WindowInfo) -> PreviewSelectionInteraction? {
        guard !mockPreviewActive, previewStateCoordinator.canSelectWindow(window) else { return nil }
        let identity = PreviewWindowIdentity(window)
        let session = previewStateCoordinator.pointerInteractionSessionID
        let end: () -> Void = {
            guard previewStateCoordinator.pointerInteractionSessionID == session,
                  previewStateCoordinator.pointerSelectionOrigin == identity else { return }
            previewStateCoordinator.endPointerSelectionRange(origin: identity)
            edgeScrollRequest = nil
        }
        return PreviewSelectionInteraction(
            isDragOrigin: previewStateCoordinator.pointerSelectionOrigin == identity,
            toggle: {
                guard previewStateCoordinator.pointerInteractionSessionID == session else { return }
                previewStateCoordinator.toggleSelectionCheckbox(window, extending: NSEvent.modifierFlags.contains(.shift))
            },
            drag: AnyGesture(DragGesture(minimumDistance: 3, coordinateSpace: .global)
                .onChanged { _ in
                    guard previewStateCoordinator.pointerInteractionSessionID == session else { return }
                    if !previewStateCoordinator.isPointerSelecting {
                        cancelDockHighlightAction()
                        edgeScrollRequest = nil
                    }
                    previewStateCoordinator.updatePointerSelectionRange(from: window, at: NSEvent.mouseLocation)
                }
                .onEnded { _ in end() }),
            end: end
        )
    }

    private func cancelPreviewDrag(token: UUID? = nil) {
        guard let session = dragSession else {
            previewStateCoordinator.spaceDragViewport?.updateDrag(at: nil)
            previewStateCoordinator.isDraggingPreview = false
            previewStateCoordinator.setPreviewDragTarget(nil)
            isDragging = false
            dragPoints.removeAll(keepingCapacity: true)
            return
        }
        let token = token ?? session.token
        guard token == session.token else { return }

        previewStateCoordinator.spaceDragViewport?.updateDrag(at: nil)
        previewStateCoordinator.isDraggingPreview = false
        previewStateCoordinator.setPreviewDragTarget(nil)
        DragPreviewCoordinator.shared.endDragging(token: token)
        dragSession = nil
        isDragging = false
        dragPoints.removeAll(keepingCapacity: true)
    }

    @ViewBuilder
    private func hoverTitleBaseView(labelSize: CGSize) -> some View {
        if !previewStateCoordinator.windowSwitcherActive, effectiveShouldShowHeader {
            PreviewHeader(style: effectiveAppNameStyle, edge: .top,
                          backgroundAppearance: backgroundAppearance, onHover: handleAppHeaderHover)
            {
                if effectiveShowAppIconOnly {
                    appHeaderIcon
                } else {
                    let minimumTitleWidth = min(labelSize.width, PreviewHeaderLayout.minimumHeight * 2)
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: PreviewHeaderLayout.labelSpacing) {
                            appHeaderIcon
                            hoverTitleLabelView(labelSize: labelSize)
                                .frame(minWidth: minimumTitleWidth, idealWidth: minimumTitleWidth, maxWidth: .infinity, alignment: .leading)
                        }
                        .frame(maxWidth: PreviewHeaderLayout.minimumHeight + PreviewHeaderLayout.labelSpacing + labelSize.width)
                        appHeaderIcon
                    }
                }
            } actions: {
                Group {
                    update(updateAvailable && !mockPreviewActive)
                    massOperations(hoveringAppIcon && !updateAvailable && showMassActionButtons)
                }
            }
            .if(effectiveAppNameStyle == .popover) {
                $0.frame(maxWidth: .infinity, alignment: .center)
            }
            .transition(.opacity)
        }
    }

    private var appHeaderIcon: some View {
        Group {
            if let appIcon {
                Image(nsImage: appIcon)
                    .resizable()
                    .scaledToFit()
                    .zIndex(1)
            } else {
                ProgressView()
            }
        }
        .frame(width: PreviewHeaderLayout.minimumHeight, height: PreviewHeaderLayout.minimumHeight)
        .help(appName)
        .accessibilityLabel(appName)
    }

    @ViewBuilder
    func update(_ shouldDisplay: Bool) -> some View {
        if shouldDisplay {
            Button {
                if let appDelegate = NSApp.delegate as? AppDelegate {
                    appDelegate.updater.checkForUpdates()
                }
            } label: {
                Label("Update available", systemImage: "arrow.down.circle.fill")
                    .font(.caption2.weight(.medium))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(
                        CustomizableFluidGradientView()
                            .opacity(effectiveAppNameStyle == .shadowed ? 1 : 0.25)
                    )
                    .clipShape(Capsule())
                    .shadow(radius: 2)
                    .overlay(
                        Capsule()
                            .stroke(.secondary.opacity(0.4), lineWidth: 1)
                    )
            }
            .buttonStyle(.plain)
        }
    }

    @ViewBuilder
    func massOperations(_ shouldDisplay: Bool) -> some View {
        if shouldDisplay, hasAppHeaderWindowTargets {
            ViewThatFits(in: .horizontal) {
                appHeaderActionButtons(glyphs: false)
                appHeaderActionButtons(glyphs: true)
                PreviewHeaderScrollRow { appHeaderActionButtons(glyphs: true) }
            }
        }
    }

    private func appHeaderActionButtons(glyphs: Bool) -> some View {
        let restores = previewStateCoordinator.windows.first.map { WindowAction.minimizeAllWindows.batchTargetState(for: [$0]) == false } ?? false
        return HStack(spacing: PreviewHeaderLayout.labelSpacing) {
            PreviewHeaderActionButton(title: String(localized: "Close All"), symbol: WindowAction.closeAllWindows.iconName, glyphs: glyphs,
                                      helpTitle: String(localized: "Close All Windows for This App"))
            {
                handleAppHeaderAction(.closeAllWindows)
            }
            PreviewHeaderActionButton(title: restores ? String(localized: "Un-minimize All") : String(localized: "Minimize All"),
                                      symbol: WindowAction.minimizeAllWindows.iconName, glyphs: glyphs,
                                      helpTitle: restores ? String(localized: "Un-minimize All Windows for This App") : String(localized: "Minimize All Windows for This App"))
            {
                handleAppHeaderAction(.minimizeAllWindows)
            }
        }
        .fixedSize()
    }

    private var hasAppHeaderWindowTargets: Bool {
        previewStateCoordinator.windows.contains {
            !$0.isWindowlessApp && !$0.app.isTerminated &&
                (WindowAction.closeAllWindows.isSupported(for: $0) || WindowAction.minimizeAllWindows.isSupported(for: $0))
        }
    }

    @ViewBuilder
    private func hoverTitleLabelView(labelSize: CGSize) -> some View {
        let trimmedAppName = appName.trimmingCharacters(in: .whitespaces)
        let baseText = appHeaderText(trimmedAppName)

        let rainbowGradientColors: [Color] = [.red, .orange, .yellow, .green, .blue, .purple, .pink]
        let rainbowGradientHighlights: [Color] = [.white.opacity(0.45), .yellow.opacity(0.35), .pink.opacity(0.4)]
        let rainbowGradientSpeed: CGFloat = 0.65
        let defaultBlur: CGFloat = 0.5

        Group {
            switch effectiveAppNameStyle {
            case .shadowed:
                if trimmedAppName == "DockDoor" {
                    FluidGradient(
                        blobs: rainbowGradientColors,
                        highlights: rainbowGradientHighlights,
                        speed: rainbowGradientSpeed,
                        blur: defaultBlur
                    )
                    .frame(maxWidth: labelSize.width)
                    .frame(height: labelSize.height)
                    .mask(baseText)
                    .fontWeight(.medium)
                    .padding(.leading, 4)
                    .modifier(PreviewHeaderTextShadow(labelWidth: labelSize.width))
                } else {
                    baseText
                        .foregroundStyle(Color.primary)
                        .modifier(PreviewHeaderTextShadow(labelWidth: labelSize.width))
                }
            case .default, .popover:
                if trimmedAppName == "DockDoor" {
                    FluidGradient(
                        blobs: rainbowGradientColors,
                        highlights: rainbowGradientHighlights,
                        speed: rainbowGradientSpeed,
                        blur: defaultBlur
                    )
                    .frame(maxWidth: labelSize.width)
                    .frame(height: labelSize.height)
                    .mask(baseText)
                } else {
                    baseText
                        .foregroundStyle(Color.primary)
                }
            }
        }
        .lineLimit(1)
    }

    @ViewBuilder
    private func appHeaderText(_ text: String) -> some View {
        switch resolvedAppearance.titleOverflowStyle {
        case .marquee:
            MarqueeText(text: text, startDelay: 1, adaptsToAvailableWidth: true)
        case .truncateTail:
            Text(text).truncationMode(.tail)
        case .truncateMiddle:
            Text(text).truncationMode(.middle)
        case .truncateHead:
            Text(text).truncationMode(.head)
        }
    }

    @ViewBuilder
    private func embeddedContentView() -> some View {
        switch embeddedContentType {
        case let .media(bundleIdentifier):
            MediaControlsView(
                appName: appName,
                bundleIdentifier: bundleIdentifier,
                dockPosition: dockPosition,
                bestGuessMonitor: bestGuessMonitor,
                dockItemElement: dockItemElement,
                isEmbeddedMode: true,
                idealWidth: embeddedContentWidth
            )
            .pinnable(appName: appName, bundleIdentifier: bundleIdentifier, type: .media)
        case let .calendar(bundleIdentifier):
            CalendarView(
                appName: appName,
                bundleIdentifier: bundleIdentifier,
                dockPosition: dockPosition,
                bestGuessMonitor: bestGuessMonitor,
                dockItemElement: dockItemElement,
                isEmbeddedMode: true,
                idealWidth: embeddedContentWidth
            )
            .pinnable(appName: appName, bundleIdentifier: bundleIdentifier, type: .calendar)
        case .none:
            EmptyView()
        }
    }

    @ViewBuilder
    private func buildFlowStack(
        gridFlow: GridFlow,
        currentMaxDimensionForPreviews: CGPoint,
        currentDimensionsMapForPreviews: [Int: WindowDimensions]
    ) -> some View {
        let cachedFilteredIndices = filteredWindowIndices()
        let appearance = appearanceOverride ?? cachedAppearance ?? PreviewAppearanceSettings.resolve(
            windowSwitcherActive: previewStateCoordinator.windowSwitcherActive,
            dockPosition: dockPosition
        )
        let currentSpaceNumbers: Set<Int> = if appearance.spaceNumberIndicatorPlacement == .off ||
            !appearance.highlightCurrentSpaceNumberIndicator
        {
            []
        } else if mockPreviewActive {
            [1]
        } else {
            Set(currentActiveSpaceIDs().compactMap { SpaceNumberResolver.number(for: $0) })
        }
        if shouldShowNoResultsView() {
            noResultsView()
                .globalPadding(20)
                .padding(2)
        } else if previewStateCoordinator.windowSwitcherActive,
                  previewStateCoordinator.windows.isEmpty,
                  embeddedContentType == .none
        {
            noEligibleWindowsView()
                .globalPadding(20)
                .padding(2)
        } else {
            let lines: [[FlowItem]] = usesCompactRows
                ? createFlowItems(filteredIndices: cachedFilteredIndices).map { [$0] }
                : createChunkedItems(filteredIndices: cachedFilteredIndices, gridFlow: gridFlow)
            let onlyWindowlessDockLikeRows = !appearance.showFullSizeWindowlessPreviews &&
                !cachedFilteredIndices.isEmpty &&
                cachedFilteredIndices.allSatisfy { index in
                    index < previewStateCoordinator.windows.count && previewStateCoordinator.windows[index].isWindowlessApp
                }
            let metrics = PreviewLayoutMetrics.resolve(
                compact: usesCompactRows,
                onlyWindowlessDockLikeRows: onlyWindowlessDockLikeRows,
                paddingMultiplier: appearance.globalPaddingMultiplier
            )
            let layout = CardGridScrollView.Layout(
                lines: lines,
                laysOutItemsInRows: gridFlow.laysOutItemsInRows,
                scrollsVertically: gridFlow.scrollsVertically,
                centerLines: previewStateCoordinator.windowSwitcherActive && appearance.allowDynamicImageSizing && !usesCompactRows,
                spacing: usesCompactRows ? appearance.compactModeRowSpacing : metrics.itemSpacing,
                inset: metrics.contentInset,
                dimensions: currentDimensionsMapForPreviews,
                appearance: appearance
            )
            let makeCard: (FlowItem) -> AnyView = { item in
                AnyView(buildFlowItem(
                    item: item,
                    laysOutItemsInRows: gridFlow.laysOutItemsInRows,
                    currentMaxDimensionForPreviews: currentMaxDimensionForPreviews,
                    currentDimensionsMapForPreviews: currentDimensionsMapForPreviews,
                    filteredIndices: cachedFilteredIndices,
                    appearance: appearance,
                    currentSpaceNumbers: currentSpaceNumbers
                ))
            }
            if mockPreviewActive {
                let outer = layout.laysOutItemsInRows
                    ? AnyLayout(VStackLayout(alignment: layout.centerLines ? .center : .leading, spacing: layout.spacing))
                    : AnyLayout(HStackLayout(alignment: .top, spacing: layout.spacing))
                let inner = layout.laysOutItemsInRows
                    ? AnyLayout(HStackLayout(alignment: .top, spacing: layout.spacing))
                    : AnyLayout(VStackLayout(alignment: .leading, spacing: layout.spacing))
                outer {
                    ForEach(lines.indices, id: \.self) { line in
                        inner {
                            ForEach(lines[line], id: \.self) { item in makeCard(item) }
                        }
                    }
                }
                .padding(layout.inset)
                .padding(2)
            } else {
                CardGridScrollView(
                    layout: layout,
                    contentKey: previewStateCoordinator.windows.map(\.viewSnapshot),
                    focusedWindowID: previewStateCoordinator.focusedWindowID,
                    coordinator: previewStateCoordinator,
                    scrolledFromStart: $scrolledFromStart,
                    scrolledToEnd: $scrolledToEnd,
                    edgeScrollRequest: edgeScrollRequest,
                    edgeScrollSpeed: edgeAutoScrollSpeed,
                    selectionEdgeAutoScrollEnabled: edgeAutoScrollEnabled,
                    onHoverIndexChange: handleHoverIndexChange,
                    makeCard: makeCard
                )
                .padding(2)
            }
        }
    }

    private func handleEdgeScrollHover(at location: CGPoint, isHorizontal: Bool) {
        guard !previewStateCoordinator.isPointerSelecting else { return }
        guard previewStateCoordinator.registerMouseMovementSinceOpen() else {
            edgeScrollRequest = nil
            return
        }

        let edgeSize = CardGridScrollView.edgeScrollZoneSize
        let width = edgeScrollHoverSize.width
        let summaryHeight = showsSelectionSummary && previewStateCoordinator.selectionSummaryStyle == .default
            ? PreviewHeaderLayout.contentReservation(for: .default) : 0
        let filterHeight = previewStateCoordinator.spaceFilterAccessoryHeight
        let location = CGPoint(x: location.x, y: location.y - filterHeight)
        let height = edgeScrollHoverSize.height - summaryHeight - filterHeight

        guard width > 0, height > 0, location.y >= 0, location.y <= height else {
            edgeScrollRequest = nil
            return
        }

        if isHorizontal {
            let toolbarExclusion: CGFloat = 46
            let appearance = appearanceOverride ?? cachedAppearance ?? PreviewAppearanceSettings.resolve(
                windowSwitcherActive: previewStateCoordinator.windowSwitcherActive,
                dockPosition: dockPosition
            )
            let topExclusion = appearance.controlPosition.showsOnTop ? toolbarExclusion : 0
            let bottomExclusion = appearance.controlPosition.showsOnBottom ? toolbarExclusion : 0

            guard location.y >= topExclusion, location.y <= height - bottomExclusion else {
                edgeScrollRequest = nil
                return
            }

            let request: CardGridScrollView.EdgeScrollRequest? = if location.x <= edgeSize, scrolledFromStart {
                .backward
            } else if location.x >= width - edgeSize, !scrolledToEnd {
                .forward
            } else {
                nil
            }
            updateEdgeScrollRequest(request)
        } else {
            let request: CardGridScrollView.EdgeScrollRequest? = if location.y <= edgeSize, scrolledFromStart {
                .backward
            } else if location.y >= height - edgeSize, !scrolledToEnd {
                .forward
            } else {
                nil
            }
            updateEdgeScrollRequest(request)
        }
    }

    private func updateEdgeScrollRequest(_ request: CardGridScrollView.EdgeScrollRequest?) {
        guard request != edgeScrollRequest else { return }

        if request != nil, edgeScrollRequest == nil {
            previewStateCoordinator.setIndex(to: -1, shouldScroll: false, source: .mouse)
            refreshHighlightActionIfNeeded()
        }

        edgeScrollRequest = request
    }

    private var edgeAutoScrollEnabled: Bool {
        if previewStateCoordinator.windowSwitcherActive {
            return enableWindowSwitcherEdgeAutoScroll
        }
        return dockPosition == .cmdTab ? enableCmdTabEdgeAutoScroll : enableDockPreviewEdgeAutoScroll
    }

    private var edgeAutoScrollSpeed: CGFloat {
        if previewStateCoordinator.windowSwitcherActive {
            return mouseHoverAutoScrollSpeed
        }
        return dockPosition == .cmdTab ? cmdTabEdgeAutoScrollSpeed : dockPreviewEdgeAutoScrollSpeed
    }

    private func loadAppIcon() {
        guard let app = previewStateCoordinator.windows.first?.app, let bundleID = app.bundleIdentifier else { return }
        if let icon = SharedHoverUtils.loadAppIcon(for: bundleID) {
            DispatchQueue.main.async {
                if appIcon != icon { appIcon = icon }
            }
        } else if appIcon != nil {
            DispatchQueue.main.async { appIcon = nil }
        }
    }

    private func activateApp() {
        guard let app = previewStateCoordinator.windows.first?.app else { return }
        if app.isHidden { app.unhide() }
        app.activate(options: [.activateIgnoringOtherApps])
        previewStateCoordinator.scheduleActiveFocusedWindowRefresh()
    }

    private func handleAppHeaderAction(_ action: WindowAction) {
        guard !mockPreviewActive, hasAppHeaderWindowTargets else { return }
        SharedPreviewWindowCoordinator.activeInstance?.performAppHeaderAction(action)
    }

    private func minimizeAllWindows(
        _ except: WindowInfo? = nil,
        wasAppActiveBeforeClick: Bool? = nil,
        preferSharedToggle: Bool = false
    ) {
        let feedbackAction: WindowAction = wasAppActiveBeforeClick != nil && Defaults[.dockClickAction] == .hide ? .hide : .minimizeAllWindows
        let feedback = wasAppActiveBeforeClick != nil || preferSharedToggle
            ? ActionFeedbackController.begin(feedbackAction, windows: previewStateCoordinator.windows, usePreviews: false) : nil
        var awaitingMinimizeConfirmation = false
        defer { if !awaitingMinimizeConfirmation { feedback?.finishRemaining(.requested) } }
        onWindowTap?()
        let originalWindows = previewStateCoordinator.windows

        guard !originalWindows.isEmpty else { return }
        guard let app = originalWindows.first?.app else { return }

        func runSharedMinimizeAll(with preferredWindows: [WindowInfo]) {
            guard !preferredWindows.isEmpty else {
                previewStateCoordinator.scheduleVisibilityStateSync(processIdentifier: app.processIdentifier)
                return
            }
            let changedCount = WindowUtil.minimizeAllWindows(for: app, preferredWindows: preferredWindows, feedback: feedback)
            awaitingMinimizeConfirmation = changedCount > 0
            if changedCount == 0 {
                feedback?.finishRemaining(.failed)
                previewStateCoordinator.scheduleVisibilityStateSync(processIdentifier: app.processIdentifier)
            }
        }

        if let except {
            guard let keptWindow = originalWindows.first(where: { $0.id == except.id }) else {
                except.bringToFront()
                return
            }

            _ = WindowUtil.minimizeAllWindowsExcept(keptWindow)

            previewStateCoordinator.setWindows([keptWindow], dockPosition: dockPosition, bestGuessMonitor: bestGuessMonitor, isMockPreviewActive: mockPreviewActive)
            keptWindow.bringToFront()
            return
        }

        if let wasAppActiveBeforeClick {
            if wasAppActiveBeforeClick {
                switch Defaults[.dockClickAction] {
                case .hide:
                    awaitingMinimizeConfirmation = true
                    let candidates = originalWindows.filter { !$0.isWindowlessApp }.map(\.axElement)
                    Task { @MainActor in
                        let accepted = await WindowUtil.setHiddenStateConfirmed(for: app, isHidden: true, fullscreenCandidates: candidates)
                        feedback?.finishRemaining(Task.isCancelled ? .cancelled : accepted ? .completed : .failed)
                    }
                    previewStateCoordinator.setWindows([], dockPosition: dockPosition, bestGuessMonitor: bestGuessMonitor, isMockPreviewActive: mockPreviewActive)
                case .minimize:
                    let preferredToMinimize = originalWindows.filter {
                        !$0.isWindowlessApp &&
                            !$0.isMinimized &&
                            $0.isFullscreen != true
                    }
                    runSharedMinimizeAll(with: preferredToMinimize)
                    previewStateCoordinator.setWindows([], dockPosition: dockPosition, bestGuessMonitor: bestGuessMonitor, isMockPreviewActive: mockPreviewActive)
                case .cycleWindows, .showPreviews:
                    break
                }
            } else {
                if WindowUtil.hasOnlyFullscreenWindows(for: app, preferredWindows: originalWindows) {
                    previewStateCoordinator.scheduleVisibilityStateSync(processIdentifier: app.processIdentifier)
                    return
                }
                app.activate()
                app.unhide()
                let preferredToRestore = originalWindows.filter {
                    !$0.isWindowlessApp &&
                        $0.isMinimized &&
                        $0.isFullscreen != true
                }
                runSharedMinimizeAll(with: preferredToRestore)
            }
        } else {
            if preferSharedToggle {
                runSharedMinimizeAll(with: originalWindows)
            } else {
                _ = WindowUtil.minimizeAllWindowsGlobally()
            }
            previewStateCoordinator.setWindows([], dockPosition: dockPosition, bestGuessMonitor: bestGuessMonitor, isMockPreviewActive: mockPreviewActive)
        }
    }

    private func handleWindowAction(_ action: WindowAction, at index: Int) {
        if mockPreviewActive {
            if action == .toggleWindowSelection, previewStateCoordinator.windows.indices.contains(index) {
                previewStateCoordinator.toggleCheckedWindow(previewStateCoordinator.windows[index])
            }
            return
        }
        if action == .selectAllWindows {
            if !mockPreviewActive { previewStateCoordinator.selectAllDisplayedWindows() }
            return
        }
        guard index < previewStateCoordinator.windows.count else { return }
        let window = previewStateCoordinator.windows[index]
        if action.usesConfirmedSingleWindowAction(on: window), !mockPreviewActive,
           let coordinator = SharedPreviewWindowCoordinator.activeInstance
        {
            coordinator.performSingleWindowAction(action, on: window)
            return
        }
        if action == .toggleWindowSelection {
            if !mockPreviewActive { previewStateCoordinator.toggleCheckedWindow(window) }
            return
        }
        let willQuitOnClose = action == .close &&
            !window.isWindowlessApp &&
            WindowUtil.shouldQuitAppOnWindowClose(processIdentifier: window.app.processIdentifier)
        let appPID = window.app.processIdentifier
        let existingAppWindowIDs = Set(
            previewStateCoordinator.windows
                .filter { $0.app.processIdentifier == appPID && !$0.isWindowlessApp }
                .map(\.id)
        )
        let hiddenStateBeforeAction: Bool? = if action == .hide {
            window.isHidden
        } else {
            nil
        }
        var actionStateWindow = window
        if let hiddenStateBeforeAction {
            actionStateWindow.isHidden = hiddenStateBeforeAction
        }
        let category = action.postActionCategory(
            for: actionStateWindow,
            preferredWindows: previewStateCoordinator.windows
        )
        let keepPreviewsOpen = SharedPreviewWindowCoordinator.activeInstance?.selectionKeepsPreviewsOpen == true || (category?.keepPreviewsOpen ?? true)
        let closeAfterSuccess = action.closePreviewsOnlyAfterSuccess(
            for: actionStateWindow,
            category: category
        )
        let shouldClosePreviews = !keepPreviewsOpen
        let shouldForegroundMoveResize = Defaults[.moveResizeBringToForeground] &&
            category == .movingAndResizing
        let forceImmediateCloseForFullscreenTransitionPreAction = action.shouldForcePreviewCloseForFullscreenTransition(
            on: actionStateWindow,
            preferredWindows: previewStateCoordinator.windows
        )
        let skipToggleFullscreenRefresh = action == .toggleFullScreen &&
            (keepPreviewsOpen || forceImmediateCloseForFullscreenTransitionPreAction)
        let shouldRunInPlaceRefresh = action.shouldScheduleAppRefresh &&
            !skipToggleFullscreenRefresh
        let expectedMinimizedState: Bool? = if action == .minimize {
            !window.isMinimized
        } else {
            nil
        }
        let expectedHiddenState = hiddenStateBeforeAction.map { !$0 }
        let expectedMinimizeAllState: Bool? = if action == .minimizeAllWindows {
            switch category {
            case .hiding:
                true
            case .unhiding:
                false
            default:
                nil
            }
        } else {
            nil
        }

        let activationDismissalSuppressionToken: UUID? = if action == .hide,
                                                            keepPreviewsOpen,
                                                            !forceImmediateCloseForFullscreenTransitionPreAction,
                                                            let hiddenStateBeforeAction
        {
            SharedPreviewWindowCoordinator.activeInstance?.suppressNextActionDrivenActivationDismissal(
                for: window.app,
                wasHidden: hiddenStateBeforeAction
            )
        } else {
            nil
        }

        if action.shouldScheduleDockReconciliation, !skipToggleFullscreenRefresh {
            scheduleDockActionReconciliationIfNeeded(for: window.app)
        }

        let feedback = mockPreviewActive ? nil : ActionFeedbackController.begin(action, windows: [window], keyboard: NSApp.currentEvent?.type == .keyDown)
        let result = action.perform(
            on: actionStateWindow,
            keepPreviewOnQuit: false,
            preferredWindows: previewStateCoordinator.windows,
            feedback: feedback
        )
        if case .noChange = result {
            SharedPreviewWindowCoordinator.activeInstance?.cancelActionDrivenActivationDismissalSuppression(
                token: activationDismissalSuppressionToken
            )
        }
        previewStateCoordinator.scheduleActiveFocusedWindowRefresh()

        var actionConfirmedSuccess = false
        switch result {
        case .dismissed:
            actionConfirmedSuccess = !action.requiresDeferredSuccessWatcher || !closeAfterSuccess || !shouldClosePreviews
        case let .windowUpdated(updatedWindow):
            actionConfirmedSuccess = true
            if action == .hide {
                previewStateCoordinator.updateHiddenStateForApp(
                    processIdentifier: updatedWindow.app.processIdentifier,
                    isHidden: updatedWindow.isHidden
                )
            } else {
                previewStateCoordinator.updateWindow(at: index, with: updatedWindow)
            }
        case .noChange:
            break
        }

        if action == .minimize || action == .hide || action == .minimizeAllWindows {
            previewStateCoordinator.scheduleVisibilityStateSync(processIdentifier: window.app.processIdentifier)
        }

        if shouldRunInPlaceRefresh {
            scheduleInPlaceActionRefresh(
                for: window.app,
                fallbackWindow: window,
                forceImageRefresh: action == .openNewWindow,
                previousWindowIDs: action == .openNewWindow ? existingAppWindowIDs : nil,
                sourceWindowID: action == .openNewWindow ? window.id : nil
            )
        }

        if shouldForegroundMoveResize,
           actionConfirmedSuccess,
           WindowUtil.canBringWindowToFrontWithoutSpaceSwitch(window)
        {
            window.bringToFront()
        }

        if action.shouldForcePreviewCloseAfterAction(
            predictedTransition: forceImmediateCloseForFullscreenTransitionPreAction,
            hiddenStateBeforeAction: hiddenStateBeforeAction,
            result: result
        ) {
            onWindowTap?()
            return
        }

        guard shouldClosePreviews else { return }

        if action == .close || action.isQuitAction {
            scheduleFailedClosingFocusNotification(
                action: action,
                window: window,
                willQuitOnClose: willQuitOnClose
            )
            onWindowTap?()
            return
        }

        if !closeAfterSuccess {
            if action == .hide, case .noChange = result {
                return
            }
            onWindowTap?()
            return
        }

        if action == .minimize || action == .hide || action == .minimizeAllWindows {
            scheduleVisibilityDismissConfirmation(
                action: action,
                window: window,
                targetMinimizedState: expectedMinimizedState,
                targetHiddenState: expectedHiddenState,
                targetMinimizeAllState: expectedMinimizeAllState
            )
            return
        }

        if actionConfirmedSuccess {
            onWindowTap?()
            return
        }

        switch action {
        case .openNewWindow:
            scheduleNewWindowDismissConfirmation(
                window: window,
                previousWindowIDs: existingAppWindowIDs
            )
        case .close:
            if willQuitOnClose {
                scheduleAppTerminationDismissConfirmation(
                    window: window,
                    sourceAction: .close
                )
            } else if window.isWindowlessApp {
                scheduleCloseAllDismissConfirmation(
                    window: window,
                    sourceAction: .close
                )
            } else {
                scheduleWindowClosureDismissConfirmation(
                    window: window
                )
            }
        case .quit, .forceQuit:
            scheduleAppTerminationDismissConfirmation(
                window: window,
                sourceAction: action
            )
        case .closeAllWindows:
            scheduleCloseAllDismissConfirmation(
                window: window,
                sourceAction: .closeAllWindows
            )
        default:
            break
        }
    }

    private func scheduleFailedClosingFocusNotification(
        action: WindowAction,
        window: WindowInfo,
        willQuitOnClose: Bool
    ) {
        let app = window.app
        let pid = app.processIdentifier
        let windowID = window.id
        let isWindowless = window.isWindowlessApp

        startDeferredActionWatcher(
            pid: pid,
            action: action,
            purpose: "failed-focus"
        ) {
            var missingWindowConfirmations = 0
            var emptyWindowSetConfirmations = 0

            for delay in WindowAction.deferredConfirmationPollDelays {
                try? await Task.sleep(nanoseconds: delay)
                guard shouldRunDeferredWatchers else { return }

                if action.isQuitAction || willQuitOnClose {
                    if app.isTerminated || NSRunningApplication(processIdentifier: pid) == nil {
                        return
                    }
                    continue
                }

                await WindowUtil.updateNewWindowsForApp(app)
                guard shouldRunDeferredWatchers else { return }

                let cached = WindowUtil.readCachedWindows(for: pid).filter { !$0.isWindowlessApp }
                if isWindowless {
                    if cached.isEmpty {
                        emptyWindowSetConfirmations += 1
                        if emptyWindowSetConfirmations >= 2 {
                            return
                        }
                    } else {
                        emptyWindowSetConfirmations = 0
                    }
                    continue
                }

                let stillExists = cached.contains { $0.id == windowID && $0.app.processIdentifier == pid }
                if !stillExists {
                    missingWindowConfirmations += 1
                    if missingWindowConfirmations >= 2 {
                        return
                    }
                } else {
                    missingWindowConfirmations = 0
                }
            }

            guard shouldRunDeferredWatchers else { return }
            guard let runningApp = NSRunningApplication(processIdentifier: pid), !runningApp.isTerminated else { return }

            runningApp.activate(options: [.activateIgnoringOtherApps, .activateAllWindows])

            let cachedWindows = WindowUtil.readCachedWindows(for: pid).filter { !$0.isWindowlessApp }
            if !isWindowless, let exactMatch = cachedWindows.first(where: { $0.id == windowID }) {
                exactMatch.bringToFront()
            } else if let firstWindow = cachedWindows.first {
                firstWindow.bringToFront()
            }
        }
    }

    private func scheduleVisibilityDismissConfirmation(
        action: WindowAction,
        window: WindowInfo,
        targetMinimizedState: Bool?,
        targetHiddenState: Bool?,
        targetMinimizeAllState: Bool?
    ) {
        let app = window.app
        let pid = app.processIdentifier

        startDeferredActionWatcher(pid: pid, action: action) {
            for delay in WindowAction.deferredConfirmationPollDelays {
                try? await Task.sleep(nanoseconds: delay)
                guard shouldRunDeferredWatchers else { return }
                await WindowUtil.updateNewWindowsForApp(app)
                guard shouldRunDeferredWatchers else { return }

                var confirmed = false
                switch action {
                case .minimize:
                    if let targetMinimizedState {
                        confirmed = await window.readMinimizedState() == targetMinimizedState
                    }
                case .hide:
                    if let targetHiddenState {
                        confirmed = app.isHidden == targetHiddenState
                    }
                case .minimizeAllWindows:
                    if let targetMinimizeAllState {
                        let nonFullscreen = WindowUtil.readCachedWindows(for: pid).filter {
                            !$0.isWindowlessApp && $0.isFullscreen != true
                        }
                        if !nonFullscreen.isEmpty {
                            if targetMinimizeAllState {
                                confirmed = nonFullscreen.allSatisfy(\.isMinimized)
                            } else {
                                confirmed = nonFullscreen.allSatisfy { !$0.isMinimized }
                            }
                        }
                    }
                default:
                    break
                }

                guard !Task.isCancelled, shouldRunDeferredWatchers else { return }
                if confirmed {
                    onWindowTap?()
                    return
                }
            }
        }
    }

    private func scheduleInPlaceActionRefresh(
        for app: NSRunningApplication,
        fallbackWindow: WindowInfo,
        forceImageRefresh: Bool = false,
        previousWindowIDs: Set<CGWindowID>? = nil,
        sourceWindowID: CGWindowID? = nil
    ) {
        let pid = app.processIdentifier

        startDeferredRefreshTask(pid: pid, purpose: "in-place-action-refresh") {
            for delay in WindowAction.inPlaceRefreshDelays {
                try? await Task.sleep(nanoseconds: delay)
                guard !Task.isCancelled else { return }
                await WindowUtil.updateNewWindowsForApp(app)
                guard !Task.isCancelled else { return }
                if forceImageRefresh {
                    await WindowUtil.refreshCachedWindowImagesAfterOpenNewWindow(
                        for: pid,
                        previousWindowIDs: previousWindowIDs ?? [],
                        sourceWindowID: sourceWindowID
                    )
                    guard !Task.isCancelled else { return }
                }

                await MainActor.run {
                    refreshVisibleRowsForApp(app: app, fallbackWindow: fallbackWindow)
                    previewStateCoordinator.scheduleActiveFocusedWindowRefresh()
                }
            }
        }
    }

    private func refreshVisibleRowsForApp(app: NSRunningApplication, fallbackWindow: WindowInfo) {
        let pid = app.processIdentifier
        var replacement = WindowUtil.readCachedWindows(
            for: pid,
            sortedBy: dockPosition == .cmdTab ? .cmdTab : .dockPreview
        )
        let runningApp = NSRunningApplication(processIdentifier: pid)
        let canAddWindowlessEntry = (runningApp?.isTerminated == false)
        let windowlessApp = runningApp ?? app
        if !canAddWindowlessEntry {
            replacement = []
        } else {
            replacement = WindowUtil.collapseNativeTabsIfNeeded(replacement)
        }

        if dockPosition == .cmdTab {
            let hasOtherInstanceRows = previewStateCoordinator.windows.contains {
                !$0.isWindowlessApp &&
                    $0.app.processIdentifier != pid &&
                    $0.app.bundleIdentifier == windowlessApp.bundleIdentifier
            }
            replacement = canAddWindowlessEntry
                ? WindowUtil.cmdTabPreviewWindows(
                    from: replacement,
                    app: windowlessApp,
                    allowWindowlessPlaceholder: !hasOtherInstanceRows
                ) ?? []
                : []
            if replacement.isEmpty, !hasOtherInstanceRows {
                onWindowTap?()
                return
            }
        } else if previewStateCoordinator.windowSwitcherActive {
            if Defaults[.showWindowsFromCurrentSpaceOnlyInSwitcher] {
                replacement = WindowUtil.filterWindowsByCurrentSpace(replacement)
            }
            if Defaults[.showWindowsFromCurrentMonitorOnlyInSwitcher] {
                replacement = WindowUtil.filterWindowsByCurrentMonitor(replacement)
            }
            if !Defaults[.includeHiddenWindowsInSwitcher] {
                replacement = replacement.filter { !$0.isEffectivelyHiddenForUI && !$0.isMinimized }
            }
            if canAddWindowlessEntry, replacement.isEmpty, Defaults[.showWindowlessAppsInSwitcher] {
                replacement = [WindowInfo.windowlessEntry(for: windowlessApp)]
            }
        } else {
            if Defaults[.showWindowsFromCurrentSpaceOnly] {
                replacement = WindowUtil.filterWindowsByCurrentSpace(replacement)
            }
            if Defaults[.showWindowsFromCurrentMonitorOnly] {
                replacement = WindowUtil.filterWindowsByCurrentMonitor(replacement)
            }
            if !Defaults[.includeHiddenWindowsInDockPreview] {
                replacement = replacement.filter { !$0.isEffectivelyHiddenForUI && !$0.isMinimized }
            }
            if canAddWindowlessEntry, replacement.isEmpty, Defaults[.showWindowlessAppsInDockPreview] {
                replacement = [WindowInfo.windowlessEntry(for: windowlessApp)]
            }
        }

        let mergeResult = previewStateCoordinator.mergeRefreshedRowsForPID(
            pid,
            replacementRows: replacement,
            dockPosition: dockPosition,
            bestGuessMonitor: bestGuessMonitor,
            isMockPreviewActive: mockPreviewActive
        )
        if !mergeResult.didPublish,
           previewStateCoordinator.windows.contains(where: { $0.id == fallbackWindow.id && $0.app.processIdentifier == pid })
        {
            previewStateCoordinator.scheduleVisibilityStateSync(processIdentifier: pid)
            previewStateCoordinator.scheduleActiveFocusedWindowRefresh()
        }

        refreshDisplayedFullPreviewIfNeeded(sourceWindows: mergeResult.mergedWindows)
    }

    private func refreshDisplayedFullPreviewIfNeeded(sourceWindows: [WindowInfo]? = nil) {
        guard previewStateCoordinator.fullWindowPreviewActive else { return }
        guard usesHighlightAction, resolvedAppearance.previewHoverAction == .previewFullSize else { return }
        let windows = sourceWindows ?? previewStateCoordinator.windows
        let selectedIndex = previewStateCoordinator.currIndex
        guard selectedIndex >= 0, selectedIndex < windows.count else { return }
        let selectedWindow = windows[selectedIndex]
        guard !selectedWindow.isWindowlessApp else { return }

        SharedPreviewWindowCoordinator.activeInstance?.showWindow(
            appName: selectedWindow.app.localizedName ?? "Unknown",
            windows: [selectedWindow],
            mouseScreen: bestGuessMonitor,
            dockItemElement: nil,
            overrideDelay: true,
            centeredHoverWindowState: .fullWindowPreview
        )
    }

    private func scheduleAppTerminationDismissConfirmation(window: WindowInfo, sourceAction: WindowAction) {
        let pid = window.app.processIdentifier
        let app = window.app

        startDeferredActionWatcher(pid: pid, action: sourceAction) {
            for delay in WindowAction.deferredConfirmationPollDelays {
                try? await Task.sleep(nanoseconds: delay)
                guard shouldRunDeferredWatchers else { return }
                let appStillVisible = previewStateCoordinator.windows.contains { $0.app.processIdentifier == pid }
                if app.isTerminated || NSRunningApplication(processIdentifier: pid) == nil || !appStillVisible {
                    onWindowTap?()
                    return
                }
            }
        }
    }

    private func scheduleWindowClosureDismissConfirmation(window: WindowInfo) {
        let windowID = window.id
        let pid = window.app.processIdentifier
        let app = window.app

        startDeferredActionWatcher(pid: pid, action: .close) {
            for delay in WindowAction.deferredConfirmationPollDelays {
                try? await Task.sleep(nanoseconds: delay)
                guard shouldRunDeferredWatchers else { return }
                await WindowUtil.updateNewWindowsForApp(app)
                guard shouldRunDeferredWatchers else { return }
                let cached = WindowUtil.readCachedWindows(for: pid)
                let stillExists = cached.contains { $0.id == windowID && $0.app.processIdentifier == pid }
                let stillVisible = previewStateCoordinator.windows.contains { $0.id == windowID && $0.app.processIdentifier == pid }
                if !stillExists || !stillVisible {
                    onWindowTap?()
                    return
                }
            }
        }
    }

    private func scheduleCloseAllDismissConfirmation(window: WindowInfo, sourceAction: WindowAction) {
        let pid = window.app.processIdentifier
        let app = window.app

        startDeferredActionWatcher(pid: pid, action: sourceAction) {
            for delay in WindowAction.deferredConfirmationPollDelays {
                try? await Task.sleep(nanoseconds: delay)
                guard shouldRunDeferredWatchers else { return }
                await WindowUtil.updateNewWindowsForApp(app)
                guard shouldRunDeferredWatchers else { return }
                let cached = WindowUtil.readCachedWindows(for: pid).filter { !$0.isWindowlessApp }
                let visibleNonWindowlessCount = previewStateCoordinator.windows.filter { $0.app.processIdentifier == pid && !$0.isWindowlessApp }.count
                if cached.isEmpty || visibleNonWindowlessCount == 0 {
                    onWindowTap?()
                    return
                }
            }
        }
    }

    private func scheduleNewWindowDismissConfirmation(window: WindowInfo, previousWindowIDs: Set<CGWindowID>) {
        let pid = window.app.processIdentifier
        let app = window.app
        let originalWindowID = window.id
        let originalWindowTitle = window.windowName?.trimmingCharacters(in: .whitespacesAndNewlines)
        let hadNoTrackedWindowsBefore = previousWindowIDs.isEmpty

        startDeferredActionWatcher(pid: pid, action: .openNewWindow) {
            for delay in WindowAction.deferredConfirmationPollDelays {
                try? await Task.sleep(nanoseconds: delay)
                guard shouldRunDeferredWatchers else { return }
                await WindowUtil.updateNewWindowsForApp(app)
                guard shouldRunDeferredWatchers else { return }
                let cached = WindowUtil.readCachedWindows(for: pid).filter { !$0.isWindowlessApp }
                let currentIDs = Set(cached.map(\.id))
                let hasNewWindow = !currentIDs.subtracting(previousWindowIDs).isEmpty
                let hasUsableWindow = cached.contains { !$0.isMinimized && !$0.isEffectivelyHiddenForUI }
                let currentTitle = cached
                    .first(where: { $0.id == originalWindowID })?
                    .windowName?
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                let titleChanged = switch (originalWindowTitle, currentTitle) {
                case (nil, nil): false
                case (nil, let current?): !current.isEmpty
                case (let original?, nil): !original.isEmpty
                case let (original?, current?): original != current
                }
                let shouldTreatAsSuccess = hasNewWindow ||
                    titleChanged ||
                    (hadNoTrackedWindowsBefore && hasUsableWindow)

                if shouldTreatAsSuccess {
                    onWindowTap?()
                    return
                }
            }
        }
    }

    private func scheduleDockActionReconciliationIfNeeded(for app: NSRunningApplication) {
        guard !mockPreviewActive else { return }
        guard !previewStateCoordinator.windowSwitcherActive else { return }
        guard dockPosition != .cmdTab else { return }

        let pid = app.processIdentifier
        startDeferredRefreshTask(pid: pid, purpose: "dock-action-reconciliation") {
            for (index, delay) in WindowAction.reconciliationDelays.enumerated() {
                try? await Task.sleep(nanoseconds: delay)
                guard !Task.isCancelled else { return }

                await WindowUtil.updateNewWindowsForApp(app)
                guard !Task.isCancelled else { return }

                if index == 1 {
                    await WindowUtil.updateAllWindowsInCurrentSpace()
                    guard !Task.isCancelled else { return }
                }

                await MainActor.run {
                    DockObserver.activeInstance?.processSelectedDockItemChanged()
                }
            }
        }
    }

    private func checkForShakeGesture(currentPoint: CGPoint) -> Bool {
        let now = Date()
        guard now.timeIntervalSince(lastShakeCheck) > 0.05 else { return false }
        lastShakeCheck = now

        dragPoints.append(currentPoint)

        if dragPoints.count > 20 {
            dragPoints.removeFirst(dragPoints.count - 20)
        }

        guard dragPoints.count >= 8 else { return false }

        var directionChanges = 0
        var velocities: [(dx: CGFloat, dy: CGFloat)] = []

        for i in 1 ..< dragPoints.count {
            let prev = dragPoints[i - 1]
            let curr = dragPoints[i]
            let dx = curr.x - prev.x
            let dy = curr.y - prev.y
            velocities.append((dx: dx, dy: dy))
        }

        for i in 1 ..< velocities.count {
            let prev = velocities[i - 1]
            let curr = velocities[i]

            let significantX = abs(prev.dx) > 5 && abs(curr.dx) > 5
            let significantY = abs(prev.dy) > 5 && abs(curr.dy) > 5

            if (significantX && prev.dx.sign != curr.dx.sign) ||
                (significantY && prev.dy.sign != curr.dy.sign)
            {
                directionChanges += 1
            }
        }

        var totalDistance: CGFloat = 0
        for i in 1 ..< dragPoints.count {
            let prev = dragPoints[i - 1]
            let curr = dragPoints[i]
            let dx = curr.x - prev.x
            let dy = curr.y - prev.y
            totalDistance += sqrt(dx * dx + dy * dy)
        }

        let isShake = directionChanges >= 4 && totalDistance > 100

        if isShake {
            dragPoints.removeAll()
        }

        return isShake
    }

    private func filteredWindowIndices() -> [Int] {
        previewStateCoordinator.filteredWindowIndices()
    }

    private func createFlowItems(filteredIndices: [Int]) -> [FlowItem] {
        var allItems: [FlowItem] = []

        for index in filteredIndices {
            allItems.append(.window(index))
        }

        if embeddedContentType != .none {
            allItems.append(.embedded)
        }

        return allItems
    }

    private func createChunkedItems(filteredIndices: [Int], gridFlow: GridFlow) -> [[FlowItem]] {
        var itemsToProcess: [FlowItem] = []
        itemsToProcess.reserveCapacity(filteredIndices.count + (embeddedContentType != .none ? 1 : 0))
        for index in filteredIndices {
            itemsToProcess.append(.window(index))
        }
        if embeddedContentType != .none {
            itemsToProcess.append(.embedded)
        }

        let maxColumns = previewStateCoordinator.dimensionState.effectiveGridColumns
        var maxRows = previewStateCoordinator.dimensionState.effectiveGridRows

        guard maxColumns > 0, maxRows > 0 else {
            return itemsToProcess.isEmpty ? [[]] : [itemsToProcess]
        }

        if mockPreviewActive, previewStateCoordinator.windowSwitcherActive {
            maxRows = 1
        }

        let shouldReverse = (dockPosition == .bottom || dockPosition == .right) && !previewStateCoordinator.windowSwitcherActive

        let chunks = WindowPreviewHoverContainer.chunkArray(
            items: itemsToProcess,
            isHorizontal: gridFlow.laysOutItemsInRows,
            maxColumns: maxColumns,
            maxRows: maxRows,
            reverse: shouldReverse,
            fillToLimit: gridFlow.fillsLinesToLimit
        )

        return chunks.isEmpty ? [[]] : chunks
    }

    @ViewBuilder
    private func buildFlowItem(
        item: FlowItem,
        laysOutItemsInRows: Bool,
        currentMaxDimensionForPreviews: CGPoint,
        currentDimensionsMapForPreviews: [Int: WindowDimensions],
        filteredIndices: [Int],
        appearance: PreviewAppearanceSettings,
        currentSpaceNumbers: Set<Int>
    ) -> some View {
        switch item {
        case .embedded:
            let dims = currentDimensionsMapForPreviews[filteredIndices.first ?? 0]
            embeddedContentView()
                .padding(.trailing, usesCompactRows ? -compactEmbeddedContentOverflow : 0)
                .frame(
                    minWidth: usesCompactRows ? nil : (laysOutItemsInRows ? nil : dims?.size.width),
                    maxWidth: usesCompactRows ? appearance.compactModeWidth + compactEmbeddedContentOverflow : nil,
                    minHeight: laysOutItemsInRows ? (usesCompactRows ? nil : dims?.size.height) : nil
                )
                .fixedSize(horizontal: false, vertical: usesCompactRows)
                .id("\(appName)-embedded")
        case let .window(index):
            SelectionReader(selection: previewStateCoordinator.selection) { currIndex in
                windowFlowItem(
                    index: index,
                    currIndex: currIndex,
                    currentDimensionsMapForPreviews: currentDimensionsMapForPreviews,
                    appearance: appearance,
                    currentSpaceNumbers: currentSpaceNumbers
                )
            }
            .id("\(appName)-\(index)-\(previewStateCoordinator.pointerInteractionSessionID)")
        }
    }

    @ViewBuilder
    private func windowFlowItem(
        index: Int,
        currIndex: Int,
        currentDimensionsMapForPreviews: [Int: WindowDimensions],
        appearance: PreviewAppearanceSettings,
        currentSpaceNumbers: Set<Int>
    ) -> some View {
        let windows = previewStateCoordinator.windows
        if index < windows.count {
            let windowInfo = windows[index]

            // Compute live preview eligibility once
            let useLivePreview: Bool = {
                if mockPreviewActive { return false }

                // Check global and context-specific settings
                let windowSwitcherActive = previewStateCoordinator.windowSwitcherActive
                let livePreviewEnabledForContext = windowSwitcherActive ? enableLivePreviewForWindowSwitcher : enableLivePreviewForDock
                guard enableLivePreview, livePreviewEnabledForContext else { return false }

                // Can't use live preview for minimized/hidden windows
                guard !windowInfo.isMinimized, !windowInfo.isEffectivelyHiddenForUI else { return false }

                // Check scope-based eligibility for window switcher
                if windowSwitcherActive {
                    switch windowSwitcherLivePreviewScope {
                    case .allWindows:
                        return true
                    case .selectedWindowOnly:
                        return index == currIndex
                    case .selectedAppWindows:
                        guard currIndex >= 0, currIndex < windows.count else { return false }
                        let selectedBundleID = windows[currIndex].app.bundleIdentifier
                        return windowInfo.app.bundleIdentifier == selectedBundleID
                    }
                }

                return true
            }()

            let isSelected = index == currIndex
            let handleCardAction: (WindowAction) -> Void = { action in
                if mockPreviewActive {
                    handleWindowAction(action, at: index)
                    return
                }
                if action == .selectAllWindows {
                    if !mockPreviewActive { previewStateCoordinator.selectAllDisplayedWindows() }
                } else if action == .toggleWindowSelection {
                    if !mockPreviewActive { previewStateCoordinator.toggleCheckedWindow(windowInfo) }
                } else if !mockPreviewActive,
                          SharedPreviewWindowCoordinator.activeInstance?.performCheckedWindowAction(action, on: windowInfo) != nil
                {
                    return
                } else {
                    if action != .none { SharedPreviewWindowCoordinator.activeInstance?.cancelPreviewBatchAction() }
                    handleWindowAction(action, at: index)
                }
            }
            let presentation = PreviewCardPresentation.resolve(
                isWindowlessApp: windowInfo.isWindowlessApp,
                containerUsesCompactRows: usesCompactRows,
                showFullSizeWindowlessPreviews: appearance.showFullSizeWindowlessPreviews,
                compactWidth: appearance.compactModeWidth,
                previewWidth: appearance.previewWidth
            )

            switch presentation {
            case let .compact(compactRowWidth):
                WindowPreviewCompact(
                    windowInfo: windowInfo,
                    index: index,
                    dockPosition: dockPosition,
                    uniformCardRadius: uniformCardRadius,
                    handleWindowAction: handleCardAction,
                    isSelected: isSelected,
                    windowSwitcherActive: previewStateCoordinator.windowSwitcherActive,
                    mockPreviewActive: mockPreviewActive,
                    onTap: onWindowTap,
                    onHoverIndexChange: handleHoverIndexChange,
                    onDragHoverIndexChange: handleDragHoverIndexChange,
                    widthOverride: compactRowWidth,
                    appearance: appearance,
                    backgroundAppearance: backgroundAppearance,
                    focusedWindowID: previewStateCoordinator.focusedWindowID,
                    currentSpaceNumbers: currentSpaceNumbers,
                    spaceNumber: appearance.spaceNumberIndicatorPlacement == .onWindowPreviews ? windowInfo.spaceNumber : nil,
                    isChecked: previewStateCoordinator.selection.checkedWindows.membership.contains(PreviewWindowIdentity(windowInfo)),
                    dragSelection: appearance.enableWindowDragTiling && !mockPreviewActive ? previewStateCoordinator.selection : nil,
                    previewBodyDrag: mockPreviewActive || windowInfo.isWindowlessApp ? nil : previewDragGesture(for: windowInfo),
                    selectionInteraction: selectionInteraction(for: windowInfo)
                )
                .equatable()
            case .regular:
                WindowPreview(
                    windowInfo: windowInfo,
                    onTap: onWindowTap,
                    index: index,
                    dockPosition: dockPosition,
                    bestGuessMonitor: bestGuessMonitor,
                    uniformCardRadius: uniformCardRadius,
                    handleWindowAction: handleCardAction,
                    isSelected: isSelected,
                    windowSwitcherActive: previewStateCoordinator.windowSwitcherActive,
                    dimensions: resolvedDimensions(for: index, dimensionsMap: currentDimensionsMapForPreviews),
                    showAppIconOnly: effectiveShowAppIconOnly,
                    mockPreviewActive: mockPreviewActive,
                    onHoverIndexChange: handleHoverIndexChange,
                    onDragHoverIndexChange: handleDragHoverIndexChange,
                    useLivePreview: useLivePreview,
                    appearance: appearance,
                    backgroundAppearance: backgroundAppearance,
                    focusedWindowID: previewStateCoordinator.focusedWindowID,
                    currentSpaceNumbers: currentSpaceNumbers,
                    spaceNumber: appearance.spaceNumberIndicatorPlacement == .onWindowPreviews ? windowInfo.spaceNumber : nil,
                    isChecked: previewStateCoordinator.selection.checkedWindows.membership.contains(PreviewWindowIdentity(windowInfo)),
                    dragSelection: appearance.enableWindowDragTiling && !mockPreviewActive ? previewStateCoordinator.selection : nil,
                    previewBodyDrag: mockPreviewActive || windowInfo.isWindowlessApp ? nil : previewDragGesture(for: windowInfo),
                    selectionInteraction: selectionInteraction(for: windowInfo)
                )
                .equatable()
            }
        } else {
            EmptyView()
        }
    }

    private func shouldShowNoResultsView() -> Bool {
        let query = previewStateCoordinator.searchQuery
        return previewStateCoordinator.windowSwitcherActive &&
            !query.isEmpty &&
            filteredWindowIndices().isEmpty &&
            embeddedContentType == .none
    }

    private func noResultsView() -> some View {
        VStack(spacing: 16) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 48, weight: .light))
                .foregroundColor(.secondary)

            VStack(spacing: 4) {
                Text("No Results")
                    .font(.headline)
                    .foregroundColor(.primary)

                Text("No windows match your search")
                    .font(.subheadline)
                    .foregroundColor(.secondary)
            }
        }
        .frame(minWidth: usesCompactRows ? compactModeWidth : previewWidth, maxWidth: usesCompactRows ? compactModeWidth : previewWidth, minHeight: 120)
    }

    private func noEligibleWindowsView() -> some View {
        VStack(spacing: 16) {
            Image(systemName: "rectangle.stack.badge.minus")
                .font(.system(size: 48, weight: .light))
                .foregroundColor(.secondary)

            Text(String(localized: "No Eligible Windows", comment: "Empty Window Switcher scope state"))
                .font(.headline)
                .foregroundColor(.primary)
        }
        .frame(
            minWidth: usesCompactRows ? compactModeWidth : previewWidth,
            maxWidth: usesCompactRows ? compactModeWidth : previewWidth,
            minHeight: 120
        )
    }
}

enum PreviewHeaderLayout {
    static let labelSpacing: CGFloat = 6
    static let horizontalInset: CGFloat = 20
    static let minimumHeight: CGFloat = 24
    static let shadowedOuterOverflow: CGFloat = 11.5
    static let textFont = NSFont.preferredFont(forTextStyle: .body)
    static var textHeight: CGFloat { ceil(textFont.ascender - textFont.descender) }

    static func dismissalInsets(appHeaderStyle: AppNameStyle?, selectionSummaryStyle: AppNameStyle?) -> EdgeInsets {
        let inset = HoverContainerPadding.container
        return EdgeInsets(top: inset - (appHeaderStyle == .shadowed ? shadowedOuterOverflow : 0), leading: inset,
                          bottom: inset - (selectionSummaryStyle == .shadowed ? shadowedOuterOverflow : 0), trailing: inset)
    }

    static func constrainHeaderTop(_ origin: CGPoint, windowSize: CGSize, visibleFrame: CGRect, appHeaderStyle: AppNameStyle?) -> CGPoint {
        guard appHeaderStyle == .shadowed else { return origin }
        let topInset = dismissalInsets(appHeaderStyle: appHeaderStyle, selectionSummaryStyle: nil).top
        return CGPoint(x: origin.x, y: min(origin.y, visibleFrame.maxY + topInset - windowSize.height))
    }

    static func contentReservation(for style: AppNameStyle) -> CGFloat {
        switch style {
        case .default: 25
        case .popover: 30
        case .shadowed: 0
        }
    }

    static func alignment(for style: AppNameStyle, edge: VerticalEdge) -> Alignment {
        if edge == .top { return style == .popover ? .top : .topLeading }
        return style == .popover ? .bottom : .bottomLeading
    }
}

private struct PreviewHeader<Label: View, Actions: View>: View {
    let style: AppNameStyle
    let edge: VerticalEdge
    let backgroundAppearance: BackgroundAppearance
    let onHover: ((Bool) -> Void)?
    let label: Label
    let actions: Actions

    init(style: AppNameStyle, edge: VerticalEdge, backgroundAppearance: BackgroundAppearance,
         onHover: ((Bool) -> Void)? = nil, @ViewBuilder label: () -> Label, @ViewBuilder actions: () -> Actions)
    {
        self.style = style
        self.edge = edge
        self.backgroundAppearance = backgroundAppearance
        self.onHover = onHover
        self.label = label()
        self.actions = actions()
    }

    var body: some View {
        HStack(alignment: .center, spacing: style == .default ? nil : 2) {
            label.contentShape(Rectangle())
            actions.padding(.leading, 4)
        }
        .frame(minHeight: PreviewHeaderLayout.minimumHeight)
        .if(style == .popover) {
            $0.padding(.vertical, 5)
                .padding(.horizontal, 10)
                .dockStyle(backgroundAppearance: backgroundAppearance, cornerRadius: 10)
        }
        .contentShape(Rectangle())
        .if(style == .popover) { $0.contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous)) }
        .if(onHover != nil) { view in
            view.onContinuousHover { phase in
                switch phase {
                case .active: onHover?(true)
                case .ended: onHover?(false)
                }
            }
        }
        .if(style == .default) {
            $0.shadow(radius: 2)
                .globalPadding(edge == .top ? .top : .bottom, 12)
                .globalPadding(.leading, PreviewHeaderLayout.horizontalInset)
        }
        .if(style == .shadowed) {
            $0.padding(EdgeInsets(top: edge == .top ? -PreviewHeaderLayout.shadowedOuterOverflow : -1.5, leading: 15,
                                  bottom: edge == .top ? -1.5 : -PreviewHeaderLayout.shadowedOuterOverflow, trailing: 1.5))
        }
        .if(style == .popover) {
            $0.offset(y: (edge == .top ? -1 : 1) * PreviewHeaderLayout.contentReservation(for: style))
        }
    }
}

private struct PreviewHeaderTextShadow: ViewModifier {
    let labelWidth: CGFloat

    func body(content: Content) -> some View {
        content
            .appHeaderTextShadow()
            .background {
                ZStack {
                    MaterialBlurView(material: .hudWindow)
                        .mask {
                            Ellipse().fill(LinearGradient(colors: [.white, .white.opacity(0.35)],
                                                          startPoint: .top, endPoint: .bottom))
                        }
                        .blur(radius: 5)
                }
                .frame(width: labelWidth + 30)
            }
    }
}

private struct PreviewHeaderActionButton: View {
    let title: String
    let symbol: String
    let glyphs: Bool
    var helpTitle: String? = nil
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            if glyphs { Image(systemName: symbol) }
            else { Text(title).lineLimit(1) }
        }
        .font(.caption)
        .buttonStyle(AccentButtonStyle(small: true))
        .help(helpTitle ?? title)
        .accessibilityLabel(helpTitle ?? title)
        .fixedSize()
    }
}

private struct PreviewHeaderScrollRow<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        ScrollView(.horizontal, showsIndicators: true) { content.fixedSize() }
            .frame(height: PreviewHeaderLayout.minimumHeight)
    }
}

private struct PreviewSpaceFilterHeader: View {
    let label: String
    let number: Int
    let backgroundAppearance: BackgroundAppearance
    let clearFilter: () -> Void

    var body: some View {
        let message = String(localized: "Showing windows from \(label)")
        ViewThatFits(in: .horizontal) {
            header(message: message, glyphs: false)
            header(message: label, glyphs: false)
            header(message: label, glyphs: true)
            header(message: String(number), glyphs: true)
            header(message: nil, glyphs: true)
            PreviewHeader(style: .default, edge: .top, backgroundAppearance: backgroundAppearance) {
                PreviewHeaderScrollRow { clearButton(glyphs: true) }
            } actions: {}
        }
        .font(.body)
        .lineLimit(1)
        .frame(maxWidth: .infinity, alignment: .leading)
        .globalPadding(.trailing, PreviewHeaderLayout.horizontalInset)
        // Do not let informational header clicks activate the container's first app.
        .contentShape(Rectangle())
        .onTapGesture {}
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text(message))
    }

    private func header(message: String?, glyphs: Bool) -> some View {
        PreviewHeader(style: .default, edge: .top, backgroundAppearance: backgroundAppearance) {
            if let message {
                Text(message)
                    .fontWeight(.medium)
                    .fixedSize()
            }
        } actions: {
            clearButton(glyphs: glyphs)
        }
    }

    private func clearButton(glyphs: Bool) -> some View {
        PreviewHeaderActionButton(title: String(localized: "Show All"), symbol: "xmark.circle", glyphs: glyphs, action: clearFilter)
    }
}

private struct PreviewSelectionStrip: View {
    @ObservedObject var coordinator: PreviewStateCoordinator
    let style: AppNameStyle
    let backgroundAppearance: BackgroundAppearance

    private enum ButtonDisplay { case titles, tileGlyph, allGlyphs }

    private var hiddenCount: Int {
        let visible = Set(coordinator.filteredWindowIndices().map { PreviewWindowIdentity(coordinator.windows[$0]) })
        return coordinator.selection.checkedWindows.membership.subtracting(visible).count
    }

    private var selectedWindowPIDs: [pid_t] {
        coordinator.selection.checkedWindows.identities.map(\.pid)
    }

    var body: some View {
        ViewThatFits(in: .horizontal) {
            if coordinator.windowSwitcherActive {
                summary(showDescription: true, pids: selectedWindowPIDs)
            }
            summary(showDescription: true)
            summary(showDescription: false)
            summary(showDescription: false, buttons: .tileGlyph)
            summary(showDescription: false, buttons: .allGlyphs)
            PreviewHeader(style: style, edge: .bottom, backgroundAppearance: backgroundAppearance) {
                PreviewHeaderScrollRow {
                    HStack(spacing: PreviewHeaderLayout.labelSpacing) {
                        countLabel(showDescription: false)
                        summaryActions(buttons: .allGlyphs)
                    }
                }
            } actions: {}
                .font(.body)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: style == .popover ? .center : .leading)
        .globalPadding(.trailing, style == .popover ? 0 : PreviewHeaderLayout.horizontalInset)
    }

    private func summary(showDescription: Bool, buttons: ButtonDisplay = .titles, pids: [pid_t] = []) -> some View {
        PreviewHeader(style: style, edge: .bottom, backgroundAppearance: backgroundAppearance) {
            countLabel(showDescription: showDescription).fixedSize()
        } actions: {
            summaryActions(buttons: buttons, pids: pids)
        }
        .font(.body)
        .lineLimit(1)
    }

    private func summaryActions(buttons: ButtonDisplay, pids: [pid_t] = []) -> some View {
        HStack(spacing: PreviewHeaderLayout.labelSpacing) {
            selectionButtons(glyphs: buttons == .allGlyphs)
            Divider().frame(height: PreviewHeaderLayout.textHeight)
            PreviewHeaderActionButton(title: String(localized: "Tile Windows"), symbol: WindowAction.autoTileSelectedWindows.iconName, glyphs: buttons != .titles) {
                SharedPreviewWindowCoordinator.activeInstance?.tileSelectionSummaryWindows()
            }
            if !pids.isEmpty {
                PreviewSelectedAppIcons(pids: pids, font: PreviewHeaderLayout.textFont)
                    .frame(minWidth: 0, idealWidth: 0, maxWidth: .infinity)
                    .frame(height: PreviewHeaderLayout.textHeight)
                    .layoutPriority(-1)
            }
        }
    }

    @ViewBuilder
    private func countLabel(showDescription: Bool) -> some View {
        let label = showDescription ? String(localized: "\(coordinator.checkedWindowCount) selected") : coordinator.checkedWindowCount.formatted()
        HStack(spacing: PreviewHeaderLayout.labelSpacing) {
            Text(label)
                .fontWeight(.medium)
                .if(style == .shadowed) {
                    $0.modifier(PreviewHeaderTextShadow(labelWidth: measureString(label, fontSize: 14).width))
                }
            if showDescription, hiddenCount > 0 {
                let outsideLabel = String(localized: "\(hiddenCount) outside view")
                Text(outsideLabel)
                    .foregroundStyle(.secondary)
                    .if(style == .shadowed) {
                        $0.modifier(PreviewHeaderTextShadow(labelWidth: measureString(outsideLabel, fontSize: 14).width))
                    }
            }
        }
    }

    @ViewBuilder
    private func selectionButtons(glyphs: Bool) -> some View {
        Group {
            PreviewHeaderActionButton(title: String(localized: "Select All"), symbol: WindowAction.selectAllWindows.iconName, glyphs: glyphs) {
                coordinator.selectAllDisplayedWindows()
            }
            PreviewHeaderActionButton(title: String(localized: "Clear Selection"), symbol: "xmark.circle", glyphs: glyphs) {
                coordinator.clearCheckedWindows()
            }
        }
    }
}

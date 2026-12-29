import ApplicationServices
import Carbon
import Cocoa
import Defaults

// AXObserver callback for Cmd+Tab switcher changes
func handleCmdTabSwitcherNotification(observer: AXObserver, element _: AXUIElement, notificationName: CFString, context: UnsafeMutableRawPointer?) {
    DispatchQueue.main.async {
        guard DockObserver.activeInstance?.cmdTabObserver === observer else { return }
        DockObserver.activeInstance?.processCmdTabSwitcherEvent(notificationName)
    }
}

extension DockObserver {
    // MARK: - Cmd+Tab Switcher Monitoring

    func teardownCmdTabObserver() {
        cmdTabDiscoveryTask?.cancel()
        cmdTabDiscoveryTask = nil
        cmdTabSelectionRetryWorkItem?.cancel()
        cmdTabSelectionRetryWorkItem = nil
        cmdTabSelectionGeneration &+= 1
        if let observer = cmdTabObserver {
            CFRunLoopRemoveSource(CFRunLoopGetCurrent(), AXObserverGetRunLoopSource(observer), .commonModes)
        }
        cmdTabObserver = nil
        cmdTabSwitcherElement = nil
        cmdTabRows = nil
        stopCmdTabPolling()
        DockObserver.isCmdTabSwitcherActive = false

        cmdTabSelection.reset()
        if DockObserver.isCmdTabSearchSession { endCmdTabSearchSession() }
    }

    func endCmdTabSearchSession(keepSwallowingKeys: Bool = false) {
        let preview = previewCoordinator
        let nativeSessionGeneration = DockObserver.cmdTabNativeSessionGeneration
        if !keepSwallowingKeys { DockObserver.isCmdTabSearchSession = false }
        Task { @MainActor in
            guard nativeSessionGeneration == DockObserver.cmdTabNativeSessionGeneration else { return }
            guard preview.customOriginProvider != nil else { return }
            preview.hideWindow()
        }
    }

    // MARK: - On-Demand Polling (Event-Driven)

    func startCmdTabPolling() {
        guard Defaults[.enableCmdTabEnhancements] else { return }
        guard cmdTabObserver == nil else { return }

        attemptCmdTabSubscription()

        if cmdTabObserver == nil {
            scheduleCmdTabPolling()
        }
    }

    private func scheduleCmdTabPolling() {
        guard Defaults[.enableCmdTabEnhancements], cmdTabObserver == nil, cmdTabPollingTimer == nil else { return }

        cmdTabPollingTimer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] timer in
            guard let self else {
                timer.invalidate()
                return
            }
            attemptCmdTabSubscription()

            if cmdTabObserver != nil {
                timer.invalidate()
                cmdTabPollingTimer = nil
            }
        }
    }

    func stopCmdTabPolling() {
        cmdTabPollingTimer?.invalidate()
        cmdTabPollingTimer = nil
    }

    private func attemptCmdTabSubscription() {
        guard let dockApp = DockUtils.runningDock else {
            return
        }

        let dockAppPID = dockApp.processIdentifier
        let dockAppElement = AXUIElementCreateApplication(dockAppPID)

        guard let processSwitcherList = findCmdTabSwitcherElement(in: dockAppElement) else {
            return
        }

        stopCmdTabPolling()
        subscribeToProcessSwitcher(processSwitcherList: processSwitcherList, dockAppPID: dockAppPID)
        processCmdTabSwitcherChanged()
    }

    private func subscribeToProcessSwitcher(processSwitcherList: AXUIElement, dockAppPID: pid_t) {
        if cmdTabObserver != nil {
            teardownCmdTabObserver()
        }
        if previewCoordinator.customOriginProvider != nil { previewCoordinator.hideWindow() }
        DockObserver.cmdTabStateLock.withLock {
            DockObserver.cmdTabGeneration &+= 1
            DockObserver.cmdTabSearching = false
        }
        cmdTabSwitcherElement = processSwitcherList

        guard AXObserverCreate(dockAppPID, handleCmdTabSwitcherNotification, &cmdTabObserver) == .success,
              let cmdTabObserver
        else {
            return
        }

        do {
            try processSwitcherList.subscribeToNotification(cmdTabObserver, kAXSelectedChildrenChangedNotification as String) {
                CFRunLoopAddSource(CFRunLoopGetCurrent(), AXObserverGetRunLoopSource(cmdTabObserver), .commonModes)
            }
            try processSwitcherList.subscribeToNotification(cmdTabObserver, kAXUIElementDestroyedNotification as String)
            DockObserver.isCmdTabSwitcherActive = true
            previewCoordinator.releaseDockReveal()
        } catch {
            CFRunLoopRemoveSource(CFRunLoopGetCurrent(), AXObserverGetRunLoopSource(cmdTabObserver), .commonModes)
            self.cmdTabObserver = nil
            DockObserver.isCmdTabSwitcherActive = false
            scheduleCmdTabPolling()
            DebugLogger.log("DockObserver+CmdTab", details: "Failed to subscribe to Cmd+Tab switcher: \(error)")
        }
    }

    func processCmdTabSwitcherEvent(_ notification: CFString) {
        guard Defaults[.enableCmdTabEnhancements] else { return }

        let notif = notification as String

        if notif == (kAXSelectedChildrenChangedNotification as String) {
            processCmdTabSwitcherChanged()
            return
        }

        if notif == (kAXUIElementDestroyedNotification as String) {
            teardownCmdTabObserver()
            return
        }
    }

    func processCmdTabSwitcherChanged() {
        cmdTabSelectionGeneration &+= 1
        let generation = cmdTabSelectionGeneration
        cmdTabDiscoveryTask?.cancel()
        cmdTabDiscoveryTask = nil
        cmdTabSelectionRetryWorkItem?.cancel()
        cmdTabSelectionRetryWorkItem = nil

        processCmdTabSwitcherChanged(generation: generation, retrySelectionLookup: true)
    }

    private func processCmdTabSwitcherChanged(generation: UInt, retrySelectionLookup: Bool) {
        guard generation == cmdTabSelectionGeneration else { return }
        guard Defaults[.enableCmdTabEnhancements] else { return }

        if DockObserver.isCmdTabSearchSession {
            reflectNativeSelectionIntoSearchSession()
            return
        }

        guard let dockApp = DockUtils.runningDock else {
            return
        }

        let dockAppElement = AXUIElementCreateApplication(dockApp.processIdentifier)

        guard let selectedItem = getSelectedCmdTabItem(dockElement: dockAppElement) else {
            if retrySelectionLookup {
                scheduleCmdTabSelectionRetry(generation: generation)
            } else if generation == cmdTabSelectionGeneration {
                previewCoordinator.hideWindow()
            }
            return
        }

        let appCandidates = cmdTabApplicationCandidates(
            resolvedApp: selectedItem.app,
            bundleIdentifier: selectedItem.bundleId ?? selectedItem.app?.bundleIdentifier,
            title: selectedItem.title
        )
        guard let resolvedApp = preferredCmdTabApplication(from: appCandidates) else {
            previewCoordinator.hideWindow()
            return
        }
        let appName = resolvedApp.localizedName ?? selectedItem.title ?? "Unknown"
        let bundleId = resolvedApp.bundleIdentifier ?? selectedItem.bundleId

        let cachedSource = appCandidates.flatMap {
            WindowUtil.readCachedWindows(for: $0.processIdentifier, sortedBy: .cmdTab)
        }
        let cachedWindows = WindowUtil.cmdTabPreviewWindows(
            from: WindowUtil.sortWindows(WindowUtil.collapseNativeTabsIfNeeded(cachedSource), for: .cmdTab),
            app: resolvedApp
        )

        let elementPos = try? selectedItem.element.position()
        let bestScreen = if let elementPos { NSScreen.screenFromQuartzPoint(elementPos) } else { NSScreen.main! }
        let selectedElement = selectedItem.element

        Task { @MainActor [weak self] in
            guard let self else { return }
            guard generation == cmdTabSelectionGeneration,
                  DockObserver.isCmdTabSwitcherActive, !DockObserver.isCmdTabSearchSession,
                  isCurrentCmdTabSelection(selectedElement)
            else { return }

            guard let cachedWindows else {
                previewCoordinator.hideWindow()
                return
            }

            let initialIndex = Defaults[.cmdTabAutoSelectFirstWindow] ? 0 : nil
            previewCoordinator.showWindow(
                appName: appName,
                windows: cachedWindows,
                mouseLocation: DockObserver.getMousePosition(),
                mouseScreen: bestScreen,
                dockItemElement: selectedItem.element,
                overrideDelay: true,
                centeredHoverWindowState: .none,
                onWindowTap: { [weak self] in
                    self?.hideWindowAndResetLastApp()
                },
                bundleIdentifier: bundleId,
                bypassDockMouseValidation: true,
                dockPositionOverride: .cmdTab,
                initialIndex: initialIndex
            )
        }

        if !appCandidates.isEmpty {
            let displayedPID = cachedWindows?.first?.app.processIdentifier ?? resolvedApp.processIdentifier
            let screenOrigin = bestScreen.frame.origin

            cmdTabDiscoveryTask = Task.detached { [weak self] in
                var discoveredWindows: [WindowInfo] = []
                var completedDiscovery = false
                for app in appCandidates {
                    guard !Task.isCancelled else { return }
                    do {
                        let appWindows = try await WindowUtil.getActiveWindows(
                            of: app,
                            context: .cmdTab,
                            ignoreSingleWindowFilter: true
                        )
                        discoveredWindows.append(contentsOf: appWindows)
                        completedDiscovery = true
                    } catch {
                        DebugLogger.log("DockObserver+CmdTab", details: "Failed to fetch windows for \(app.localizedName ?? "Unknown"): \(error)")
                    }
                }
                guard completedDiscovery, !Task.isCancelled else { return }

                let freshWindows = WindowUtil.cmdTabPreviewWindows(
                    from: WindowUtil.sortWindows(discoveredWindows, for: .cmdTab),
                    app: resolvedApp
                )

                await MainActor.run { [weak self] in
                    guard let self else { return }
                    guard generation == cmdTabSelectionGeneration,
                          DockObserver.isCmdTabSwitcherActive, !DockObserver.isCmdTabSearchSession,
                          isCurrentCmdTabSelection(selectedElement)
                    else { return }
                    guard let screen = screenOrigin.screen() else { return }

                    let didMerge = previewCoordinator.mergeWindowsIfNeeded(
                        displayedPID,
                        windows: freshWindows ?? [],
                        dockPosition: .cmdTab,
                        bestGuessMonitor: screen
                    )
                    if let freshWindows, !didMerge {
                        let initialIndex = Defaults[.cmdTabAutoSelectFirstWindow] ? 0 : nil
                        previewCoordinator.showWindow(
                            appName: appName,
                            windows: freshWindows,
                            mouseLocation: DockObserver.getMousePosition(),
                            mouseScreen: screen,
                            dockItemElement: selectedElement,
                            overrideDelay: true,
                            centeredHoverWindowState: .none,
                            onWindowTap: { [weak self] in
                                self?.hideWindowAndResetLastApp()
                            },
                            bundleIdentifier: bundleId,
                            bypassDockMouseValidation: true,
                            dockPositionOverride: .cmdTab,
                            initialIndex: initialIndex
                        )
                    } else if didMerge, freshWindows == nil {
                        previewCoordinator.hideWindow()
                    }
                    if generation == cmdTabSelectionGeneration {
                        cmdTabDiscoveryTask = nil
                    }
                    DebugLogger.log("WindowRefresh", details: "Cmd+Tab final merge, PID: \(displayedPID), windows: \(freshWindows?.count ?? 0), merged: \(didMerge)")
                }
            }
        }
    }

    private func scheduleCmdTabSelectionRetry(generation: UInt) {
        cmdTabSelectionRetryWorkItem?.cancel()
        let workItem = DispatchWorkItem { [weak self] in
            guard let self, generation == cmdTabSelectionGeneration else { return }
            cmdTabSelectionRetryWorkItem = nil
            processCmdTabSwitcherChanged(generation: generation, retrySelectionLookup: false)
        }
        cmdTabSelectionRetryWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05, execute: workItem)
    }

    private func isCurrentCmdTabSelection(_ expectedElement: AXUIElement) -> Bool {
        guard let dockApp = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first else {
            return false
        }
        let dockElement = AXUIElementCreateApplication(dockApp.processIdentifier)
        guard let selectedItem = getSelectedCmdTabItem(dockElement: dockElement) else { return false }
        return CFEqual(selectedItem.element, expectedElement)
    }

    func selectedCmdTabApplications() -> [NSRunningApplication] {
        guard let dockApp = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first else {
            return []
        }

        let dockAppElement = AXUIElementCreateApplication(dockApp.processIdentifier)
        guard let selectedItem = getSelectedCmdTabItem(dockElement: dockAppElement) else {
            return []
        }

        let candidates = cmdTabApplicationCandidates(
            resolvedApp: selectedItem.app,
            bundleIdentifier: selectedItem.bundleId ?? selectedItem.app?.bundleIdentifier,
            title: selectedItem.title
        )
        guard let preferred = preferredCmdTabApplication(from: candidates) else { return [] }
        return [preferred] + candidates.filter { $0.processIdentifier != preferred.processIdentifier }
    }

    // MARK: - Cmd+Tab Session State

    /// Cached state tracking whether the Cmd+Tab switcher is currently active.
    /// Updated by the AXObserver when the switcher appears/disappears.
    private static let cmdTabStateLock = NSLock()
    private static var cmdTabSearching = false
    private static var cmdTabGeneration: UInt = 0
    static var isCmdTabSearchSession: Bool {
        get { cmdTabStateLock.withLock { cmdTabSearching } }
        set { cmdTabStateLock.withLock { cmdTabSearching = newValue } }
    }

    static var cmdTabNativeSessionGeneration: UInt {
        cmdTabStateLock.withLock { cmdTabGeneration }
    }

    private static var cmdTabSwitcherActive = false
    static var isCmdTabSwitcherActive: Bool {
        get {
            cmdTabStateLock.lock()
            defer { cmdTabStateLock.unlock() }
            return cmdTabSwitcherActive
        }
        set {
            cmdTabStateLock.lock()
            cmdTabSwitcherActive = newValue
            cmdTabStateLock.unlock()
        }
    }

    private func cmdTabApplicationCandidates(
        resolvedApp: NSRunningApplication?,
        bundleIdentifier: String?,
        title: String?
    ) -> [NSRunningApplication] {
        var candidates: [NSRunningApplication] = []

        if let resolvedApp, !resolvedApp.isTerminated {
            candidates.append(resolvedApp)
        }
        if let bundleIdentifier, !bundleIdentifier.isEmpty {
            candidates.append(contentsOf: NSRunningApplication.runningApplications(withBundleIdentifier: bundleIdentifier))
        } else if let title, !title.isEmpty {
            candidates.append(contentsOf: cmdTabApplications(matching: title))
        }

        var seenPIDs = Set<pid_t>()
        return candidates.filter {
            !$0.isTerminated && $0.activationPolicy == .regular && seenPIDs.insert($0.processIdentifier).inserted
        }
    }

    private func preferredCmdTabApplication(from candidates: [NSRunningApplication]) -> NSRunningApplication? {
        candidates.first {
            !WindowUtil.readCachedWindows(for: $0.processIdentifier, sortedBy: .cmdTab).isEmpty
        } ?? candidates.first
    }

    private func cmdTabApplications(matching title: String) -> [NSRunningApplication] {
        let normalizedTitle = normalizedCmdTabAppName(title)
        guard !normalizedTitle.isEmpty else { return [] }

        let namedApps = NSWorkspace.shared.runningApplications.filter {
            $0.activationPolicy == .regular && !($0.localizedName ?? "").isEmpty
        }
        let exactMatches = namedApps.filter {
            normalizedCmdTabAppName($0.localizedName ?? "") == normalizedTitle
        }
        if !exactMatches.isEmpty {
            return unambiguousCmdTabApplicationGroup(exactMatches)
        }

        let fuzzyMatches = namedApps.filter {
            let appName = normalizedCmdTabAppName($0.localizedName ?? "")
            return appName.contains(normalizedTitle) || normalizedTitle.contains(appName)
        }
        return unambiguousCmdTabApplicationGroup(fuzzyMatches)
    }

    private func normalizedCmdTabAppName(_ name: String) -> String {
        name.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }

    private func unambiguousCmdTabApplicationGroup(_ apps: [NSRunningApplication]) -> [NSRunningApplication] {
        let identities = Set(apps.map {
            $0.bundleIdentifier ?? "pid:\($0.processIdentifier)"
        })
        return identities.count == 1 ? apps : []
    }

    private func getSelectedCmdTabItem(dockElement: AXUIElement) -> (element: AXUIElement, app: NSRunningApplication?, bundleId: String?, title: String?)? {
        guard let appSwitcherElement = findCmdTabSwitcherElement(in: dockElement) else {
            return nil
        }

        var selectedChildren: CFTypeRef?
        let result = AXUIElementCopyAttributeValue(appSwitcherElement, kAXSelectedChildrenAttribute as CFString, &selectedChildren)

        if result == .success,
           let selectedArray = selectedChildren as? [AXUIElement],
           let selectedElement = selectedArray.first
        {
            let resolved = resolveCmdTabRow(selectedElement)
            return (element: selectedElement, app: resolved.app, bundleId: resolved.bundleId, title: resolved.title)
        }

        return nil
    }

    private func resolveCmdTabRow(_ element: AXUIElement) -> (app: NSRunningApplication?, bundleId: String?, title: String?) {
        var resolvedApp: NSRunningApplication?
        var resolvedBundleId: String?
        var resolvedTitle: String?

        if let appURL = try? element.attribute(kAXURLAttribute as String, NSURL.self)?.absoluteURL,
           let bundle = Bundle(url: appURL),
           let bundleIdentifier = bundle.bundleIdentifier
        {
            resolvedBundleId = bundleIdentifier
            resolvedApp = LauncherShortcutResolver.runningApplications(forBundleAt: appURL, bundleIdentifier: bundleIdentifier).first
        }

        if resolvedApp == nil {
            do {
                if let title = try element.title(), !title.isEmpty {
                    resolvedTitle = title
                    resolvedApp = preferredCmdTabApplication(from: cmdTabApplications(matching: title))
                    if resolvedBundleId == nil { resolvedBundleId = resolvedApp?.bundleIdentifier }
                }
            } catch {
                // ignore
            }
        }

        return (app: resolvedApp, bundleId: resolvedBundleId, title: resolvedTitle)
    }

    func cmdTabSwitcherFrame() -> CGRect? {
        cmdTabSwitcherElement.flatMap { ActiveAppIndicatorDockDetection.appKitFrame(of: $0) }
    }

    func selectedCmdTabPID() -> pid_t? {
        guard let dockApp = DockUtils.runningDock else { return nil }
        let item = getSelectedCmdTabItem(dockElement: AXUIElementCreateApplication(dockApp.processIdentifier))
        return item?.app?.processIdentifier
    }

    func reflectNativeSelectionIntoSearchSession() {
        let generation = DockObserver.cmdTabNativeSessionGeneration
        Task { @MainActor [weak self] in
            guard generation == DockObserver.cmdTabNativeSessionGeneration else { return }
            self?.applyNativeSelectionToSearchPanel()
        }
    }

    @MainActor
    func applyNativeSelectionToSearchPanel() {
        guard DockObserver.isCmdTabSearchSession, previewCoordinator.customOriginProvider != nil,
              let pid = selectedCmdTabPID(),
              cmdTabSelection.nativeSelectionChanged(to: pid) else { return }
        let coordinator = previewCoordinator.windowSwitcherCoordinator
        coordinator.setIndex(to: coordinator.firstSearchIndex(forPID: pid) ?? -1)
    }

    func selectCmdTabRow(for app: NSRunningApplication) {
        let appPID = app.processIdentifier
        guard DockObserver.isCmdTabSwitcherActive,
              let appSwitcherElement = cmdTabSwitcherElement,
              cmdTabSelection.needsWrite(for: appPID)
        else { return }

        func row(in rows: [CmdTabRow]) -> AXUIElement? {
            rows.first { $0.pid == appPID }?.element
                ?? rows.first { row in
                    guard let bundleId = app.bundleIdentifier, let rowBundle = row.bundleId else { return false }
                    return rowBundle.caseInsensitiveCompare(bundleId) == .orderedSame
                }?.element
        }

        var target = cmdTabRows.flatMap(row(in:))
        if target == nil {
            let rows = ((try? appSwitcherElement.children()) ?? []).map { element in
                let resolved = resolveCmdTabRow(element)
                return CmdTabRow(element: element, pid: resolved.app?.processIdentifier, bundleId: resolved.bundleId)
            }
            cmdTabRows = rows
            target = row(in: rows)
        }
        guard let target else {
            DebugLogger.log("CmdTabSelection", details: "no matching row found")
            return
        }

        var setResult = AXUIElementSetAttributeValue(appSwitcherElement, kAXSelectedChildrenAttribute as CFString, [target] as NSArray)
        if setResult != .success {
            setResult = AXUIElementSetAttributeValue(target, kAXSelectedAttribute as CFString, kCFBooleanTrue)
        }
        if setResult != .success {
            DebugLogger.log("CmdTabSelection", details: "Failed to move native Cmd+Tab selection (AXError \(setResult.rawValue))")
            cmdTabSelection.writeFailed()
            return
        }
        cmdTabSelection.markInSync(with: appPID)
    }

    private func findCmdTabSwitcherElement(in dockElement: AXUIElement) -> AXUIElement? {
        do {
            let children = try dockElement.children() ?? []

            for child in children {
                let subrole = try? child.subrole()
                if let subrole, subrole == "AXProcessSwitcherList" {
                    return child
                }

                if let found = findCmdTabSwitcherElement(in: child) {
                    return found
                }
            }
        } catch {
            // Element might not be accessible
        }

        return nil
    }
}

struct CmdTabRow {
    let element: AXUIElement
    let pid: pid_t?
    let bundleId: String?
}

struct CmdTabSelectionTracker: Equatable {
    private(set) var lastSyncedPID: pid_t?
    private(set) var userMoveGeneration = 0
    private(set) var writesDisabled = false

    mutating func nativeSelectionChanged(to pid: pid_t) -> Bool {
        guard pid != lastSyncedPID else { return false }
        userMoveGeneration += 1
        lastSyncedPID = pid
        return true
    }

    func needsWrite(for pid: pid_t?) -> Bool {
        guard !writesDisabled else { return false }
        guard let pid else { return true }
        return pid != lastSyncedPID
    }

    mutating func markInSync(with pid: pid_t?) { lastSyncedPID = pid }
    mutating func writeFailed() { writesDisabled = true }
    mutating func reset() {
        let next = userMoveGeneration + 1
        self = CmdTabSelectionTracker()
        userMoveGeneration = next
    }
}

enum CmdTabSearchLayout {
    static let barHeight = SearchWindow.reservedHeight
    static let topGap: CGFloat = 8
    static let stripGap: CGFloat = 12
    static let minimumHeight: CGFloat = 120

    static func panelTop(in visibleFrame: CGRect) -> CGFloat {
        visibleFrame.maxY - barHeight - topGap
    }

    static func origin(for size: CGSize, in visibleFrame: CGRect) -> CGPoint {
        CGPoint(
            x: max(visibleFrame.minX, min(visibleFrame.midX - size.width / 2, visibleFrame.maxX - size.width)),
            y: max(visibleFrame.minY, panelTop(in: visibleFrame) - size.height)
        )
    }

    static func heightBudget(in visibleFrame: CGRect, stripTop: CGFloat) -> CGFloat {
        max(panelTop(in: visibleFrame) - (stripTop + stripGap), minimumHeight)
    }
}

enum CmdTabSessionKey {
    enum Disposition: Equatable {
        case escape
        case passToSystem
        case consume
    }

    static func disposition(forKeyCode keyCode: Int64) -> Disposition {
        switch keyCode {
        case Int64(kVK_Escape): .escape
        case Int64(kVK_Tab), Int64(kVK_ANSI_Grave): .passToSystem
        default: .consume
        }
    }
}

import AppKit
import ApplicationServices
import Carbon.HIToolbox.Events

final class WindowGestureExecutor {
    private let queue = DispatchQueue(label: "com.ethanbills.DockDoor.windowGestures.actions", qos: .userInteractive)
    private let registry = WindowSnapRegistry.shared
    private var pending: [(WindowGestureCommand, WindowGestureZone, CGPoint)] = []

    func perform(_ command: WindowGestureCommand, zone: WindowGestureZone, cursor: CGPoint, feedback: ActionFeedbackHandle? = nil) {
        switch command {
        case .switchApp, .openSwitcher: break
        default:
            Task.detached(priority: .userInitiated) { [self] in await run(command, zone: zone, cursor: cursor, feedback: feedback) }
            return
        }
        queue.async { [self] in
            pending.append((command, zone, cursor))
            if pending.count == 1 { runNext() }
        }
    }

    private func runNext() {
        guard let (command, zone, cursor) = pending.first else { return }
        Task.detached(priority: .userInitiated) { [self] in
            await run(command, zone: zone, cursor: cursor)
            queue.async { [self] in
                pending.removeFirst()
                runNext()
            }
        }
    }

    private func run(_ command: WindowGestureCommand, zone: WindowGestureZone, cursor: CGPoint, feedback: ActionFeedbackHandle? = nil) async {
        defer { feedback?.finishRemaining(Task.isCancelled ? .cancelled : .failed) }
        let reservesWindow = switch command {
        case .switchApp, .openSwitcher: false
        default: true
        }
        if reservesWindow, WindowActionRequest.current == nil, let window = zone.window {
            let apps: Set<pid_t>
            let terminal: Bool
            switch command {
            case let .window(action):
                apps = action.isAppWidePreviewAction ? [window.app.processIdentifier] : []
                terminal = action == .close || action.isQuitAction
            case .closeTab: apps = []; terminal = true
            default: apps = []; terminal = false
            }
            _ = await WindowActionRequest.run([PreviewWindowIdentity(window)], apps: apps, protect: terminal) { _ in
                await self.run(command, zone: zone, cursor: cursor, feedback: feedback)
            }
            return
        }
        switch command {
        case let .window(action):
            guard let window = zone.window else { return }
            if action == .minimize { await minimize(window, feedback: feedback) }
            else if action.positionRect != nil { await perform(action, on: window, feedback: feedback) }
            else if action.usesConfirmedSingleWindowAction(on: window) {
                let result = await WindowUtil.performPreviewBatchAction(action, on: [window], allowFullscreenEntry: action == .toggleFullScreen, feedback: feedback)
                if !Task.isCancelled, !result.succeeded.isEmpty,
                   action == .openAppWindow || (action == .hide && window.isHidden)
                { _ = await window.bringToFrontConfirmed() }
            } else { await perform(action, on: window, feedback: feedback) }
        case .closeTab:
            let accepted = await closeTab(in: zone)
            feedback?.finishRemaining(Task.isCancelled ? .cancelled : (accepted ? .requested : .failed))
        case .minimizeFrontWindow:
            guard let app = zone.app, let window = frontWindow(of: app) else { return }
            feedback?.setTargets([window])
            await minimize(window, feedback: feedback)
        case .restoreLastMinimized:
            guard let app = zone.app else { return }
            await restoreLastMinimized(of: app, feedback: feedback)
        case .quitApp:
            if let app = zone.app {
                let window = WindowInfo.windowlessEntry(for: app)
                feedback?.setTargets([window])
                _ = await WindowUtil.performPreviewBatchAction(.quit, on: [window], feedback: feedback)
            }
        case let .switchApp(forward):
            await switchApp(forward: forward)
        case .openSwitcher:
            break
        case .minimizeAllOnDisplay:
            await minimizeAll(on: NSScreen.screenFromQuartzPoint(cursor), feedback: feedback)
        case .restoreAllOnDisplay:
            await restoreAll(on: NSScreen.screenFromQuartzPoint(cursor), feedback: feedback)
        }
    }

    // MARK: - Windows

    @MainActor
    private func perform(_ action: WindowAction, on window: WindowInfo, feedback: ActionFeedbackHandle?) async {
        let identity = PreviewWindowIdentity(window)
        guard !Task.isCancelled, WindowActionRequest.current?.contains(identity) == true else { return }
        if action == .center {
            let restoreSize = await registry.liveRecord(for: window)?.restoreFrame.size
            guard !Task.isCancelled, WindowActionRequest.current?.contains(identity) == true else { return }
            registry.remove(PreviewWindowIdentity(window))
            let placed = await window.positionWindow(.center, size: restoreSize)
            var focused = placed
            if placed, !Task.isCancelled, WindowActionRequest.current?.mayForeground != false {
                focused = await window.bringToFrontConfirmed()
            }
            feedback?.finish(identity, Task.isCancelled ? .cancelled : (focused ? .completed : .failed))
            return
        }
        guard let rect = action.positionRect, let current = await window.readWindowFrame() else {
            if action.positionRect == nil { _ = action.perform(on: window, feedback: feedback) }
            return
        }
        let restoreFrame = await registry.liveRecord(for: window)?.restoreFrame ?? current
        guard !Task.isCancelled, WindowActionRequest.current?.contains(identity) == true else { return }
        registry.remove(PreviewWindowIdentity(window))
        let placed = await window.positionWindow(rect)
        var focused = placed
        if placed, !Task.isCancelled {
            if WindowActionRequest.current?.mayForeground != false { focused = await window.bringToFrontConfirmed() }
            guard !Task.isCancelled, WindowActionRequest.current?.contains(identity) == true else { return }
            await registry.snapped(window, restoreFrame: restoreFrame)
        }
        feedback?.finish(identity, Task.isCancelled ? .cancelled : (placed && focused ? .completed : .failed))
    }

    private func minimize(_ window: WindowInfo, feedback: ActionFeedbackHandle?) async {
        let succeeded = await WindowUtil.minimizeWindowExitingFullscreen(window)
        feedback?.finish(PreviewWindowIdentity(window), Task.isCancelled ? .cancelled : (succeeded ? .completed : .failed))
        if !succeeded {
            DebugLogger.log("WindowGestures", details: "Minimize failed for PID \(window.app.processIdentifier), window \(window.id)")
        }
    }

    private func frontWindow(of app: NSRunningApplication) -> WindowInfo? {
        let appElement = AXUIElementCreateApplication(app.processIdentifier)
        guard let element = ((try? appElement.focusedWindow()) ?? nil)
            ?? ((try? appElement.attribute(kAXMainWindowAttribute, AXUIElement.self)) ?? nil)
        else { return nil }
        return WindowUtil.windowInfo(for: element, app: app)
    }

    private func restoreLastMinimized(of app: NSRunningApplication, feedback: ActionFeedbackHandle?) async {
        let minimized = WindowUtil.readCachedWindows(for: app.processIdentifier)
            .filter { $0.isMinimized && !$0.isWindowlessApp }
            .max { $0.lastAccessedTime < $1.lastAccessedTime }
        guard let window = minimized else {
            await bringForward(app)
            feedback?.finishRemaining(Task.isCancelled ? .cancelled : .requested)
            return
        }
        await restore([window], feedback: feedback)
    }

    private func minimizeAll(on screen: NSScreen, feedback: ActionFeedbackHandle?) async {
        let screenIdentifier = screen.uniqueIdentifier()
        let windows = WindowUtil.filterWindowsByCurrentSpace(WindowUtil.getAllWindowsIgnoringSwitcherFilters())
            .filter { !$0.isHidden && !$0.isWindowlessApp && $0.isFullscreen != true && $0.screenIdentifier == screenIdentifier && WindowAction.minimize.isSupported(for: $0) }
        guard !windows.isEmpty else { return }
        feedback?.setTargets(windows)
        _ = await WindowActionRequest.run(windows.map(PreviewWindowIdentity.init)) { _ in
            defer { feedback?.finishRemaining(Task.isCancelled ? .cancelled : .failed) }
            let changed = await WindowUtil.setMinimizedWindowsConfirmed(windows, isMinimized: true, progress: feedback?.confirmedProgress)
            guard !Task.isCancelled else { return }
            let confirmed = Set(changed.map(PreviewWindowIdentity.init))
            feedback?.finish(WindowUtil.PreviewBatchResult(succeeded: changed, failed: windows.map(PreviewWindowIdentity.init).filter { !confirmed.contains($0) }))
            if changed.count != windows.count {
                DebugLogger.log("WindowGestures", details: "Display minimization confirmed \(changed.count)/\(windows.count) windows")
            }
        }
    }

    private func restoreAll(on screen: NSScreen, feedback: ActionFeedbackHandle?) async {
        let screenIdentifier = screen.uniqueIdentifier()
        let windows = WindowUtil.getAllWindowsIgnoringSwitcherFilters()
            .filter { $0.isMinimized && !$0.isWindowlessApp && $0.isFullscreen != true && $0.screenIdentifier == screenIdentifier }
        await restore(windows, feedback: feedback)
    }

    private func restore(_ windows: [WindowInfo], feedback: ActionFeedbackHandle?) async {
        defer { feedback?.finishRemaining(Task.isCancelled ? .cancelled : .failed) }
        let windows = windows.filter { WindowAction.minimize.isSupported(for: $0) }
        guard !windows.isEmpty else { return }
        feedback?.setTargets(windows)
        if WindowActionRequest.current == nil {
            _ = await WindowActionRequest.run(windows.map(PreviewWindowIdentity.init)) { _ in await self.restore(windows, feedback: feedback) }
            return
        }
        let restored = await WindowUtil.restoreWindowsConfirmed(windows, progress: { identity, success in
            if !success { feedback?.finish(identity, .failed) }
        })
        guard !Task.isCancelled else { return }
        let confirmed = Set(restored.map(PreviewWindowIdentity.init))
        var failures = windows.map(PreviewWindowIdentity.init).filter { !confirmed.contains($0) }
        if restored.count != windows.count {
            DebugLogger.log("WindowGestures", details: "Restoration confirmed \(restored.count)/\(windows.count) windows")
        }
        if let target = restored.max(by: { $0.lastAccessedTime < $1.lastAccessedTime }), WindowActionRequest.current?.mayForeground != false,
           await !target.bringToFrontConfirmed()
        {
            failures.append(PreviewWindowIdentity(target))
            DebugLogger.log("WindowGestures", details: "Restored window activation failed: \(target.id)")
        }
        feedback?.finish(WindowUtil.PreviewBatchResult(succeeded: restored, failed: failures))
    }

    // MARK: - Tabs

    private func closeTab(in zone: WindowGestureZone) async -> Bool {
        guard !Task.isCancelled, case let .tab(window, tab, _, _) = zone else { return false }
        if let action = Self.closeAction(of: tab) {
            guard !Task.isCancelled else { return false }
            return AXUIElementPerformAction(tab, action as CFString) == .success
        }
        if Self.closeButton(in: tab) != nil {
            let selected = Self.isSelected(tab)
            let previous = selected ? nil : Self.selectedSibling(of: tab)
            if !selected {
                guard !Task.isCancelled, (try? tab.performAction(kAXPressAction)) != nil else { return false }
                for _ in 0 ..< 15 {
                    if Self.isSelected(tab) { break }
                    do { try await Task.sleep(nanoseconds: 30_000_000) } catch { return false }
                }
            }
            guard !Task.isCancelled else { return false }
            defer { if !Task.isCancelled { try? previous?.performAction(kAXPressAction) } }
            // Selecting a native tab replaces its close button.
            guard Self.isSelected(tab), let button = Self.closeButton(in: tab) else { return false }
            do { try button.performAction(kAXPressAction); return true }
            catch { return false }
        }
        guard await select(tab, in: window), !Task.isCancelled else { return false }
        WindowUtil.postCommandShortcut(CGKeyCode(kVK_ANSI_W), to: window.ownerApp.processIdentifier)
        return true
    }

    private func select(_ tab: AXUIElement, in window: WindowInfo) async -> Bool {
        guard !Task.isCancelled, await window.bringToFrontConfirmed(), !Task.isCancelled else { return false }
        try? tab.performAction(kAXPressAction)
        for _ in 0 ..< 15 {
            guard !Task.isCancelled else { return false }
            let focused = (try? window.appAxElement.focusedWindow()) ?? nil
            if Self.isSelected(tab), let focused, CFEqual(focused, window.axElement) {
                return true
            }
            do { try await Task.sleep(nanoseconds: 30_000_000) } catch { return false }
        }
        return false
    }

    private static func isSelected(_ tab: AXUIElement) -> Bool {
        if let value = (try? tab.attribute(kAXValueAttribute, NSNumber.self)) ?? nil {
            return value.intValue == 1
        }
        return ((try? tab.attribute(kAXSelectedAttribute, Bool.self)) ?? nil) == true
    }

    private static func closeAction(of tab: AXUIElement) -> String? {
        var names: CFArray?
        guard AXUIElementCopyActionNames(tab, &names) == .success else { return nil }
        return (names as? [String])?.first { $0.contains("_closeButtonClicked:") }
    }

    private static func selectedSibling(of tab: AXUIElement) -> AXUIElement? {
        guard let parent = (try? tab.parent()) ?? nil, let siblings = try? parent.children() else { return nil }
        return siblings.first { !CFEqual($0, tab) && (try? $0.role()) == kAXRadioButtonRole as String && isSelected($0) }
    }

    private static func closeButton(in tab: AXUIElement) -> AXUIElement? {
        var queue: [(AXUIElement, Int)] = [(tab, 0)]
        var buttons: [AXUIElement] = []
        var described: AXUIElement?
        while !queue.isEmpty {
            let (element, depth) = queue.removeFirst()
            guard depth < 3, let children = try? element.children() else { continue }
            for child in children {
                guard (try? child.role()) == kAXButtonRole as String else {
                    queue.append((child, depth + 1))
                    continue
                }
                if (try? child.subrole()) == kAXCloseButtonSubrole as String {
                    return child
                }
                buttons.append(child)
                let description = (try? child.attribute(kAXDescriptionAttribute, String.self)) ?? nil
                if described == nil, description?.localizedCaseInsensitiveContains("close") == true {
                    described = child
                }
            }
        }
        return described ?? (buttons.count == 1 ? buttons[0] : nil)
    }

    // MARK: - Apps

    private func switchApp(forward: Bool) async {
        let ownPID = ProcessInfo.processInfo.processIdentifier
        let ordered = DockObserver.activeInstance?.runningApplicationsInDockOrder() ?? []
        let apps = (ordered.isEmpty ? NSWorkspace.shared.runningApplications : ordered)
            .filter { $0.activationPolicy == .regular && $0.processIdentifier != ownPID && !$0.isTerminated }
        guard !apps.isEmpty else { return }

        let current = NSWorkspace.shared.frontmostApplication
        let next: NSRunningApplication = if let index = apps.firstIndex(where: { $0.processIdentifier == current?.processIdentifier }) {
            apps[(index + (forward ? 1 : -1) + apps.count) % apps.count]
        } else {
            forward ? apps[0] : apps[apps.count - 1]
        }
        await bringForward(next)
    }

    private func bringForward(_ app: NSRunningApplication) async {
        if app.isHidden, await !WindowUtil.setHiddenStateConfirmed(for: app, isHidden: false) { return }
        let windows = WindowUtil.readCachedWindows(for: app.processIdentifier).filter { !$0.isMinimized && !$0.isWindowlessApp }
        if let window = windows.max(by: { $0.lastAccessedTime < $1.lastAccessedTime }) {
            window.bringToFront()
        } else {
            WindowInfo.windowlessEntry(for: app).bringToFront()
        }
    }
}

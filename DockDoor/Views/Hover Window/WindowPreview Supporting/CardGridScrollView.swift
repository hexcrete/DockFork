import AppKit
import Combine
import Defaults
import SwiftUI

/// AppKit-backed scroll container for preview cards. Each card keeps its SwiftUI view in its own hosting view, and scrolling moves the content view's origin instead of an NSClipView so the hosting views are never asked to re-render per frame.
struct CardGridScrollView: NSViewRepresentable {
    static let edgeScrollZoneSize: CGFloat = 50
    enum EdgeScrollRequest: Equatable {
        case backward
        case forward

        var direction: CGFloat {
            self == .backward ? -1 : 1
        }
    }

    struct Layout: Equatable {
        let lines: [[FlowItem]]
        let laysOutItemsInRows: Bool
        let scrollsVertically: Bool
        let centerLines: Bool
        let spacing: CGFloat
        let inset: CGFloat
        let dimensions: [Int: WindowPreviewHoverContainer.WindowDimensions]
        let appearance: PreviewAppearanceSettings
    }

    let layout: Layout
    let contentKey: [WindowInfo.ViewSnapshot]
    let focusedWindowID: CGWindowID?
    let coordinator: PreviewStateCoordinator
    @Binding var scrolledFromStart: Bool
    @Binding var scrolledToEnd: Bool
    var isInteractive = true
    let edgeScrollRequest: EdgeScrollRequest?
    let edgeScrollSpeed: CGFloat
    var selectionEdgeAutoScrollEnabled = false
    var onHoverIndexChange: ((Int, CGPoint?) -> Bool)?
    let makeCard: (FlowItem) -> AnyView

    func makeNSView(context: Context) -> ContainerView {
        let container = ContainerView(scrollsVertically: layout.scrollsVertically)
        container.isInteractive = isInteractive
        context.coordinator.attach(container: container, representable: self)
        if context.coordinator.isSelecting {
            context.coordinator.updateSelectionScroll()
        } else {
            container.updateEdgeScroll(request: edgeScrollRequest, speed: edgeScrollSpeed)
        }
        return container
    }

    func updateNSView(_ container: ContainerView, context: Context) {
        container.isInteractive = isInteractive
        context.coordinator.update(representable: self)
        if context.coordinator.isSelecting {
            context.coordinator.updateSelectionScroll()
        } else {
            container.updateEdgeScroll(request: edgeScrollRequest, speed: edgeScrollSpeed)
        }
    }

    static func dismantleNSView(_ nsView: ContainerView, coordinator: Coordinator) {
        nsView.stopEdgeScroll()
        coordinator.detach(from: nsView)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: ContainerView, context: Context) -> CGSize? {
        let content = context.coordinator.contentSize
        return CGSize(
            width: proposal.width.map { min($0, content.width) } ?? content.width,
            height: proposal.height.map { min($0, content.height) } ?? content.height
        )
    }

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    /// Scrolling translates the content layer only; view frames are committed once the gesture settles so per-frame work is a single CA transform, while hit-testing and tracking areas stay exact after every gesture.
    final class ContainerView: NSView {
        let contentView = FlippedView()
        var scrollsVertically: Bool {
            didSet {
                guard scrollsVertically != oldValue else { return }
                setOffset(0)
                commit()
            }
        }

        var onOffsetChange: ((CGFloat) -> Void)?
        var onScrollStateChange: ((_ scrolledFromStart: Bool, _ scrolledToEnd: Bool) -> Void)?
        var onSizeChange: (() -> Void)?
        var isInteractive = true

        var contentSize: CGSize = .zero {
            didSet {
                contentView.frame.size = contentSize
                setOffset(offset)
                // Layout changes must update pointer coordinates, not just the visual transform.
                commit()
            }
        }

        private(set) var offset: CGFloat = 0
        private var committedOffset: CGFloat = 0
        private var commitTimer: Timer?
        private var edgeScrollTimer: Timer?
        private var edgeScrollRequest: EdgeScrollRequest?
        private var edgeScrollSpeed: CGFloat = 0
        private var manualScrollPointer: CGPoint?

        var maxOffset: CGFloat {
            max(0, scrollsVertically ? contentSize.height - bounds.height : contentSize.width - bounds.width)
        }

        init(scrollsVertically: Bool) {
            self.scrollsVertically = scrollsVertically
            super.init(frame: .zero)
            wantsLayer = true
            layer?.masksToBounds = true
            contentView.wantsLayer = true
            addSubview(contentView)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { nil }

        deinit {
            commitTimer?.invalidate()
            edgeScrollTimer?.invalidate()
        }

        override var isFlipped: Bool { true }

        override func hitTest(_ point: NSPoint) -> NSView? {
            isInteractive ? super.hitTest(point) : nil
        }

        func contentPoint(for point: CGPoint) -> CGPoint? {
            guard bounds.contains(point) else { return nil }
            // Hit targets must follow the live layer offset, including uncommitted edge scrolling.
            return CGPoint(x: point.x + (scrollsVertically ? 0 : offset),
                           y: point.y + (scrollsVertically ? offset : 0))
        }

        override func setFrameSize(_ newSize: NSSize) {
            super.setFrameSize(newSize)
            setOffset(offset)
            commit()
            onSizeChange?()
        }

        override func scrollWheel(with event: NSEvent) {
            manualScrollPointer = NSEvent.mouseLocation
            if edgeScrollRequest != nil { stopEdgeScroll() }
            let primary = scrollsVertically ? event.scrollingDeltaY : event.scrollingDeltaX
            let secondary = scrollsVertically ? event.scrollingDeltaX : event.scrollingDeltaY
            var delta = primary != 0 ? primary : secondary
            if !event.hasPreciseScrollingDeltas { delta *= 10 }
            if delta != 0 { setOffset(offset - delta) }

            let gestureEnded = event.phase == .ended || event.phase == .cancelled || event.momentumPhase == .ended
            let stillGoing = event.phase == .changed || event.momentumPhase == .changed || event.momentumPhase == .began
            if gestureEnded {
                commit()
            } else if !stillGoing {
                scheduleCommit()
            }
        }

        func updateEdgeScroll(request: EdgeScrollRequest?, speed: CGFloat) {
            edgeScrollSpeed = speed
            // Layout, sweep and drag callbacks are not new pointer input.
            if let manualScrollPointer {
                guard NSEvent.mouseLocation != manualScrollPointer else { return }
                self.manualScrollPointer = nil
            }
            guard request != edgeScrollRequest || (request != nil && edgeScrollTimer == nil) else { return }
            edgeScrollRequest = request
            restartEdgeScrollIfNeeded()
        }

        func stopEdgeScroll() {
            edgeScrollTimer?.invalidate()
            edgeScrollTimer = nil
            edgeScrollRequest = nil
            commit()
        }

        func scroll(to newOffset: CGFloat, animated: Bool) {
            let target = max(0, min(newOffset, maxOffset))
            if animated {
                CATransaction.begin()
                CATransaction.setAnimationDuration(0.15)
                CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .easeOut))
                CATransaction.setCompletionBlock { [weak self] in self?.commit() }
                setOffset(target)
                CATransaction.commit()
            } else {
                setOffset(target)
                commit()
            }
        }

        static func revealOffset(for range: ClosedRange<CGFloat>, offset: CGFloat, length: CGFloat,
                                 inset: CGFloat, centered: Bool) -> CGFloat?
        {
            guard length > 0 else { return nil }
            let inset = min(max(0, inset), length / 2)
            guard range.lowerBound < offset + inset || range.upperBound > offset + length - inset else { return nil }
            if centered { return range.lowerBound + (range.upperBound - range.lowerBound - length) / 2 }
            return range.lowerBound < offset + inset ? range.lowerBound - inset : range.upperBound + inset - length
        }

        func reveal(_ range: ClosedRange<CGFloat>, inset: CGFloat = 0, animated: Bool) {
            let length = scrollsVertically ? bounds.height : bounds.width
            guard let target = Self.revealOffset(for: range, offset: offset, length: length, inset: inset,
                                                 centered: Defaults[.centerOutOfViewSelections]) else { return }
            scroll(to: target, animated: animated)
        }

        private func setOffset(_ newOffset: CGFloat) {
            let clamped = max(0, min(newOffset, maxOffset))
            let changed = clamped != offset
            offset = clamped
            let visualShift = committedOffset - clamped
            contentView.layer?.sublayerTransform = scrollsVertically
                ? CATransform3DMakeTranslation(0, visualShift, 0)
                : CATransform3DMakeTranslation(visualShift, 0, 0)
            onScrollStateChange?(clamped > 1, maxOffset <= 1 || clamped >= maxOffset - 1)
            if changed { onOffsetChange?(clamped) }
        }

        private func restartEdgeScrollIfNeeded() {
            edgeScrollTimer?.invalidate()
            edgeScrollTimer = nil

            guard let edgeScrollRequest, maxOffset > 1 else {
                commit()
                return
            }
            let canScroll = edgeScrollRequest == .backward ? offset > 0 : offset < maxOffset
            guard canScroll else {
                commit()
                return
            }

            let timer = Timer(timeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in
                guard let self, let request = self.edgeScrollRequest else { return }
                let previousOffset = offset
                setOffset(offset + edgeScrollSpeed * request.direction)
                if offset == previousOffset {
                    stopEdgeScroll()
                }
            }
            edgeScrollTimer = timer
            RunLoop.main.add(timer, forMode: .common)
        }

        private func scheduleCommit() {
            commitTimer?.invalidate()
            commitTimer = Timer.scheduledTimer(withTimeInterval: 0.12, repeats: false) { [weak self] _ in self?.commit() }
        }

        private func commit() {
            commitTimer?.invalidate()
            commitTimer = nil
            guard committedOffset != offset else { return }
            committedOffset = offset
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            contentView.frame.origin = scrollsVertically ? CGPoint(x: 0, y: -offset) : CGPoint(x: -offset, y: 0)
            contentView.layer?.sublayerTransform = CATransform3DIdentity
            CATransaction.commit()
        }
    }

    final class FlippedView: NSView {
        override var isFlipped: Bool { true }
    }

    @MainActor final class Coordinator {
        private weak var container: ContainerView?
        private var hostingViews: [FlowItem: NSHostingView<AnyView>] = [:]
        private var frames: [FlowItem: CGRect] = [:]
        private var layout: Layout?
        private var contentKey: [WindowInfo.ViewSnapshot] = []
        private var focusedWindowID: CGWindowID?
        private var previewCoordinator: PreviewStateCoordinator?
        private var scrolledFromStart: Binding<Bool>?
        private var scrolledToEnd: Binding<Bool>?
        private var makeCard: ((FlowItem) -> AnyView)?
        private var onHoverIndexChange: ((Int, CGPoint?) -> Bool)?
        private var pendingItems: [FlowItem] = []
        private var needsSelectionReveal = false
        private var cancellables: Set<AnyCancellable> = []
        private(set) var contentSize: CGSize = .zero
        private var selectionEdgeAutoScrollEnabled = false
        private var edgeScrollSpeed: CGFloat = 0

        var isSelecting: Bool {
            previewCoordinator?.isPointerSelecting == true && previewCoordinator?.hasSelectionRange == true
        }

        func updateSelectionScroll() {
            if let point = previewCoordinator?.selectionPointerLocation { updateSelectionScroll(at: point) }
        }

        func updateSelectionScroll(at screenPoint: CGPoint) {
            guard let container else { return }
            guard selectionEdgeAutoScrollEnabled, isSelecting, let window = container.window else { stopSelectionScroll(); return }
            let point = container.convert(window.convertPoint(fromScreen: screenPoint), from: nil)
            let zone = CardGridScrollView.edgeScrollZoneSize
            let position = container.scrollsVertically ? point.y : point.x
            let length = container.scrollsVertically ? container.bounds.height : container.bounds.width
            let request: EdgeScrollRequest? = if !container.bounds.contains(point) {
                nil
            } else if position <= zone, container.offset > 1 {
                .backward
            } else if position >= length - zone, container.offset < container.maxOffset - 1 {
                .forward
            } else { nil }
            container.updateEdgeScroll(request: request, speed: edgeScrollSpeed)
        }

        func stopSelectionScroll() {
            container?.updateEdgeScroll(request: nil, speed: edgeScrollSpeed)
        }

        func attach(container: ContainerView, representable: CardGridScrollView) {
            self.container = container
            previewCoordinator = representable.coordinator
            scrolledFromStart = representable.$scrolledFromStart
            scrolledToEnd = representable.$scrolledToEnd

            container.onOffsetChange = { [weak self] offset in self?.offsetChanged(offset) }
            container.onScrollStateChange = { [weak self] fromStart, toEnd in
                self?.scrollStateChanged(fromStart: fromStart, toEnd: toEnd)
            }
            container.onSizeChange = { [weak self] in self?.revealSelectionIfNeeded() }

            representable.coordinator.selection.$currIndex
                .dropFirst()
                .receive(on: DispatchQueue.main)
                .sink { [weak self] index in self?.scrollToSelection(index) }
                .store(in: &cancellables)

            update(representable: representable)
        }

        func detach(from detachedContainer: ContainerView) {
            guard container === detachedContainer else { return }
            if previewCoordinator?.selectionGrid === self {
                previewCoordinator?.endSelectionRange()
                previewCoordinator?.endPointerSelectionRange()
                previewCoordinator?.selectionGrid = nil
            }
            if previewCoordinator?.dragTargetGrid === self {
                previewCoordinator?.dragTargetGrid = nil
                previewCoordinator?.setPreviewDragTarget(nil)
            }
            if previewCoordinator?.actionFeedbackGrid === self { previewCoordinator?.actionFeedbackGrid = nil }
            if previewCoordinator?.hoverGrid === self { previewCoordinator?.hoverGrid = nil }
            onHoverIndexChange = nil
            ActionFeedbackController.existing?.refreshAnchors()
            cancellables.removeAll()
            container = nil
        }

        func update(representable: CardGridScrollView) {
            guard let container else { return }
            selectionEdgeAutoScrollEnabled = representable.selectionEdgeAutoScrollEnabled
            onHoverIndexChange = representable.onHoverIndexChange
            if representable.isInteractive {
                previewCoordinator?.hoverGrid = self
            } else if previewCoordinator?.hoverGrid === self {
                previewCoordinator?.hoverGrid = nil
            }
            edgeScrollSpeed = representable.edgeScrollSpeed
            if representable.isInteractive, representable.layout.appearance.enableMultiWindowSelection {
                previewCoordinator?.selectionGrid = self
            } else if previewCoordinator?.selectionGrid === self {
                previewCoordinator?.endSelectionRange()
                previewCoordinator?.endPointerSelectionRange()
                previewCoordinator?.selectionGrid = nil
            }
            if representable.isInteractive, Defaults[.enableActionFeedback] { previewCoordinator?.actionFeedbackGrid = self }
            if representable.isInteractive, representable.layout.appearance.enableWindowDragTiling {
                previewCoordinator?.dragTargetGrid = self
            } else if previewCoordinator?.dragTargetGrid === self {
                previewCoordinator?.dragTargetGrid = nil
                previewCoordinator?.setPreviewDragTarget(nil)
            }
            scrolledFromStart = representable.$scrolledFromStart
            scrolledToEnd = representable.$scrolledToEnd

            let previousFocusedWindowID = focusedWindowID
            let focusChanged = focusedWindowID != representable.focusedWindowID
            focusedWindowID = representable.focusedWindowID

            if layout != representable.layout {
                layout = representable.layout
                contentKey = representable.contentKey
                container.scrollsVertically = representable.layout.scrollsVertically
                rebuild(in: container, representable: representable)
            } else if contentKey != representable.contentKey || focusChanged {
                let previousContentSize = contentSize
                let contentChanged = contentKey != representable.contentKey
                let identityChanged = contentKey.count == representable.contentKey.count &&
                    zip(contentKey, representable.contentKey).contains {
                        $0.id != $1.id || $0.pid != $1.pid
                    }
                contentKey = representable.contentKey
                makeCard = representable.makeCard

                if identityChanged {
                    rebuild(in: container, representable: representable)
                    if previousContentSize != contentSize {
                        DispatchQueue.main.async { [weak previewCoordinator] in
                            previewCoordinator?.onFrameRefreshNeeded?()
                        }
                    }
                } else {
                    for (item, hostingView) in hostingViews {
                        // Focus-only changes affect the old and new border, not card geometry.
                        if !contentChanged {
                            guard case let .window(index) = item,
                                  contentKey.indices.contains(index)
                            else { continue }
                            let windowID = contentKey[index].id
                            guard windowID == previousFocusedWindowID || windowID == focusedWindowID else { continue }
                        }
                        hostingView.rootView = Self.hostedCard(representable.makeCard(item))
                    }
                }
            }
            previewCoordinator?.reconcileSelectionRange()
            ActionFeedbackController.existing?.refreshAnchors()
        }

        func feedbackFrame(for identity: PreviewWindowIdentity) -> CGRect? {
            guard let container, container.isInteractive, let window = container.window, window.isVisible,
                  let index = contentKey.firstIndex(where: { $0.id == identity.windowID && $0.pid == identity.pid }),
                  let frame = frames[.window(index)] else { return nil }
            let local = frame.offsetBy(dx: container.scrollsVertically ? 0 : -container.offset,
                                       dy: container.scrollsVertically ? -container.offset : 0)
            guard container.bounds.contains(CGPoint(x: local.midX, y: local.midY)) else { return nil }
            return window.convertToScreen(container.convert(local, to: nil))
        }

        func windowForDrop(at screenPoint: CGPoint) -> WindowInfo? {
            guard let index = windowIndex(at: screenPoint) else { return nil }
            return previewCoordinator?.windows[index]
        }

        func updateHover(at screenPoint: CGPoint) {
            guard let index = windowIndex(at: screenPoint), index != previewCoordinator?.currIndex else { return }
            _ = onHoverIndexChange?(index, screenPoint)
        }

        private func windowIndex(at screenPoint: CGPoint) -> Int? {
            guard let container, container.isInteractive,
                  let window = container.window, window.isVisible,
                  let point = container.contentPoint(for: container.convert(window.convertPoint(fromScreen: screenPoint), from: nil)),
                  let item = frames.first(where: { $0.value.contains(point) })?.key,
                  case let .window(index) = item,
                  contentKey.indices.contains(index),
                  let previewCoordinator, previewCoordinator.windows.indices.contains(index)
            else { return nil }
            let target = previewCoordinator.windows[index]
            let rendered = contentKey[index]
            guard target.id == rendered.id, target.app.processIdentifier == rendered.pid else { return nil }
            return index
        }

        private func rebuild(in container: ContainerView, representable: CardGridScrollView) {
            let layout = representable.layout
            makeCard = representable.makeCard
            let items = layout.lines.flatMap { $0 }
            let itemSet = Set(items)

            for (item, view) in hostingViews where !itemSet.contains(item) {
                view.removeFromSuperview()
                hostingViews.removeValue(forKey: item)
            }
            for (item, view) in hostingViews {
                view.rootView = Self.hostedCard(representable.makeCard(item))
            }

            var sizes: [FlowItem: CGSize] = [:]
            var sizesByClass: [SizeClass: CGSize] = [:]
            for item in items {
                let sizeClass = SizeClass(item: item, layout: layout, coordinator: previewCoordinator)
                if let sizeClass, let measured = sizesByClass[sizeClass] {
                    sizes[item] = measured
                    continue
                }
                let view = ensureView(for: item, in: container.contentView)
                view.sizingOptions = .intrinsicContentSize
                let measured = view.fittingSize
                view.sizingOptions = []
                sizes[item] = measured
                if let sizeClass { sizesByClass[sizeClass] = measured }
            }

            frames = Self.frames(for: layout, sizes: sizes)
            let maxX = frames.values.map(\.maxX).max() ?? 0
            let maxY = frames.values.map(\.maxY).max() ?? 0
            contentSize = CGSize(width: maxX + layout.inset, height: maxY + layout.inset)
            container.contentSize = contentSize

            // Cards that cannot be on screen at open are created after the first frame so opening pays only for the visible rows.
            let eagerExtent = NSScreen.main.map {
                layout.scrollsVertically ? $0.visibleFrame.height : $0.visibleFrame.width
            } ?? .greatestFiniteMagnitude
            pendingItems = []
            for item in items {
                guard let frame = frames[item] else { continue }
                let leadingEdge = layout.scrollsVertically ? frame.minY : frame.minX
                if hostingViews[item] != nil || leadingEdge <= eagerExtent {
                    ensureView(for: item, in: container.contentView).frame = frame
                } else {
                    pendingItems.append(item)
                }
            }
            if !pendingItems.isEmpty {
                DispatchQueue.main.async { [weak self] in self?.materializePending(onlyVisible: false) }
            }

            needsSelectionReveal = true
        }

        @discardableResult
        private func ensureView(for item: FlowItem, in contentView: NSView) -> NSHostingView<AnyView> {
            if let existing = hostingViews[item] { return existing }
            let view = NSHostingView(rootView: Self.hostedCard(makeCard?(item) ?? AnyView(EmptyView())))
            view.sizingOptions = []
            if let frame = frames[item] { view.frame = frame }
            contentView.addSubview(view)
            hostingViews[item] = view
            return view
        }

        private static func hostedCard(_ card: AnyView) -> AnyView {
            if #available(macOS 15.0, *) {
                return AnyView(card.allowsWindowActivationEvents(true))
            }
            return card
        }

        private func materializePending(onlyVisible: Bool) {
            guard let container, !pendingItems.isEmpty else { return }
            let visible = container.contentView.convert(container.bounds, from: container).insetBy(dx: -200, dy: -200)
            pendingItems.removeAll { item in
                guard let frame = frames[item] else { return true }
                guard !onlyVisible || frame.intersects(visible) else { return false }
                ensureView(for: item, in: container.contentView)
                return true
            }
        }

        /// Cards with the same image dimensions and the same chrome share one measurement.
        private struct SizeClass: Hashable {
            let width: CGFloat
            let height: CGFloat
            let hasTitle: Bool
            let windowless: Bool
            let hasImage: Bool

            init?(item: FlowItem, layout: Layout, coordinator: PreviewStateCoordinator?) {
                guard case let .window(index) = item, let coordinator, index < coordinator.windows.count,
                      let dims = layout.dimensions[index]
                else { return nil }
                let window = coordinator.windows[index]
                width = dims.size.width
                height = dims.size.height
                hasTitle = !(window.windowName ?? "").isEmpty && window.windowName != window.app.localizedName
                windowless = window.isWindowlessApp
                hasImage = window.image != nil
            }
        }

        private static func frames(for layout: Layout, sizes: [FlowItem: CGSize]) -> [FlowItem: CGRect] {
            var frames: [FlowItem: CGRect] = [:]
            let lineExtents: [CGFloat] = layout.lines.map { line in
                let itemExtents = line.map { layout.laysOutItemsInRows ? (sizes[$0]?.width ?? 0) : (sizes[$0]?.height ?? 0) }
                return itemExtents.reduce(0, +) + CGFloat(max(0, line.count - 1)) * layout.spacing
            }
            let longestLine = lineExtents.max() ?? 0

            var cross = layout.inset
            for (lineIndex, line) in layout.lines.enumerated() {
                let lineThickness = line.map { layout.laysOutItemsInRows ? (sizes[$0]?.height ?? 0) : (sizes[$0]?.width ?? 0) }.max() ?? 0
                var along = layout.inset + (layout.centerLines ? (longestLine - lineExtents[lineIndex]) / 2 : 0)
                for item in line {
                    let size = sizes[item] ?? .zero
                    if layout.laysOutItemsInRows {
                        frames[item] = CGRect(x: along, y: cross + (lineThickness - size.height) / 2, width: size.width, height: size.height)
                        along += size.width + layout.spacing
                    } else {
                        frames[item] = CGRect(x: cross, y: along, width: size.width, height: size.height)
                        along += size.height + layout.spacing
                    }
                }
                cross += lineThickness + layout.spacing
            }
            return frames
        }

        private func offsetChanged(_: CGFloat) {
            ActionFeedbackController.existing?.refreshAnchors()
            materializePending(onlyVisible: true)
            previewCoordinator?.updatePointerSelectionRange()
        }

        private func scrollStateChanged(fromStart: Bool, toEnd: Bool) {
            if scrolledFromStart?.wrappedValue != fromStart {
                scrolledFromStart?.wrappedValue = fromStart
            }
            if scrolledToEnd?.wrappedValue != toEnd {
                scrolledToEnd?.wrappedValue = toEnd
            }
        }

        private func revealSelectionIfNeeded() {
            guard needsSelectionReveal, let container, !container.bounds.isEmpty, let previewCoordinator else { return }
            needsSelectionReveal = false
            scrollToSelection(previewCoordinator.currIndex, animated: false)
        }

        private func scrollToSelection(_ index: Int, animated: Bool = true) {
            guard let container, let previewCoordinator, previewCoordinator.shouldScrollToIndex,
                  let frame = frames[.window(index)]
            else { return }
            let range = container.scrollsVertically ? frame.minY ... frame.maxY : frame.minX ... frame.maxX
            let inset = Defaults[.centerOutOfViewSelections] ? 0 : (layout?.inset ?? 0)
            container.reveal(range, inset: inset, animated: animated)
        }
    }
}

import AppKit
import Defaults

struct SwipeTouch {
    let id: Int
    let position: CGPoint
}

enum TrackpadSwipeEvent: Equatable {
    case open
    case cycleForward
    case cycleBackward
    case openSpaces(backward: Bool)
    case cycleSpaceForward
    case cycleSpaceBackward
    case release
    case cancel

    func reversingSelection(if enabled: Bool) -> Self {
        guard enabled else { return self }
        switch self {
        case .cycleForward: return .cycleBackward
        case .cycleBackward: return .cycleForward
        case .cycleSpaceForward: return .cycleSpaceBackward
        case .cycleSpaceBackward: return .cycleSpaceForward
        case let .openSpaces(backward): return .openSpaces(backward: !backward)
        case .open, .release, .cancel: return self
        }
    }
}

struct TrackpadSwipeDetector {
    static let openDistance: CGFloat = 0.03
    static let firstCycleDistance: CGFloat = 0.15
    static let cycleDistance: CGFloat = 0.04
    static let maxOffAxisDistance: CGFloat = 0.1
    static let axisDominanceRatio: CGFloat = 1.5
    static let sensitivityRange: ClosedRange<CGFloat> = 0.5 ... 2

    private var startPositions: [Int: CGPoint] = [:]
    private var isSpent = false
    private var hasCycled = false
    private var switchingHorizontal = false
    private var switchingSpaces = false
    private(set) var isSwitching = false

    mutating func handle(_ touches: [SwipeTouch], fingers: Int, horizontal: Bool, sensitivity: CGFloat = 1, spacesEnabled: Bool = false,
                         disabledActivationDirections: @autoclosure () -> Set<TrackpadSwipeActivationDirection> = [], switcherActive: @autoclosure () -> Bool = false) -> TrackpadSwipeEvent?
    {
        let distanceScale = 1 / min(max(sensitivity, Self.sensitivityRange.lowerBound), Self.sensitivityRange.upperBound)

        if isSwitching {
            if touches.count < fingers {
                isSwitching = false
                isSpent = touches.count > 1
                startPositions.removeAll()
                return .release
            }
            guard let deltas = travel(touches) else { return nil }
            let averageAlong = deltas.map { switchingHorizontal ? $0.x : $0.y }.reduce(0, +) / CGFloat(deltas.count)
            let threshold = (hasCycled ? Self.cycleDistance : Self.firstCycleDistance) * distanceScale
            guard abs(averageAlong) >= threshold else { return nil }
            hasCycled = true
            rebase(touches)
            // Trackpad Y increases upward; forward selection follows right/down.
            let movesForward = switchingHorizontal ? averageAlong > 0 : averageAlong < 0
            if switchingSpaces { return movesForward ? .cycleSpaceForward : .cycleSpaceBackward }
            return movesForward ? .cycleForward : .cycleBackward
        }

        if touches.count <= 1 {
            isSpent = false
            startPositions.removeAll()
            return nil
        }
        if isSpent {
            return nil
        }
        if touches.count > fingers {
            isSpent = true
            return nil
        }
        guard touches.count == fingers else {
            startPositions.removeAll()
            return nil
        }
        guard let deltas = travel(touches) else { return nil }

        var gestureHorizontal = horizontal
        if spacesEnabled {
            let averageX = deltas.map(\.x).reduce(0, +)
            let averageY = deltas.map(\.y).reduce(0, +)
            gestureHorizontal = abs(averageX) > abs(averageY)
        }
        let alongAxis = deltas.map { gestureHorizontal ? $0.x : $0.y }
        let acrossAxis = deltas.map { gestureHorizontal ? abs($0.y) : abs($0.x) }
        if acrossAxis.contains(where: { $0 >= Self.maxOffAxisDistance }) {
            isSpent = true
            return nil
        }
        let openDistance = Self.openDistance * distanceScale
        let allPositive = alongAxis.allSatisfy { $0 >= openDistance }
        let allNegative = alongAxis.allSatisfy { $0 <= -openDistance }
        guard allPositive || allNegative else { return nil }
        guard zip(alongAxis.map(abs), acrossAxis).allSatisfy({ $0 > $1 * Self.axisDominanceRatio }) else { return nil }

        let direction: TrackpadSwipeActivationDirection = gestureHorizontal
            ? (allPositive ? .right : .left)
            : (allPositive ? .up : .down)
        if disabledActivationDirections().contains(direction), !switcherActive() {
            isSpent = true
            startPositions.removeAll()
            return nil
        }

        switchingHorizontal = gestureHorizontal
        switchingSpaces = spacesEnabled && gestureHorizontal != horizontal
        isSwitching = true
        hasCycled = false
        rebase(touches)
        return switchingSpaces ? .openSpaces(backward: gestureHorizontal ? allNegative : allPositive) : .open
    }

    private mutating func travel(_ touches: [SwipeTouch]) -> [CGPoint]? {
        let deltas = touches.compactMap { touch -> CGPoint? in
            guard let start = startPositions[touch.id] else { return nil }
            return CGPoint(x: touch.position.x - start.x, y: touch.position.y - start.y)
        }
        guard !deltas.isEmpty, deltas.count == touches.count else {
            rebase(touches)
            return nil
        }
        return deltas
    }

    private mutating func rebase(_ touches: [SwipeTouch]) {
        startPositions = Dictionary(touches.map { ($0.id, $0.position) }, uniquingKeysWith: { first, _ in first })
    }
}

final class TrackpadSwipeTrigger {
    private var eventTap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private var unmanagedSelf: Unmanaged<TrackpadSwipeTrigger>?
    private var detector = TrackpadSwipeDetector()
    private let onSwipe: @MainActor (TrackpadSwipeEvent) -> Void
    private let isSwitcherActive: () -> Bool

    init(isSwitcherActive: @escaping () -> Bool, onSwipe: @escaping @MainActor (TrackpadSwipeEvent) -> Void) {
        self.isSwitcherActive = isSwitcherActive
        self.onSwipe = onSwipe
        setupEventTap()
    }

    func reset() {
        removeEventTap()
        detector = TrackpadSwipeDetector()
        setupEventTap()
    }

    func stop() {
        removeEventTap()
    }

    private static let eventCallback: CGEventTapCallBack = { _, type, event, refcon in
        guard let refcon else { return Unmanaged.passUnretained(event) }
        let trigger = Unmanaged<TrackpadSwipeTrigger>.fromOpaque(refcon).takeUnretainedValue()
        if let passthrough = reEnableIfNeeded(tap: trigger.eventTap, type: type, event: event) {
            return passthrough
        }
        if type.rawValue == NSEvent.EventType.gesture.rawValue {
            trigger.handle(event)
        }
        return Unmanaged.passUnretained(event)
    }

    private func setupEventTap() {
        guard eventTap == nil else { return }
        let retainedSelf = Unmanaged.passRetained(self)
        guard let tap = CGEvent.tapCreate(
            tap: .cghidEventTap,
            place: .headInsertEventTap,
            options: .listenOnly,
            eventsOfInterest: NSEvent.EventTypeMask.gesture.rawValue,
            callback: TrackpadSwipeTrigger.eventCallback,
            userInfo: retainedSelf.toOpaque()
        ) else {
            retainedSelf.release()
            DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in
                self?.setupEventTap()
            }
            return
        }

        unmanagedSelf = retainedSelf
        eventTap = tap
        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        runLoopSource = source
        if let source {
            CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
            CGEvent.tapEnable(tap: tap, enable: true)
        }
    }

    private func removeEventTap() {
        guard let eventTap else { return }
        CGEvent.tapEnable(tap: eventTap, enable: false)
        if let runLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), runLoopSource, .commonModes)
        }
        CFMachPortInvalidate(eventTap)
        unmanagedSelf?.release()
        unmanagedSelf = nil
        self.eventTap = nil
        runLoopSource = nil
    }

    private func handle(_ cgEvent: CGEvent) {
        guard let nsEvent = NSEvent(cgEvent: cgEvent) else { return }
        let touches = nsEvent.allTouches().filter { $0.type == .indirect }
        guard !touches.isEmpty else { return }

        let down = touches.filter { NSTouch.Phase.touching.contains($0.phase) && !$0.isResting }
        let swipeTouches = down.count > 1
            ? down.map { SwipeTouch(id: $0.identity.hash, position: $0.normalizedPosition) }
            : []

        let fingers = min(max(Defaults[.trackpadSwitcherSwipeFingers], 3), 4)
        let horizontal = Defaults[.trackpadSwitcherSwipeDirection] == .horizontal
        let sensitivity = Defaults[.trackpadSwitcherSwipeSensitivity]
        let spacesEnabled = Defaults[.enableSpacesBar] && Defaults[.trackpadSwitcherSwipeSpaces]
        guard let event = detector.handle(swipeTouches, fingers: fingers, horizontal: horizontal, sensitivity: sensitivity, spacesEnabled: spacesEnabled,
                                          disabledActivationDirections: Defaults[.trackpadSwitcherSwipeDisabledActivationDirections], switcherActive: isSwitcherActive()) else { return }

        let onSwipe = onSwipe
        Task { @MainActor in
            onSwipe(event)
        }
    }
}

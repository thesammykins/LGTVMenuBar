import Foundation

/// Whether the Mac's displays have settled after a wake or a reconfiguration.
///
/// Writing a display mode, HDR or the TV's PC label while an HDMI link is still training starts
/// another handshake, and on a link that is failing to train that keeps it failing. So nothing
/// is written until the displays have settled: `wakeSettle` after a wake, which covers the gap
/// before the link reports anything, and `reconfigurationSettle` after the last change. A display
/// that keeps dropping out is a storm and needs a longer quiet before anything is tried.
///
/// A storm counts dropouts (a display leaving the list), not notifications: one unplug and
/// replug of a TV waking from full power-off posts several notifications over a few seconds,
/// and that alone only needs the ordinary settle. On an LG C2 waking from full power-off the
/// last notification came 7 s after the TV returned.
public struct DisplayStability: Equatable, Sendable {
    public static let wakeSettle: TimeInterval = 30
    public static let reconfigurationSettle: TimeInterval = 15
    /// Dropouts within this span count toward a storm, and a storm ends after this long without one.
    public static let stormWindow: TimeInterval = 60
    public static let stormThreshold = 3

    public enum State: Equatable, Sendable {
        case stable
        case settling(until: Date)
        case storm(dropouts: Int, until: Date)

        public var isStable: Bool { self == .stable }

        public var isStorm: Bool {
            if case .storm = self { return true }
            return false
        }

        public var until: Date? {
            switch self {
            case .stable: return nil
            case .settling(let until), .storm(_, let until): return until
            }
        }
    }

    private var settledAt: Date?
    private var lastDisplayCount: Int?
    /// When a display left the list, within `stormWindow` of the latest dropout.
    private var dropouts: [Date] = []
    private var stormEnds: Date?

    public init() {}

    public mutating func noteWake(at date: Date) {
        settle(until: date.addingTimeInterval(Self.wakeSettle))
    }

    /// `expected` marks a change this app just made itself: it still updates the display count,
    /// so the next real change is compared against the right baseline, but holds nothing.
    public mutating func noteReconfiguration(at date: Date, displayCount: Int, expected: Bool = false) {
        defer { lastDisplayCount = displayCount }
        guard !expected else { return }
        settle(until: date.addingTimeInterval(Self.reconfigurationSettle))
        guard let lastDisplayCount, displayCount < lastDisplayCount else { return }
        dropouts.removeAll { date.timeIntervalSince($0) > Self.stormWindow }
        dropouts.append(date)
        // Once a storm starts, even a single late loss restarts the quiet interval.
        if dropouts.count >= Self.stormThreshold || date < (stormEnds ?? date) {
            stormEnds = date.addingTimeInterval(Self.stormWindow)
        }
    }

    private mutating func settle(until date: Date) {
        settledAt = max(settledAt ?? date, date)
    }

    public func state(at now: Date) -> State {
        guard let settledAt else { return .stable }
        if let stormEnds, now < stormEnds {
            return .storm(dropouts: dropouts.count, until: max(stormEnds, settledAt))
        }
        return now < settledAt ? .settling(until: settledAt) : .stable
    }
}

import Foundation
import TearHost

struct DisplayStabilityModel: TearTest {
    typealias State = Void
    struct Action: Codable, Sendable {
        let event: String
        let advance: Int
        let count: Int
    }

    @MainActor final class Mac: MainActorTearHostApp {
        typealias Action = DisplayStabilityModel.Action
        typealias Reply = [String]
        typealias Snap = TearHost.JSONValue

        var link = DisplayStability()
        var second = 0
        var counts: [Int] = []
        var drops: [Int] = []
        var holds: [Range<Int>] = []
        init(ctx: HostCtx) throws {}

        func date(_ time: Int) -> Date { Date(timeIntervalSince1970: Double(time)) }

        func change(_ count: Int, expected: Bool) {
            link.noteReconfiguration(at: date(second), displayCount: count, expected: expected)
            counts.append(count)
            if !expected {
                holds.append(second..<(second + 15))
                if let previous = counts.dropLast().last, previous > count { drops.append(second) }
            }
        }

        func act(_ action: Action, ctx: HostCtx) throws -> Reply {
            second += action.advance
            switch action.event {
            case "wake":
                link.noteWake(at: date(second))
                holds.append(second..<(second + 30))
            case "bounce":
                // A single unplug/replug can produce many notifications but only one loss.
                for count in [3, 2, 2, 3, 3] { change(count, expected: false) }
            case "poll": break
            default: change(action.count, expected: action.event == "ownWrite")
            }

            // Reconstruct the window from the full history, anchored to the last loss,
            // not the time of the query. Probe expiry without advancing the trace clock.
            let last = drops.last ?? -60
            var storm = false
            for (index, loss) in drops.enumerated() where index >= 2 {
                storm = loss - drops[index - 2] <= 60 || (storm && loss - drops[index - 1] < 60)
            }
            let losses = drops.filter { last - $0 <= 60 }.count
            for time in [0, 14, 15, 29, 30, 59, 60].map({ second + $0 }) {
                let end = holds.filter { $0.contains(time) }.map(\.upperBound).max()
                let wanted: DisplayStability.State
                if storm && time < last + 60 {
                    wanted = .storm(dropouts: losses, until: date(max(last + 60, end ?? 0)))
                } else if let end {
                    wanted = .settling(until: date(end))
                } else {
                    wanted = .stable
                }
                let actual = link.state(at: date(time))
                if actual != wanted { return ["at \(time)s expected \(wanted), got \(actual)"] }
            }
            return []
        }
    }

    func info() -> TestInfo { TestInfo(id: "display-stability", description: "wake and HDMI holds, own writes and dropout storms", maxSteps: 32) }
    func hosts() -> [String: AnyTearHost] { ["mac": mainActorHost(Mac.self)] }
    func choices(_ w: World<Void>) -> [Choice<Action>] {
        [.generated(name: "display", gen: g.object([
            "event": g.element(["wake", "change", "change", "ownWrite", "bounce", "bounce", "poll"]),
            "advance": g.element([0, 0, 1, 1, 5, 14, 15, 29, 30, 59, 60, 61]),
            "count": g.element([1, 2, 3])
        ], order: ["event", "advance", "count"]))]
    }
    func act(_ w: inout World<Void>, _ action: Action) throws { _ = w.send("mac", action) }
    func reply(_ w: inout World<Void>, _ sent: Sent, _ reply: TearHost.JSONValue) throws {
        let failures = try decodeJSON(reply, as: [String].self)
        if let first = failures.first { throw TestFailure.mismatch("link", expected: "correct", observed: first, message: "display write hold") }
    }
}

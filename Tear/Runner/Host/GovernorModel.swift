import Foundation
import TearHost

struct GovernorModel: TearTest {
    typealias State = Void
    struct Action: Codable, Sendable {
        let kind: String
        let advance: Int
        let requests: Int
    }

    @MainActor final class Mac: MainActorTearHostApp {
        typealias Action = GovernorModel.Action
        typealias Reply = [String]
        typealias Snap = TearHost.JSONValue

        var governor = ActionGovernor()
        var second = 0
        // Each permit returns to the pool after ten minutes. A trip outlasts all permits.
        var returns: [ActionGovernor.Kind: [Int]] = [:]
        var resume: [ActionGovernor.Kind: Int] = [:]
        init(ctx: HostCtx) throws {}

        func act(_ action: Action, ctx: HostCtx) throws -> Reply {
            second += action.advance
            let now = Date(timeIntervalSince1970: Double(second))
            let kind = ActionGovernor.Kind(rawValue: action.kind)!
            if action.requests == 0 {
                governor.reset(kind)
                returns[kind] = []
                resume[kind] = nil
            }
            var failures: [String] = []
            for _ in 0..<action.requests {
                if second >= resume[kind, default: 0] {
                    if returns[kind, default: []].count(where: { $0 > second }) == 6 {
                        resume[kind] = second + 900
                    } else {
                        returns[kind, default: []].append(second + 600)
                    }
                }
                let expected = second >= resume[kind, default: 0]
                if governor.request(kind, now: now).isAllowed != expected { failures.append("permit") }
            }
            let paused = ActionGovernor.Kind.allCases.filter { resume[$0, default: 0] > second }
            if governor.trippedKinds(now: now) != paused { failures.append("paused kinds") }
            return failures
        }
    }

    func info() -> TestInfo { TestInfo(id: "governor", description: "independent rolling budgets, reset and cooldown", maxSteps: 24) }
    func hosts() -> [String: AnyTearHost] { ["mac": mainActorHost(Mac.self)] }
    func choices(_ w: World<Void>) -> [Choice<Action>] {
        [.generated(name: "burst", gen: g.object([
            "kind": g.element(ActionGovernor.Kind.allCases.map(\.rawValue)),
            "advance": g.element([0, 0, 1, 599, 600, 899, 900]),
            "requests": g.element([0, 1, 3, 6, 7, 8])
        ], order: ["kind", "advance", "requests"]))]
    }
    func act(_ w: inout World<Void>, _ action: Action) throws { _ = w.send("mac", action) }
    func reply(_ w: inout World<Void>, _ sent: Sent, _ reply: TearHost.JSONValue) throws {
        let failures = try decodeJSON(reply, as: [String].self)
        if let first = failures.first { throw TestFailure.mismatch("budget", expected: "correct", observed: first, message: "automatic actions") }
    }
}

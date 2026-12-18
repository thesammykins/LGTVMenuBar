import Foundation
import TearHost

struct DiagnosticsModel: TearTest {
    typealias State = Void
    struct Action: Codable, Sendable {
        let mode: String
        let count: Int
    }

    @MainActor final class Mac: MainActorTearHostApp {
        typealias Action = DiagnosticsModel.Action
        typealias Reply = Bool
        typealias Snap = TearHost.JSONValue
        struct Export: Decodable {
            struct Row: Decodable { let message: String }
            let entries: [Row]
            let entry_count: Int
        }
        let logger = DiagnosticLogger()
        var next = 0
        var expected: [Int] = []
        init(ctx: HostCtx) throws {}

        func act(_ action: Action, ctx: HostCtx) throws -> Bool {
            if action.mode == "clear" {
                logger.clear()
                expected = []
            } else if action.mode != "export" {
                if action.mode == "off" { logger.disable() } else { logger.enable() }
                logger.setDebugMode(action.mode == "debug")
                for _ in 0..<action.count {
                    let warning = next.isMultiple(of: 2)
                    logger.log(level: warning ? "warning" : "info", category: "TVController", message: String(next))
                    if action.mode == "debug" || (action.mode == "normal" && warning) { expected.append(next) }
                    next += 1
                }
            }
            let retained = expected.suffix(5000)
            if action.mode == "export" {
                let export = try JSONDecoder().decode(Export.self, from: logger.exportJSON())
                guard export.entry_count == retained.count, export.entries.map(\.message) == retained.map(String.init) else { return false }
            }
            return logger.entryCount == retained.count && logger.recentEntryCount == retained.count
        }
    }

    func info() -> TestInfo { TestInfo(id: "diagnostics", description: "log filtering, capacity, clear and export order", maxSteps: 10) }
    func hosts() -> [String: AnyTearHost] { ["mac": mainActorHost(Mac.self)] }
    func choices(_ w: World<Void>) -> [Choice<Action>] {
        [.generated(name: "log", gen: g.object([
            "mode": g.element(["debug", "normal", "off", "clear", "export"]),
            "count": g.element([1, 4999, 5000, 5001, 10001])
        ], order: ["mode", "count"]))]
    }
    func act(_ w: inout World<Void>, _ action: Action) throws { _ = w.send("mac", action) }
    func reply(_ w: inout World<Void>, _ sent: Sent, _ reply: TearHost.JSONValue) throws {
        if try !decodeJSON(reply, as: Bool.self) {
            throw TestFailure.mismatch("retention", expected: true, observed: false, message: "last 5000 accepted events")
        }
    }
}

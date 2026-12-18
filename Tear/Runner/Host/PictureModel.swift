import Foundation
import TearHost

struct PictureModel: TearTest {
    typealias State = Void
    struct Action: Codable, Sendable {
        let event: String
        let level: Int
    }

    @MainActor final class Mac: MainActorTearHostApp {
        typealias Action = PictureModel.Action
        typealias Reply = Bool
        typealias Snap = TearHost.JSONValue

        enum Failure: Error { case refused }
        var state = PictureState()
        var pending: Int?
        var late: Int?
        var confirmed: Int?
        var editable = false
        var failed = false
        init(ctx: HostCtx) throws {}

        func act(_ action: Action, ctx: HostCtx) throws -> Bool {
            let picture = RootPicture(mode: "game", values: [.contrast: action.level],
                                      dimension: action.event == "readonly" ? [:] : ["input": "hdmi1"],
                                      tvID: UUID(uuidString: "00000000-0000-0000-0000-000000000001")!, host: "tv", port: 22)
            switch action.event {
            case "read", "write":
                if pending == nil && (action.event == "read" || editable) {
                    pending = state.begin()
                    failed = false
                }
            case "input", "disconnect":
                if let pending { late = pending }
                pending = nil
                confirmed = nil
                failed = false
                editable = false
                state.invalidate()
            case "late":
                if let late { state.finish(.success(picture), generation: late) }
            default:
                if let pending {
                    failed = action.event == "refused"
                    if !failed { confirmed = action.level }
                    editable = !failed && action.event != "readonly"
                    state.finish(failed ? .failure(Failure.refused) : .success(picture), generation: pending)
                    self.pending = nil
                }
            }
            return state.picture?.values[.contrast] == confirmed && state.busy == (pending != nil)
                && (state.error != nil) == failed && !state.canEdit(.sharpness)
                && state.canEdit(.contrast) == (editable && pending == nil)
        }
    }

    func info() -> TestInfo { TestInfo(id: "picture", description: "only current, confirmed picture values are editable", maxSteps: 32) }
    func hosts() -> [String: AnyTearHost] { ["mac": mainActorHost(Mac.self)] }
    func choices(_ w: World<Void>) -> [Choice<Action>] {
        [.generated(name: "picture", gen: g.object([
            "event": g.element(["read", "write", "reply", "readonly", "refused", "input", "disconnect", "late"]),
            "level": g.element([0, 50, 85, 100])
        ], order: ["event", "level"]))]
    }
    func act(_ w: inout World<Void>, _ action: Action) throws { _ = w.send("mac", action) }
    func reply(_ w: inout World<Void>, _ sent: Sent, _ reply: TearHost.JSONValue) throws {
        if try !decodeJSON(reply, as: Bool.self) {
            throw TestFailure.mismatch("picture-state", expected: true, observed: false, message: "unconfirmed or stale picture")
        }
    }
}

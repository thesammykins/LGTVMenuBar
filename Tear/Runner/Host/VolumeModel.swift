import TearHost

struct VolumeModel: TearTest {
    typealias State = Void
    struct Action: Codable, Sendable {
        let event: String
        let level: Int
    }

    @MainActor final class Mac: MainActorTearHostApp {
        typealias Action = VolumeModel.Action
        typealias Reply = Bool
        typealias Snap = TearHost.JSONValue

        var levels = VolumeState()
        var tv = 0
        var connected = true
        var listeningToTV = true
        var speaker: Int?
        var request: (generation: Int, stillCurrent: Bool)?
        init(ctx: HostCtx) throws {}

        func act(_ action: Action, ctx: HostCtx) throws -> Bool {
            switch action.event {
            case "tv", "speaker":
                listeningToTV = action.event == "tv"
                speaker = nil
                request?.stillCurrent = false
                levels.select(external: !listeningToTV)
            case "subscription":
                tv = action.level
                levels.tv = .init(level: tv, muted: false)
            case "read": request = (levels.generation, !listeningToTV)
            case "reply":
                if let request {
                    levels.receive(.init(level: action.level, muted: true), generation: request.generation)
                    if request.stillCurrent { speaker = action.level }
                    self.request = nil
                }
            default: connected.toggle()
            }
            let expected = listeningToTV ? tv : speaker
            return levels.current?.level == expected && levels.current?.muted == expected.map { _ in !listeningToTV }
                && levels.canControl(tvConnected: connected) == (listeningToTV ? connected : speaker != nil)
        }
    }

    func info() -> TestInfo { TestInfo(id: "volume", description: "only the selected device owns volume, mute and keyboard capture", maxSteps: 32) }
    func hosts() -> [String: AnyTearHost] { ["mac": mainActorHost(Mac.self)] }
    func choices(_ w: World<Void>) -> [Choice<Action>] {
        [.generated(name: "audio", gen: g.object([
            "event": g.element(["tv", "speaker", "subscription", "read", "reply", "connection"]),
            "level": g.element([0, 1, 17, 98, 100])
        ], order: ["event", "level"]))]
    }
    func act(_ w: inout World<Void>, _ action: Action) throws { _ = w.send("mac", action) }
    func reply(_ w: inout World<Void>, _ sent: Sent, _ reply: TearHost.JSONValue) throws {
        if try !decodeJSON(reply, as: Bool.self) {
            throw TestFailure.mismatch("volume-owner", expected: true, observed: false, message: "stale or wrong output")
        }
    }
}

import Foundation
import TearHost

struct PowerModel: TearTest {
    typealias State = Void
    struct Action: Codable, Sendable {
        let event: String
        let advance: Int
    }

    @MainActor final class Mac: MainActorTearHostApp {
        typealias Action = PowerModel.Action
        typealias Reply = [String]
        typealias Snap = TearHost.JSONValue

        var config = TVConfiguration(
            id: UUID(uuidString: "00000000-0000-0000-0000-000000000001")!,
            name: "Monitor", ipAddress: "", macAddress: "", switchInputOnWake: true,
            enablePCMode: true, refreshPixelsDuringDowntime: true
        )
        var connected = true
        var locked = false
        var withinHours = true
        var due: Bool? = true
        var idle = 0
        var dark = false
        var refreshing = false
        var labels: Set<String> = []
        var foreground = TVForeground.input(.hdmi1)
        // Independent of webOS parsing. An overlay must preserve the last viewer choice.
        var source = "HDMI_1"
        init(ctx: HostCtx) throws {}

        func act(_ action: Action, ctx: HostCtx) throws -> Reply {
            idle += action.advance
            switch action.event {
            case "hdmi1", "hdmi2", "netflix":
                source = ["hdmi1": "HDMI_1", "hdmi2": "HDMI_2"][action.event] ?? "app"
                foreground = TVForeground.from(appId: "com.webos.app." + action.event) ?? .unknown
                connected = true
                dark = false
                refreshing = false
            case "home", "screensaver":
                foreground = TVForeground.from(appId: "com.webos.app." + action.event) ?? foreground
            case "unknown": source = "unknown"; foreground = .unknown
            case "prefer1": config.preferredInput = "HDMI_1"
            case "prefer2": config.preferredInput = "HDMI_2"
            case "invalid": config.preferredInput = "missing"
            case "sleepSetting": config.sleepWithMac.toggle()
            case "wakeSetting": config.wakeWithMac.toggle()
            case "menuSetting": config.wakeOnMenuOpen.toggle()
            case "switchSetting": config.switchInputOnWake.toggle()
            case "pcSetting": config.enablePCMode.toggle()
            case "careSetting": config.refreshPixelsDuringDowntime.toggle()
            case "hours": withinHours.toggle()
            case "due": due = true
            case "unavailable": due = nil
            case "finished": due = false; refreshing = false
            case "disconnect": connected = false
            case "lock": locked = true
            case "input": idle = 0
            case "screenUnlock": locked = false
            default: break
            }

            // Probe both kinds of sleep and panel care at every transition, including
            // immediately after an unlock or input change. Only apply the event sent.
            let ours = source == config.preferredInput
            for kind in [PowerPolicy.Idle.displaySleep, .macSleep] {
                let decision = PowerPolicy.sleepDecision(config: config, isConnected: connected, foreground: foreground, idle: kind)
                let allowed = connected && config.sleepWithMac
                let safe = ours || source == "unknown"
                switch decision {
                case .skip where !allowed, .leaveOn where allowed && !safe: break
                case .powerOff where allowed && safe && kind == .macSleep: break
                case .screenOff where allowed && safe && kind == .displaySleep: break
                default: return ["\(kind) on \(source), preferred \(config.preferredInput), allowed \(allowed): \(decision)"]
                }
            }
            let care = PanelCarePolicy.powerOffDecision(
                isEnabled: config.refreshPixelsDuringDowntime, isMacLocked: locked,
                isWithinAllowedHours: withinHours,
                status: due.map { PanelCareStatus(panelHours: 300, refreshCount: 5, longRefreshCount: 0, isRefreshDue: $0) },
                isConnected: connected, foreground: foreground, preferredInput: config.preferredInput
            )
            let eligible = locked && ours && due == true && connected && withinHours && config.refreshPixelsDuringDowntime
            if (care == .powerOff) != eligible {
                return ["panel care on \(source), locked \(locked), eligible \(eligible): \(care)"]
            }
            if action.event == "careCheck" && eligible {
                connected = false
                dark = true
                refreshing = true
            } else if let kind = PowerPolicy.Idle(rawValue: action.event), connected, config.sleepWithMac, ours || source == "unknown" {
                dark = true
                if kind == .macSleep {
                    connected = false
                    refreshing = config.refreshPixelsDuringDowntime && due == true
                }
            }
            guard let trigger = PowerPolicy.Trigger(rawValue: action.event) else { return [] }
            let proceed = PanelCarePolicy.wakeDecision(trigger: trigger, userIdleSeconds: Double(idle)) == .proceed
            let unattended = (trigger == .systemWake || trigger == .screenWake) && idle >= 30
            if proceed == unattended { return ["\(trigger), idle \(idle)s, proceed \(proceed)"] }

            var automatic: [PowerPolicy.Trigger] = [.systemWake, .screenWake, .screenUnlock]
            if config.wakeOnMenuOpen { automatic.append(.menuOpened) }
            let wake = trigger == .userRequested || (config.wakeWithMac && automatic.contains(trigger))
            let wanted: PowerPolicy.TriggerDecision = wake ? .wake : (connected ? .nothing : .reconnectOnly)
            let actual = PowerPolicy.decision(for: trigger, config: config, isConnected: connected)
            if wanted != actual { return ["\(trigger): expected \(wanted), got \(actual)"] }

            // The controller owns the already-on guard, not postWakeActions. Simulate
            // successful wakes only; a quiet reconnect never grants input ownership.
            if refreshing && !proceed { return [] }
            refreshing = false
            if !dark && actual == .reconnectOnly { connected = true }
            guard actual == .wake else { return [] }
            connected = true
            guard dark else { return [] }
            dark = false
            let target = config.preferredInput
            let actions = PowerPolicy.postWakeActions(config: config, foreground: foreground, preferredInputIsPCMode: labels.contains(target))
            let valid = ["HDMI_1", "HDMI_2"].contains(target)
            let change = valid && config.switchInputOnWake && !ours
            let label = valid && config.enablePCMode && !labels.contains(target)
            if actions.switchInput != change || actions.setPCMode != label {
                return ["after wake from \(source): expected switch \(change), label \(label), got \(actions)"]
            }
            if change {
                source = target
                foreground = .input(target == "HDMI_1" ? .hdmi1 : .hdmi2)
            }
            if label { labels.insert(target) }
            return []
        }
    }

    func info() -> TestInfo { TestInfo(id: "power", description: "sleep, viewer choice, panel care and wake ownership", maxSteps: 40) }
    func hosts() -> [String: AnyTearHost] { ["mac": mainActorHost(Mac.self)] }
    func choices(_ w: World<Void>) -> [Choice<Action>] {
        [.generated(name: "automation", gen: g.object([
            "event": g.element([
                "hdmi1", "hdmi2", "netflix", "home", "screensaver", "unknown", "prefer1", "prefer2", "invalid",
                "sleepSetting", "wakeSetting", "menuSetting", "switchSetting", "pcSetting", "careSetting",
                "lock", "hours", "due", "unavailable", "finished", "input", "disconnect", "careCheck", "careCheck",
                "macSleep", "displaySleep", "macSleep", "displaySleep", "systemWake", "screenWake", "screenUnlock",
                "menuOpened", "appActivated", "userRequested"
            ]),
            "advance": g.element([0, 0, 1, 29, 30, 31])
        ], order: ["event", "advance"]))]
    }
    func act(_ w: inout World<Void>, _ action: Action) throws { _ = w.send("mac", action) }
    func reply(_ w: inout World<Void>, _ sent: Sent, _ reply: TearHost.JSONValue) throws {
        let failures = try decodeJSON(reply, as: [String].self)
        if let first = failures.first { throw TestFailure.mismatch("automation", expected: "correct", observed: first, message: "power and panel care") }
    }
}

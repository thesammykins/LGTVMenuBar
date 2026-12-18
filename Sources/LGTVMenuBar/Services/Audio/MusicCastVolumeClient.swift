import Foundation

/// Yamaha Extended Control API (Basic), §§4.2, 5.1, 5.5 and 5.6. Only the main zone.
struct MusicCastVolumeClient: SpeakerVolumeClientProtocol {
    private let http: AudioHTTP

    init(host: String, port: Int = 80) {
        http = AudioHTTP(host: host, port: port)
    }

    func getPlayerStatus() async throws -> (volume: Int, isMuted: Bool) {
        let state = try await volumeState()
        return (state.percent, state.muted)
    }

    func volumeUp() async throws {
        let state = try await volumeState()
        if state.volume < state.limit { try await writeVolume(state.volume + state.step, limit: state.limit) }
    }

    func volumeDown() async throws {
        let state = try await volumeState()
        if state.volume > state.minimum { try await writeVolume(state.volume - state.step, limit: state.limit) }
    }

    func setVolume(_ volume: Int) async throws {
        let state = try await volumeState()
        let target = state.rawVolume(percent: min(max(volume, 0), 100))
        if target != state.volume { try await writeVolume(target, limit: state.limit) }
    }

    private func writeVolume(_ target: Int, limit: Int) async throws {
        _ = try await request("main/setVolume", query: URLQueryItem(name: "volume", value: String(target)))
        let reply = try await request("main/getStatus")
        guard reply.volume == target, reply.maxVolume == limit else {
            throw AudioControlError.unconfirmed
        }
    }

    func setMute(_ muted: Bool) async throws {
        _ = try await request("main/setMute", query: URLQueryItem(name: "enable", value: String(muted)))
        guard try await request("main/getStatus").mute == muted else { throw AudioControlError.unconfirmed }
    }

    private struct VolumeState {
        let minimum: Int
        let limit: Int
        let step: Int
        let volume: Int
        let muted: Bool

        // Only the slider uses percentages. Buttons always move one native step,
        // even when two adjacent raw values display the same percentage.
        var percent: Int {
            let span = limit - minimum
            return ((volume - minimum) * 100 + span / 2) / span
        }

        func rawVolume(percent: Int) -> Int {
            let steps = (limit - minimum) / step
            return minimum + ((steps * percent + 50) / 100) * step
        }
    }

    private func volumeState() async throws -> VolumeState {
        // Never guess a 0...100 or receiver-specific raw range. The user's Max Volume
        // setting can be lower than the hardware maximum and can change between calls.
        let features = try await request("system/getFeatures")
        guard let zones = features.zone?.filter({ $0.id == "main" }), zones.count == 1,
              let ranges = zones[0].rangeStep?.filter({ $0.id == "volume" }), ranges.count == 1 else {
            throw AudioControlError.invalidRange
        }
        let range = ranges[0]
        let status = try await request("main/getStatus")
        // Bound wire integers before doing arithmetic in 64-bit Int.
        guard Int32(exactly: range.min) != nil, Int32(exactly: range.max) != nil,
              range.step > 0, let limit = status.maxVolume, range.min < limit, limit <= range.max,
              (limit - range.min).isMultiple(of: range.step),
              let volume = status.volume, (range.min...limit).contains(volume),
              (volume - range.min).isMultiple(of: range.step), let muted = status.mute else {
            throw AudioControlError.invalidRange
        }
        return VolumeState(minimum: range.min, limit: limit, step: range.step, volume: volume, muted: muted)
    }

    private struct Reply: Decodable {
        let responseCode: Int
        let zone: [Zone]?
        let volume: Int?
        let maxVolume: Int?
        let mute: Bool?

        enum CodingKeys: String, CodingKey {
            case responseCode = "response_code", maxVolume = "max_volume"
            case zone, volume, mute
        }

        struct Zone: Decodable {
            let id: String
            let rangeStep: [RangeStep]?

            enum CodingKeys: String, CodingKey {
                case id, rangeStep = "range_step"
            }
        }

        struct RangeStep: Decodable {
            let id: String
            let min: Int
            let max: Int
            let step: Int
        }
    }

    private func request(_ path: String, query: URLQueryItem? = nil) async throws -> Reply {
        let request = try http.request("/YamahaExtendedControl/v1/" + path, query: query)
        let data = try await http.send(request)
        guard let reply = try? JSONDecoder().decode(Reply.self, from: data) else { throw AudioControlError.invalidReply }
        guard reply.responseCode == 0 else { throw AudioControlError.rejected(reply.responseCode) }
        return reply
    }
}

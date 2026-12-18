import Foundation

public enum VolumeControlTarget: Hashable, Sendable, RawRepresentable, Codable {
    case tv
    // Keep the existing selection and custom port across upgrades.
    case arylic
    case speaker(UUID)

    public init?(rawValue: String) {
        switch rawValue {
        case "tv": self = .tv
        case "arylic": self = .arylic
        default:
            guard let id = UUID(uuidString: rawValue) else { return nil }
            self = .speaker(id)
        }
    }

    public var rawValue: String {
        switch self {
        case .tv: "tv"
        case .arylic: "arylic"
        case .speaker(let id): id.uuidString
        }
    }
}

struct Speaker: Identifiable, Codable, Equatable, Sendable {
    enum System: String, CaseIterable, Codable, Sendable {
        case arylic = "Arylic", sonos = "Sonos", yamaha = "Yamaha MusicCast"

        var port: Int {
            switch self {
            case .arylic: 8899
            case .sonos: 1400
            case .yamaha: 80
            }
        }
    }

    var id = UUID()
    var name: String
    var system: System
    var host: String
    var port: Int
    var timeout: Double = 5

    var label: String { "\(name) · \(system.rawValue)" }

    var problem: String? {
        if name.isEmpty || name.count > 40 || name != name.trimmingCharacters(in: .whitespacesAndNewlines) {
            return "Enter a speaker name of up to 40 characters."
        }
        if host != host.trimmingCharacters(in: .whitespacesAndNewlines) || InputValidation.host(host) != nil {
            return "Enter the speaker’s IP address or host name."
        }
        if !(1...65535).contains(port) { return "Enter a port from 1 to 65535." }
        if !(timeout > 0 && timeout <= 60) { return "Enter a timeout greater than 0 and up to 60 seconds." }
        return nil
    }
}

import CoreFoundation
import Foundation

/// User picture controls and integer ranges from bscpylgtv/docs/available_settings_C2.md.
enum PictureControl: String, CaseIterable, Sendable {
    case backlight // OLED pixel brightness, not the black level
    case contrast
    case brightness // Screen brightness
    case color
    case sharpness

    var range: ClosedRange<Int> { self == .sharpness ? 0...50 : 0...100 }

    fileprivate func value(from raw: Any?) -> Int? {
        // webOS usually returns decimal strings. JSON booleans also bridge to Int as 0/1.
        let value: Int?
        if let text = raw as? String {
            value = Int(text)
        } else if let number = raw as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() {
            value = Int(exactly: number)
        } else {
            return nil
        }
        guard let value, range.contains(value) else { return nil }
        return value
    }
}

struct RootPicture: Equatable, Sendable {
    let mode: String
    let values: [PictureControl: Int]
    var input: String? { dimension["input"] }

    fileprivate let dimension: [String: String]
    fileprivate let tvID: UUID
    fileprivate let host: String
    fileprivate let port: Int

    fileprivate func sameContext(as other: Self) -> Bool {
        tvID == other.tvID && host == other.host && port == other.port &&
            mode == other.mode && dimension == other.dimension
    }
}

enum RootPictureError: LocalizedError {
    case unavailable, invalidValue, rejected, stale, notConfirmed

    var errorDescription: String? {
        switch self {
        case .unavailable: "Picture controls are unavailable. Check root access and the current TV input."
        case .invalidValue: "That value is outside the range for this picture control."
        case .rejected: "The TV did not accept the picture request."
        case .stale: "The TV input or picture settings changed. Read them again before adjusting the picture."
        case .notConfirmed: "The TV did not confirm the new picture value."
        }
    }
}

extension RootAccessService {
    private func checkPictureReply(_ reply: [String: Any]) throws {
        guard let result = reply["returnValue"] as? NSNumber,
              CFGetTypeID(result) == CFBooleanGetTypeID(), result.boolValue else { throw RootPictureError.rejected }
    }

    func readPicture() async throws -> RootPicture {
        guard isUsable, let config = configurationProvider() else { throw RootPictureError.unavailable }
        let reply = try await luna("luna://com.webos.settingsservice/getSystemSettings", parameters: [
            "category": "picture", "keys": ["pictureMode"] + PictureControl.allCases.map(\.rawValue)
        ])
        try checkPictureReply(reply)
        guard let settings = reply["settings"] as? [String: Any],
              let mode = settings["pictureMode"] as? String, !mode.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw RootPictureError.unavailable
        }
        let dimension = reply["dimension"] as? [String: String] ?? [:]
        if let reported = dimension["pictureMode"], reported != mode { throw RootPictureError.stale }
        var values: [PictureControl: Int] = [:]
        for control in PictureControl.allCases {
            values[control] = control.value(from: settings[control.rawValue])
        }
        guard !values.isEmpty else { throw RootPictureError.unavailable }
        guard isUsable, let current = configurationProvider(), current.id == config.id,
              current.ipAddress == config.ipAddress, current.rootAccess == config.rootAccess else {
            throw RootPictureError.stale
        }
        return RootPicture(mode: mode, values: values, dimension: dimension, tvID: config.id,
                           host: config.rootAccess.effectiveHost(tvAddress: config.ipAddress), port: config.rootAccess.effectivePort)
    }

    /// A user edit to one control. A missing input makes the snapshot read-only.
    func setPicture(_ control: PictureControl, to value: Int, basedOn snapshot: RootPicture) async throws -> RootPicture {
        guard control.range.contains(value) else { throw RootPictureError.invalidValue }
        guard let old = snapshot.values[control], let input = snapshot.input,
              !input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw RootPictureError.unavailable }

        let current = try await readPicture()
        guard current.sameContext(as: snapshot), current.values[control] == old else { throw RootPictureError.stale }
        if old == value { return current }

        // Pin the edit to the observed preset as well as checking it on both sides of the write.
        var dimension = ["input": input, "pictureMode": current.mode]
        dimension["dynamicRange"] = current.dimension["dynamicRange"]
        try Task.checkCancellation()
        let reply = try await luna("luna://com.webos.settingsservice/setSystemSettings", parameters: [
            "category": "picture", "dimension": dimension, "settings": [control.rawValue: String(value)]
        ])
        try checkPictureReply(reply)
        let confirmed = try await readPicture()
        guard confirmed.sameContext(as: current) else { throw RootPictureError.stale }
        guard confirmed.values[control] == value else { throw RootPictureError.notConfirmed }
        return confirmed
    }
}

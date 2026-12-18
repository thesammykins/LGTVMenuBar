import Foundation

/// User picture controls and integer ranges from bscpylgtv/docs/available_settings_C2.md.
enum PictureControl: String, CaseIterable, Sendable {
    case backlight // OLED pixel brightness, not the black level
    case contrast
    case brightness // Screen brightness
    case color
    case sharpness

    var range: ClosedRange<Int> { self == .sharpness ? 0...50 : 0...100 }
}

struct RootPicture: Equatable, Sendable {
    let mode: String
    var values: [PictureControl: Int]
    var input: String? { dimension["input"] }

    let dimension: [String: String]
    let tvID: UUID
    let host: String
    let port: Int

    func sameContext(as other: Self) -> Bool {
        tvID == other.tvID && host == other.host && port == other.port &&
            mode == other.mode && dimension == other.dimension
    }
}

/// A drag never changes the confirmed values. An uncertain write leaves the previous
/// values visible but locked until another read; a changed input discards them entirely.
struct PictureState {
    private(set) var picture: RootPicture?
    private(set) var generation = 0
    private(set) var busy = false
    private(set) var error: String?

    init(picture: RootPicture? = nil) { self.picture = picture }

    func canEdit(_ control: PictureControl) -> Bool {
        !busy && error == nil && picture?.values[control] != nil &&
            picture?.input?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
    }

    mutating func begin() -> Int {
        generation += 1
        busy = true
        error = nil
        return generation
    }

    mutating func finish(_ result: Result<RootPicture, Error>, generation: Int) {
        guard busy, generation == self.generation else { return }
        busy = false
        switch result {
        case .success(let confirmed): picture = confirmed
        case .failure(let failure): error = failure.localizedDescription
        }
    }

    mutating func invalidate() {
        generation += 1
        busy = false
        picture = nil
        error = nil
    }
}

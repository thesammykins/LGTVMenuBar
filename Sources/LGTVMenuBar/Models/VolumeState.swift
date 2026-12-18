/// WebOS keeps sending volume updates even while another device owns the controls.
struct VolumeState: Sendable {
    struct Reading: Equatable, Sendable {
        var level: Int
        var muted: Bool
    }

    var tv = Reading(level: 0, muted: false)
    private(set) var speaker: Reading?
    private(set) var generation = 0
    private(set) var target: VolumeControlTarget = .tv
    var external: Bool { target != .tv }

    var current: Reading? { external ? speaker : tv }
    func canControl(tvConnected: Bool) -> Bool { external ? speaker != nil : tvConnected }

    func acceptsKey(from capture: Int, tvConnected: Bool) -> Bool {
        capture == generation && canControl(tvConnected: tvConnected)
    }

    mutating func select(_ target: VolumeControlTarget) {
        self.target = target
        invalidateReading()
    }

    mutating func invalidateReading() {
        generation += 1
        speaker = nil
    }

    mutating func receive(_ reading: Reading, generation: Int) {
        guard external, generation == self.generation else { return }
        speaker = reading
    }
}

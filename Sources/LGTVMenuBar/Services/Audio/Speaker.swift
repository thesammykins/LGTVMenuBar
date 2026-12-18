#if LOCAL_ARYLIC_BUILD
extension Speaker {
    func client() -> any SpeakerVolumeClientProtocol {
        switch system {
        case .arylic: ArylicVolumeClient(settings: .init(host: host, port: port, timeout: timeout))
        case .sonos: SonosVolumeClient(host: host, port: port)
        case .yamaha: MusicCastVolumeClient(host: host, port: port)
        }
    }
}
#endif

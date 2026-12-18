#if LOCAL_ARYLIC_BUILD

import Foundation
import Network

// MARK: - ArylicError

/// Errors that can occur during Arylic TCP communication.
public enum ArylicError: Error, Equatable, LocalizedError {
    case connectionFailed(String)
    case invalidResponse(String)
    case timeout

    public var errorDescription: String? {
        switch self {
        case .connectionFailed(let message):
            return "Connection to Arylic device failed: \(message)"
        case .invalidResponse(let message):
            return "Invalid response from Arylic device: \(message)"
        case .timeout:
            return "Arylic device communication timed out"
        }
    }
}

// MARK: - ArylicVolumeClient

/// TCP client for communicating with Arylic audio device volume control API.
///
/// Communicates via TCP sockets on port 8899 using a binary packet protocol:
/// - Header: 4 bytes (0x18, 0x96, 0x18, 0x20)
/// - Length: 4 bytes, little-endian UInt32, length of payload
/// - Checksum: 4 bytes, little-endian UInt32, sum of all payload bytes
/// - Reserved: 8 zero bytes
/// - Payload: ASCII command string
public final class ArylicVolumeClient: ArylicVolumeClientProtocol, Sendable {
    private let settings: ArylicSettings

    public init(settings: ArylicSettings) {
        self.settings = settings
    }

    // MARK: - ArylicVolumeClientProtocol

    public func getPlayerStatus() async throws -> (volume: Int, isMuted: Bool) {
        let volume = try await readVolume()
        return (volume, try await readMute())
    }

    private func readVolume() async throws -> Int {
        let response = try await sendCommand("MCU+PAS+RAKOIT:VOL&", expectResponse: true)
        return try Self.parseVolumeValue(from: response)
    }

    private func readMute() async throws -> Bool {
        let response = try await sendCommand("MCU+PAS+RAKOIT:MUT&", expectResponse: true)
        return try Self.parseMuteValue(from: response)
    }

    public func volumeUp() async throws {
        let volume = try await readVolume()
        if volume < 100 { try await setVolume(volume + 1) }
    }

    public func volumeDown() async throws {
        let volume = try await readVolume()
        if volume > 0 { try await setVolume(volume - 1) }
    }

    // SET has no reliable acknowledgement. Confirm only the field we changed.
    public func setVolume(_ volume: Int) async throws {
        let target = min(max(volume, 0), 100)
        _ = try await sendCommand("MCU+PAS+RAKOIT:VOL:\(target)&", expectResponse: false)
        let reported = try await readVolume()
        guard reported == target else {
            throw ArylicError.invalidResponse("Requested volume \(target), but the device reported \(reported).")
        }
    }

    public func setMute(_ muted: Bool) async throws {
        let muteValue = muted ? "1" : "0"
        _ = try await sendCommand("MCU+PAS+RAKOIT:MUT:\(muteValue)&", expectResponse: false)
        guard try await readMute() == muted else {
            throw ArylicError.invalidResponse(muted ? "The device is still unmuted." : "The device is still muted.")
        }
    }

    // MARK: - Packet building and parsing

    private static let magic: [UInt8] = [0x18, 0x96, 0x18, 0x20]
    private static let headerSize = 20

    internal static func buildPacket(command: String) -> Data {
        let payload = Data(command.utf8)
        let length = UInt32(payload.count)
        let checksum = payload.reduce(UInt32(0)) { $0 &+ UInt32($1) }

        var packet = Data(magic)
        withUnsafeBytes(of: length.littleEndian) { packet.append(contentsOf: $0) }
        withUnsafeBytes(of: checksum.littleEndian) { packet.append(contentsOf: $0) }
        packet.append(Data(repeating: 0, count: 8))
        packet.append(payload)
        return packet
    }

    private static func payloadLength(in data: Data) throws -> Int {
        guard data.count >= headerSize else {
            throw ArylicError.invalidResponse("Response packet too short (< 20 bytes)")
        }
        guard data.starts(with: magic) else {
            throw ArylicError.invalidResponse("Invalid packet header")
        }
        let length = data.withUnsafeBytes {
            Int($0.loadUnaligned(fromByteOffset: 4, as: UInt32.self).littleEndian)
        }
        // A BP10XX volume or mute response is only a few dozen bytes.
        guard (1...1024).contains(length) else {
            throw ArylicError.invalidResponse("Invalid payload length: \(length)")
        }
        return length
    }

    internal static func parseResponsePayload(from data: Data) throws -> String {
        let length = try payloadLength(in: data)
        let payload = data.dropFirst(headerSize).prefix(length)
        guard payload.count == length else {
            throw ArylicError.invalidResponse("Response packet incomplete")
        }
        let checksum = data.withUnsafeBytes {
            $0.loadUnaligned(fromByteOffset: 8, as: UInt32.self).littleEndian
        }
        guard payload.reduce(UInt32(0), { $0 &+ UInt32($1) }) == checksum else {
            throw ArylicError.invalidResponse("Invalid payload checksum")
        }
        guard let text = String(data: payload, encoding: .ascii) else {
            throw ArylicError.invalidResponse("Failed to decode payload as ASCII")
        }
        return text
    }

    internal static func parseVolumeValue(from response: String) throws -> Int {
        let trimmed = response.hasSuffix("&") ? String(response.dropLast()) : response
        let prefix = "MCU+PAS+RAKOIT:VOL:"
        let digits = trimmed.dropFirst(prefix.count)
        guard trimmed.hasPrefix(prefix), digits.utf8.allSatisfy({ (48...57).contains($0) }),
              let volume = Int(digits), (0...100).contains(volume) else {
            throw ArylicError.invalidResponse("Invalid volume response format: \(response)")
        }
        return volume
    }

    internal static func parseMuteValue(from response: String) throws -> Bool {
        let trimmed = response.hasSuffix("&") ? String(response.dropLast()) : response
        switch trimmed {
        case "MCU+PAS+RAKOIT:MUT:0": return false
        case "MCU+PAS+RAKOIT:MUT:1": return true
        default: throw ArylicError.invalidResponse("Invalid mute response format: \(response)")
        }
    }

    // MARK: - TCP communication

    private func sendCommand(_ command: String, expectResponse: Bool) async throws -> String {
        guard let number = UInt16(exactly: settings.port), number > 0,
              let port = NWEndpoint.Port(rawValue: number) else {
            throw ArylicError.connectionFailed("Invalid port")
        }
        guard settings.timeout.isFinite, settings.timeout > 0 else { throw ArylicError.timeout }
        let deadline = DispatchTime.now() + settings.timeout
        let connection = NWConnection(host: NWEndpoint.Host(settings.host), port: port, using: .tcp)
        defer { connection.cancel() }

        try await wait(until: deadline) { (once: ThrowingResumeOnce<Void>) in
            connection.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    once.resume(.success(()))
                case .failed(let error), .waiting(let error):
                    once.resume(.failure(ArylicError.connectionFailed(error.localizedDescription)))
                default:
                    break
                }
            }
            connection.start(queue: .global())
        }

        try await wait(until: deadline) { (once: ThrowingResumeOnce<Void>) in
            connection.send(
                content: Self.buildPacket(command: command),
                contentContext: expectResponse ? .defaultMessage : .finalMessage,
                isComplete: true,
                completion: .contentProcessed { error in
                    if let error {
                        once.resume(.failure(ArylicError.connectionFailed(error.localizedDescription)))
                    } else {
                        once.resume(.success(()))
                    }
                }
            )
        }
        guard expectResponse else { return "" }

        let header = try await receive(Self.headerSize, on: connection, until: deadline)
        let length = try Self.payloadLength(in: header)
        let payload = try await receive(length, on: connection, until: deadline)
        return try Self.parseResponsePayload(from: header + payload)
    }

    private func receive(_ count: Int, on connection: NWConnection, until deadline: DispatchTime) async throws -> Data {
        try await wait(until: deadline) { once in
            // Equal bounds let Network.framework collect TCP fragments without waiting for EOF.
            connection.receive(minimumIncompleteLength: count, maximumLength: count) { data, _, _, error in
                if let error {
                    once.resume(.failure(ArylicError.connectionFailed(error.localizedDescription)))
                } else if let data, data.count == count {
                    once.resume(.success(data))
                } else {
                    once.resume(.failure(ArylicError.invalidResponse("Response packet incomplete")))
                }
            }
        }
    }

    // All phases share one deadline. Resume directly even if Network never calls back;
    // cancellation in sendCommand's defer can then safely deliver late callbacks.
    private func wait<T: Sendable>(until deadline: DispatchTime, start: (ThrowingResumeOnce<T>) -> Void) async throws -> T {
        try Task.checkCancellation()
        guard DispatchTime.now() < deadline else { throw ArylicError.timeout }
        return try await withCheckedThrowingContinuation { continuation in
            let once = ThrowingResumeOnce(continuation)
            DispatchQueue.global().asyncAfter(deadline: deadline) {
                once.resume(.failure(ArylicError.timeout))
            }
            start(once)
        }
    }
}

#endif

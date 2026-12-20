import AppKit
import CoreAudio
import IOKit.hidsystem
import OSLog

enum VolumeKeyAudioOutput {
    static let preferenceKey = "volumeKeyAudioOutputUID"

    static func currentUID() -> String? {
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var device = AudioDeviceID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout.size(ofValue: device))
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address,
                                         0, nil, &size, &device) == noErr,
              device != kAudioObjectUnknown else { return nil }

        address.mSelector = kAudioDevicePropertyDeviceUID
        var uid: Unmanaged<CFString>?
        size = UInt32(MemoryLayout.size(ofValue: uid))
        guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, &uid) == noErr else {
            return nil
        }
        return uid?.takeRetainedValue() as String?
    }
}

@MainActor
public protocol MediaKeyManagerProtocol: AnyObject, Sendable {
    var isCapturingMediaKeys: Bool { get }
    var shouldCaptureMediaKeys: Bool { get set }
    var hasAccessibilityPermission: Bool { get }
    func startMediaKeyCapture(callback: @escaping @Sendable (MediaKey) -> Void) async throws
    func stopMediaKeyCapture() async throws
    func requestAccessibilityPermission() -> Bool
}

@MainActor
final class MediaKeyManager: MediaKeyManagerProtocol {
    private let logger = Logger(subsystem: "com.lgtvmenubar", category: "MediaKeyManager")
    private var eventTap: CFMachPort?
    private var mediaKeyCallback: (@Sendable (MediaKey) -> Void)?
    private var generation = 0
    var shouldCaptureMediaKeys = true
    var isCapturingMediaKeys: Bool { eventTap.map { CGEvent.tapIsEnabled(tap: $0) } ?? false }
    var hasAccessibilityPermission: Bool { AXIsProcessTrusted() }

    func requestAccessibilityPermission() -> Bool {
        AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
    }

    isolated deinit {
        if let eventTap { CFMachPortInvalidate(eventTap) }
    }

    func startMediaKeyCapture(callback: @escaping @Sendable (MediaKey) -> Void) async throws {
        guard hasAccessibilityPermission else {
            throw LGTVError.mediaKeyError("Accessibility permissions are required for media key capture. Please grant permission in System Settings > Privacy & Security > Accessibility.")
        }
        if let eventTap, CFMachPortIsValid(eventTap) {
            mediaKeyCallback = callback
            if !isCapturingMediaKeys { CGEvent.tapEnable(tap: eventTap, enable: true) }
            return
        }

        // Accessibility approval can take a moment to reach the event server. A later
        // start or stop supersedes this request, including while no tap exists yet.
        generation += 1
        let request = generation
        for attempt in 1...3 {
            if attempt > 1 { try await Task.sleep(for: .milliseconds(500 * (attempt - 1))) }
            guard request == generation, hasAccessibilityPermission else { return }
            guard let tap = CGEvent.tapCreate(
                tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                eventsOfInterest: CGEventMask(1 << NSEvent.EventType.systemDefined.rawValue),
                callback: { _, type, event, context in
                    guard let context else { return .passUnretained(event) }
                    let manager = Unmanaged<MediaKeyManager>.fromOpaque(context).takeUnretainedValue()
                    return manager.handleEvent(type: type, event: event)
                },
                userInfo: Unmanaged.passUnretained(self).toOpaque()
            ) else { continue }
            eventTap = tap
            mediaKeyCallback = callback
            let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
            CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
            CGEvent.tapEnable(tap: tap, enable: true)
            return
        }
        throw LGTVError.mediaKeyError("Failed to create event tap for media key capture. Try toggling the accessibility permission off and on in System Settings.")
    }

    func stopMediaKeyCapture() async throws {
        generation += 1
        if let eventTap { CFMachPortInvalidate(eventTap) }
        eventTap = nil
        mediaKeyCallback = nil
    }

    // The event tap source runs exclusively on the main run loop. Keep the borrowed
    // CGEvent inside its callback and pass only the decoded key to the main actor.
    private nonisolated func handleEvent(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        if type == .tapDisabledByTimeout {
            MainActor.assumeIsolated {
                guard let eventTap, shouldCaptureMediaKeys, hasAccessibilityPermission else { return }
                CGEvent.tapEnable(tap: eventTap, enable: true)
                logger.notice("Restored volume keys after event tap timeout")
            }
        }
        // Core Graphics already owns the original event. Only a replacement needs a retain.
        guard type.rawValue == NSEvent.EventType.systemDefined.rawValue,
              let input = NSEvent(cgEvent: event), input.subtype.rawValue == NX_SUBTYPE_AUX_CONTROL_BUTTONS,
              (input.data1 >> 8) & 0xff == NSEvent.EventType.keyDown.rawValue else {
            return .passUnretained(event)
        }
        let key: MediaKey
        switch Int32((input.data1 >> 16) & 0xffff) {
        case NX_KEYTYPE_SOUND_UP: key = .volumeUp
        case NX_KEYTYPE_SOUND_DOWN: key = .volumeDown
        case NX_KEYTYPE_MUTE: key = .mute
        default: return .passUnretained(event)
        }
        let consumed = MainActor.assumeIsolated {
            guard shouldCaptureMediaKeys, let mediaKeyCallback else { return false }
            let preferredOutput = UserDefaults.standard.string(forKey: VolumeKeyAudioOutput.preferenceKey)
            if let preferredOutput, !preferredOutput.isEmpty,
               VolumeKeyAudioOutput.currentUID() != preferredOutput {
                return false
            }
            mediaKeyCallback(key)
            return true
        }
        return consumed ? nil : .passUnretained(event)
    }
}

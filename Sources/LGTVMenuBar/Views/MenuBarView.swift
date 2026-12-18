import SwiftUI

/// The popover shown from the menu bar: status, the controls used every day, and a way into
/// Settings.
///
/// Liquid Glass: the popover itself is the glass surface, supplied by the system on macOS 26
/// and later. Everything inside is content on that surface, so it uses standard controls with
/// no backgrounds or materials of its own. Glass-styled buttons here would stack glass on glass,
/// which the HIG rules out.
struct MenuBarView: View {
    let controller: TVController
    let displayLock: DisplayLockController?
    let onOpenSettings: (SettingsWindowController.Pane?) -> Void

    @State private var actionProblem: String?

    init(
        controller: TVController,
        displayLock: DisplayLockController? = nil,
        onOpenSettings: @escaping (SettingsWindowController.Pane?) -> Void = { _ in }
    ) {
        self.controller = controller
        self.displayLock = displayLock
        self.onOpenSettings = onOpenSettings
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ConnectionStatusView(presentation: controller.connectionPresentation)

            notices

            if controller.connectionState.isConnected || arylicOnly {
                VolumeControls(controller: controller)
                    .id(controller.audioGeneration)
            }
            if controller.configuration == nil {
                Button("Set Up TV…") { onOpenSettings(.tv) }
                    .buttonStyle(.borderedProminent)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else if controller.connectionState.isConnected {
                ConnectedControls(controller: controller)
            } else {
                DisconnectedControls(controller: controller, report: { actionProblem = $0 })
            }

            HStack {
                Button {
                    onOpenSettings(nil)
                } label: {
                    Label("Settings…", systemImage: "gearshape")
                }
                Spacer()
                Button("Quit") {
                    NSApplication.shared.terminate(nil)
                }
                .keyboardShortcut("q")
            }
            .buttonStyle(.borderless)
        }
        .padding()
        .frame(width: 300)
        .onChange(of: controller.connectionState.isConnected) { actionProblem = nil }
    }

    @ViewBuilder
    private var notices: some View {
        if let actionProblem {
            HStack(alignment: .top) {
                InlineNotice(kind: .failure, text: actionProblem)
                Spacer(minLength: 4)
                Button {
                    self.actionProblem = nil
                } label: {
                    Image(systemName: "xmark")
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("Dismiss")
            }
        }

        if controller.pixelRefreshStartedAt != nil {
            InlineNotice(kind: .info, text: "The TV is off so its pixel refresh can run. It comes back by itself when you return, or in a few minutes.")
        }

        if !controller.suspendedAutomation.isEmpty {
            InlineNotice(kind: .warning, text: "Some automation is paused to stop a loop.")
            Button("Review in Settings…") { onOpenSettings(.automation) }
                .buttonStyle(.link)
        }

        if case .paused = displayLock?.status {
            InlineNotice(kind: .warning, text: "Display Lock is paused.")
            Button("Review in Settings…") { onOpenSettings(.display) }
                .buttonStyle(.link)
        }
    }

    private var arylicOnly: Bool {
        #if LOCAL_ARYLIC_BUILD
        return controller.isArylicVolumeControlEnabled && controller.volumeControlTarget == .arylic
        #else
        return false
        #endif
    }

}

// MARK: - Disconnected

private struct DisconnectedControls: View {
    let controller: TVController
    let report: (String?) -> Void

    @State private var isWaking = false
    @State private var isConnecting = false

    var body: some View {
        HStack(spacing: 8) {
            Button {
                report(nil)
                isWaking = true
                Task {
                    defer { isWaking = false }
                    await controller.ensureTVAwake(reason: "manualWake", requiresWakePreference: false)
                    if !controller.connectionState.isConnected && !controller.connectionState.isTransitioning {
                        report("The TV did not answer after waking it. Check that it has power and that “Turn on via Wi-Fi” is on.")
                    }
                }
            } label: {
                Label("Turn On", systemImage: "power")
                    .frame(maxWidth: .infinity)
            }
            // The one tinted control in this state. On the system's glass popover, emphasis
            // comes from a single coloured background, not from colouring several controls.
            .buttonStyle(.borderedProminent)
            .disabled(isWaking || isConnecting)

            Button {
                report(nil)
                isConnecting = true
                Task {
                    defer { isConnecting = false }
                    do {
                        try await controller.connect()
                    } catch {
                        report(error.localizedDescription)
                    }
                }
            } label: {
                Label("Connect", systemImage: "link")
                    .frame(maxWidth: .infinity)
            }
            .disabled(isWaking || isConnecting || controller.connectionState.isTransitioning)
        }
        .buttonStyle(.bordered)
        .controlSize(.large)

        if isWaking {
            HStack(spacing: 6) {
                ProgressView().controlSize(.small)
                Text("Turning the TV on…")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

// MARK: - Connected

private struct ConnectedControls: View {
    let controller: TVController
    private enum Control { case input, sound, power }
    @State private var pending: Control?
    @State private var failure: (control: Control, message: String)?
    @State private var confirming = false

    private enum SoundChoice: Hashable {
        case tv(TVSoundOutput)
        case arylic
    }

    var body: some View {
        Picker("Input", selection: inputBinding) {
            if controller.currentInput == nil {
                Text("TV app").tag(TVInputType?.none)
            }
            ForEach(controller.inputChoices, id: \.input) { choice in
                Text(choice.title).tag(TVInputType?.some(choice.input))
            }
        }
        .disabled(pending != nil)
        notice(for: .input)

        Picker("Sound", selection: soundBinding) {
            ForEach(soundOutputs, id: \.self) { output in
                Text(output.displayName).tag(SoundChoice.tv(output))
            }
            #if LOCAL_ARYLIC_BUILD
            if controller.isArylicVolumeControlEnabled {
                Text("Arylic").tag(SoundChoice.arylic)
            }
            #endif
        }
        .disabled(pending != nil)
        notice(for: .sound)

        HStack(spacing: 8) {
            if confirming {
                Button { confirming = false } label: { Text("Cancel").frame(maxWidth: .infinity) }
                Button(role: .destructive) {
                    perform(.power) { try await controller.powerOff() }
                } label: { Text("Turn Off TV").frame(maxWidth: .infinity) }
            } else {
                Button { confirming = true } label: {
                    Label("Turn Off TV…", systemImage: "power").frame(maxWidth: .infinity)
                }
                Button {
                    let turnOn = controller.isScreenOff
                    perform(.power) {
                        if turnOn { try await controller.screenOn() } else { try await controller.screenOff() }
                    }
                } label: {
                    Label(controller.isScreenOff ? "Screen On" : "Screen Off", systemImage: controller.isScreenOff ? "sun.max" : "moon.fill")
                        .frame(maxWidth: .infinity)
                }
            }
        }
        .buttonStyle(.bordered)
        .controlSize(.large)
        .disabled(pending != nil)
        .onDisappear { confirming = false }
        .onChange(of: controller.foreground) { confirming = false }
        notice(for: .power)
    }

    @ViewBuilder private func notice(for control: Control) -> some View {
        if let failure, failure.control == control {
            InlineNotice(kind: .failure, text: failure.message)
        }
    }

    private func perform(_ control: Control, _ action: @escaping () async throws -> Void) {
        failure = nil
        confirming = false
        pending = control
        Task {
            defer { pending = nil }
            do { try await action() }
            catch { failure = (control, error.localizedDescription) }
        }
    }

    private var inputBinding: Binding<TVInputType?> {
        Binding(
            get: { controller.currentInput },
            set: { newValue in
                guard let newValue, newValue != controller.currentInput else { return }
                perform(.input) { try await controller.switchInput(newValue) }
            }
        )
    }

    /// The usual outputs, plus whatever the TV reports if it is something else.
    private var soundOutputs: [TVSoundOutput] {
        var outputs: [TVSoundOutput] = [.tvSpeaker, .externalArc, .externalOptical, .headphone]
        if !outputs.contains(controller.soundOutput) {
            outputs.append(controller.soundOutput)
        }
        return outputs
    }

    private var soundBinding: Binding<SoundChoice> {
        Binding(
            get: {
                #if LOCAL_ARYLIC_BUILD
                if controller.isArylicVolumeControlEnabled && controller.volumeControlTarget == .arylic { return .arylic }
                #endif
                return .tv(controller.soundOutput)
            },
            set: { choice in
                switch choice {
                case .arylic:
                    #if LOCAL_ARYLIC_BUILD
                    perform(.sound) { controller.volumeControlTarget = .arylic }
                    #endif
                case .tv(let output):
                    perform(.sound) {
                        if output != controller.soundOutput { try await controller.setSoundOutput(output) }
                        #if LOCAL_ARYLIC_BUILD
                        controller.volumeControlTarget = .tv
                        #endif
                    }
                }
            }
        )
    }
}

// MARK: - Volume

private struct VolumeControls: View {
    let controller: TVController
    @State private var failure: String?
    @State private var retryLevel: Int?
    @State private var sending = false

    @State private var sliderPosition = 0.5
    @State private var isDragging = false

    var body: some View {
        Group {
            if !controller.hasVolumeReading {
                #if LOCAL_ARYLIC_BUILD
                if let problem = controller.speakerProblem { InlineNotice(kind: .failure, text: problem) }
                Button("Read Volume") { perform { await controller.refreshArylicStatus() } }
                #endif
            } else if controller.soundOutput.supportsVolumeSlider || arylicTargeted {
                sliderControl
            } else {
                stepControl
            }
        }
        .disabled(sending)
        .onAppear { sliderPosition = VolumeCurve.volumeToSlider(controller.volume) }
        .onChange(of: controller.volume) { _, newValue in
            if !isDragging { sliderPosition = VolumeCurve.volumeToSlider(newValue) }
        }
        .onChange(of: controller.soundOutput) { failure = nil; retryLevel = nil }
        if let failure {
            HStack {
                InlineNotice(kind: .failure, text: failure)
                if let retryLevel {
                    Button("Retry \(retryLevel)") { send(retryLevel) }.buttonStyle(.link)
                }
            }
        }
    }

    private func send(_ level: Int) {
        perform(level: level) { try await controller.setVolume(level) }
    }

    private func perform(level: Int? = nil, _ action: @escaping () async throws -> Void) {
        let generation = controller.audioGeneration
        let output = controller.soundOutput
        failure = nil
        retryLevel = nil
        sending = true
        Task {
            defer {
                sending = false
                sliderPosition = VolumeCurve.volumeToSlider(controller.volume)
            }
            guard generation == controller.audioGeneration, output == controller.soundOutput else { return }
            do { try await action() }
            catch {
                guard generation == controller.audioGeneration, output == controller.soundOutput else { return }
                failure = level == nil ? error.localizedDescription : "Last confirmed volume: \(controller.volume)."
                retryLevel = level
            }
        }
    }

    private var arylicTargeted: Bool {
        #if LOCAL_ARYLIC_BUILD
        return controller.isArylicVolumeControlEnabled && controller.volumeControlTarget == .arylic
        #else
        return false
        #endif
    }

    private var sliderControl: some View {
        HStack(spacing: 8) {
            muteButton
            Slider(value: $sliderPosition, in: 0...1) {
                Text("Volume")
            } onEditingChanged: { editing in
                isDragging = editing
                if !editing {
                    let volume = VolumeCurve.sliderToVolume(sliderPosition)
                    send(volume)
                }
            }
            .labelsHidden()
            .accessibilityLabel("Volume")
            .accessibilityValue("\(VolumeCurve.sliderToVolume(sliderPosition)) percent")
            .accessibilityAdjustableAction { direction in
                switch direction {
                case .increment: perform { try await controller.volumeUp() }
                case .decrement: perform { try await controller.volumeDown() }
                @unknown default: break
                }
            }

            Text(sending ? "…" : "\(VolumeCurve.sliderToVolume(sliderPosition))")
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .frame(minWidth: 28, alignment: .trailing)
                .accessibilityHidden(true)
        }
    }

    /// For ARC and optical the TV does not report a level, so only steps are offered.
    private var stepControl: some View {
        HStack(spacing: 8) {
            Button {
                perform { try await controller.volumeDown() }
            } label: {
                Image(systemName: "speaker.minus.fill").frame(maxWidth: .infinity)
            }
            .help("Volume down")
            .accessibilityLabel("Volume down")

            Button {
                perform { try await controller.toggleMute() }
            } label: {
                Image(systemName: controller.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill").frame(maxWidth: .infinity)
            }
            .help(controller.isMuted ? "Unmute" : "Mute")
            .accessibilityLabel(controller.isMuted ? "Unmute" : "Mute")

            Button {
                perform { try await controller.volumeUp() }
            } label: {
                Image(systemName: "speaker.plus.fill").frame(maxWidth: .infinity)
            }
            .help("Volume up")
            .accessibilityLabel("Volume up")
        }
        .buttonStyle(.bordered)
        .controlSize(.large)
    }

    private var muteButton: some View {
        Button {
            perform { try await controller.toggleMute() }
        } label: {
            Image(systemName: controller.isMuted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                .frame(width: 22, height: 22)
        }
        .buttonStyle(.borderless)
        .help(controller.isMuted ? "Unmute" : "Mute")
        .accessibilityLabel(controller.isMuted ? "Unmute" : "Mute")
    }
}

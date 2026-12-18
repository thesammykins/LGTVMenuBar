#if LOCAL_ARYLIC_BUILD
import SwiftUI

struct VolumeTargetPicker: View {
    let controller: TVController
    let label: String

    var body: some View {
        Picker(label, selection: Binding(get: {
            controller.controlsSpeaker ? controller.volumeControlTarget : .tv
        }, set: { target in
            if target == .arylic { controller.isArylicVolumeControlEnabled = true }
            controller.volumeControlTarget = target
        })) {
            Text("LG TV").tag(VolumeControlTarget.tv)
            if let legacy = controller.arylicSettings {
                Text("\(legacy.host) · Arylic").tag(VolumeControlTarget.arylic)
            }
            ForEach(controller.speakers) { speaker in
                Text(speaker.label).tag(VolumeControlTarget.speaker(speaker.id))
            }
            if controller.controlsSpeaker, controller.selectedSpeaker == nil {
                Text("Unavailable speaker").tag(controller.volumeControlTarget)
            }
        }
    }
}

struct SoundSettingsPane: View {
    let controller: TVController
    @State private var draft: Speaker?
    @State private var confirming = false
    @State private var problem: String?

    var body: some View {
        Form {
            Section { TVOutputPicker(controller: controller) }
            Section("Volume") {
                VolumeTargetPicker(controller: controller, label: "Slider and keys")
                    .disabled(draft != nil)
                if controller.connectionState.isConnected || controller.controlsSpeaker {
                    VolumeControls(controller: controller).id(controller.audioGeneration)
                }
                if draft == nil {
                    HStack {
                        if confirming {
                            Button("Cancel") { confirming = false }
                            Spacer()
                            Button("Remove and Use TV", role: .destructive) {
                                do { try controller.forgetSelectedSpeaker() }
                                catch { problem = error.localizedDescription }
                                confirming = false
                            }
                        } else {
                            Button("Add Speaker…") { draft = Speaker(name: "", system: .arylic, host: "", port: Speaker.System.arylic.port) }
                            Spacer()
                            if let selected = controller.selectedSpeaker {
                                Button("Edit…") { draft = selected }
                            }
                            if controller.controlsSpeaker {
                                Button("Remove…", role: .destructive) { confirming = true }
                            }
                        }
                    }
                }
                if let problem { InlineNotice(kind: .failure, text: problem) }
            }
            if let draft {
                SpeakerEditor(controller: controller, speaker: draft) { self.draft = nil }
            }
        }
        .formStyle(.grouped)
        .onChange(of: controller.volumeControlTarget) { confirming = false; problem = nil; draft = nil }
        .onDisappear { confirming = false }
    }
}

private struct SpeakerEditor: View {
    let controller: TVController
    @State var speaker: Speaker
    let close: () -> Void
    @State private var problem: String?
    @State private var check: Task<Void, Never>?

    var body: some View {
        Section("Speaker") {
            Group {
                Picker("System", selection: $speaker.system) {
                    ForEach(Speaker.System.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .onChange(of: speaker.system) { speaker.port = speaker.system.port; speaker.timeout = 5 }
                TextField("Name", text: $speaker.name, prompt: Text("Lounge"))
                TextField("Address", text: $speaker.host, prompt: Text("192.168.1.40"))
                if speaker.system == .arylic {
                    TextField("Port", value: $speaker.port, format: .number.grouping(.never))
                    TextField("Timeout (seconds)", value: $speaker.timeout, format: .number)
                }
            }
            .disabled(check != nil)
            if let problem { InlineNotice(kind: .failure, text: problem) }
            HStack {
                Button("Cancel") { check?.cancel(); close() }
                Spacer()
                if check != nil { ProgressView().controlSize(.small) }
                Button("Check and Use") {
                    problem = nil
                    speaker.name = speaker.name.trimmingCharacters(in: .whitespacesAndNewlines)
                    speaker.host = speaker.host.trimmingCharacters(in: .whitespacesAndNewlines)
                    check = Task {
                        defer { check = nil }
                        do {
                            try await controller.checkAndUse(speaker)
                            close()
                        } catch is CancellationError { return }
                        catch { problem = error.localizedDescription }
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(check != nil)
            }
        }
        .onDisappear { check?.cancel(); check = nil }
    }
}
#endif

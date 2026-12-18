import SwiftUI

struct PictureSettingsPane: View {
    let controller: TVController
    @State private var state = PictureState()
    @State private var source: Source?
    @State private var request: Task<Void, Never>?

    private struct Source: Equatable {
        let id: UUID
        let address: String
        let root: RootAccessSettings
        let foreground: TVForeground
        let input: TVInputType?
    }

    private var current: Source? {
        guard let config = controller.configuration, controller.connectionState.isConnected,
              controller.pixelRefreshStartedAt == nil, controller.rootAccess.isUsable else { return nil }
        #if UX_TESTING_APP
        guard controller.panelCare != nil else { return nil }
        #endif
        return Source(id: config.id, address: config.ipAddress, root: config.rootAccess,
                      foreground: controller.foreground, input: controller.currentInput)
    }

    init(controller: TVController) {
        self.controller = controller
        #if UX_TESTING_APP
        // Snapshot rendering may capture the very first frame, before onAppear.
        if let source = current {
            _source = State(initialValue: source)
            _state = State(initialValue: PictureState(picture: Self.fixture(source)))
        }
        #endif
    }

    #if UX_TESTING_APP
    private static func fixture(_ source: Source) -> RootPicture {
        RootPicture(mode: "game", values: [.backlight: 55, .contrast: 85, .brightness: 50, .color: 50, .sharpness: 8],
                    dimension: ["input": "hdmi1"], tvID: source.id, host: source.address, port: 22)
    }
    #endif

    var body: some View {
        let picture = current == source ? state.picture : nil
        let generation = state.generation
        Form {
            Section {
                HStack {
                    Text(picture?.title ?? "Picture").font(.headline)
                    Spacer()
                    if state.busy { ProgressView().controlSize(.small) }
                    Button("Read Again") { read() }
                        .disabled(current == nil || state.busy)
                }
                if current == nil {
                    InlineNotice(kind: .info, text: "Connect to the TV and set up root access in Advanced to adjust the picture.")
                } else if let error = state.error {
                    InlineNotice(kind: .failure, text: error)
                } else if !state.busy {
                    if picture == nil {
                        InlineNotice(kind: .warning, text: "The TV or input changed. Read the new values before editing.")
                    } else if picture?.input?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty != false {
                        InlineNotice(kind: .info, text: "The TV did not report its input. These values are read-only.")
                    }
                }
                ForEach(PictureControl.allCases, id: \.self) { control in
                    PictureSlider(control: control, value: picture?.values[control]) { value in
                        guard generation == state.generation, let picture, state.canEdit(control),
                              picture.values[control] != value, let source, source == current else { return }
                        perform(source) {
                            #if UX_TESTING_APP
                            var updated = picture
                            updated.values[control] = value
                            return updated
                            #else
                            return try await controller.rootAccess.setPicture(control, to: value, basedOn: picture) {
                                source == current
                            }
                            #endif
                        }
                    }
                    .disabled(picture == nil || !state.canEdit(control))
                }
                .id(generation)
            }
        }
        .formStyle(.grouped)
        .onAppear { read() }
        .onChange(of: current) { _, _ in invalidate() }
        .onDisappear { invalidate() }
    }

    private func invalidate() {
        request?.cancel()
        source = nil
        state.invalidate()
    }

    private func read() {
        guard let current else { return }
        perform(current) {
            #if UX_TESTING_APP
            return state.picture ?? Self.fixture(current)
            #else
            return try await controller.rootAccess.readPicture()
            #endif
        }
    }

    private func perform(_ target: Source, operation: @escaping @MainActor () async throws -> RootPicture) {
        source = target
        let generation = state.begin()
        request = Task {
            guard !Task.isCancelled, current == target else { return }
            let result: Result<RootPicture, Error>
            do {
                result = .success(try await operation())
            } catch {
                result = .failure(error)
            }
            guard !Task.isCancelled, current == target else { return }
            state.finish(result, generation: generation)
        }
    }
}

private extension RootPicture {
    var title: String {
        let preset = mode.prefix(1).uppercased() + mode.dropFirst()
        guard let input, !input.isEmpty else { return preset }
        let key = input.lowercased().filter { $0.isLetter || $0.isNumber }
        let label = TVInputType.allCases.first { $0.rawValue.lowercased().filter { $0 != "_" } == key }?.displayName
        return "\(label ?? input) · \(preset)"
    }
}

private struct PictureSlider: View {
    let control: PictureControl
    let value: Int?
    let commit: (Int) -> Void
    @State private var draft: Double?

    private var label: String {
        switch control {
        case .backlight: "Pixel brightness"
        case .contrast: "Contrast"
        case .brightness: "Screen brightness"
        case .color: "Colour"
        case .sharpness: "Sharpness"
        }
    }

    var body: some View {
        let level = draft ?? Double(value ?? 0)
        HStack {
            Text(label).frame(width: 132, alignment: .leading)
            Slider(value: Binding(get: { draft ?? Double(value ?? 0) }, set: { draft = $0.rounded() }),
                   in: 0...Double(control.range.upperBound), onEditingChanged: { editing in
                guard !editing, let draft else { return }
                self.draft = nil
                commit(Int(draft))
            })
            .labelsHidden()
            .accessibilityLabel(Text(label))
            .accessibilityAdjustableAction { direction in
                guard let value else { return }
                let next = value + (direction == .increment ? 1 : -1)
                if control.range.contains(next) { commit(next) }
            }
            Text(value == nil ? "—" : String(Int(level)))
                .monospacedDigit().frame(width: 32, alignment: .trailing)
        }
    }
}

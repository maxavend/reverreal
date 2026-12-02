import SwiftUI
import UniformTypeIdentifiers

struct ComposerView: View {
    let studio: StudioModel
    let conversation: Conversation
    @Binding private var focusRequest: UUID
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var importing = false
    @State private var dropping = false
    @State private var configuringGeneration = false
    @State private var text: String

    init(studio: StudioModel, conversation: Conversation, focusRequest: Binding<UUID>) {
        self.studio = studio
        self.conversation = conversation
        _focusRequest = focusRequest
        _text = State(initialValue: studio.draft(for: conversation.id))
    }
    private var reference: ImageReference? { studio.reference(for: conversation) }
    private var ownJob: StudioModel.ActiveGeneration? {
        studio.active?.conversation == conversation.id ? studio.active : nil
    }
    private var canSend: Bool {
        studio.connection == .ready && studio.canChangeModels && !studio.isChangingReference
            && !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        GlassEffectContainer(spacing: 0) {
            HStack(alignment: .bottom, spacing: StudioMetrics.spacing) {
                actions
                generationSettings
                field
                sendControl
            }
        }
        .frame(maxWidth: StudioMetrics.maximumContentWidth)
        .padding(.horizontal, 16)
        .padding(.top, 8)
        .padding(.bottom, 13)
        .frame(maxWidth: .infinity)
        .onChange(of: text) { _, newText in
            if newText != studio.draft(for: conversation.id) {
                studio.setDraft(newText, for: conversation.id)
            }
        }
        .onChange(of: studio.draft(for: conversation.id)) { _, stored in
            if stored != text { text = stored }
        }
        .onChange(of: studio.draftReferences[conversation.id]) { focusRequest = UUID() }
        .dropDestination(for: URL.self) { urls, _ in
            accept(urls)
        } isTargeted: { dropping = $0 }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.image], allowsMultipleSelection: false) {
            switch $0 {
            case .success(let urls): _ = accept(urls)
            case .failure(let error): studio.message = error.localizedDescription
            }
        }
        #if DEBUG
        .onDesignReviewCommand { step in
            if step.action == "presets" { configuringGeneration = true }
        }
        #endif
    }

    private var generationSettings: some View {
        let pixels = studio.outputPixels
        let dimensions = "\(pixels.width) × \(pixels.height)"
        let model = studio.currentModel
        let steps = model.map { studio.quality.steps(for: $0) }
        let summary = [studio.quality.title, dimensions, steps.map { "\($0) pasos" }, model?.name]
            .compactMap { $0 }
            .joined(separator: ", ")
        return Button("Presets de generación", systemImage: "square.3.layers.3d") {
            configuringGeneration = true
        }
        .buttonStyle(StudioGlassButton())
        .keyboardShortcut("g", modifiers: [.command, .option])
        .help(ownJob == nil ? "Presets de generación (⌥⌘G)" : "Presets para la próxima generación (⌥⌘G)")
        .accessibilityLabel("Presets de generación")
        .accessibilityValue(summary)
        .accessibilityIdentifier("generationOptions")
        .popover(isPresented: $configuringGeneration, arrowEdge: .top) {
            VStack(alignment: .leading, spacing: 18) {
                Text(ownJob == nil ? "Presets de generación" : "Próxima generación")
                    .font(.headline)
                    .accessibilityAddTraits(.isHeader)
                GenerationControls(studio: studio)
            }
            .padding(20)
            .frame(width: 336)
            .onExitCommand { configuringGeneration = false }
        }
    }

    private var actions: some View {
        Menu {
            Button("Adjuntar imagen…", systemImage: "paperclip") { importing = true }
                .keyboardShortcut("o")
                .disabled(studio.isChangingReference)
            Divider()
            Picker("Estilo", selection: Binding(get: { studio.style }, set: { studio.style = $0 })) {
                ForEach(CreationStyle.allCases) { style in
                    Label(style.title, systemImage: style.symbol).tag(style)
                }
            }
            Divider()
            Picker("Solicitud", selection: Binding(get: { studio.intent }, set: { studio.intent = $0 })) {
                Text("Automática").tag(GenerationIntent.automatic)
                Text("Crear imagen nueva").tag(GenerationIntent.create)
                Text("Editar con referencia").tag(GenerationIntent.edit)
            }
        } label: {
            Label("Adjuntar o elegir estilo", systemImage: "plus")
        }
        .menuStyle(.button)
        .menuIndicator(.hidden)
        .buttonStyle(StudioGlassButton())
        .help("Adjuntar imagen, elegir estilo o tipo de solicitud")
        .accessibilityIdentifier("composerActions")
    }

    private var field: some View {
        VStack(alignment: .leading, spacing: 7) {
            if let reference {
                HStack(spacing: 7) {
                    StoredImage(url: studio.store.url(for: reference.asset.id), maxPixel: 84, label: nil)
                        .frame(width: 30, height: 30)
                        .clipShape(.rect(cornerRadius: 5))
                    Text(reference.sourceTurnID == nil ? reference.asset.name : "Editando una imagen del chat")
                        .lineLimit(1)
                        .font(.caption)
                    if studio.canUpscale {
                        UpscaleMenu(studio: studio, reference: reference, conversation: conversation.id)
                            .buttonStyle(.borderless)
                            .controlSize(.small)
                            .fixedSize()
                    }
                    Button("Quitar referencia", systemImage: "xmark") {
                        Task { await studio.chooseReference(nil, in: conversation.id) }
                    }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                    .controlSize(.small)
                    .help("Quitar referencia")
                    .disabled(studio.isChangingReference)
                }
                .padding(4)
                .padding(.trailing, 6)
                .background(StudioPalette.surface, in: .rect(cornerRadius: 8))
            }
            ZStack(alignment: .topLeading) {
                if text.isEmpty {
                    Text(reference == nil ? "Describe una imagen…" : "Describe qué quieres cambiar…")
                        .foregroundStyle(StudioPalette.mutedInk)
                        .padding(.top, 1)
                        .accessibilityHidden(true)
                        .allowsHitTesting(false)
                }
                PromptEditor(text: $text, focusRequest: focusRequest,
                             accessibilityLabel: reference == nil ? "Describe tu imagen" : "Describe el cambio que quieres hacer")
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .frame(minHeight: StudioMetrics.controlSize)
        .glassEffect(.regular.tint(dropping ? StudioPalette.solar.opacity(0.26) : StudioPalette.surface.opacity(0.28)),
                     in: .rect(cornerRadius: StudioMetrics.controlSize / 2))
        .overlay {
            if dropping {
                RoundedRectangle(cornerRadius: StudioMetrics.controlSize / 2)
                    .strokeBorder(StudioPalette.accent, lineWidth: 1.5)
                    .allowsHitTesting(false)
            }
        }
    }

    private var sendControl: some View {
        let job = ownJob
        let isGenerating = job != nil
        let label = isGenerating ? "Cancelar generación" : (reference == nil ? "Generar imagen" : "Editar imagen")
        return Button {
            if isGenerating { studio.cancel() } else { submit() }
        } label: {
            Label {
                Text(label)
            } icon: {
                Image(systemName: isGenerating ? "stop.fill" : "arrow.up")
                    .contentTransition(reduceMotion ? .identity : .symbolEffect(.replace))
                    .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: isGenerating)
            }
            .labelStyle(.iconOnly)
        }
        .buttonStyle(StudioGlassButton(role: .send))
        .disabled(!(job?.canCancel ?? canSend))
        .keyboardShortcut(isGenerating ? "." : .return, modifiers: .command)
        .help(isGenerating ? "Cancelar generación (⌘.)" : sendHint)
        .accessibilityIdentifier(isGenerating ? "Cancelar generación" : "generate")
    }

    private var sendHint: String {
        if studio.testingModelID != nil { return "Prueba de modelo en curso. Puedes cancelarla en Modelos." }
        if studio.isInstallingModel || studio.hubInstalling { return "Preparando un modelo local" }
        return "Enviar solicitud (⌘↩)"
    }

    private func accept(_ urls: [URL]) -> Bool {
        guard urls.count == 1, let url = urls.first, url.isFileURL else {
            if urls.count > 1 { studio.message = "Adjunta una imagen por solicitud." }
            return false
        }
        let id = conversation.id
        Task { await studio.attach(url, to: id) }
        return true
    }

    private func submit() {
        guard canSend else { return }
        studio.setDraft(text, for: conversation.id)
        studio.send(in: conversation)
    }
}

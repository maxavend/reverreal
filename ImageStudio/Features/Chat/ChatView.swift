import AppKit
import SwiftUI

struct ChatView: View {
    let studio: StudioModel
    let conversation: Conversation
    @State private var position = ScrollPosition(edge: .bottom)
    @State private var atBottom = true
    @State private var followsOutput = true
    @State private var preview: ImageAsset?
    @State private var dragTargeted = false
    @State private var composerFocus = UUID()

    var body: some View {
        GeometryReader { geometry in
            let availableEdge = max(180, geometry.size.height - 200)
            transcript(artworkEdge: min(StudioMetrics.maximumArtworkEdge, availableEdge))
        }
        .navigationTitle(conversation.title)
    }

    private func transcript(artworkEdge: CGFloat) -> some View {
        ScrollView {
            if conversation.turns.isEmpty {
                emptyChat
            } else {
                LazyVStack(spacing: StudioMetrics.exchangeSpacing) {
                    ForEach(conversation.turns) { turn in
                        TurnView(studio: studio, conversation: conversation.id, turn: turn,
                                 artworkEdge: artworkEdge, preview: $preview) {
                            composerFocus = UUID()
                        }
                            .id(turn.id)
                    }
                    if studio.connection != .ready {
                        VStack(alignment: .leading, spacing: 8) { ConnectionView(studio: studio) }
                            .padding(16)
                            .frame(maxWidth: 460, alignment: .leading)
                            .background(StudioPalette.surface, in: .rect(cornerRadius: StudioMetrics.corner))
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .frame(maxWidth: StudioMetrics.maximumContentWidth)
                .padding(StudioMetrics.contentInset)
                .frame(maxWidth: .infinity)
            }
        }
        .scrollPosition($position)
        .defaultScrollAnchor(.bottom, for: .initialOffset)
        .defaultScrollAnchor(conversation.turns.isEmpty ? .center : .top, for: .alignment)
        .scrollEdgeEffectStyle(.soft, for: .all)
        .onScrollGeometryChange(for: Bool.self) { geometry in
            geometry.visibleRect.maxY >= geometry.contentSize.height - 32
        } action: { _, bottom in
            atBottom = bottom
        }
        .onScrollGeometryChange(for: CGFloat.self) { $0.contentSize.height } action: { _, _ in
            if followsOutput { position.scrollTo(edge: .bottom) }
        }
        .onScrollPhaseChange { old, new in
            if new == .idle, [.tracking, .interacting, .decelerating].contains(old) { followsOutput = atBottom }
        }
        .onChange(of: conversation.turns.last?.id) {
            followsOutput = true
            position.scrollTo(edge: .bottom)
        }
        .safeAreaBar(edge: .bottom, spacing: 0) {
            VStack(spacing: 8) {
                if !atBottom, !conversation.turns.isEmpty {
                    Button("Ir al último mensaje", systemImage: "arrow.down") {
                        followsOutput = true
                        position.scrollTo(edge: .bottom)
                    }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.glass)
                    .help("Ir al último mensaje")
                }
                ComposerView(studio: studio, conversation: conversation, focusRequest: $composerFocus)
            }
        }
        .dropDestination(for: URL.self) { urls, _ in
            guard urls.count == 1, let url = urls.first, url.isFileURL else { return false }
            Task { await studio.attach(url, to: conversation.id) }
            return true
        } isTargeted: { dragTargeted = $0 }
        .overlay(alignment: .top) {
            if dragTargeted {
                Label("Soltar para adjuntar una imagen", systemImage: "paperclip")
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .glassEffect(.regular.tint(StudioPalette.surface.opacity(0.28)))
                    .padding(.top, 8)
                    .allowsHitTesting(false)
            }
        }
        .sheet(item: $preview) { image in
            ImageViewer(studio: studio, asset: image)
        }
        #if DEBUG
        .onDesignReviewCommand { step in
            switch step.action {
            case "viewer": preview = DesignReview.turn(step.value, in: conversation)?.result
            case "top": position.scrollTo(edge: .top)
            case "turn":
                if let turn = DesignReview.turn(step.value, in: conversation) {
                    followsOutput = false
                    position.scrollTo(id: turn.id, anchor: .top)
                }
            default: break
            }
        }
        #endif
    }

    private var emptyChat: some View {
        VStack(alignment: .leading, spacing: 16) {
            Image(systemName: "photo.on.rectangle.angled")
                .font(.system(size: 34, weight: .regular))
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(StudioPalette.accent)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 6) {
                Text("¿Qué imagen quieres crear?")
                    .font(.system(.largeTitle, weight: .semibold))
                    .foregroundStyle(StudioPalette.ink)
                    .accessibilityAddTraits(.isHeader)
                Text("Descríbela con tus palabras o adjunta una imagen para editarla, ampliarla o restaurarla.")
                    .foregroundStyle(StudioPalette.mutedInk)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if studio.connection != .ready {
                VStack(alignment: .leading, spacing: 8) { ConnectionView(studio: studio) }
                    .padding(16)
                    .frame(maxWidth: 460, alignment: .leading)
                    .background(StudioPalette.surface, in: .rect(cornerRadius: StudioMetrics.corner))
                    .padding(.top, 4)
            }
        }
        .frame(maxWidth: 500, alignment: .leading)
        .padding(.horizontal, StudioMetrics.contentInset)
        .padding(.vertical, 18)
        .frame(maxWidth: .infinity)
    }
}

private struct TurnView: View {
    let studio: StudioModel
    let conversation: UUID
    let turn: Turn
    let artworkEdge: CGFloat
    @Binding var preview: ImageAsset?
    let focusComposer: () -> Void
    @State private var details = false
    @State private var resultDetails = false
    @State private var replacingDraft = false

    var body: some View {
        VStack(alignment: .leading, spacing: StudioMetrics.spacing) {
            requestBubble
            output
        }
    }

    private var requestBubble: some View {
        VStack(alignment: .trailing, spacing: 6) {
            if let reference = turn.request.reference {
                Button { preview = reference.asset } label: {
                    HStack(spacing: 6) {
                        Text("Referencia · \(reference.asset.name)")
                            .lineLimit(1)
                            .font(.caption)
                        StoredImage(url: studio.store.url(for: reference.asset.id), maxPixel: 76, label: nil)
                            .frame(width: 32, height: 32)
                            .clipShape(.rect(cornerRadius: 5))
                    }
                }
                .buttonStyle(.plain)
                .foregroundStyle(StudioPalette.mutedInk)
                .help("Abrir imagen de referencia")
            }
            Text(turn.request.originalPrompt)
                .foregroundStyle(StudioPalette.ink)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
                .background(StudioPalette.prompt, in: .rect(cornerRadius: StudioMetrics.corner))
        }
        .containerRelativeFrame(.horizontal, alignment: .trailing) { length, _ in
            min(length * 0.76, StudioMetrics.maximumContentWidth * 0.76)
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
        .contextMenu {
            Button("Copiar solicitud", systemImage: "doc.on.doc") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(turn.request.originalPrompt, forType: .string)
            }
            Button("Ver detalles", systemImage: "info.circle") { details = true }
        }
        .popover(isPresented: $details) { detailPanel($details) }
        #if DEBUG
        .onDesignReviewCommand { step in
            guard step.action == "details", let selected = studio.selected, selected.id == conversation else { return }
            if DesignReview.turn(step.value, in: selected)?.id == turn.id { details = true }
        }
        #endif
    }

    private func detailPanel(_ isPresented: Binding<Bool>) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(isUpscale ? "Detalles de la ampliación" : "Detalles de la generación")
                .font(.headline).accessibilityAddTraits(.isHeader)
            ViewThatFits(in: .vertical) {
                Text(turn.request.preparedPrompt)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                ScrollView {
                    Text(turn.request.preparedPrompt)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .frame(maxHeight: 140)
            let options = turn.request.options
            VStack(alignment: .leading, spacing: 5) {
                if turn.request.upscale?.preset == .restore4K {
                    Text("SeedVR2 y Nomos2")
                    Text("\(options.width) × \(options.height) px")
                        .monospacedDigit()
                } else if let upscale = turn.request.upscale {
                    let package = StableDiffusionEngine.upscalerCatalog.first { $0.id == upscale.modelID }
                    Text(package.map { "\($0.label) · \($0.model.name)" } ?? upscale.modelID)
                        .lineLimit(2)
                        .textSelection(.enabled)
                    Text("×\(upscale.factor) · \(options.width) × \(options.height) px")
                        .monospacedDigit()
                } else {
                    Text(options.modelID)
                        .lineLimit(2)
                        .truncationMode(.middle)
                        .textSelection(.enabled)
                    Text("\(options.width) × \(options.height) px · \(options.steps) pasos · Semilla \(options.seed)")
                        .monospacedDigit()
                }
            }
            .font(.caption)
            .foregroundStyle(StudioPalette.mutedInk)
            if turn.status == .completed, let finished = turn.finishedAt {
                Divider()
                VStack(spacing: 4) {
                    timingRow("Tiempo total", seconds: finished.timeIntervalSince(turn.date))
                    if let seconds = turn.firstPreviewSeconds {
                        timingRow("Primera vista previa", seconds: seconds)
                    }
                    if let seconds = turn.metalTiming?.tensorLoadSeconds {
                        timingRow("Carga de pesos", seconds: seconds)
                    }
                }
                .font(.caption)
            }
            if let reference = turn.request.reference {
                Button("Abrir referencia", systemImage: "photo") {
                    isPresented.wrappedValue = false
                    preview = reference.asset
                }
            }
        }
        .padding(16)
        .frame(width: 360, alignment: .leading)
        .onExitCommand { isPresented.wrappedValue = false }
    }

    private func timingRow(_ label: LocalizedStringKey, seconds: Double) -> some View {
        LabeledContent(label) {
            Text(Duration.seconds(max(0, seconds)), format: .units(allowed: [.minutes, .seconds], width: .abbreviated))
                .monospacedDigit()
        }
    }

    @ViewBuilder private var output: some View {
        switch turn.status {
        case .completed, .generating:
            let job = studio.active.flatMap { $0.id == turn.id ? $0 : nil }
            if turn.result != nil || job != nil {
                generation(asset: turn.result, job: job)
            } else if turn.status == .generating {
                recovery("Resultado pendiente", detail: "Reabre Reverreal para recuperar el estado.")
            }
        case .cancelled:
            recovery(isRestoration4K ? "Restauración cancelada" : (isUpscale ? "Ampliación cancelada" : "Generación cancelada"),
                     detail: nil)
        case .interrupted:
            recovery(isRestoration4K ? "Restauración interrumpida" : (isUpscale ? "Ampliación interrumpida" : "Generación interrumpida"),
                     detail: turn.detail)
        case .failed:
            recovery(isRestoration4K ? "No se pudo restaurar a 4K" : (isUpscale ? "No se pudo ampliar" : "No se pudo generar"),
                     detail: turn.detail)
        }
    }

    private var isUpscale: Bool { turn.request.upscale != nil }
    private var isRestoration4K: Bool { turn.request.upscale?.preset == .restore4K }

    private func recovery(_ title: String, detail: String?) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Label(title, systemImage: turn.status == .cancelled ? "xmark.circle" : "exclamationmark.circle")
                .font(.headline)
            if let detail { Text(detail).foregroundStyle(StudioPalette.mutedInk).textSelection(.enabled) }
            if isUpscale {
                // The request text is only a label, so putting it back in the editor would
                // turn it into a prompt. Run the same enlargement again instead.
                Button("Reintentar", systemImage: "arrow.clockwise") {
                    studio.retryUpscale(turn, in: conversation)
                }
                .controlSize(.small)
                .disabled(!studio.canChangeModels || studio.isChangingReference)
                .help("Volver a ejecutar la mejora con los mismos ajustes")
            } else {
                restoreButton
            }
        }
        .padding(12)
        .frame(maxWidth: 430, alignment: .leading)
        .background(StudioPalette.surface, in: .rect(cornerRadius: StudioMetrics.corner))
    }

    private var restoreButton: some View {
            Button("Recuperar solicitud", systemImage: "arrow.uturn.backward") {
                let draft = studio.draft(for: conversation)
                let reference = studio.draftReferences[conversation]
                let wouldReplaceText = !draft.isEmpty && draft != turn.request.originalPrompt
                let wouldReplaceReference = reference != nil && reference != turn.request.reference
                if wouldReplaceText || wouldReplaceReference { replacingDraft = true }
                else { restoreRequest() }
            }
            .controlSize(.small)
            .disabled(studio.isChangingReference)
            .help("Volver a poner la solicitud y su referencia en el editor")
            .confirmationDialog("¿Reemplazar el borrador actual?", isPresented: $replacingDraft, titleVisibility: .visible) {
                Button("Reemplazar borrador", role: .destructive, action: restoreRequest)
                Button("Conservar borrador", role: .cancel) {}
            } message: {
                Text("El editor volverá al texto y la referencia de esta solicitud.")
            }
    }

    private func restoreRequest() {
        Task {
            await studio.restore(turn, to: conversation)
            focusComposer()
        }
    }

    private func generation(asset: ImageAsset?, job: StudioModel.ActiveGeneration?) -> some View {
        let width = asset?.width ?? Int(turn.request.options.width)
        let height = asset?.height ?? Int(turn.request.options.height)
        let ratio = CGFloat(max(1, width)) / CGFloat(max(1, height))
        return GenerationArtwork(ratio: ratio, maximumEdge: artworkEdge, url: asset.map { studio.store.url(for: $0.id) },
                                 prompt: turn.request.originalPrompt, startedAt: turn.date, finishedAt: turn.finishedAt,
                                 showsStillPreview: isRestoration4K, job: job, open: { preview = asset }) {
            if let asset { resultActions(asset) }
        }
    }

    private func resultActions(_ asset: ImageAsset) -> some View {
        HStack(spacing: 12) {
            Button("Editar", systemImage: "pencil") {
                Task {
                    await studio.chooseReference(ImageReference(asset: asset, sourceTurnID: turn.id), in: conversation)
                    focusComposer()
                }
            }
            .disabled(studio.isChangingReference)
            .accessibilityLabel("Editar imagen")
            .help("Crear una nueva versión a partir de esta imagen")
            if studio.canUpscale {
                UpscaleMenu(studio: studio, reference: ImageReference(asset: asset, sourceTurnID: turn.id),
                            conversation: conversation)
            }
            Button("Exportar", systemImage: "square.and.arrow.up") {
                exportImage(asset, studio: studio, format: .png)
            }
            .help("Exportar imagen en PNG")
            Button("Detalles", systemImage: "info.circle") { resultDetails = true }
                .popover(isPresented: $resultDetails) { detailPanel($resultDetails) }
                .labelStyle(.iconOnly)
                .help("Ver descripción y parámetros utilizados")
        }
        .controlSize(.small)
        .buttonStyle(.borderless)
        .tint(StudioPalette.mutedInk)
    }
}

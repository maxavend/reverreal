import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct StoredImage: View {
    let url: URL
    let maxPixel: Int?
    let label: String?
    var showsLoadStatus = false
    var onLoadFinished: ((CGImage?) -> Void)? = nil
    @State private var image: CGImage?
    @State private var failed = false

    var body: some View {
        Group {
            if let image {
                Image(decorative: image, scale: 1)
                    .resizable()
                    .scaledToFit()
            } else if failed {
                if showsLoadStatus {
                    ContentUnavailableView("Imagen no disponible", systemImage: "exclamationmark.triangle")
                } else {
                    Image(systemName: "exclamationmark.triangle")
                        .foregroundStyle(StudioPalette.mutedInk)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(StudioPalette.surface)
                }
            } else if showsLoadStatus {
                ProgressView("Abriendo la imagen…")
            } else {
                Rectangle().fill(StudioPalette.surface)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(failed ? "Imagen no disponible" : image == nil ? "Abriendo la imagen" : (label ?? "Imagen"))
        .accessibilityHidden(label == nil)
        .task(id: url) {
            image = nil
            failed = false
            let task = Task.detached(priority: .userInitiated) { try ImageFiles.image(at: url, maxPixel: maxPixel) }
            do {
                let result = try await task.value
                guard !Task.isCancelled else { return }
                image = result
                onLoadFinished?(result)
            } catch {
                guard !Task.isCancelled else { return }
                failed = true
                onLoadFinished?(nil)
            }
        }
    }
}

struct ImageViewer: View {
    let studio: StudioModel
    let asset: ImageAsset
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            StudioSheetHeader(title: "Vista previa", closeLabel: "Cerrar", dismiss: { dismiss() }) {
                if studio.canUpscale, let source = studio.upscaleSource(for: asset) {
                    // Close the viewer first so the enlargement's progress is visible in the chat.
                    UpscaleMenu(studio: studio, reference: source.reference, conversation: source.conversation) {
                        studio.selectedID = source.conversation
                        dismiss()
                    }
                }
                Menu("Exportar", systemImage: "square.and.arrow.up") {
                    Button("Guardar como PNG…") { exportImage(asset, studio: studio, format: .png) }
                    Button("Guardar como JPEG…") { exportImage(asset, studio: studio, format: .jpeg) }
                }
                .help("Exportar imagen")
            }
            StoredImage(url: studio.store.url(for: asset.id), maxPixel: 2048, label: asset.name, showsLoadStatus: true)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(8)
                .background(StudioPalette.surface, in: .rect(cornerRadius: 12))
            HStack(spacing: 12) {
                Text(asset.name)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(asset.name)
                Spacer(minLength: 0)
                Text("\(asset.width) × \(asset.height) px")
                    .monospacedDigit()
                    .fixedSize()
            }
            .font(.callout)
            .foregroundStyle(StudioPalette.mutedInk)
        }
        .padding(20)
        .frame(minWidth: 540, idealWidth: 620, minHeight: 350, idealHeight: 400)
        .tint(StudioPalette.accent)
        .presentationBackground(StudioPalette.canvas)
    }
}

struct GalleryView: View {
    let studio: StudioModel
    @State private var shown: ImageAsset?
    @FocusState private var focusedItem: UUID?
    @Environment(\.dismiss) private var dismiss

    private struct Item: Identifiable {
        let image: ImageAsset
        let turn: UUID
        let conversation: UUID
        let prompt: String
        let date: Date
        var id: UUID { image.id }
    }

    private var items: [Item] {
        studio.conversations.flatMap { conversation in
            conversation.turns.compactMap { turn in
                turn.result.map { Item(image: $0, turn: turn.id, conversation: conversation.id,
                                       prompt: turn.request.originalPrompt, date: turn.date) }
            }
        }.sorted { $0.date > $1.date }
    }

    var body: some View {
        let images = items
        VStack(alignment: .leading, spacing: 15) {
            StudioSheetHeader(title: "Galería", closeLabel: "Cerrar", dismiss: { dismiss() }) {
                EmptyView()
            }
            Divider()
            if images.isEmpty {
                ContentUnavailableView {
                    Label("Todavía no hay imágenes", systemImage: "photo.on.rectangle")
                        .foregroundStyle(StudioPalette.ink)
                } description: {
                    Text("Las imágenes que generes en tus conversaciones aparecerán aquí.")
                        .foregroundStyle(StudioPalette.mutedInk)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 140), spacing: 12)], spacing: 12) {
                        ForEach(images) { item in
                            Button { shown = item.image } label: {
                                StoredImage(url: studio.store.url(for: item.id), maxPixel: 380, label: nil)
                                    .frame(height: 132)
                                    .frame(maxWidth: .infinity)
                                    .padding(4)
                                    .background(StudioPalette.surface)
                                    .clipShape(.rect(cornerRadius: 9))
                                    .contentShape(.rect(cornerRadius: 9))
                            }
                            .buttonStyle(StudioItemButton(corner: 9))
                            .focused($focusedItem, equals: item.id)
                            .keyboardShortcut(item.id == (focusedItem ?? images.first?.id) ? .defaultAction : nil)
                            .accessibilityLabel(item.prompt.isEmpty ? item.image.name : String(item.prompt.prefix(140)))
                            .accessibilityHint("Abrir vista previa")
                            .contextMenu {
                                Button("Abrir conversación", systemImage: "bubble") {
                                    studio.selectedID = item.conversation
                                    dismiss()
                                }
                                Button("Editar esta imagen", systemImage: "arrow.turn.up.left") {
                                    studio.selectedID = item.conversation
                                    Task {
                                        await studio.chooseReference(ImageReference(asset: item.image,
                                                                                     sourceTurnID: item.turn),
                                                                     in: item.conversation)
                                        dismiss()
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
        .padding(20)
        .frame(width: 620, height: 392)
        .defaultFocus($focusedItem, images.first?.id)
        .tint(StudioPalette.accent)
        .presentationBackground(StudioPalette.canvas)
        .sheet(item: $shown) { ImageViewer(studio: studio, asset: $0) }
    }
}

@MainActor func exportImage(_ image: ImageAsset, studio: StudioModel, format: UTType) {
    let panel = NSSavePanel()
    panel.allowedContentTypes = [format]
    panel.nameFieldStringValue = format == .png ? "Imagen.png" : "Imagen.jpg"
    panel.begin { response in
        guard response == .OK, let url = panel.url else { return }
        Task {
            do { try await studio.store.export(image, to: url, format: format) }
            catch { studio.message = error.localizedDescription }
        }
    }
}

import AppKit
import SwiftUI

struct RootView: View {
    @Bindable var studio: StudioModel
    @State private var columns: NavigationSplitViewVisibility = .all
    @State private var search = ""
    @State private var showGallery = false
    @State private var deletion: Conversation?
    @State private var renameTarget: Conversation?
    @State private var proposedTitle = ""
    @State private var showSetup = false
    #if DEBUG
    @Environment(\.openSettings) private var openSettings
    #endif

    var body: some View {
        NavigationSplitView(columnVisibility: $columns) {
            sidebar
                .navigationSplitViewColumnWidth(min: 200, ideal: 238, max: 310)
        } detail: {
            Group {
                if let error = studio.libraryError {
                    ContentUnavailableView {
                        Label("Historial no disponible", systemImage: "externaldrive.badge.exclamationmark")
                    } description: {
                        Text(error)
                    } actions: {
                        Button("Volver a intentar") { Task { await studio.loadLibrary() } }
                    }
                } else if let conversation = studio.selected {
                    ChatView(studio: studio, conversation: conversation)
                        .id(conversation.id)
                } else {
                    ProgressView("Abriendo biblioteca")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background { StudioPalette.canvas.ignoresSafeArea() }
            .toolbar {
                ToolbarItem {
                    Button("Galería", systemImage: "square.grid.2x2") { showGallery = true }
                        .labelStyle(.iconOnly)
                        .keyboardShortcut("g", modifiers: [.command, .shift])
                        .help("Abrir galería de imágenes (⇧⌘G)")
                        .disabled(!studio.isLibraryOpen)
                }
                ToolbarItem {
                    Button(studio.managesModels ? "Modelos" : "Motor local",
                           systemImage: studio.managesModels ? "square.stack.3d.up" : "cpu") {
                        showSetup = true
                    }
                    .labelStyle(.iconOnly)
                    .keyboardShortcut("m", modifiers: [.command, .shift])
                    .help(studio.managesModels ? "Gestionar modelos locales (⇧⌘M)" : "Estado del motor local (⇧⌘M)")
                }
            }
        }
        .navigationSplitViewStyle(.balanced)
        .onChange(of: studio.selectedID) { studio.intent = .automatic }
        .onChange(of: studio.showsModels) { _, requested in
            guard requested else { return }
            studio.showsModels = false
            // A window presents one sheet at a time: let the gallery close before Modelos opens.
            if showGallery {
                showGallery = false
                Task {
                    try? await Task.sleep(for: .milliseconds(350))
                    showSetup = true
                }
            } else {
                showSetup = true
            }
        }
        .task { await studio.start() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            Task { await studio.refresh() }
        }
        .sheet(isPresented: $showGallery) { GalleryView(studio: studio) }
        .sheet(isPresented: $showSetup) {
            VStack(alignment: .leading, spacing: 14) {
                StudioSheetHeader(title: studio.managesModels ? "Modelos" : "Motor local",
                                  closeLabel: "Cerrar", dismiss: { showSetup = false }) {
                    EmptyView()
                }
                Divider()
                if studio.managesModels {
                    ScrollView {
                        ManagedModelsSection(studio: studio)
                            .padding(.trailing, 2)
                    }
                    .scrollBounceBehavior(.basedOnSize)
                    .frame(height: 306)
                } else {
                    ConnectionView(studio: studio)
                }
            }
            .padding(20)
            .frame(width: studio.managesModels ? 540 : 470)
            .tint(StudioPalette.accent)
            .presentationBackground(StudioPalette.canvas)
        }
        .alert("Renombrar conversación", isPresented: Binding(
            get: { renameTarget != nil }, set: { if !$0 { renameTarget = nil } }
        ), presenting: renameTarget) { conversation in
            TextField("Nombre", text: $proposedTitle)
            Button("Guardar") { Task { await studio.rename(conversation.id, title: proposedTitle) } }
            Button("Cancelar", role: .cancel) {}
        }
        .confirmationDialog("Eliminar conversación", isPresented: Binding(
            get: { deletion != nil }, set: { if !$0 { deletion = nil } }
        ), presenting: deletion) { conversation in
            Button("Eliminar conversación", role: .destructive) { Task { await studio.delete(conversation.id) } }
        } message: { conversation in
            Text("Se borrarán los mensajes y las imágenes de «\(conversation.title)» guardados en Reverreal.")
        }
        .alert("Reverreal", isPresented: Binding(
            get: { studio.message != nil }, set: { if !$0 { studio.message = nil } }
        )) {
            Button("Aceptar", role: .cancel) {}
        } message: { Text(studio.message ?? "") }
        #if DEBUG
        .onDesignReviewCommand { step in
            let sorted = studio.sortedConversations
            let target = Int(step.value).flatMap { sorted.indices.contains($0) ? sorted[$0] : nil }
            switch step.action {
            case "gallery": showGallery = true
            case "models": showSetup = true
            case "search": search = step.value
            case "sidebar": columns = step.value == "hidden" ? .detailOnly : .all
            case "rename":
                if let target {
                    proposedTitle = target.title
                    renameTarget = target
                }
            case "delete": deletion = target
            case "settings": openSettings()
            default: break
            }
        }
        #endif
    }

    private var sidebar: some View {
        List(selection: $studio.selectedID) {
            if !search.isEmpty && visibleConversations.isEmpty {
                Text("No se encontraron conversaciones")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .listRowSeparator(.hidden)
            } else {
                Section("Conversaciones") {
                    ForEach(visibleConversations) {
                        conversation in
                        HStack(spacing: 10) {
                            if let asset = conversation.turns.reversed().compactMap(\.result).first {
                                StoredImage(url: studio.store.url(for: asset.id), maxPixel: 80, label: nil)
                                    .frame(width: 30, height: 30)
                                    .clipped()
                                    .clipShape(.rect(cornerRadius: 7))
                            } else {
                                Image(systemName: "bubble")
                                    .frame(width: 30, height: 30)
                                    .foregroundStyle(StudioPalette.accent)
                                    .accessibilityHidden(true)
                            }
                            Text(conversation.title).lineLimit(1)
                            if studio.active?.conversation == conversation.id {
                                Spacer(minLength: 0)
                                Image(systemName: "circle.dotted")
                                    .foregroundStyle(StudioPalette.accent)
                                    .accessibilityLabel("Generación activa")
                            }
                        }
                        .padding(.vertical, 3)
                        .tag(conversation.id)
                        .contextMenu {
                            Button("Renombrar…", systemImage: "pencil") {
                                proposedTitle = conversation.title
                                renameTarget = conversation
                            }
                            Button("Eliminar…", systemImage: "trash", role: .destructive) { deletion = conversation }
                                .disabled(studio.active?.conversation == conversation.id)
                        }
                    }
                }
            }
        }
        .listStyle(.sidebar)
        .searchable(text: $search, placement: .sidebar, prompt: "Buscar conversaciones")
        .navigationTitle("Reverreal")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button("Nueva conversación", systemImage: "square.and.pencil") {
                    search = ""
                    Task { await studio.createConversation() }
                }
                .labelStyle(.iconOnly)
                .help("Nueva conversación (⌘N)")
                .disabled(!studio.isLibraryOpen || studio.isCreatingConversation)
                .accessibilityIdentifier("newConversation")
            }
        }
    }

    private var visibleConversations: [Conversation] {
        studio.sortedConversations.filter { search.isEmpty || $0.title.localizedStandardContains(search) }
    }
}

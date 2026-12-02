import SwiftUI

struct ManagedModelsSection: View {
    let studio: StudioModel
    var groupsRows = true
    @State private var removal: ManagedModelStatus?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if groupsRows {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text("Modelos compatibles")
                        .font(.headline)
                        .foregroundStyle(StudioPalette.ink)
                        .accessibilityAddTraits(.isHeader)
                    Spacer(minLength: 0)
                    HubBrowserButton(studio: studio)
                }
            }
            let generation = studio.generationModels
            group {
                if generation.isEmpty {
                    VStack(alignment: .leading, spacing: 8) { ManagedSetupView(studio: studio, showsHub: false) }
                        .padding(.vertical, 14)
                } else {
                    rows(generation)
                }
            }
            if !groupsRows {
                HubBrowserButton(studio: studio)
            }
            let upscalers = studio.upscalers
            if !upscalers.isEmpty {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Ampliación y restauración")
                        .font(.headline)
                        .foregroundStyle(StudioPalette.ink)
                        .accessibilityAddTraits(.isHeader)
                    Text("Usa Mejorar en una imagen del chat o una foto adjunta.")
                        .font(.caption)
                        .foregroundStyle(StudioPalette.mutedInk)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.top, 6)
                group { rows(upscalers) }
            }
        }
        .confirmationDialog("Eliminar modelo", isPresented: Binding(
            get: { removal != nil }, set: { if !$0 { removal = nil } }
        ), presenting: removal) { status in
            Button("Eliminar modelo", role: .destructive) { Task { await studio.removeModel(id: status.id) } }
        } message: { status in
            Text("Se liberarán \(size(status.reclaimableBytes)) de \(status.package.label). Los archivos que usa otro modelo se conservarán.")
        }
    }

    private func group<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 0, content: content)
            .padding(.horizontal, groupsRows ? 14 : 0)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(groupsRows ? StudioPalette.surface : Color.clear, in: .rect(cornerRadius: StudioMetrics.corner))
    }

    private func rows(_ statuses: [ManagedModelStatus]) -> some View {
        ForEach(statuses) { status in
            if status.id != statuses.first?.id {
                Rectangle().fill(StudioPalette.divider).frame(height: 1)
                    .accessibilityHidden(true)
            }
            row(status)
        }
    }

    private func row(_ status: ManagedModelStatus) -> some View {
        let assessment = studio.managedAssessment(for: status)
        let enlarges = status.package.upscaler != nil
        let space = status.package.isImported ? "\(size(status.totalBytes)) instalados"
            : enlarges ? "\(size(status.totalBytes)) instalados" : "\(size(status.totalBytes)) con archivos compartidos"
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(status.package.label)
                        .font(.headline)
                        .foregroundStyle(StudioPalette.ink)
                        .lineLimit(2)
                        .truncationMode(.middle)
                        .help(status.package.label)
                    Text(status.package.isImported || enlarges ? status.package.detail : status.package.model.referenceMode.creationCapability)
                        .font(.callout)
                        .foregroundStyle(StudioPalette.mutedInk)
                    Text(status.installed ? space : "\(size(status.missingBytes)) por preparar")
                        .font(.caption)
                        .monospacedDigit()
                        .foregroundStyle(StudioPalette.mutedInk)
                }
                Spacer(minLength: 12)
                HStack(spacing: 8) { actions(status, canDownload: assessment.canDownload) }
                    .fixedSize()
            }
            Text(assessment.summary)
                .font(.caption)
                .foregroundStyle(StudioPalette.mutedInk)
                .fixedSize(horizontal: false, vertical: true)
            if let upscaler = status.package.upscaler, let license = upscaler.license {
                Link(upscaler.credit, destination: license)
                    .font(.caption)
                    .help("Abrir la ficha y la licencia del modelo")
            }
            if studio.installingModelID == status.id, let progress = studio.installation {
                ModelPreparationProgress(progress: progress, cancel: studio.cancelModelPreparation)
            }
            // The generation test does not apply: an upscaler is tried on a real image from the chat.
            if status.installed && !enlarges { modelTest(status) }
            if let error = studio.modelError, error.id == status.id {
                Label(error.reason, systemImage: "exclamationmark.triangle")
                    .font(.caption)
                    .foregroundStyle(StudioPalette.ink)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.vertical, 13)
    }

    @ViewBuilder private func modelTest(_ status: ManagedModelStatus) -> some View {
        if studio.testingModelID == status.id {
            HStack(spacing: 8) {
                ProgressView()
                    .controlSize(.small)
                    .accessibilityHidden(true)
                Text("Generando imagen de prueba")
                    .font(.callout)
                Spacer(minLength: 6)
                Button("Cancelar prueba", action: studio.cancelModelTest)
                    .controlSize(.small)
            }
            if let progress = studio.modelTestProgress {
                ProgressView("Muestreo de prueba", value: min(1, max(0, progress)))
                    .labelsHidden()
                    .tint(StudioPalette.accent)
            }
        } else {
            Button("Probar modelo", systemImage: "play") { studio.testModel(id: status.id) }
                .controlSize(.small)
                .disabled(!studio.canChangeModels)
                .accessibilityLabel("Probar \(status.package.label)")
                .help("Generar una imagen de prueba con este modelo")
            if let result = studio.modelTestResult, result.id == status.id {
                Label(result.message, systemImage: result.succeeded ? "checkmark.circle" : "exclamationmark.triangle")
                    .font(.caption)
                    .foregroundStyle(result.succeeded ? StudioPalette.accent : StudioPalette.ink)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
        }
    }

    @ViewBuilder private func actions(_ status: ManagedModelStatus, canDownload: Bool) -> some View {
        if studio.removingModelID == status.id {
            ProgressView().controlSize(.small).tint(StudioPalette.accent).accessibilityLabel("Eliminando modelo")
        } else if studio.installingModelID != status.id {
            if status.package.isImported && !status.installed {
                HubBrowserButton(studio: studio, compact: true)
            } else if status.package.upscaler != nil && status.installed {
                // Upscalers are chosen per image, so there is nothing to put "in use".
                Label("Instalado", systemImage: "checkmark.circle.fill")
                    .font(.callout)
                    .foregroundStyle(StudioPalette.accent)
            } else {
                ManagedModelChoice(studio: studio, status: status, canDownload: canDownload)
            }
            if status.reclaimableBytes > 0 || status.package.isImported {
                Menu("Opciones de \(status.package.label)", systemImage: "ellipsis.circle") {
                    Button("Eliminar archivos…", role: .destructive) { removal = status }
                }
                .labelStyle(.iconOnly)
                .menuIndicator(.hidden)
                .disabled(!studio.canChangeModels)
            }
        }
    }

    private func size(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }
}

/// Both catalogs select and install the same managed packages.
private struct ManagedModelChoice: View {
    let studio: StudioModel
    let status: ManagedModelStatus
    let canDownload: Bool
    var didSelect: (() -> Void)?

    var body: some View {
        if status.installed && studio.modelID == status.id {
            Label("En uso", systemImage: "checkmark.circle.fill")
                .font(.callout)
                .foregroundStyle(StudioPalette.accent)
        } else {
            let action = status.installed ? "Usar" : (studio.pausedModelID == status.id ? "Continuar" : "Descargar")
            Button(action) {
                if status.installed {
                    studio.useModel(id: status.id)
                    didSelect?()
                } else {
                    studio.prepareModel(id: status.id)
                }
            }
            .buttonStyle(.borderedProminent)
            .tint(StudioPalette.controlAccent)
            .disabled(!studio.canChangeModels || (!status.installed && !canDownload))
            .accessibilityLabel("\(action) \(status.package.label)")
        }
    }
}

struct HubBrowserButton: View {
    let studio: StudioModel
    var compact = false
    var completionTitle: LocalizedStringKey = "Volver a modelos"
    @State private var browsing = false

    var body: some View {
        Button(studio.hubInstalling ? "Ver descarga de Hugging Face" : compact ? "Buscar archivo…" : "Buscar en Hugging Face…",
               systemImage: "magnifyingglass") {
            if !studio.hubInstalling, studio.hubInstalledFileName == nil {
                studio.hubQuery = ""
                studio.searchHub()
            }
            browsing = true
        }
            .accessibilityIdentifier("browseHub")
            .sheet(isPresented: $browsing) { HubBrowser(studio: studio, completionTitle: completionTitle) }
            #if DEBUG
            .onDesignReviewCommand { step in
                guard step.action == "hub" else { return }
                studio.hubQuery = step.value
                studio.searchHub()
                browsing = true
            }
            #endif
    }
}

private struct HubBrowser: View {
    @Bindable var studio: StudioModel
    var completionTitle: LocalizedStringKey = "Volver a modelos"
    @Environment(\.dismiss) private var dismiss
    @FocusState private var searchFocused: Bool
    private var selectedFile: HubModelFile? {
        studio.hubFiles.first { $0.id == studio.hubSelectedFileID }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            StudioSheetHeader(title: "Modelos de Hugging Face", closeLabel: "Cerrar buscador", dismiss: { dismiss() }) {
                EmptyView()
            }
            deviceStatus
            Divider()
            if let repo = studio.hubSelection {
                repository(repo)
            } else {
                search
            }
        }
        .padding(20)
        .frame(width: 570, height: 392, alignment: .topLeading)
        .foregroundStyle(StudioPalette.ink)
        .tint(StudioPalette.accent)
        .presentationBackground(StudioPalette.canvas)
        .onAppear {
            searchFocused = studio.hubSelection == nil
            if studio.hubSelection == nil, studio.hubResults.isEmpty, studio.hubMessage == nil, !studio.hubSearching {
                studio.searchHub()
            }
        }
        .onDisappear {
            if !studio.hubInstalling, studio.hubInstalledFileName != nil { studio.clearHubSelection() }
        }
        .onChange(of: studio.hubSelection?.id) { _, id in
            searchFocused = id == nil
        }
    }

    @ViewBuilder private var message: some View {
        if let message = studio.hubMessage {
            Text(message)
                .font(.callout)
                .foregroundStyle(StudioPalette.ink)
                .textSelection(.enabled)
        }
    }

    private var deviceStatus: some View {
        let hardware = studio.hardware
        let platform = hardware.chipName ?? (hardware.appleSilicon ? "Apple Silicon" : "Intel")
        let memory = "\(platform) · \(hardware.gibibytes) GB de memoria"
        return Label {
            if let free = studio.hubFreeDisk {
                Text("\(memory) · \(size(free)) libres en disco")
            } else {
                Text(memory)
            }
        } icon: { Image(systemName: "desktopcomputer") }
        .font(.callout)
        .foregroundStyle(StudioPalette.mutedInk)
    }

    private var search: some View {
        let suggestions = recommendations
        let other = otherRepositories(excluding: suggestions)
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                TextField("Nombre del modelo o de la organización", text: $studio.hubQuery)
                    .textFieldStyle(.roundedBorder)
                    .focused($searchFocused)
                    .onSubmit { if canSearch { studio.searchHub() } }
                    .accessibilityIdentifier("hubQuery")
                Button(queryIsEmpty ? "Explorar" : "Buscar") { studio.searchHub() }
                    .buttonStyle(.borderedProminent)
                    .tint(StudioPalette.controlAccent)
                    .disabled(!canSearch)
            }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    if !suggestions.isEmpty {
                        sectionHeading("Recomendados para tu Mac")
                        ForEach(suggestions) { item in
                            recommendationRow(item)
                            Divider()
                        }
                    } else if queryIsEmpty {
                        Text("Ninguna de las variantes recomendadas encaja con los recursos disponibles de este Mac.")
                            .font(.callout)
                            .foregroundStyle(StudioPalette.mutedInk)
                            .padding(.vertical, 8)
                    }
                    if showingSubmittedResults && studio.hubSearching {
                        ProgressView("Buscando en Hugging Face…").controlSize(.small).padding(.vertical, 12)
                    } else if showingSubmittedResults && !other.isEmpty {
                        sectionHeading("Más modelos de Hugging Face")
                        Text("Elige un archivo para comprobar qué admite Reverreal.")
                            .font(.caption).foregroundStyle(StudioPalette.mutedInk)
                            .padding(.bottom, 4)
                        ForEach(other) { repo in
                            Button { studio.selectHub(repo) } label: {
                                HStack(spacing: 8) {
                                    Text(repo.id).lineLimit(2).truncationMode(.middle).help(repo.id)
                                    Spacer()
                                    Image(systemName: "chevron.forward").font(.caption)
                                        .accessibilityHidden(true)
                                }
                                .padding(.horizontal, 4)
                                .padding(.vertical, 8)
                                .contentShape(.rect)
                            }
                            .buttonStyle(StudioItemButton())
                            Divider()
                        }
                    } else if !showingSubmittedResults {
                        Text("Pulsa Buscar para consultar Hugging Face.")
                            .font(.callout).foregroundStyle(StudioPalette.mutedInk).padding(.vertical, 12)
                    }
                    if showingSubmittedResults { message.padding(.vertical, 6) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .accessibilityIdentifier("hubDiscoveryResults")
        }
    }

    private func sectionHeading(_ title: LocalizedStringKey) -> some View {
        Text(title)
            .font(.headline)
            .padding(.top, 7)
            .padding(.bottom, 4)
            .accessibilityAddTraits(.isHeader)
    }

    private var query: String { studio.hubQuery.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var queryIsEmpty: Bool { query.isEmpty }
    private var showingSubmittedResults: Bool { query == studio.hubSubmittedQuery }
    private var canSearch: Bool { !studio.hubInstalling && (!studio.hubSearching || !showingSubmittedResults) }

    private var recommendations: [HubRecommendation] {
        guard !queryIsEmpty else { return studio.hubRecommendations }
        return studio.hubRecommendations.filter { item in
            if item.title.localizedCaseInsensitiveContains(query) || item.sourceRepositoryID.localizedCaseInsensitiveContains(query) {
                return true
            }
            switch item.target {
            case .managed(let id): return id.localizedCaseInsensitiveContains(query)
            case .repository(let repo): return repo.filename?.localizedCaseInsensitiveContains(query) == true
            }
        }
    }

    private func otherRepositories(excluding suggestions: [HubRecommendation]) -> [HubRepository] {
        studio.hubResults.filter { repo in
            !suggestions.contains { item in
                switch item.target {
                case .managed(let id):
                    return [StableDiffusionEngine.modelID, StableDiffusionEngine.lighterModelID].contains(id)
                        && repo.id.caseInsensitiveCompare(item.sourceRepositoryID) == .orderedSame
                        && repo.filename == nil && repo.revision == nil
                case .repository(let recommended):
                    return repo == recommended
                }
            }
        }
    }

    private func recommendationRow(_ item: HubRecommendation) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            switch item.target {
            case .managed(let id):
                if let status = studio.managedModels.first(where: { $0.id == id }) {
                    HStack(alignment: .center, spacing: 12) {
                        recommendationLabel(item)
                        Spacer(minLength: 0)
                        if studio.installingModelID != id {
                            ManagedModelChoice(studio: studio, status: status,
                                               canDownload: studio.managedAssessment(for: status).canDownload,
                                               didSelect: { dismiss() })
                                .fixedSize()
                        }
                    }
                    if studio.installingModelID == id, let progress = studio.installation {
                        ModelPreparationProgress(progress: progress, cancel: studio.cancelModelPreparation)
                    }
                    if let error = studio.modelError, error.id == id {
                        Label(error.reason, systemImage: "exclamationmark.triangle").font(.caption)
                    }
                }
            case .repository(let repo):
                Button { studio.selectHub(repo) } label: {
                    HStack(spacing: 12) {
                        recommendationLabel(item)
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.forward")
                            .font(.callout)
                            .foregroundStyle(StudioPalette.mutedInk)
                            .accessibilityHidden(true)
                    }
                    .contentShape(.rect)
                }
                .buttonStyle(StudioItemButton())
                .accessibilityHint("Comprobar el archivo del modelo")
            }
        }
        .padding(.horizontal, 4)
        .padding(.vertical, 8)
    }

    private func recommendationLabel(_ item: HubRecommendation) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(item.title)
                .font(.body.weight(.semibold))
                .foregroundStyle(StudioPalette.ink)
            Text(item.capability)
                .font(.callout)
                .foregroundStyle(StudioPalette.ink)
            Text(item.reason)
                .font(.caption)
                .foregroundStyle(StudioPalette.mutedInk)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func repository(_ repo: HubRepository) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Button("Volver a resultados", systemImage: "chevron.backward", action: studio.clearHubSelection)
                    .buttonStyle(.bordered)
                    .labelStyle(.iconOnly)
                    .help("Volver a resultados")
                    .disabled(studio.hubInstalling)
                Text(repo.id)
                    .font(.headline)
                    .lineLimit(2)
                    .truncationMode(.middle)
                    .help(repo.id)
                    .accessibilityAddTraits(.isHeader)
            }
            if studio.hubInspecting {
                ProgressView("Consultando los archivos…").controlSize(.small)
                Spacer(minLength: 0)
            } else if studio.hubFiles.isEmpty {
                message
                Button("Volver a consultar") { studio.selectHub(repo) }
                Spacer(minLength: 0)
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(studio.hubFiles, id: \.name) { file in
                            fileRow(file)
                            if file.name != studio.hubFiles.last?.name { Divider() }
                        }
                    }
                }
                .background(StudioPalette.surface, in: .rect(cornerRadius: 10))
                .frame(minHeight: 60)
                if studio.hubInstalling {
                    HStack {
                        if let fraction = studio.hubInstallProgress {
                            ProgressView("Descargando modelo", value: min(1, max(0, fraction)))
                        } else {
                            ProgressView("Preparando la descarga…").controlSize(.small)
                        }
                        Button("Cancelar descarga", action: studio.cancelHubInstall)
                    }
                } else if studio.hubInspectingFile {
                    ProgressView("Comprobando el archivo para este Mac…").controlSize(.small)
                } else if let name = studio.hubInstalledFileName, name == selectedFile?.name {
                    Button(completionTitle) {
                        studio.clearHubSelection()
                        dismiss()
                    }
                } else if let file = studio.hubVerifiedFile, file.name == selectedFile?.name {
                    let check = studio.hubAssessment(for: file)
                    Text(ReferenceMode.none.creationCapability).font(.callout.weight(.semibold))
                    Label(check.summary, systemImage: check.canDownload ? "checkmark.circle" : "info.circle")
                        .font(.callout)
                        .textSelection(.enabled)
                    Button("Instalar modelo", systemImage: "arrow.down.circle") { studio.installHub(file) }
                        .buttonStyle(.borderedProminent)
                        .tint(StudioPalette.controlAccent)
                        .disabled(!check.canDownload || !studio.canChangeModels)
                } else if let file = selectedFile {
                    Button("Volver a comprobar archivo") { studio.inspectHubFile(file) }
                } else if !studio.hubFiles.isEmpty {
                    Text("Selecciona un archivo para comprobar su compatibilidad con este Mac.")
                        .font(.callout)
                        .foregroundStyle(StudioPalette.mutedInk)
                }
                message
            }
        }
    }

    private func fileRow(_ file: HubModelFile) -> some View {
        let selected = file.name == selectedFile?.name
        return Button {
            studio.inspectHubFile(file)
        } label: {
            HStack(spacing: 8) {
                Image(systemName: selected ? "largecircle.fill.circle" : "circle")
                    .foregroundStyle(selected ? StudioPalette.accent : StudioPalette.mutedInk)
                    .accessibilityHidden(true)
                Text(file.name)
                    .lineLimit(2)
                    .truncationMode(.middle)
                    .help(file.name)
                Spacer(minLength: 6)
                if let bytes = file.bytes {
                    Text(size(bytes)).font(.caption).monospacedDigit().foregroundStyle(StudioPalette.mutedInk)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .contentShape(.rect)
        }
        .buttonStyle(StudioItemButton(selected: selected))
        .disabled(studio.hubInstalling)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func size(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }
}

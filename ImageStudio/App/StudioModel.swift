import CoreGraphics
import Foundation
import Observation
import OSLog

@MainActor
@Observable
final class StudioModel {
    enum ConnectionState: Equatable {
        case checking, ready, needsModel, unavailable(String)
    }

    struct ActiveGeneration {
        let id: UUID
        let conversation: UUID
        var label = "Preparando la solicitud"
        var preview: CGImage?
        var progress: Double?
        var canCancel = true
    }

    let store: StudioStore
    let hardware: HardwareProfile
    private let preferences: UserDefaults
    private let nextSeed: () -> UInt32
    private let makeEngine: (Int, String?) -> any ImageGenerationEngine
    private var engine: any ImageGenerationEngine
    private let signposter = OSSignposter(subsystem: "cl.maxavend.ImageStudio", category: "Generation")
    private var started = false
    private var pressureSource: (any DispatchSourceMemoryPressure)?
    private(set) var memoryPressure = DispatchSource.MemoryPressureEvent.normal
    private var refreshInFlight = false
    private var modelTestTask: Task<Void, Never>?
    private(set) var testingModelID: String?
    private(set) var modelTestProgress: Double?
    private(set) var modelTestResult: (id: String, succeeded: Bool, message: String)?
    private var generationTask: Task<Void, Never>?
    var hubQuery = ""
    private(set) var hubSubmittedQuery = ""
    var hubRecommendations: [HubRecommendation] {
        HubRecommendation.ranked(for: hardware, freeDisk: hubFreeDisk, inventory: generationModels,
                                 memoryConstrained: memoryPressure.contains(.warning) || memoryPressure.contains(.critical))
    }
    private(set) var hubResults: [HubRepository] = []
    private(set) var hubSelection: HubRepository?
    private(set) var hubFiles: [HubModelFile] = []
    private(set) var hubSearching = false
    private(set) var hubInspecting = false
    private(set) var hubInspectingFile = false
    private(set) var hubSelectedFileID: String?
    private(set) var hubVerifiedFile: HubModelFile?
    private(set) var hubInstalledFileName: String?
    private(set) var hubMessage: String?
    private(set) var hubFreeDisk: Int64?
    private(set) var hubInstallProgress: Double?
    private var hubLookupTask: Task<Void, Never>?
    private var hubInstallTask: Task<Void, Never>?
    var hubInstalling: Bool { hubInstallTask != nil }
    private var preparationTask: Task<Void, Never>?
    private(set) var installation: InstallationEvent?
    private(set) var installingModelID: String?
    private(set) var pausedModelID: String?
    private(set) var removingModelID: String?
    private(set) var modelError: (id: String, reason: String)?
    private var drafts: [UUID: String] = [:]
    private(set) var draftReferences: [UUID: ImageReference] = [:]

    private(set) var conversations: [Conversation] = []
    private(set) var connection: ConnectionState = .checking
    private(set) var models: [ImageModel] = []
    private(set) var managedModels: [ManagedModelStatus] = []
    private(set) var missingPreferredFiles: [String] = []
    private(set) var active: ActiveGeneration?
    private(set) var isChangingReference = false
    private(set) var isCreatingConversation = false
    private(set) var isLibraryOpen = false
    private(set) var libraryError: String?
    private(set) var port: Int
    var message: String?
    var storageUsage: Int64?

    var selectedID: UUID? {
        didSet { preferences.set(selectedID?.uuidString, forKey: "selectedConversation") }
    }

    var modelID: String? {
        didSet { preferences.set(modelID, forKey: "selectedModel") }
    }

    var style: CreationStyle {
        didSet { preferences.set(style.rawValue, forKey: "creationStyle") }
    }
    var quality: GenerationQuality {
        didSet { preferences.set(quality.rawValue, forKey: "generationQuality") }
    }
    var format: CanvasSize {
        didSet { preferences.set(format.rawValue, forKey: "canvasSize") }
    }
    var intent: GenerationIntent = .automatic
    var edgeOverride: Int32? {
        didSet { preferences.set(edgeOverride.map { Int($0) }, forKey: "edgeOverride") }
    }
    var useExactText: Bool {
        didSet { preferences.set(useExactText, forKey: "exactText") }
    }

    init(store: StudioStore, preferences: UserDefaults = .standard, hardware: HardwareProfile = .current,
         nextSeed: @escaping () -> UInt32 = { UInt32.random(in: 0..<UInt32.max) },
         makeEngine: @escaping (Int, String?) -> any ImageGenerationEngine) {
        self.store = store
        self.preferences = preferences
        self.hardware = hardware
        self.nextSeed = nextSeed
        self.makeEngine = makeEngine
        let storedPort = preferences.integer(forKey: "enginePort")
        let effectivePort = (1...65535).contains(storedPort) ? storedPort : DrawThingsEngine.defaultPort
        port = effectivePort
        engine = makeEngine(effectivePort, nil)
        modelID = preferences.string(forKey: "selectedModel")
        style = preferences.string(forKey: "creationStyle").flatMap(CreationStyle.init(rawValue:)) ?? .general
        quality = preferences.string(forKey: "generationQuality").flatMap(GenerationQuality.init(rawValue:)) ?? .standard
        format = preferences.string(forKey: "canvasSize").flatMap(CanvasSize.init(rawValue:)) ?? .square
        let savedEdge = preferences.integer(forKey: "edgeOverride")
        edgeOverride = [512, 768, 1024].contains(savedEdge) ? Int32(savedEdge) : nil
        useExactText = preferences.bool(forKey: "exactText")
    }

    /// Asks the window to show the model manager, for example from an upscale menu
    /// whose model is not installed yet.
    var showsModels = false

    var engineBusy: Bool { active != nil || testingModelID != nil }
    var isInstallingModel: Bool { preparationTask != nil || hubInstalling }
    var managesModels: Bool { engine is any ManagedImageGenerationEngine }
    var canChangeModels: Bool { !engineBusy && !isInstallingModel && removingModelID == nil && !refreshInFlight }
    var installationPaused: Bool { pausedModelID == managedModels.first?.id && pausedModelID != nil }

    var managedModelBytes: Int64 { managedModels.first?.missingBytes ?? 0 }
    var managedModelSize: String {
        ByteCountFormatter.string(fromByteCount: managedModelBytes, countStyle: .file)
    }
    var effectiveEdge: Int32 { edgeOverride ?? automaticEdge }
    var outputPixels: (width: Int32, height: Int32) {
        format.pixels(edge: effectiveEdge)
    }
    var automaticEdge: Int32 {
        if memoryPressure.contains(.warning) || memoryPressure.contains(.critical) { return 512 }
        return hardware.defaultEdge
    }
    var selected: Conversation? { conversations.first { $0.id == selectedID } }
    var currentModel: ImageModel? { models.first { $0.id == modelID } }
    var recommendedModel: ImageModel? { ModelRegistry.recommend(models, hardware: hardware) }

    func start() async {
        guard !started else { return }
        started = true
        let source = DispatchSource.makeMemoryPressureSource(eventMask: .all, queue: .main)
        pressureSource = source
        source.setEventHandler { [weak self] in
            MainActor.assumeIsolated {
                guard let self, let source = self.pressureSource else { return }
                self.memoryPressure = source.data
            }
        }
        source.resume()
        await loadLibrary()
        await refresh()
    }

    func loadLibrary() async {
        do {
            conversations = try await store.open()
            draftReferences = try await store.draftReferences()
            isLibraryOpen = true
            libraryError = nil
            let saved = preferences.string(forKey: "selectedConversation").flatMap(UUID.init(uuidString:))
            selectedID = conversations.first { $0.id == saved }?.id ?? sortedConversations.first?.id
            if selectedID == nil { await createConversation() }
        } catch {
            libraryError = StudioError.invalidLibrary.localizedDescription
        }
    }

    var sortedConversations: [Conversation] {
        conversations.sorted { $0.updatedAt > $1.updatedAt }
    }

    func refresh() async {
        guard canChangeModels else { return }
        refreshInFlight = true
        updateHubDisk()
        if connection != .ready { connection = .checking }
        defer { refreshInFlight = false }
        do {
            let inventory = try await engine.inventory()
            models = inventory.installed
            managedModels = inventory.managedModels
            missingPreferredFiles = inventory.missingPreferredFiles
            if currentModel == nil { modelID = recommendedModel?.id }
            connection = models.isEmpty ? .needsModel : .ready
        } catch {
            models = []
            managedModels = []
            connection = .unavailable(error.localizedDescription)
        }
    }

    func searchHub() {
        guard !hubInstalling else { return }
        clearHubSelection()
        hubResults = []
        hubSearching = true
        let query = hubQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        hubSubmittedQuery = query
        hubLookupTask = Task {
            do {
                let results = try await HuggingFaceCatalog.search(query)
                try Task.checkCancellation()
                hubResults = results
                if results.isEmpty { hubMessage = "Sin resultados. Prueba con otro nombre de modelo." }
            } catch {
                guard !Task.isCancelled else { return }
                hubMessage = error.localizedDescription
            }
            hubSearching = false
        }
    }

    func clearHubSelection() {
        guard !hubInstalling else { return }
        hubLookupTask?.cancel()
        hubLookupTask = nil
        hubInspecting = false
        hubInspectingFile = false
        hubSelectedFileID = nil
        hubVerifiedFile = nil
        hubInstalledFileName = nil
        hubSearching = false
        hubSelection = nil
        hubFiles = []
        hubMessage = nil
    }

    func selectHub(_ repository: HubRepository) {
        guard !hubInstalling else { return }
        clearHubSelection()
        hubSelection = repository
        hubInspecting = true
        updateHubDisk()
        hubLookupTask = Task {
            do {
                let files = try await HuggingFaceCatalog.files(in: repository)
                try Task.checkCancellation()
                hubFiles = files
                if files.isEmpty {
                    hubMessage = "Este repositorio carece de un checkpoint instalable. Busca un modelo SD 1.x o SDXL base en un solo archivo safetensors."
                }
            } catch {
                guard !Task.isCancelled else { return }
                hubMessage = error.localizedDescription
            }
            hubInspecting = false
            if hubFiles.count == 1, let only = hubFiles.first { inspectHubFile(only) }
        }
    }

    func inspectHubFile(_ file: HubModelFile) {
        guard !hubInstalling, hubFiles.contains(where: { $0.id == file.id }) else { return }
        hubLookupTask?.cancel()
        hubSelectedFileID = file.id
        hubVerifiedFile = nil
        hubInstalledFileName = nil
        hubMessage = nil
        hubInspectingFile = true
        updateHubDisk()
        hubLookupTask = Task {
            do {
                let verified = try await HuggingFaceCatalog.inspect(file)
                try Task.checkCancellation()
                hubVerifiedFile = verified
                if let digest = verified.sha256, models.contains(where: { $0.id == ImportedCheckpointStore.prefix + digest }) {
                    hubInstalledFileName = verified.name
                    hubMessage = "Este archivo ya está instalado en Modelos."
                }
            } catch {
                guard !Task.isCancelled else { return }
                hubMessage = error.localizedDescription
            }
            hubInspectingFile = false
        }
    }

    private func updateHubDisk() {
        let values = try? store.root.resourceValues(forKeys: [.volumeAvailableCapacityKey])
        hubFreeDisk = values?.volumeAvailableCapacity.map(Int64.init)
    }

    func hubAssessment(for file: HubModelFile) -> HubAssessment {
        let assessment = HuggingFaceCatalog.assessment(for: file, hardware: hardware, availableDisk: hubFreeDisk)
        if assessment.canDownload, memoryPressure.contains(.warning) || memoryPressure.contains(.critical) {
            return HubAssessment(summary: assessment.summary + " macOS indica presión de memoria. Prueba primero a 512 px.",
                                 canDownload: true)
        }
        return assessment
    }

    func installHub(_ file: HubModelFile) {
        guard canChangeModels, let importer = engine as? any ImportingImageGenerationEngine,
              let verified = hubVerifiedFile, verified.id == file.id, hubInstalledFileName == nil else { return }
        updateHubDisk()
        let assessment = hubAssessment(for: verified)
        guard assessment.canDownload else {
            hubMessage = assessment.summary
            return
        }
        hubInstallProgress = 0
        hubMessage = nil
        hubInstallTask = Task {
            let directory = FileManager.default.temporaryDirectory.appending(path: "Hub-" + UUID().uuidString)
            // Consume callbacks in order; late callbacks from a cancelled job cannot affect its successor.
            let (progress, continuation) = AsyncStream<Double>.makeStream(bufferingPolicy: .bufferingNewest(1))
            let listener = Task {
                for await value in progress { hubInstallProgress = value }
            }
            do {
                try DurableFile.createPrivateDirectory(at: directory)
                defer { try? FileManager.default.removeItem(at: directory) }
                let local = try await HuggingFaceCatalog.download(verified, to: directory) { fraction in
                    continuation.yield(fraction * 0.9)
                }
                try Task.checkCancellation()
                hubMessage = "Verificando los componentes del modelo…"
                let id = try await importer.importModel(from: local) { fraction in
                    continuation.yield(0.9 + fraction * 0.1)
                }
                hubInstalledFileName = verified.name
                hubMessage = "Modelo instalado. Usa «Probar modelo» para comprobar la generación en este Mac."
                if modelTestResult?.id == id { modelTestResult = nil }
            } catch {
                hubMessage = Task.isCancelled ? "Instalación cancelada." : error.localizedDescription
            }
            continuation.finish()
            await listener.value
            hubInstallProgress = nil
            hubInstallTask = nil
            await refresh()
            updateHubDisk()
        }
    }

    func cancelHubInstall() {
        hubInstallTask?.cancel()
    }

    func managedAssessment(for status: ManagedModelStatus) -> HubAssessment {
        if let upscaler = status.package.upscaler {
            let disk = !status.installed && status.downloadBytes > 0
                && hubFreeDisk.map { $0 < status.downloadBytes + 300_000_000 } == true
            if disk { return HubAssessment(summary: "Espacio insuficiente para preparar los archivos pendientes.", canDownload: false) }
            return HubAssessment(summary: upscaler.guidance(for: hardware), canDownload: upscaler.isSupported(on: hardware))
        }
        guard hardware.appleSilicon else {
            return HubAssessment(summary: "Este motor necesita un Mac con Apple Silicon.", canDownload: false)
        }
        guard hardware.metalAvailable else {
            return HubAssessment(summary: "Metal no está disponible en este Mac para la generación local.", canDownload: false)
        }
        if !status.installed, status.downloadBytes > 0, let free = hubFreeDisk, free < status.downloadBytes + 300_000_000 {
            return HubAssessment(summary: "Espacio insuficiente para preparar los archivos pendientes.", canDownload: false)
        }
        if status.package.isImported {
            return HubAssessment(summary: "Usa la prueba de generación para comprobar el modelo en este Mac.", canDownload: true)
        }
        let recommendedGiB = 16
        let summary = hardware.gibibytes < recommendedGiB
            ? "Memoria ajustada (\(hardware.gibibytes) GB). Estos modelos se probaron con 16 GB a 512 px."
            : "Tu Mac tiene \(hardware.gibibytes) GB. Este modelo se probó en un M5 de 16 GB a 512 px."
        return HubAssessment(summary: summary, canDownload: true)
    }

    func prepareModel(id: String? = nil) {
        guard let managed = engine as? any ManagedImageGenerationEngine,
              canChangeModels, let id = id ?? managedModels.first?.id,
              managedModels.contains(where: { $0.id == id && !$0.installed }) else { return }
        updateHubDisk()
        guard let status = managedModels.first(where: { $0.id == id }), !status.package.isImported else { return }
        let assessment = managedAssessment(for: status)
        guard assessment.canDownload else {
            modelError = (id, assessment.summary)
            return
        }
        if pausedModelID == id { pausedModelID = nil }
        modelError = nil
        installingModelID = id
        installation = .preparing(0)
        preparationTask = Task {
            do {
                let progress = try await managed.prepareModel(id: id)
                for try await event in progress {
                    try Task.checkCancellation()
                    installation = event
                }
                try Task.checkCancellation()
            } catch {
                let cancelled = error is CancellationError || Task.isCancelled
                if cancelled { await managed.cancelPreparation() }
                if cancelled { pausedModelID = id }
                else { modelError = (id, error.localizedDescription) }
            }
            installation = nil
            installingModelID = nil
            preparationTask = nil
            await refresh()
        }
    }

    func cancelModelPreparation() {
        preparationTask?.cancel()
    }

    func useModel(id: String) {
        guard canChangeModels, models.contains(where: { $0.id == id }) else { return }
        modelID = id
    }

    /// Exercise the same engine as the composer without modifying a chat or its selected model.
    func testModel(id: String) {
        guard canChangeModels, managesModels, let model = models.first(where: { $0.id == id }) else { return }
        let engine = self.engine
        let job = UUID()
        let options = GenerationOptions(modelID: id, width: 256, height: 256, steps: min(4, model.steps),
                                        guidance: model.guidance, shift: model.shift, sampler: model.sampler,
                                        seed: 5418, strength: 1, style: .general)
        let prompt = "A red ceramic cup on a wooden table."
        let request = CreationRequest(originalPrompt: prompt, preparedPrompt: prompt, reference: nil,
                                      referenceMode: .none, options: options)
        testingModelID = id
        modelTestResult = nil
        modelTestProgress = nil
        modelTestTask = Task {
            defer {
                testingModelID = nil
                modelTestProgress = nil
                modelTestTask = nil
            }
            do {
                try Task.checkCancellation()
                let events = try await engine.generate(id: job, request: request, reference: nil)
                var producedImage = false
                for try await event in events {
                    try Task.checkCancellation()
                    switch event {
                    case .progress(_, let fraction): modelTestProgress = fraction
                    case .image(let image): producedImage = image.width == 256 && image.height == 256
                    default: break
                    }
                }
                try Task.checkCancellation()
                guard producedImage else { throw StudioError.noOutput }
                modelTestResult = (id, true, "Imagen de prueba generada en este Mac (256 × 256).")
            } catch {
                if Task.isCancelled || error is CancellationError {
                    await engine.cancel(job)
                } else {
                    modelTestResult = (id, false, error.localizedDescription)
                }
            }
        }
    }

    func cancelModelTest() {
        modelTestTask?.cancel()
    }

    func removeModel(id: String) async {
        guard let managed = engine as? any ManagedImageGenerationEngine,
              canChangeModels, managedModels.contains(where: { $0.id == id && ($0.reclaimableBytes > 0 || $0.package.isImported) }) else { return }
        modelError = nil
        if modelTestResult?.id == id { modelTestResult = nil }
        removingModelID = id
        do {
            try await managed.removeModel(id: id)
            if let digest = hubVerifiedFile?.sha256, id == ImportedCheckpointStore.prefix + digest {
                hubInstalledFileName = nil
                hubMessage = nil
            }
            if pausedModelID == id { pausedModelID = nil }
        } catch {
            modelError = (id, error.localizedDescription)
        }
        removingModelID = nil
        await refresh()
    }

    func configure(port: Int, sharedSecret: String) async {
        guard !managesModels, (1...65535).contains(port), !refreshInFlight, active == nil else { return }
        self.port = port
        preferences.set(port, forKey: "enginePort")
        engine = makeEngine(port, sharedSecret.isEmpty ? nil : sharedSecret)
        connection = .checking
        await refresh()
    }

    func createConversation() async {
        guard isLibraryOpen, !isCreatingConversation else { return }
        isCreatingConversation = true
        defer { isCreatingConversation = false }
        do {
            let conversation = try await store.create()
            update(conversation)
            selectedID = conversation.id
        } catch { message = error.localizedDescription }
    }

    func rename(_ id: UUID, title: String) async {
        do { update(try await store.rename(id, to: title)) }
        catch { message = error.localizedDescription }
    }

    func delete(_ id: UUID) async {
        guard active?.conversation != id else { return }
        do {
            try await store.delete(id)
            conversations.removeAll { $0.id == id }
            draftReferences[id] = nil
            setDraft("", for: id)
            drafts[id] = nil
            if selectedID == id { selectedID = sortedConversations.first?.id }
            if selectedID == nil { await createConversation() }
        } catch { message = error.localizedDescription }
    }

    func draft(for conversation: UUID) -> String {
        drafts[conversation] ?? preferences.string(forKey: "draft.\(conversation.uuidString)") ?? ""
    }

    func setDraft(_ text: String, for conversation: UUID) {
        // Bound the per-conversation text retained by defaults and the RPC.
        let text = String(text.prefix(12_000))
        drafts[conversation] = text
        let key = "draft.\(conversation.uuidString)"
        if text.isEmpty { preferences.removeObject(forKey: key) }
        else { preferences.set(text, forKey: key) }
    }

    func reference(for conversation: Conversation) -> ImageReference? {
        let latest = conversation.turns.reversed().first { $0.result != nil }
        let candidate = latest.flatMap { turn in
            turn.result.map { ImageReference(asset: $0, sourceTurnID: turn.id) }
        }
        return PromptPreparationService.reference(explicit: draftReferences[conversation.id], latest: candidate,
                                                 intent: intent, original: draft(for: conversation.id))
    }

    func attach(_ url: URL, to id: UUID) async {
        guard !isChangingReference else { return }
        isChangingReference = true
        defer { isChangingReference = false }
        do {
            draftReferences[id] = try await store.importReference(url, in: id)
            intent = .automatic
        } catch { message = error.localizedDescription }
    }

    func chooseReference(_ reference: ImageReference?, in id: UUID) async {
        guard !isChangingReference else { return }
        isChangingReference = true
        defer { isChangingReference = false }
        do {
            try await store.setDraftReference(reference, in: id)
            draftReferences[id] = reference
            intent = reference == nil ? .create : .automatic
        } catch { message = error.localizedDescription }
    }

    func restore(_ turn: Turn, to id: UUID) async {
        setDraft(turn.request.originalPrompt, for: id)
        await chooseReference(turn.request.reference, in: id)
    }

    func send(in conversation: Conversation) {
        guard canChangeModels, !isChangingReference, let model = currentModel else { return }
        let text = draft(for: conversation.id)
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        let reference = reference(for: conversation)
        let asksToEdit = intent == .edit || (intent == .automatic && PromptPreparationService.isEditInstruction(text))
        if asksToEdit, reference == nil {
            message = "Adjunta una imagen o elige un resultado anterior para editar."
            return
        }
        guard reference == nil || model.referenceMode != .none else {
            message = StudioError.unsupportedReference.localizedDescription
            return
        }

        let (width, height) = outputPixels
        let mode = reference == nil ? ReferenceMode.none : model.referenceMode
        let priorPrompt = conversation.turns.first { $0.id == reference?.sourceTurnID }?.request.originalPrompt
        let prepared = PromptPreparationService.prepare(text, style: style, reference: reference,
                                                        mode: mode, priorPrompt: priorPrompt,
                                                        useExactText: useExactText)
        let options = GenerationOptions(modelID: model.id, width: width, height: height, steps: quality.steps(for: model),
                                        guidance: model.guidance, shift: model.shift, sampler: model.sampler,
                                        seed: nextSeed(),
                                        strength: mode == .imageToImage ? 0.65 : 1, style: style)
        let request = CreationRequest(originalPrompt: text, preparedPrompt: prepared, reference: reference,
                                      referenceMode: mode, options: options)
        let id = UUID()
        let conversationID = conversation.id
        active = ActiveGeneration(id: id, conversation: conversationID)
        generationTask = Task { await run(request, id: id, in: conversationID) }
    }

    // MARK: Enlarge and restore

    var canUpscale: Bool { engine is any UpscalingImageEngine }

    /// Upscalers in catalog order: the fast one first, then restoration.
    var upscalers: [ManagedModelStatus] { managedModels.filter { $0.package.upscaler != nil } }

    /// Generation models only, for the lists that choose what creates an image.
    var generationModels: [ManagedModelStatus] { managedModels.filter { $0.package.upscaler == nil } }

    nonisolated static func upscaleTitle(for upscaler: ImageUpscaler, factor: Int) -> String {
        switch upscaler.method {
        case .tiled: "Ampliar ×\(factor)"
        case .restoration: "Restaurar y ampliar ×\(factor)"
        }
    }

    /// Why `asset` cannot be enlarged by `factor` with `status`, or nil when it can.
    func upscaleBlocker(_ asset: ImageAsset, status: ManagedModelStatus, factor: Int) -> String? {
        guard let upscaler = status.package.upscaler else { return StudioError.noUpscaler.localizedDescription }
        guard upscaler.isSupported(on: hardware) else { return upscaler.guidance(for: hardware) }
        let size = ImageUpscaler.outputSize(of: asset, factor: factor)
        let limit = upscaler.maximumOutputEdge(for: hardware)
        if max(size.width, size.height) > limit {
            return "El resultado tendría \(size.width) × \(size.height) px. En este Mac el límite es \(limit) px por lado."
        }
        return nil
    }

    var restoration4KModels: [ManagedModelStatus] {
        let ids = [StableDiffusionEngine.detailUpscalerID, StableDiffusionEngine.fastUpscalerID]
        return ids.compactMap { id in upscalers.first { $0.id == id } }
    }

    var restoration4KBlocker: String? {
        let statuses = restoration4KModels
        guard statuses.count == 2 else { return "SeedVR2 y Nomos2 deben estar disponibles en Modelos." }
        for status in statuses {
            guard let upscaler = status.package.upscaler else { return StudioError.noUpscaler.localizedDescription }
            if !upscaler.isSupported(on: hardware) { return upscaler.guidance(for: hardware) }
        }
        if statuses.contains(where: { !$0.installed }) { return "Prepara SeedVR2 y Nomos2 en Modelos." }
        return nil
    }

    /// The conversation and reference to use when enlarging an image shown outside its turn,
    /// such as in the viewer or the gallery.
    func upscaleSource(for asset: ImageAsset) -> (conversation: UUID, reference: ImageReference)? {
        for conversation in conversations {
            if let turn = conversation.turns.first(where: { $0.result?.id == asset.id }) {
                return (conversation.id, ImageReference(asset: asset, sourceTurnID: turn.id))
            }
        }
        for conversation in conversations {
            if let reference = conversation.turns.lazy.compactMap(\.request.reference).first(where: { $0.asset.id == asset.id }) {
                return (conversation.id, reference)
            }
        }
        for (conversation, reference) in draftReferences where reference.asset.id == asset.id {
            return (conversation, reference)
        }
        return nil
    }

    /// Adds a turn that enlarges `reference` with an installed upscaler.
    func upscale(_ reference: ImageReference, in conversation: UUID, modelID: String, factor: Int) {
        guard canUpscale, canChangeModels, !isChangingReference, ImageUpscaler.factors.contains(factor),
              conversations.contains(where: { $0.id == conversation }) else { return }
        guard let status = upscalers.first(where: { $0.id == modelID }), status.installed,
              let upscaler = status.package.upscaler else {
            message = StudioError.noUpscaler.localizedDescription
            return
        }
        if let blocker = upscaleBlocker(reference.asset, status: status, factor: factor) {
            message = blocker
            return
        }
        let size = ImageUpscaler.outputSize(of: reference.asset, factor: factor)
        beginUpscale(reference, in: conversation, size: size, title: Self.upscaleTitle(for: upscaler, factor: factor),
                     upscale: UpscaleOptions(modelID: modelID, factor: factor))
    }

    func restore4K(_ reference: ImageReference, in conversation: UUID) {
        guard canUpscale, canChangeModels, !isChangingReference,
              conversations.contains(where: { $0.id == conversation }),
              let plan = ImageUpscaler.Restoration4KPlan(asset: reference.asset) else { return }
        if let blocker = restoration4KBlocker {
            message = blocker
            return
        }
        beginUpscale(reference, in: conversation, size: plan.output, title: UpscaleOptions.Preset.restore4KTitle,
                     upscale: UpscaleOptions(modelID: StableDiffusionEngine.detailUpscalerID,
                                             factor: plan.restorationFactor, preset: .restore4K))
    }

    private func beginUpscale(_ reference: ImageReference, in conversation: UUID, size: (width: Int, height: Int),
                              title: String, upscale: UpscaleOptions) {
        let options = GenerationOptions(modelID: upscale.modelID, width: Int32(size.width), height: Int32(size.height),
                                        steps: 0, guidance: 0, shift: 0, sampler: .euler, seed: nextSeed(),
                                        strength: 1, style: .general)
        let request = CreationRequest(originalPrompt: title, preparedPrompt: title, reference: reference,
                                      referenceMode: .none, options: options, upscale: upscale)
        let id = UUID()
        let label = upscale.preset == .restore4K ? "1 de 2 · Preparando la foto" : "Preparando la imagen"
        active = ActiveGeneration(id: id, conversation: conversation, label: label)
        generationTask = Task { await run(request, id: id, in: conversation) }
    }

    /// Repeats a failed or cancelled enlargement with the same settings.
    func retryUpscale(_ turn: Turn, in conversation: UUID) {
        guard let options = turn.request.upscale, let reference = turn.request.reference else { return }
        if options.preset == .restore4K {
            restore4K(reference, in: conversation)
        } else {
            upscale(reference, in: conversation, modelID: options.modelID, factor: options.factor)
        }
    }

    func cancel() {
        guard active?.canCancel == true else { return }
        active?.label = "Cancelando la generación"
        active?.progress = nil
        active?.canCancel = false
        generationTask?.cancel()
    }

    func finishBeforeQuitting() async {
        let setup = preparationTask
        let generation = generationTask
        let hubInstall = hubInstallTask
        cancelHubInstall()
        let test = modelTestTask
        cancelModelTest()
        cancelModelPreparation()
        cancel()
        await setup?.value
        await generation?.value
        await test?.value
        await hubInstall?.value
    }

    func updateStorage() async {
        do { storageUsage = try await store.storageBytes() }
        catch { message = error.localizedDescription }
    }

    private func run(_ request: CreationRequest, id: UUID, in conversation: UUID) async {
        let start = ContinuousClock.now
        let signpostID = signposter.makeSignpostID()
        let interval = signposter.beginInterval("Solicitud de imagen", id: signpostID)
        defer {
            signposter.endInterval("Solicitud de imagen", interval)
            active = nil
            generationTask = nil
        }
        do {
            let updated = try await store.begin(request, id: id, in: conversation)
            update(updated)
            if draft(for: conversation) == request.originalPrompt { setDraft("", for: conversation) }
            // Enlarging a chat image leaves an edit in progress alone. A photo attached
            // from disk is consumed by the enlargement, as it is by an edit.
            let consumesDraft = request.upscale == nil || request.reference?.sourceTurnID == nil
            if consumesDraft, draftReferences[conversation] == request.reference, !isChangingReference,
               request.reference != nil {
                isChangingReference = true
                do {
                    try await store.setDraftReference(nil, in: conversation)
                    draftReferences[conversation] = nil
                } catch { message = error.localizedDescription }
                isChangingReference = false
            }
            if selectedID == conversation { intent = .automatic }
        } catch {
            message = error.localizedDescription
            return
        }

        do {
            try Task.checkCancellation()
            let events: AsyncThrowingStream<GenerationEvent, Error>
            if request.upscale != nil {
                // The upscaler reads the full-resolution file itself, without the generation fit.
                guard let upscaler = engine as? any UpscalingImageEngine, let reference = request.reference else {
                    throw StudioError.noUpscaler
                }
                events = try await upscaler.upscale(id: id, request: request, source: store.url(for: reference.asset.id))
            } else {
                let image: CGImage?
                if let reference = request.reference {
                    image = try await store.referenceImage(reference, options: request.options, mode: request.referenceMode)
                } else { image = nil }
                try Task.checkCancellation()
                events = try await engine.generate(id: id, request: request, reference: image)
            }
            var output: CGImage?
            var timing: MetalGenerationTiming?
            var firstPreviewSeconds: Double?
            for try await event in events {
                try Task.checkCancellation()
                switch event {
                case .progress(let label, let fraction):
                    active?.label = label
                    active?.progress = fraction
                case .metalTiming(let metrics):
                    timing = metrics
                case .preview(let image):
                    if firstPreviewSeconds == nil {
                        firstPreviewSeconds = start.duration(to: .now).secondsValue
                        signposter.emitEvent("Primera vista previa", id: signpostID)
                    }
                    active?.preview = image
                case .image(let image):
                    output = image
                    active?.label = "Guardando la imagen"
                    active?.progress = nil
                    active?.canCancel = false
                }
            }
            try Task.checkCancellation()
            guard let output else { throw StudioError.noOutput }
            update(try await store.complete(id, in: conversation, image: output, metalTiming: timing,
                                            firstPreviewSeconds: firstPreviewSeconds))
        } catch {
            let cancelled = error is CancellationError || Task.isCancelled
            if cancelled { await engine.cancel(id) }
            do {
                update(try await store.end(id, in: conversation, status: cancelled ? .cancelled : .failed,
                                           detail: cancelled ? nil : error.localizedDescription))
            } catch {
                message = error.localizedDescription
            }
            if let studioError = error as? StudioError {
                switch studioError {
                case .disconnected, .authentication: connection = .unavailable(studioError.localizedDescription)
                case .missingModel where request.upscale == nil:
                    connection = .needsModel
                    models = []
                default: break
                }
            }
        }
    }

    private func update(_ conversation: Conversation) {
        if let index = conversations.firstIndex(where: { $0.id == conversation.id }) {
            conversations[index] = conversation
        } else {
            conversations.append(conversation)
        }
    }
}

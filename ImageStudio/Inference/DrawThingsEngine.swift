import CoreGraphics
import DrawThingsClient
import Foundation

actor DrawThingsEngine: ImageGenerationEngine {
    static let defaultPort = 7859

    private let port: Int
    private let sharedSecret: String?
    private let timeout: Duration
    private let bundledSpecs: Data
    private var connection: DrawThingsService?
    private var discovering: Task<EngineInventory, Error>?
    private var active: (id: UUID, task: Task<Void, Never>)?

    init(port: Int = defaultPort, sharedSecret: String? = nil, timeout: Duration = .seconds(1800),
         bundledSpecs: Data) {
        self.port = port
        self.sharedSecret = sharedSecret
        self.timeout = timeout
        self.bundledSpecs = bundledSpecs
    }

    static func bundledCatalog() -> Data {
        guard let url = Bundle.main.url(forResource: "VerifiedModels", withExtension: "json") else {
            return Data()
        }
        return (try? Data(contentsOf: url)) ?? Data()
    }

    func inventory() async throws -> EngineInventory {
        if let discovering { return try await discovering.value }
        let task = Task { try await discover() }
        discovering = task
        defer { discovering = nil }
        return try await task.value
    }

    private func discover() async throws -> EngineInventory {
        do {
            let (service, echo) = try await connect()
            var models: [String: ImageModel] = [:]
            for model in ModelRegistry.inventorySpecs(from: echo.override.models) {
                models[model.id] = model
            }
            for model in ModelRegistry.inventorySpecs(from: bundledSpecs) {
                models[model.id] = model
            }
            let files = Array(Set(models.values.flatMap(\.requiredFiles))).sorted()
            let existing = try await Self.existingFiles(files, on: service)
            let installed = models.values
                .filter { existing.isSuperset(of: $0.requiredFiles) }
                .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
            let preferredFiles = models[ModelRegistry.preferredID]?.requiredFiles ?? []
            return EngineInventory(installed: installed, missingPreferredFiles: preferredFiles.filter { !existing.contains($0) })
        } catch {
            throw Self.translate(error)
        }
    }

    private func connect() async throws -> (DrawThingsService, EchoReply) {
        if let connection {
            do {
                return (connection, try await connection.echo(name: "ImageStudio"))
            } catch {
                self.connection = nil
                throw error
            }
        }

        let endpoint = ServerEndpoint(host: "127.0.0.1", port: port)
        let candidates: [TransportSecurity] = [.tls(), .plaintext]
        var lastError: Error = StudioError.disconnected("Comprueba que el servidor gRPC esté habilitado.")
        for security in candidates {
            try Task.checkCancellation()
            let options = ConnectionOptions(security: security, sharedSecret: sharedSecret,
                                            maxMessageBytes: 32 * 1024 * 1024, requestTimeout: .seconds(3))
            let service = DrawThingsService(endpoint: endpoint, options: options)
            do {
                let echo = try await service.echo(name: "ImageStudio")
                let objects = (try? JSONSerialization.jsonObject(with: bundledSpecs)) as? [[String: Any]] ?? []
                let specs = objects.compactMap { object -> ModelSpec? in
                    guard let data = try? JSONSerialization.data(withJSONObject: object) else { return nil }
                    return ModelSpec(json: data)
                }
                await service.modelSpecs.register(specs)
                connection = service
                return (service, echo)
            } catch DrawThingsError.unauthenticated {
                throw StudioError.authentication
            } catch {
                lastError = error
            }
        }
        throw lastError
    }

    private static func existingFiles(_ files: [String], on service: DrawThingsService) async throws -> Set<String> {
        guard !files.isEmpty else { return [] }
        let reply = try await service.checkFilesExist(files: files)
        guard reply.files.count == reply.existences.count else {
            throw StudioError.generation("Draw Things devolvió una lista de archivos incompleta.")
        }
        return Set(zip(reply.files, reply.existences).compactMap { $0.1 ? $0.0 : nil })
    }

    func generate(id: UUID, request: CreationRequest, reference: CGImage?) throws
        -> AsyncThrowingStream<GenerationEvent, Error>
    {
        guard active == nil else { throw StudioError.busy }
        let (stream, continuation) = AsyncThrowingStream<GenerationEvent, Error>.makeStream()
        let task = Task {
            do {
                try await run(id: id, request: request, reference: reference, continuation: continuation)
                active = nil
                continuation.finish()
            } catch {
                active = nil
                continuation.finish(throwing: Self.translate(error))
            }
        }
        active = (id, task)
        continuation.onTermination = { _ in task.cancel() }
        return stream
    }

    func cancel(_ id: UUID) async {
        guard let active, active.id == id else { return }
        active.task.cancel()
        await active.task.value
    }

    private func run(id: UUID, request: CreationRequest, reference: CGImage?,
                     continuation: AsyncThrowingStream<GenerationEvent, Error>.Continuation) async throws {
        if (request.reference != nil) != (reference != nil) { throw StudioError.missingImage }
        let models = try await inventory().installed
        guard let model = models.first(where: { $0.id == request.options.modelID }), let connection else {
            throw StudioError.missingModel
        }
        if reference != nil, model.referenceMode != request.referenceMode || request.referenceMode == .none {
            throw StudioError.unsupportedReference
        }
        try Task.checkCancellation()

        continuation.yield(.progress("Preparando el modelo", fraction: nil))
        let options = request.options
        let config = DrawThingsConfiguration(
            width: options.samplingCanvas.width, height: options.samplingCanvas.height, steps: options.steps, model: options.modelID,
            sampler: Self.sampler(options.sampler), guidanceScale: options.guidance, seed: options.seed,
            shift: options.shift, strength: options.strength, speedUpWithGuidanceEmbed: false,
            tiledDecoding: true, decodingTileWidth: 512, decodingTileHeight: 512, decodingTileOverlap: 64
        )
        let input = DrawThingsClient.GenerationRequest(id: id, prompt: request.preparedPrompt,
                                                       configuration: config, image: reference)
        try await withThrowingTaskGroup(of: Void.self) { group in
            group.addTask {
                for try await event in connection.stream(input) {
                    try Task.checkCancellation()
                    switch event {
                    case .progress(let progress):
                        let label = Self.label(for: progress.stage)
                        continuation.yield(.progress(label, fraction: progress.fractionCompleted))
                    case .remoteDownload(let progress):
                        continuation.yield(.progress("Descargando recursos en Draw Things",
                                                     fraction: progress.fractionCompleted))
                    case .completed(let result):
                        guard let first = result.images.first else { throw StudioError.noOutput }
                        continuation.yield(.image(try options.finalImage(from: first)))
                        return
                    default:
                        break
                    }
                }
                try Task.checkCancellation()
                throw StudioError.noOutput
            }
            let limit = timeout
            group.addTask {
                try await Task.sleep(for: limit)
                throw StudioError.timedOut
            }
            defer { group.cancelAll() }
            _ = try await group.next()
        }
    }

    private static func sampler(_ choice: ImageSampler) -> SamplerType {
        switch choice {
        case .euler: .eulera
        case .ddimTrailing: .ddimtrailing
        case .eulerTrailing: .euleratrailing
        case .dpmTrailing: .dpmpp2mtrailing
        case .dpmKarras: .dpmpp2mkarras
        case .uniPCTrailing: .unipctrailing
        }
    }

    private static func label(for stage: GenerationStage) -> String {
        switch stage {
        case .textEncoding: "Preparando la descripción"
        case .imageEncoding, .secondPassImageEncoding: "Preparando la referencia"
        case .sampling, .secondPassSampling: "Generando imagen"
        case .imageDecoding, .secondPassImageDecoding: "Procesando imagen"
        case .faceRestoration, .imageUpscaling: "Finalizando imagen"
        }
    }

    private static func translate(_ error: Error) -> Error {
        if error is CancellationError || error is StudioError { return error }
        if let error = error as? DrawThingsError {
            switch error {
            case .unauthenticated:
                return StudioError.authentication
            case .connectionFailed:
                return StudioError.disconnected("Abre Draw Things y revisa el puerto del servidor gRPC.")
            case .server(let code, let message):
                let detail = message.lowercased()
                if detail.contains("out of memory") || detail.contains("insufficient memory") {
                    return StudioError.insufficientMemory
                }
                if detail.contains("no space left") { return StudioError.diskFull }
                return StudioError.generation("Draw Things respondió con un error (\(code)). \(message)")
            default:
                return StudioError.generation(error.localizedDescription)
            }
        }
        return StudioError.generation(error.localizedDescription)
    }
}

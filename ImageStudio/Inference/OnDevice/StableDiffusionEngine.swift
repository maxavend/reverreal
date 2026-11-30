import CoreGraphics
import Foundation
import ImageIO
import Synchronization

actor StableDiffusionEngine: ImportingImageGenerationEngine, UpscalingImageEngine {
    static let version = "532d2c1"
    static let modelID = "flux3-klein-gguf-q4-k"
    static let lighterModelID = "flux3-klein-gguf-q3-k"
    static let fastUpscalerID = "upscaler-nomos2-hq-mosr"
    static let detailUpscalerID = "upscaler-seedvr2-3b"

    private static let weights = "flux3-image-klein-Q4_K.gguf"
    private static let lighterWeights = "flux3-image-klein-Q3_K.gguf"
    private static let encoder = "Qwen3VL-4B-Instruct-Q4_K_M.gguf"
    private static let vae = "flux2-vae.safetensors"
    private static let fastUpscalerWeights = "4xNomos2_hq_mosr.safetensors"
    private static let detailUpscalerWeights = "seedvr2_3b_int8_convrot.safetensors"
    private static let detailUpscalerVAE = "seedvr2_ema_vae_fp16.safetensors"

    /// Weights are memory-mapped and handed to Metal in place. On unified memory the
    /// previous `--offload-to-cpu` kept a second copy in RAM: 8.6 GB of footprint against
    /// 0.55 GB on a 16 GB M5, with the same image and a faster start. Mapped pages are
    /// file-backed, so under pressure macOS drops them instead of swapping.
    static let placementArguments = ["--mmap"]

    /// The helper prints a line at least once per sampling step or tile. Silence this
    /// long means it is stuck; total time is left open because it grows with the size.
    static let generationStallLimit = Duration.seconds(600)
    static let upscaleStallLimit = Duration.seconds(1200)

    static let model = ImageModel(id: modelID, name: "FLUX.3 Klein (Q4_K)", referenceMode: .instruction,
                                  steps: 16, guidance: 1, shift: 6.93, sampler: .euler,
                                  communityRecommended: true, requiredFiles: [weights, encoder, vae])

    private static func makeResources(_ entries: [(String, String, Int64, String)]) -> [ModelResource] {
        entries.compactMap { file, path, bytes, hash in
            guard let url = URL(string: "https://huggingface.co/\(path)") else { return nil }
            return ModelResource(filename: file, source: url, bytes: bytes, sha256: hash)
        }
    }

    private static let allResources = makeResources([
        (weights, "leejet/flux-3-image-klein-GGUF/resolve/57dfa91df2284f4985a4107c399d05d12e0f9b63/flux3-image-klein-Q4_K.gguf",
         3_514_023_104, "19ddbfbed61da4bb16ebf169aaf48e9e5db43aba557be1ee537e9f00f586092e"),
        (lighterWeights, "leejet/flux-3-image-klein-GGUF/resolve/57dfa91df2284f4985a4107c399d05d12e0f9b63/flux3-image-klein-Q3_K.gguf",
         2_813_385_920, "bb80b0e181a06652bd3faba076e5a066e10768dd8401adab508a352a9cd9de30"),
        (encoder, "Qwen/Qwen3-VL-4B-Instruct-GGUF/resolve/1cd86afb9a95c410a6038ab3b40d8b578c892266/Qwen3VL-4B-Instruct-Q4_K_M.gguf",
         2_497_281_664, "66358cb18bb6b3b1b6675aa412c7a88ef01d228f481184d13668e5201c730a0a"),
        (vae, "Comfy-Org/Lens/resolve/57919cb6dc500e696a041ace12a7bc2f48132c1f/vae/flux2-vae.safetensors",
         336_213_556, "d64f3a68e1cc4f9f4e29b6e0da38a0204fe9a49f2d4053f0ec1fa1ca02f9c4b5")
    ])

    private static let upscalerResources = makeResources([
        (fastUpscalerWeights, "Phips/4xNomos2_hq_mosr/resolve/f547232980f4a67ffb08bbf71d47f5d355c72a23/4xNomos2_hq_mosr.safetensors",
         8_593_400, "f2ddd71b9734c20eb86d9fbbed5635f51b5c58497ed076a64c74854547fde3a7"),
        (detailUpscalerWeights, "Comfy-Org/SeedVR2/resolve/df48879708206a403d2a61acd55578c2e80fd233/diffusion_models/seedvr2_3b_int8_convrot.safetensors",
         3_458_259_704, "c3dec8bcc5916843a8a858572970597462e1f2dc598d6dfd818f6cd40f53a157"),
        (detailUpscalerVAE, "Comfy-Org/SeedVR2/resolve/df48879708206a403d2a61acd55578c2e80fd233/vae/seedvr2_ema_vae_fp16.safetensors",
         501_324_814, "20678548f420d98d26f11442d3528f8b8c94e57ee046ef93dbb7633da8612ca1")
    ])

    static let resources = allResources.filter { model.requiredFiles.contains($0.filename) }

    static let catalog: [ManagedModelPackage] = {
        let lighter = ImageModel(id: lighterModelID, name: "FLUX.3 Klein (Q3_K)", referenceMode: .instruction,
                                 steps: model.steps, guidance: model.guidance, shift: model.shift, sampler: model.sampler,
                                 communityRecommended: false, requiredFiles: [lighterWeights, encoder, vae])
        return [
            ManagedModelPackage(model: model, label: "FLUX.3 Klein · Equilibrado",
                                detail: "Recomendado para empezar", resources: resources),
            ManagedModelPackage(model: lighter, label: "FLUX.3 Klein · Ligero",
                                detail: "Pesos más pequeños", resources: allResources.filter { lighter.requiredFiles.contains($0.filename) })
        ]
    }()

    /// Models that enlarge an image. They are listed apart from the generation catalog
    /// and never count as a model that can create.
    static let upscalerCatalog: [ManagedModelPackage] = {
        func package(id: String, name: String, label: String, detail: String, files: [String],
                     method: ImageUpscaler.Method, minimumGibibytes: Int) -> ManagedModelPackage {
            let carrier = ImageModel(id: id, name: name, referenceMode: .none, steps: 0, guidance: 0, shift: 0,
                                     sampler: .euler, communityRecommended: false, requiredFiles: files)
            return ManagedModelPackage(model: carrier, label: label, detail: detail,
                                       resources: files.compactMap { file in upscalerResources.first { $0.filename == file } },
                                       upscaler: ImageUpscaler(id: id, name: name, method: method,
                                                               minimumGibibytes: minimumGibibytes))
        }
        return [
            package(id: fastUpscalerID, name: "Nomos2 HQ (MoSR)", label: "Ampliación · Rápida",
                    detail: "Amplía ×2 y ×4 en segundos", files: [fastUpscalerWeights],
                    method: .tiled(nativeFactor: 4), minimumGibibytes: 8),
            package(id: detailUpscalerID, name: "SeedVR2 3B", label: "Ampliación · Máximo detalle",
                    detail: "Reconstruye textura y detalle fino", files: [detailUpscalerWeights, detailUpscalerVAE],
                    method: .restoration, minimumGibibytes: 16)
        ]
    }()

    private let executable: URL
    private let models: ManagedModelStore
    private let imports: ImportedCheckpointStore
    private var active: (id: UUID, task: Task<Void, Never>)?
    private var reservingModelStore = false
    private var importing: Task<String, Error>?

    init(executable: URL, modelRoot: URL) {
        self.executable = executable
        models = ManagedModelStore(root: modelRoot, resources: Self.resources)
        imports = ImportedCheckpointStore(root: modelRoot.appending(path: "Imported"))
    }

    static var bundledExecutable: URL {
        Bundle.main.bundleURL.appending(path: "Contents/Helpers/sd-cli")
    }

    private static func managedPackage(_ id: String) -> (package: ManagedModelPackage, siblings: [ManagedModelPackage])? {
        for group in [catalog, upscalerCatalog] {
            if let package = group.first(where: { $0.id == id }) { return (package, group) }
        }
        return nil
    }

    func inventory() async throws -> EngineInventory {
        guard FileManager.default.isExecutableFile(atPath: executable.path) else { throw StudioError.runtimeUnavailable }
        let generation = try await models.inventory(for: Self.catalog) + imports.inventory()
        let upscalers = await models.inventory(for: Self.upscalerCatalog)
        return EngineInventory(installed: generation.filter(\.installed).map(\.package.model),
                               missingPreferredFiles: generation.first?.missing.map(\.filename) ?? [],
                               managedModels: generation + upscalers)
    }

    func prepareModel(id: String = StableDiffusionEngine.modelID) async throws -> AsyncThrowingStream<InstallationEvent, Error> {
        guard active == nil, !reservingModelStore else { throw StudioError.busy }
        guard let package = Self.managedPackage(id)?.package else { throw StudioError.missingModel }
        reservingModelStore = true
        defer { reservingModelStore = false }
        return try await models.prepare(package.resources)
    }

    func cancelPreparation() async {
        if let importing {
            importing.cancel()
            _ = await importing.result
        } else {
            await models.cancel()
        }
    }

    func importModel(from source: URL, progress: @escaping @Sendable (Double) -> Void) async throws -> String {
        guard active == nil, !reservingModelStore else { throw StudioError.busy }
        guard FileManager.default.isExecutableFile(atPath: executable.path) else { throw StudioError.runtimeUnavailable }
        reservingModelStore = true
        defer { importing = nil; reservingModelStore = false }
        let task = Task.detached(priority: .utility) { [imports, models] in
            try await models.ensureIdle()
            try Task.checkCancellation()
            return try imports.install(from: source, progress: progress)
        }
        importing = task
        return try await withTaskCancellationHandler { try await task.value } onCancel: { task.cancel() }
    }

    func removeModel(id: String) async throws {
        guard active == nil, !reservingModelStore else { throw StudioError.busy }
        reservingModelStore = true
        defer { reservingModelStore = false }
        if let managed = Self.managedPackage(id) {
            try await models.remove(managed.package, from: managed.siblings)
        } else {
            try await models.ensureIdle()
            try imports.remove(id: id)
        }
    }

    func generate(id: UUID, request: CreationRequest, reference: CGImage?) throws
        -> AsyncThrowingStream<GenerationEvent, Error>
    {
        try start(id) { continuation in
            try await self.run(request, reference: reference, continuation: continuation)
        }
    }

    func upscale(id: UUID, request: CreationRequest, source: URL) throws
        -> AsyncThrowingStream<GenerationEvent, Error>
    {
        try start(id) { continuation in
            try await self.enlarge(request, source: source, continuation: continuation)
        }
    }

    /// One helper process at a time: generations and enlargements share the same memory.
    private func start(_ id: UUID, work: @escaping @Sendable (AsyncThrowingStream<GenerationEvent, Error>.Continuation) async throws -> Void)
        throws -> AsyncThrowingStream<GenerationEvent, Error>
    {
        guard active == nil, !reservingModelStore else { throw StudioError.busy }
        guard FileManager.default.isExecutableFile(atPath: executable.path) else { throw StudioError.runtimeUnavailable }
        let (stream, continuation) = AsyncThrowingStream<GenerationEvent, Error>.makeStream()
        let task = Task {
            do {
                try await work(continuation)
                active = nil
                continuation.finish()
            } catch {
                active = nil
                continuation.finish(throwing: error)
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

    private func run(_ request: CreationRequest, reference: CGImage?,
                     continuation: AsyncThrowingStream<GenerationEvent, Error>.Continuation) async throws {
        guard (request.reference != nil) == (reference != nil) else { throw StudioError.missingImage }
        let options = request.options
        let components: [String]
        if let package = Self.catalog.first(where: { $0.id == options.modelID }),
           let weights = package.model.requiredFiles.first {
            try await models.verifyReady(package)
            components = ["--diffusion-model", models.file(weights).path, "--llm", models.file(Self.encoder).path,
                          "--vae", models.file(Self.vae).path, "--flow-shift", String(options.shift)]
        } else {
            try await models.ensureIdle()
            let file = try imports.readyFile(id: options.modelID)
            guard reference == nil else { throw StudioError.unsupportedReference }
            components = ["--model", file.path]
        }

        let workspace = FileManager.default.temporaryDirectory.appending(path: "Generation-\(UUID().uuidString)")
        try DurableFile.createPrivateDirectory(at: workspace)
        defer { try? FileManager.default.removeItem(at: workspace) }
        let prompt = workspace.appending(path: "prompt.txt")
        let output = workspace.appending(path: "result.png")
        let previewIndex = Mutex(0)
        try DurableFile.write(Data(request.preparedPrompt.utf8), to: prompt, temporaryPrefix: ".prompt")
        var referenceFile: URL?
        if let reference {
            let url = workspace.appending(path: "reference.png")
            try DurableFile.write(ImageFiles.encode(reference), to: url, temporaryPrefix: ".reference")
            referenceFile = url
        }
        let arguments = Self.generationArguments(options: options, components: components, prompt: prompt, output: output,
                                                 previews: workspace.appending(path: "preview-%03d.png"),
                                                 reference: referenceFile)
        let isEditing = request.reference != nil
        let timing = Mutex(MetalGenerationTiming())
        let start = ContinuousClock.now
        continuation.yield(.progress("Cargando el modelo", fraction: nil))
        try await Self.supervise(executable: executable, arguments: arguments, stallLimit: Self.generationStallLimit) { line in
            if line.hasPrefix("[I]") {
                timing.withLock { $0.record(line, elapsed: start.duration(to: .now)) }
            }
            guard let status = Self.status(for: line, expectedSteps: options.steps, isEditing: isEditing) else { return }
            continuation.yield(.progress(status.label, fraction: status.fraction))
            previewIndex.withLock { index in
                let file = workspace.appending(path: String(format: "preview-%03d.png", index))
                if let frame = Self.finishedPreview(at: file) {
                    continuation.yield(.preview(frame))
                    index += 1
                }
            }
        }
        try Task.checkCancellation()
        guard FileManager.default.fileExists(atPath: output.path) else { throw StudioError.noOutput }
        continuation.yield(.metalTiming(timing.withLock { $0 }))
        let image = try ImageFiles.image(at: output)
        continuation.yield(.image(try options.finalImage(from: image)))
    }

    private func enlarge(_ request: CreationRequest, source: URL,
                         continuation: AsyncThrowingStream<GenerationEvent, Error>.Continuation) async throws {
        guard let upscale = request.upscale, upscale.factor > 1,
              let package = Self.upscalerCatalog.first(where: { $0.id == upscale.modelID }),
              let upscaler = package.upscaler else { throw StudioError.noUpscaler }
        try await models.verifyReady(package)
        guard FileManager.default.fileExists(atPath: source.path) else { throw StudioError.missingImage }

        let workspace = FileManager.default.temporaryDirectory.appending(path: "Upscale-\(UUID().uuidString)")
        try DurableFile.createPrivateDirectory(at: workspace)
        defer { try? FileManager.default.removeItem(at: workspace) }
        let input = workspace.appending(path: "source.png")
        let output = workspace.appending(path: "result.png")
        continuation.yield(.progress("Preparando la imagen", fraction: nil))
        let width = Int(request.options.width), height = Int(request.options.height)
        do {
            // Scoped so the full-size source is released before the helper needs the memory.
            let original = try ImageFiles.standardRGB(ImageFiles.image(at: source))
            guard original.width * upscale.factor == width, original.height * upscale.factor == height else {
                throw StudioError.invalidImage
            }
            try DurableFile.write(ImageFiles.encode(original), to: input, temporaryPrefix: ".source")
        }
        // The canvas takes its colors from the source while the helper works.
        if let colors = try? ImageFiles.image(at: source, maxPixel: 256) { continuation.yield(.preview(colors)) }

        let files = package.model.requiredFiles.map { models.file($0).path }
        let arguments = Self.upscaleArguments(method: upscaler.method, files: files, factor: upscale.factor,
                                              seed: request.options.seed, input: input, output: output)
        let progress = Mutex(UpscaleProgress())
        continuation.yield(.progress("Cargando el modelo", fraction: nil))
        try await Self.supervise(executable: executable, arguments: arguments, stallLimit: Self.upscaleStallLimit) { line in
            guard let status = progress.withLock({ $0.status(for: line) }) else { return }
            continuation.yield(.progress(status.label, fraction: status.fraction))
        }
        try Task.checkCancellation()
        guard FileManager.default.fileExists(atPath: output.path) else { throw StudioError.noOutput }
        let enlarged = try ImageFiles.image(at: output)
        guard enlarged.width >= width, enlarged.height >= height else { throw StudioError.noOutput }
        // A fixed-scale model overshoots a smaller factor. Resampling down keeps its detail.
        continuation.yield(.image(try ImageFiles.resized(enlarged, width: width, height: height)))
    }

    /// Runs the helper until it exits, fails or stops printing for `stallLimit`.
    private static func supervise(executable: URL, arguments: [String], stallLimit: Duration,
                                  onLine: @escaping @Sendable (String) -> Void) async throws {
        let process = LocalProcess()
        let lastLine = Mutex(ContinuousClock.now)
        try await withThrowingTaskGroup(of: Void.self) { group in
            group.addTask {
                try await process.run(executable: executable, arguments: arguments) { line in
                    lastLine.withLock { $0 = .now }
                    onLine(line)
                }
            }
            group.addTask {
                while true {
                    try await Task.sleep(for: .seconds(15))
                    if lastLine.withLock({ $0.duration(to: .now) }) > stallLimit { throw StudioError.timedOut }
                }
            }
            defer { group.cancelAll() }
            _ = try await group.next()
        }
    }

    static func generationArguments(options: GenerationOptions, components: [String], prompt: URL, output: URL,
                                    previews: URL, reference: URL?) -> [String] {
        var arguments = components + [
            "--prompt-file", prompt.path, "--output", output.path,
            "--width", String(options.samplingCanvas.width), "--height", String(options.samplingCanvas.height),
            "--steps", String(options.steps), "--cfg-scale", String(options.guidance),
            "--sampling-method", "euler", "--seed", String(options.seed),
            "--preview", "proj", "--preview-interval", "2", "--preview-path", previews.path
        ] + placementArguments
        if let reference { arguments += ["-r", reference.path] }
        return arguments
    }

    /// `files` follows the package's `requiredFiles`: the weights, then the VAE when there is one.
    static func upscaleArguments(method: ImageUpscaler.Method, files: [String], factor: Int, seed: UInt32,
                                 input: URL, output: URL) -> [String] {
        var arguments: [String]
        switch method {
        case .tiled(let nativeFactor):
            var passes = 1
            var reach = max(2, nativeFactor)
            while reach < factor {
                reach *= max(2, nativeFactor)
                passes += 1
            }
            arguments = ["-M", "upscale", "--upscale-model", files.first ?? "", "--upscale-repeats", String(passes)]
        case .restoration:
            arguments = ["-M", "vid_upscale", "--diffusion-model", files.first ?? "", "--vae", files.last ?? "",
                         "--upscale-factor", String(factor), "--seed", String(seed)]
        }
        return arguments + ["-i", input.path, "-o", output.path] + placementArguments
    }

    // The helper writes each frame once, sometimes just after its progress event.
    // Snapshot the tiny PNG and retry on the next step if it is still being written.
    static func finishedPreview(at file: URL) -> CGImage? {
        guard let data = try? Data(contentsOf: file),
              data.suffix(12).elementsEqual([0, 0, 0, 0, 73, 69, 78, 68, 174, 66, 96, 130]),
              let source = CGImageSourceCreateWithData(data as CFData, nil),
              CGImageSourceGetStatus(source) == .statusComplete else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary)
    }

    static func status(for line: String, expectedSteps: Int32, isEditing: Bool = false) -> (label: String, fraction: Double?)? {
        let samplingLabel = isEditing ? "Editando la imagen" : "Creando la imagen"
        let start = "[I] generate_image "
        if line.hasPrefix(start), line.dropFirst(start.count).first?.isNumber == true {
            return ("Preparando la descripción", nil)
        }
        if line.hasPrefix("[I] generating image:") { return (samplingLabel, nil) }
        if let fraction = samplingFraction(line, expectedSteps: expectedSteps) { return (samplingLabel, fraction) }
        if line.hasPrefix("[I] sampling completed") { return ("Revelando la imagen", nil) }
        return nil
    }

    static func samplingFraction(_ line: String, expectedSteps: Int32) -> Double? {
        guard line.contains("s/it"), let counts = barCounts(line), counts.total == Int(expectedSteps) else { return nil }
        return min(1, max(0, Double(counts.done) / Double(counts.total)))
    }

    /// The `done/total` pair after the helper's progress bar, as in `|====>   | 4/16 - 2.32s/it`.
    static func barCounts(_ line: String) -> (done: Int, total: Int)? {
        guard let lastBar = line.lastIndex(of: "|") else { return nil }
        let afterBar = line[line.index(after: lastBar)...]
        guard let progress = afterBar.split(whereSeparator: \.isWhitespace).first else { return nil }
        let parts = progress.split(separator: "/").compactMap { Int($0) }
        guard parts.count == 2, parts[1] > 0, parts[0] >= 0 else { return nil }
        return (parts[0], parts[1])
    }
}

/// Turns the helper's upscaling output into one rising fraction. A run can print several
/// progress bars in a row (one per pass or stage); each restart moves on to the next share.
struct UpscaleProgress: Sendable {
    private var stage = 0
    private var last = 0.0
    /// How many bars the run is expected to print. Later bars keep the final share.
    var stages = 1

    mutating func status(for line: String) -> (label: String, fraction: Double?)? {
        guard let counts = StableDiffusionEngine.barCounts(line) else { return nil }
        let fraction = min(1, Double(counts.done) / Double(counts.total))
        if fraction + 0.001 < last { stage += 1 }
        last = fraction
        let share = 1 / Double(max(1, stages))
        let overall = (Double(min(stage, stages - 1)) + fraction) * share
        return ("Ampliando la imagen", min(1, overall))
    }
}

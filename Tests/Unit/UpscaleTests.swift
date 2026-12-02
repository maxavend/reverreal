import CoreGraphics
import Foundation
import XCTest
@testable import ImageStudio

@MainActor
final class UpscaleTests: XCTestCase {
    private let hardware = HardwareProfile(memory: 16 << 30, appleSilicon: true)

    func testHelperArgumentsForEachMethod() {
        let input = URL(filePath: "/tmp/in.png"), output = URL(filePath: "/tmp/out.png")
        let fast = StableDiffusionEngine.upscaleArguments(method: .tiled(nativeFactor: 4), files: ["fast.safetensors"],
                                                          factor: 2, seed: 7, input: input, output: output)
        XCTAssertEqual(Array(fast.prefix(6)), ["-M", "upscale", "--upscale-model", "fast.safetensors", "--upscale-repeats", "1"])
        let four = StableDiffusionEngine.upscaleArguments(method: .tiled(nativeFactor: 4), files: ["fast.safetensors"],
                                                          factor: 4, seed: 7, input: input, output: output)
        XCTAssertEqual(four[5], "1", "A ×4 model reaches ×4 in one pass")
        XCTAssertEqual(Array(four[6...7]), ["--upscale-tile-size", "512"])
        let restore = StableDiffusionEngine.upscaleArguments(method: .restoration, files: ["dit.safetensors", "vae.safetensors"],
                                                             factor: 2, seed: 7, input: input, output: output)
        XCTAssertEqual(Array(restore.prefix(10)), ["-M", "vid_upscale", "--diffusion-model", "dit.safetensors",
                                                    "--vae", "vae.safetensors", "--upscale-factor", "2", "--seed", "7"])
        XCTAssertTrue(restore.contains("-i") && restore.contains(input.path) && restore.contains(output.path))
    }

    func test4KWorkingResolutionAndMetalTuning() throws {
        let landscape = ImageAsset(id: UUID(), name: "horizontal.png", width: 240, height: 135)
        let plan = try XCTUnwrap(ImageUpscaler.Restoration4KPlan(asset: landscape))
        XCTAssertEqual(plan.input.width, 240)
        XCTAssertEqual(plan.input.height, 135)
        XCTAssertEqual(plan.restorationFactor, 4)
        XCTAssertEqual(plan.output.width, 3840)
        XCTAssertEqual(plan.output.height, 2160)

        let portrait = ImageAsset(id: UUID(), name: "vertical.png", width: 1080, height: 1920)
        let portraitPlan = try XCTUnwrap(ImageUpscaler.Restoration4KPlan(asset: portrait))
        XCTAssertEqual(portraitPlan.restorationFactor, 1)
        XCTAssertEqual(portraitPlan.input.width, 540)
        XCTAssertEqual(portraitPlan.input.height, 960)
        XCTAssertEqual(portraitPlan.output.width, 2160)
        XCTAssertEqual(portraitPlan.output.height, 3840)

        let standard = try JSONDecoder().decode(UpscaleOptions.self,
            from: Data(#"{"modelID":"seed","factor":4}"#.utf8))
        XCTAssertNil(standard.preset)
        XCTAssertEqual(StableDiffusionEngine.restorationAccelerationArguments(chipName: "Apple M5", outputEdge: 960),
                       ["--conv-direct", "auto,vae=on"])
        XCTAssertEqual(StableDiffusionEngine.restorationAccelerationArguments(chipName: "Apple M5", outputEdge: 2048), [])
        XCTAssertEqual(StableDiffusionEngine.restorationAccelerationArguments(chipName: "Apple M4", outputEdge: 960), [])
        let tile = StableDiffusionEngine.restoration4KTileSize(chipName: "Apple M5", restoredShortEdge: 540)
        XCTAssertEqual(tile, 640)
        XCTAssertEqual(StableDiffusionEngine.restoration4KTileSize(chipName: "Apple M5", restoredShortEdge: 960), 512)
        XCTAssertEqual(StableDiffusionEngine.restoration4KTileSize(chipName: "Apple M4", restoredShortEdge: 540), 512)
        let input = URL(filePath: "/tmp/in.png"), output = URL(filePath: "/tmp/out.png")
        let arguments = StableDiffusionEngine.upscaleArguments(method: .tiled(nativeFactor: 4), files: ["fast.safetensors"],
                                                               factor: 4, seed: 7, input: input, output: output, tileSize: tile)
        XCTAssertEqual(Array(arguments[6...7]), ["--upscale-tile-size", "640"])
    }

    func testRestorationReportsItsPhases() {
        var progress = UpscaleProgress(restoration: true)
        XCTAssertNil(progress.status(for: "[I] SeedVR2 chunk 1..1/1 --- seedvr2.cpp:78"))
        let lines = (0..<4).map { _ in "[I] loading tensors completed, taking 0.41s --- model_loader.cpp:1442" }
        XCTAssertEqual(lines.compactMap { progress.status(for: $0)?.label },
                       ["Leyendo la foto", "Restaurando el detalle", "Revelando la imagen", "Revelando la imagen"])
        XCTAssertEqual(UpscaleProgress.Stage.restore.label(for: "Revelando la imagen"),
                       "1 de 2 · Reconstruyendo la foto")
        XCTAssertEqual(UpscaleProgress.Stage.enlarge.label(for: "Ampliando la imagen"), "2 de 2 · Ampliando a 4K")
        var tiles = UpscaleProgress()
        XCTAssertEqual(tiles.status(for: "  |=====>     | 220/441 -   2.86it/s")?.fraction ?? 0, 220.0 / 441, accuracy: 0.001)
    }

    func testStepCacheSkipsOnlyBelowDetail() {
        let model = StableDiffusionEngine.model
        for quality in [GenerationQuality.draft, .standard] {
            XCTAssertEqual(StableDiffusionEngine.stepCacheArguments(steps: quality.steps(for: model), baseSteps: model.steps),
                           ["--cache-mode", "easycache"])
        }
        XCTAssertEqual(StableDiffusionEngine.stepCacheArguments(steps: GenerationQuality.detail.steps(for: model),
                                                                baseSteps: model.steps), [])
    }

    func testLimitsFollowTheMethodAndTheMac() async throws {
        let root = testRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let studio = makeStudio(root: root, engine: UpscaleEngine())
        await studio.start()
        let fast = try XCTUnwrap(studio.upscalers.first { $0.id == StableDiffusionEngine.fastUpscalerID })
        let detail = try XCTUnwrap(studio.upscalers.first { $0.id == StableDiffusionEngine.detailUpscalerID })
        let small = ImageAsset(id: UUID(), name: "a.png", width: 512, height: 384)
        let large = ImageAsset(id: UUID(), name: "b.png", width: 1024, height: 1024)
        XCTAssertNil(studio.upscaleBlocker(small, status: detail, factor: 4), "512 × 4 = 2048 fits on 16 GB")
        XCTAssertNotNil(studio.upscaleBlocker(large, status: detail, factor: 4), "SeedVR2 stops at 2048 px on 16 GB")
        XCTAssertNil(studio.upscaleBlocker(large, status: fast, factor: 4), "Tiles keep memory flat up to 8192 px")
        XCTAssertEqual(studio.generationModels.count, StableDiffusionEngine.catalog.count)
        XCTAssertEqual(studio.upscaleChoices(for: small).count, 4)
    }

    func testRecommendationsNeverOfferAnUpscaler() async throws {
        let root = testRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let studio = makeStudio(root: root, engine: UpscaleEngine(installed: false))
        await studio.start()
        let upscalerIDs = Set(StableDiffusionEngine.upscalerCatalog.map(\.id))
        for item in studio.hubRecommendations {
            if case .managed(let id) = item.target { XCTAssertFalse(upscalerIDs.contains(id), id) }
        }
    }

    func testEnlargingAPhotoThenAChatImage() async throws {
        let root = testRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let engine = UpscaleEngine()
        let studio = makeStudio(root: root, engine: engine)
        await studio.start()
        let chat = try XCTUnwrap(studio.selected)

        // A photo from disk: the enlargement consumes the attachment and names the chat.
        let inbox = testRoot()
        try FileManager.default.createDirectory(at: inbox, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: inbox) }
        let file = inbox.appending(path: "Faro.png")
        try ImageFiles.encode(fixture()).write(to: file)
        await studio.attach(file, to: chat.id)
        let photo = try XCTUnwrap(studio.draftReferences[chat.id])
        studio.upscale(photo, in: chat.id, modelID: StableDiffusionEngine.fastUpscalerID, factor: 2)
        try await waitUntil { studio.active == nil }
        let first = try XCTUnwrap(studio.selected?.turns.last)
        XCTAssertEqual(first.status, .completed, first.detail ?? "")
        XCTAssertEqual(first.request.originalPrompt, "Ampliar ×2")
        XCTAssertEqual(first.request.upscale, UpscaleOptions(modelID: StableDiffusionEngine.fastUpscalerID, factor: 2))
        XCTAssertEqual(first.result?.width, 32)
        XCTAssertEqual(first.result?.name, "Imagen ampliada")
        XCTAssertNil(studio.draftReferences[chat.id])
        XCTAssertEqual(studio.selected?.title, "Ampliación de Faro")
        let sources = await engine.sources
        XCTAssertEqual(sources, [studio.store.url(for: photo.asset.id)], "The upscaler reads the stored file itself")

        // A chat image: an edit already in progress keeps its reference.
        let result = try XCTUnwrap(first.result)
        let chatImage = ImageReference(asset: result, sourceTurnID: first.id)
        await studio.chooseReference(chatImage, in: chat.id)
        XCTAssertEqual(studio.upscaleSource(for: result)?.reference, chatImage)
        studio.upscale(chatImage, in: chat.id, modelID: StableDiffusionEngine.detailUpscalerID, factor: 2)
        try await waitUntil { studio.active == nil }
        let second = try XCTUnwrap(studio.selected?.turns.last)
        XCTAssertEqual(second.status, .completed, second.detail ?? "")
        XCTAssertEqual(second.request.originalPrompt, "Restaurar y ampliar ×2")
        XCTAssertEqual(second.result?.width, 64)
        XCTAssertEqual(studio.draftReferences[chat.id], chatImage)
    }

    func testRestoration4KRetainsPresetAndOriginalOnRetry() async throws {
        let root = testRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let engine = UpscaleEngine()
        let studio = makeStudio(root: root, engine: engine)
        await studio.start()
        let chat = try XCTUnwrap(studio.selected)
        let inbox = testRoot()
        defer { try? FileManager.default.removeItem(at: inbox) }
        try FileManager.default.createDirectory(at: inbox, withIntermediateDirectories: true)
        let photoFile = inbox.appending(path: "Foto.png")
        let photo = try ImageFiles.resized(fixture(), width: 240, height: 135)
        try ImageFiles.encode(photo).write(to: photoFile)
        await studio.attach(photoFile, to: chat.id)
        let reference = try XCTUnwrap(studio.draftReferences[chat.id])

        await engine.fail(true)
        studio.restore4K(reference, in: chat.id)
        try await waitUntil { studio.active == nil }
        let failed = try XCTUnwrap(studio.selected?.turns.last)
        XCTAssertEqual(failed.status, .failed)
        XCTAssertEqual(failed.request.upscale?.preset, .restore4K)

        await engine.fail(false)
        studio.retryUpscale(failed, in: chat.id)
        try await waitUntil { studio.active == nil }
        let result = try XCTUnwrap(studio.selected?.turns.last)
        XCTAssertEqual(result.status, .completed)
        XCTAssertEqual(result.request.upscale, failed.request.upscale)
        XCTAssertEqual(result.request.reference, reference)
        XCTAssertEqual(studio.selected?.title, "Restauración 4K de Foto")
        XCTAssertEqual(result.result?.width, 3840)
        XCTAssertEqual(result.result?.height, 2160)
        XCTAssertEqual(result.result?.name, "Imagen restaurada a 4K")
        XCTAssertTrue(FileManager.default.fileExists(atPath: studio.store.url(for: reference.asset.id).path))
    }

    func testFailedEnlargementCanBeRetried() async throws {
        let root = testRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let engine = UpscaleEngine()
        let studio = makeStudio(root: root, engine: engine)
        await studio.start()
        let chat = try XCTUnwrap(studio.selected)
        let inbox = testRoot()
        try FileManager.default.createDirectory(at: inbox, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: inbox) }
        let file = inbox.appending(path: "Foto.png")
        try ImageFiles.encode(fixture()).write(to: file)
        await studio.attach(file, to: chat.id)
        let photo = try XCTUnwrap(studio.draftReferences[chat.id])

        await engine.fail(true)
        studio.upscale(photo, in: chat.id, modelID: StableDiffusionEngine.fastUpscalerID, factor: 4)
        try await waitUntil { studio.active == nil }
        let failed = try XCTUnwrap(studio.selected?.turns.last)
        XCTAssertEqual(failed.status, .failed)

        await engine.fail(false)
        studio.retryUpscale(failed, in: chat.id)
        try await waitUntil { studio.active == nil }
        let retried = try XCTUnwrap(studio.selected?.turns.last)
        XCTAssertNotEqual(retried.id, failed.id)
        XCTAssertEqual(retried.status, .completed)
        XCTAssertEqual(retried.result?.width, 64)
    }

    func testUninstalledUpscalerAsksForTheModel() async throws {
        let root = testRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let studio = makeStudio(root: root, engine: UpscaleEngine(installed: false))
        await studio.start()
        let chat = try XCTUnwrap(studio.selected)
        let asset = ImageAsset(id: UUID(), name: "x.png", width: 16, height: 16)
        studio.upscale(ImageReference(asset: asset, sourceTurnID: nil), in: chat.id,
                       modelID: StableDiffusionEngine.fastUpscalerID, factor: 2)
        XCTAssertNil(studio.active)
        XCTAssertEqual(studio.message, StudioError.noUpscaler.localizedDescription)
        XCTAssertTrue(studio.upscaleChoices(for: asset).isEmpty)
        studio.restore4K(ImageReference(asset: asset, sourceTurnID: nil), in: chat.id)
        XCTAssertNil(studio.active)
        XCTAssertEqual(studio.message, "Prepara SeedVR2 y Nomos2 en Modelos.")
    }

    private func makeStudio(root: URL, engine: UpscaleEngine) -> StudioModel {
        let suite = "Reverreal.Upscale." + UUID().uuidString
        let preferences = UserDefaults(suiteName: suite) ?? .standard
        addTeardownBlock { preferences.removePersistentDomain(forName: suite) }
        return StudioModel(store: StudioStore(root: root), preferences: preferences, hardware: hardware) { _, _ in engine }
    }

    private func waitUntil(timeout: Duration = .seconds(6), _ finished: () -> Bool) async throws {
        let deadline = ContinuousClock.now.advanced(by: timeout)
        while !finished() {
            if ContinuousClock.now >= deadline { throw StudioError.timedOut }
            try await Task.sleep(for: .milliseconds(40))
        }
    }
}

private actor UpscaleEngine: UpscalingImageEngine {
    let installed: Bool
    private(set) var sources: [URL] = []
    private var failing = false

    init(installed: Bool = true) { self.installed = installed }

    func fail(_ value: Bool) { failing = value }

    func inventory() -> EngineInventory {
        let generation = StableDiffusionEngine.catalog.map { ManagedModelStatus(package: $0, missing: [], reclaimableBytes: 0) }
        let upscalers = StableDiffusionEngine.upscalerCatalog.map {
            ManagedModelStatus(package: $0, missing: installed ? [] : $0.resources, reclaimableBytes: 0)
        }
        return EngineInventory(installed: generation.map(\.package.model), missingPreferredFiles: [],
                               managedModels: generation + upscalers)
    }

    func upscale(id: UUID, request: CreationRequest, source: URL) throws -> AsyncThrowingStream<GenerationEvent, Error> {
        sources.append(source)
        let (stream, continuation) = AsyncThrowingStream<GenerationEvent, Error>.makeStream()
        guard !failing else {
            continuation.finish(throwing: StudioError.insufficientMemory)
            return stream
        }
        let context = CGContext(data: nil, width: Int(request.options.width), height: Int(request.options.height),
                                bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        guard FileManager.default.fileExists(atPath: source.path), let image = context?.makeImage() else {
            throw StudioError.missingImage
        }
        continuation.yield(.progress("Ampliando la imagen", fraction: 0.5))
        continuation.yield(.image(image))
        continuation.finish()
        return stream
    }

    func generate(id: UUID, request: CreationRequest, reference: CGImage?) throws -> AsyncThrowingStream<GenerationEvent, Error> {
        throw StudioError.noOutput
    }
    func cancel(_ id: UUID) {}
    func prepareModel(id: String) throws -> AsyncThrowingStream<InstallationEvent, Error> { throw StudioError.busy }
    func cancelPreparation() {}
    func removeModel(id: String) {}
}

import CoreGraphics
import Foundation
import Metal
import XCTest
@testable import ImageStudio

final class StudioTests: XCTestCase {
    #if DEBUG
    @MainActor func testInterruptedWatercolorDissolveStartsFromVisibleMix() throws {
        guard let device = WatercolorSurface.gpu else { throw XCTSkip("Metal unavailable") }
        let queue = try XCTUnwrap(device.makeCommandQueue())
        let pipeline = try XCTUnwrap(WatercolorSurface.mixPipeline)
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm,
                                                                   width: 1, height: 1, mipmapped: false)
        func swatch(_ pixel: SIMD4<UInt8>) throws -> MTLTexture {
            let texture = try XCTUnwrap(device.makeTexture(descriptor: descriptor))
            var bytes = pixel
            texture.replace(region: MTLRegionMake2D(0, 0, 1, 1), mipmapLevel: 0, withBytes: &bytes, bytesPerRow: 4)
            return texture
        }
        var mix = PigmentMix()
        XCTAssertTrue(mix.retarget(try swatch([255, 0, 0, 255]), at: 0, queue: queue, pipeline: pipeline))
        XCTAssertTrue(mix.retarget(try swatch([0, 0, 255, 255]), at: 1, queue: queue, pipeline: pipeline))
        let halfway = 1 + WatercolorSurface.colorDuration / 2
        XCTAssertTrue(mix.retarget(try swatch([0, 255, 0, 255]), at: halfway, queue: queue, pipeline: pipeline))
        XCTAssertEqual(mix.amount(at: halfway), 0)
        let source = try XCTUnwrap(mix.source)
        let readback = try XCTUnwrap(device.makeBuffer(length: 256, options: .storageModeShared))
        let command = try XCTUnwrap(queue.makeCommandBuffer())
        let copy = try XCTUnwrap(command.makeBlitCommandEncoder())
        copy.copy(from: source, sourceSlice: 0, sourceLevel: 0, sourceOrigin: MTLOriginMake(0, 0, 0),
                  sourceSize: MTLSizeMake(1, 1, 1), to: readback, destinationOffset: 0,
                  destinationBytesPerRow: 256, destinationBytesPerImage: 256)
        copy.endEncoding()
        command.commit()
        command.waitUntilCompleted()
        XCTAssertNil(command.error)
        let color = readback.contents().assumingMemoryBound(to: Float16.self)
        XCTAssertEqual(Float(color[0]), 0.5, accuracy: 0.001)
        XCTAssertEqual(Float(color[1]), 0, accuracy: 0.001)
        XCTAssertEqual(Float(color[2]), 0.5, accuracy: 0.001)
    }
    #endif

    func testNaturalEditUsesLatestResultAndExplicitSelectionWins() {
        let latest = ImageReference(asset: asset(), sourceTurnID: UUID())
        let first = ImageReference(asset: asset(), sourceTurnID: UUID())
        XCTAssertEqual(PromptPreparationService.reference(explicit: nil, latest: latest, intent: .automatic,
                                                           original: "Cambia el auto a negro"), latest)
        XCTAssertTrue(PromptPreparationService.isEditInstruction("Por favor, cambia el auto a negro"))
        XCTAssertFalse(PromptPreparationService.isEditInstruction("Make a photo of a red car"))
        XCTAssertEqual(PromptPreparationService.reference(explicit: first, latest: latest, intent: .automatic,
                                                           original: "Cambia el auto a negro"), first)
        XCTAssertNil(PromptPreparationService.reference(explicit: first, latest: latest, intent: .create,
                                                        original: "Crea una bicicleta"))
        XCTAssertNil(PromptPreparationService.reference(explicit: nil, latest: latest, intent: .automatic,
                                                        original: "Crea una bicicleta"))
        XCTAssertEqual(PromptPreparationService.prepare("Quita las nubes", style: .photo, reference: latest,
                                                         mode: .instruction, priorPrompt: "Una playa",
                                                         useExactText: false), "Quita las nubes")
        XCTAssertEqual(PromptPreparationService.prepare("Una playa", style: .photo, reference: nil,
                                                         mode: .none, priorPrompt: nil, useExactText: true),
                       "Una playa")
    }

    func testKleinRequiresItsEncoderAndVAE() throws {
        let models = ModelRegistry.inventorySpecs(from: DrawThingsEngine.bundledCatalog())
        let model = try XCTUnwrap(models.first { $0.id == ModelRegistry.preferredID })
        XCTAssertEqual(model.requiredFiles, ["flux_2_vae_f16.ckpt", "flux_3_klein_i4x.ckpt",
                                             "qwen_3_vl_4b_instruct_i8x.ckpt"])
        XCTAssertEqual(model.steps, 16)
        XCTAssertEqual(model.sampler, .ddimTrailing)
        XCTAssertEqual(model.referenceMode, .instruction)
        XCTAssertTrue(models.contains { $0.id.hasPrefix("sd_xl") })
        XCTAssertTrue(models.contains { $0.id.hasPrefix("z_image") })
    }

    func testStoreReloadsImagesAndBothVersionsAndExports() async throws {
        let root = testRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = StudioStore(root: root)
        let conversation = try await store.create()
        let originalID = UUID()
        let editID = UUID()
        _ = try await store.begin(request(), id: originalID, in: conversation.id)
        let first = try await store.complete(originalID, in: conversation.id, image: fixture())
        let result = try XCTUnwrap(first.turns.first?.result)
        let reference = ImageReference(asset: result, sourceTurnID: originalID)
        _ = try await store.begin(request(reference: reference), id: editID, in: conversation.id)
        _ = try await store.complete(editID, in: conversation.id, image: fixture())

        let reopened = StudioStore(root: root)
        let history = try await reopened.open()
        XCTAssertEqual(history.first?.turns.map(\.status), [.completed, .completed])
        XCTAssertEqual(history.first?.turns.last?.request.reference, reference)
        XCTAssertEqual(history.first?.turns.compactMap(\.result?.id), [originalID, editID])

        let output = root.appending(path: "export.jpg")
        try await reopened.export(result, to: output, format: .jpeg)
        XCTAssertEqual(try ImageFiles.image(at: output).width, 16)
        try await reopened.delete(conversation.id)
        XCTAssertFalse(FileManager.default.fileExists(atPath: reopened.url(for: originalID).path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: reopened.url(for: editID).path))
    }

    func testRecoveryPromotesPublishedImageAndMarksInterruptedTurn() async throws {
        let root = testRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = StudioStore(root: root)
        let conversation = try await store.create()
        let published = UUID()
        let interrupted = UUID()
        _ = try await store.begin(request(), id: published, in: conversation.id)
        _ = try await store.begin(request(), id: interrupted, in: conversation.id)

        try ImageFiles.encode(fixture()).write(to: store.url(for: published))
        let orphan = store.url(for: UUID())
        try ImageFiles.encode(fixture()).write(to: orphan)
        let recovered = try await StudioStore(root: root).open()
        XCTAssertEqual(recovered.first?.turns.map(\.status), [.completed, .interrupted])
        XCTAssertEqual(recovered.first?.turns.first?.result?.id, published)
        XCTAssertFalse(FileManager.default.fileExists(atPath: orphan.path))
    }

    func testCorruptManifestDoesNotTriggerGarbageCollection() async throws {
        let root = testRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = StudioStore(root: root)
        _ = try await store.open()
        let survivor = store.url(for: UUID())
        try Data("keep".utf8).write(to: survivor)
        try Data("{".utf8).write(to: root.appending(path: "Library.json"))
        do {
            _ = try await StudioStore(root: root).open()
            XCTFail("Expected corrupt manifest to throw")
        } catch {
            XCTAssertTrue(FileManager.default.fileExists(atPath: survivor.path))
        }
    }

    func testMissingManifestDoesNotDeleteExistingImages() async throws {
        let root = testRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = StudioStore(root: root)
        _ = try await store.open()
        let image = store.url(for: UUID())
        try ImageFiles.encode(fixture()).write(to: image)
        do {
            _ = try await StudioStore(root: root).open()
            XCTFail("Expected a missing manifest with existing images to throw")
        } catch {
            XCTAssertTrue(FileManager.default.fileExists(atPath: image.path))
        }
    }

    @MainActor func testViewModelSerializesWorkAndPersistsCancellation() async throws {
        let root = testRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let suite = "ImageStudio.Tests.\(UUID().uuidString)"
        let preferences = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { preferences.removePersistentDomain(forName: suite) }
        let engine = HoldingEngine()
        let model = StudioModel(store: StudioStore(root: root), preferences: preferences) { _, _ in engine }
        await model.start()
        let conversation = try XCTUnwrap(model.selected)
        model.setDraft("Una taza", for: conversation.id)
        model.send(in: conversation)
        model.send(in: conversation)
        try await wait { model.selected?.turns.count == 1 && model.active?.label == "Muestreando" }
        model.cancel()
        try await wait { !model.engineBusy }
        XCTAssertEqual(model.selected?.turns.map(\.status), [.cancelled])
        let saved = try await StudioStore(root: root).open()
        XCTAssertEqual(saved.first?.turns.map(\.status), [.cancelled])
        let cancels = await engine.cancelled
        XCTAssertEqual(cancels.count, 1)
    }

    @MainActor private func wait(_ condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(3)
        while !condition(), ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertTrue(condition())
    }

    private func asset() -> ImageAsset {
        ImageAsset(id: UUID(), name: "Imagen", width: 16, height: 16)
    }
}

private actor HoldingEngine: ImageGenerationEngine {
    private var pending: AsyncThrowingStream<GenerationEvent, Error>.Continuation?
    private(set) var cancelled: [UUID] = []

    func inventory() -> EngineInventory {
        EngineInventory(installed: [ImageModel(id: ModelRegistry.preferredID, name: "Klein",
                                               referenceMode: .instruction, steps: 16, guidance: 1,
                                               shift: 16, sampler: .ddimTrailing,
                                               communityRecommended: true, requiredFiles: [])],
                        missingPreferredFiles: [])
    }

    func generate(id: UUID, request: CreationRequest, reference: CGImage?)
        -> AsyncThrowingStream<GenerationEvent, Error>
    {
        let (stream, continuation) = AsyncThrowingStream<GenerationEvent, Error>.makeStream()
        pending = continuation
        continuation.yield(.progress("Muestreando", fraction: 0.25))
        return stream
    }

    func cancel(_ id: UUID) {
        cancelled.append(id)
        pending?.finish(throwing: CancellationError())
        pending = nil
    }
}

func testRoot() -> URL {
    FileManager.default.temporaryDirectory.appending(path: "ImageStudio-Test-\(UUID().uuidString)")
}

func fixture() throws -> CGImage {
    let context = try XCTUnwrap(CGContext(data: nil, width: 16, height: 16, bitsPerComponent: 8, bytesPerRow: 0,
                                          space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    context.setFillColor(red: 0.2, green: 0.4, blue: 0.7, alpha: 1)
    context.fill(CGRect(x: 0, y: 0, width: 16, height: 16))
    return try XCTUnwrap(context.makeImage())
}

func request(reference: ImageReference? = nil, text: String = "Fotografía de una taza roja en una mesa de madera",
             edge: Int32 = 512, seed: UInt32 = 5418) -> CreationRequest {
    CreationRequest(originalPrompt: text, preparedPrompt: text, reference: reference,
                    referenceMode: reference == nil ? .none : .instruction,
                    options: GenerationOptions(modelID: ModelRegistry.preferredID, width: edge, height: edge,
                                               steps: 16, guidance: 1, shift: 16, sampler: .ddimTrailing,
                                               seed: seed, strength: 1, style: .general))
}

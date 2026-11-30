import CoreGraphics
import Foundation
import XCTest
@testable import ImageStudio

@MainActor
final class ModelWorkflowTests: XCTestCase {
    func testPresetCropsOnlyTheSamplingMargin() throws {
        for edge: Int32 in [512, 768, 1024] {
            for format in CanvasSize.allCases {
                let size = format.pixels(edge: edge)
                var settings = request().options
                settings.width = size.width
                settings.height = size.height
                let grid = settings.samplingCanvas
                XCTAssertEqual(grid.width % 64, 0)
                XCTAssertEqual(grid.height % 64, 0)
                let ctx = try XCTUnwrap(CGContext(data: nil, width: Int(grid.width), height: Int(grid.height),
                                                  bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
                let output = try settings.finalImage(from: XCTUnwrap(ctx.makeImage()))
                XCTAssertEqual(output.width, Int(size.width))
                XCTAssertEqual(output.height, Int(size.height))
                XCTAssertThrowsError(try settings.finalImage(from: fixture()))
            }
        }
    }

    func testSettingsMatchRequestsAndSurviveRelaunch() async throws {
        let root = testRoot()
        let suite = "Reverreal.Settings." + UUID().uuidString
        let preferences = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer {
            preferences.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: root)
        }
        let testEngine = WorkflowEngine()
        func makeStudio() -> StudioModel {
            StudioModel(store: StudioStore(root: root), preferences: preferences,
                        hardware: HardwareProfile(memory: 16 << 30, appleSilicon: true)) { _, _ in testEngine }
        }
        let studio = makeStudio()
        await studio.start()
        let chat = try XCTUnwrap(studio.selected)
        XCTAssertEqual(studio.automaticEdge, 512)
        studio.edgeOverride = 1024
        studio.format = .tall
        studio.quality = .detail
        studio.setDraft("Un bosque", for: chat.id)
        studio.send(in: chat)
        try await waitUntil { studio.active == nil }
        let turn = try XCTUnwrap(studio.selected?.turns.last)
        XCTAssertEqual(turn.status, .completed)
        XCTAssertEqual(turn.request.options.width, 576)
        XCTAssertEqual(turn.request.options.height, 1024)
        XCTAssertEqual(turn.request.options.steps, 24)
        XCTAssertEqual(turn.result?.width, 576)
        let restored = makeStudio()
        XCTAssertEqual(restored.format, .tall)
        XCTAssertEqual(restored.effectiveEdge, 1024)
        XCTAssertEqual(restored.quality, .detail)
        XCTAssertEqual(GenerationQuality.draft.steps(for: StableDiffusionEngine.model), 8)
    }

    func testModelProbeRequiresFinalPixelsAndPreservesChatAndSelection() async throws {
        let root = testRoot()
        let suite = "Reverreal.Probe." + UUID().uuidString
        let prefs = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer {
            prefs.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: root)
        }
        let engine = WorkflowEngine()
        let studio = StudioModel(store: StudioStore(root: root), preferences: prefs) { _, _ in engine }
        await studio.start()
        let original = studio.modelID
        let other = try XCTUnwrap(studio.models.first { $0.id != original })
        for outcome in [WorkflowEngine.Outcome.wrongSize, .image, .wait] {
            await engine.set(outcome)
            studio.testModel(id: other.id)
            XCTAssertTrue(studio.engineBusy)
            XCTAssertFalse(studio.canChangeModels)
            if outcome == .wait { studio.cancelModelTest() }
            try await waitUntil { !studio.engineBusy }
            switch outcome {
            case .wrongSize: XCTAssertEqual(studio.modelTestResult?.succeeded, false)
            case .image: XCTAssertEqual(studio.modelTestResult?.succeeded, true)
            case .wait: XCTAssertNil(studio.modelTestResult)
            }
            XCTAssertEqual(studio.modelID, original)
            XCTAssertEqual(studio.selected?.turns.count, 0)
        }
    }

    func testRealHuggingFaceInstallProbeAndWidePreset() async throws {
        guard ProcessInfo.processInfo.environment["IMAGESTUDIO_CHECK_HUB_GENERATION"] == "1" else {
            throw XCTSkip("Opt-in: downloads a 2.13 GB public checkpoint into a disposable model library.")
        }
        let root = testRoot()
        let suite = "Reverreal.HubGeneration." + UUID().uuidString
        let preferences = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer {
            preferences.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: root)
        }
        let engine = StableDiffusionEngine(executable: StableDiffusionEngine.bundledExecutable,
                                           modelRoot: root.appending(path: "Models"))
        let studio = StudioModel(store: StudioStore(root: root), preferences: preferences) { _, _ in engine }
        await studio.start()
        studio.hubQuery = "Lykon/DreamShaper"
        studio.searchHub()
        try await waitUntil(timeout: .seconds(90)) { !studio.hubSearching }
        let repo = try XCTUnwrap(studio.hubResults.first { $0.id == "Lykon/DreamShaper" }, studio.hubMessage ?? "")
        studio.selectHub(repo)
        try await waitUntil(timeout: .seconds(90)) { !studio.hubInspecting }
        let file = try XCTUnwrap(studio.hubFiles.first { $0.name == "DreamShaper_6.31_BakedVae_pruned.safetensors" },
                                 studio.hubMessage ?? "Checkpoint absent")
        studio.inspectHubFile(file)
        try await waitUntil(timeout: .seconds(90)) { !studio.hubInspectingFile }
        let verified = try XCTUnwrap(studio.hubVerifiedFile, studio.hubMessage ?? "Header inspection failed")
        let assessment = studio.hubAssessment(for: verified)
        XCTAssertTrue(assessment.canDownload, assessment.summary)
        studio.installHub(file)
        XCTAssertTrue(studio.hubInstalling)
        try await waitUntil(timeout: .seconds(900)) { !studio.hubInstalling && studio.canChangeModels }
        let installed = try XCTUnwrap(studio.currentModel, studio.hubMessage ?? "Missing imported model")
        XCTAssertEqual(installed.referenceMode, .none)
        studio.testModel(id: installed.id)
        try await waitUntil(timeout: .seconds(360)) { !studio.engineBusy }
        XCTAssertEqual(studio.modelTestResult?.succeeded, true, studio.modelTestResult?.message ?? "")
        let chat = try XCTUnwrap(studio.selected)
        XCTAssertTrue(chat.turns.isEmpty)
        studio.quality = .draft
        studio.format = .wide
        studio.edgeOverride = 512
        studio.setDraft("A red ceramic cup in daylight", for: chat.id)
        studio.send(in: chat)
        try await waitUntil(timeout: .seconds(420)) { studio.active == nil }
        let result = try XCTUnwrap(studio.selected?.turns.last)
        let asset = try XCTUnwrap(result.result, result.detail ?? "Missing result")
        XCTAssertEqual(asset.width, 512)
        XCTAssertEqual(asset.height, 288)
        XCTAssertEqual(result.request.options.steps, GenerationQuality.draft.steps(for: installed))
        let attachment = XCTAttachment(contentsOfFile: studio.store.url(for: asset.id))
        attachment.name = "DreamShaper-512x288.png"
        attachment.lifetime = .keepAlways
        add(attachment)
        print("HUB_GENERATION model=\(installed.name) memory=\(studio.hardware.gibibytes) size=\(asset.width)x\(asset.height) steps=\(result.request.options.steps) inference=\(result.metalTiming?.generationSeconds ?? -1)")
    }

    private func waitUntil(timeout: Duration = .seconds(6), _ finished: () -> Bool) async throws {
        let deadline = ContinuousClock.now.advanced(by: timeout)
        while !finished() {
            if ContinuousClock.now >= deadline { throw StudioError.timedOut }
            try await Task.sleep(for: .milliseconds(40))
        }
    }
}

private actor WorkflowEngine: ManagedImageGenerationEngine {
    enum Outcome { case image, wrongSize, wait }
    private var outcome = Outcome.image
    func set(_ outcome: Outcome) { self.outcome = outcome }
    func inventory() -> EngineInventory {
        let entries = StableDiffusionEngine.catalog.map { ManagedModelStatus(package: $0, missing: [], reclaimableBytes: 0) }
        return EngineInventory(installed: entries.map(\.package.model), missingPreferredFiles: [], managedModels: entries)
    }
    func generate(id: UUID, request: CreationRequest, reference: CGImage?) throws -> AsyncThrowingStream<GenerationEvent, Error> {
        let (stream, continuation) = AsyncThrowingStream<GenerationEvent, Error>.makeStream()
        if outcome == .wait { return stream }
        let width = outcome == .wrongSize ? 8 : Int(request.options.width)
        let height = Int(request.options.height)
        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
        guard let image = context?.makeImage() else { throw StudioError.noOutput }
        continuation.yield(.image(image))
        continuation.finish()
        return stream
    }
    func cancel(_ id: UUID) {}
    func prepareModel(id: String) throws -> AsyncThrowingStream<InstallationEvent, Error> { throw StudioError.busy }
    func cancelPreparation() {}
    func removeModel(id: String) {}
}

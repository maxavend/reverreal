import CoreGraphics
import CryptoKit
import Foundation
import XCTest
@testable import ImageStudio

final class OnDeviceTests: XCTestCase {
    func testPreviewIsReadOnlyAfterThePNGFinishesWriting() throws {
        let root = testRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        try DurableFile.createPrivateDirectory(at: root)
        let file = root.appending(path: "preview-000.png")
        XCTAssertNil(StableDiffusionEngine.finishedPreview(at: file))
        let png = try ImageFiles.encode(fixture())
        try png.dropLast(8).write(to: file)
        XCTAssertNil(StableDiffusionEngine.finishedPreview(at: file))
        try png.write(to: file)
        XCTAssertEqual(StableDiffusionEngine.finishedPreview(at: file)?.width, 16)
    }

    func testReadsSamplingProgressOnly() {
        XCTAssertEqual(StableDiffusionEngine.samplingFraction("  |=====|  4/16 - 2.32s/it", expectedSteps: 16), 0.25)
        XCTAssertNil(StableDiffusionEngine.samplingFraction("  |=====|  4/16 - 180MB/s", expectedSteps: 16))
        XCTAssertNil(StableDiffusionEngine.samplingFraction("  |=====|  4/10 - 2.32s/it", expectedSteps: 16))
    }

    func testFinishingDoesNotRestartPromptPreparation() {
        let lines = ["[I] generate_image 512x512", "[I] generating image: 1/1 - seed 232",
                     "  |====|  16/16 - 2.04s/it", "[I] sampling completed, taking 25.47s",
                     "[I] generate_image completed in 38.40s", "[I] 1/1 images saved"]
        let states = lines.compactMap { StableDiffusionEngine.status(for: $0, expectedSteps: 16) }
        XCTAssertEqual(states.map(\.label), ["Preparando la descripción", "Creando la imagen",
                                            "Creando la imagen", "Revelando la imagen"])
        XCTAssertEqual(states.map(\.fraction), [nil, nil, 1, nil])
        XCTAssertEqual(StableDiffusionEngine.status(for: lines[2], expectedSteps: 16, isEditing: true)?.label,
                       "Editando la imagen")
    }

    func testInstallingAndRemovingVariantsSharesVerifiedResources() async throws {
        let root = testRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        try DurableFile.createPrivateDirectory(at: root)
        let data = Data("model weights fixture".utf8)
        let hash = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        func resource(_ filename: String) -> ModelResource {
            ModelResource(filename: filename, source: URL(filePath: "/unused"), bytes: Int64(data.count), sha256: hash)
        }
        let shared = resource("encoder.gguf")
        let packages = StableDiffusionEngine.catalog.map { package in
            ManagedModelPackage(model: package.model, label: package.label, detail: package.detail,
                                resources: [resource(package.id + ".gguf"), shared])
        }
        let preferred = try XCTUnwrap(packages.first)
        let lighter = try XCTUnwrap(packages.last)
        let store = ManagedModelStore(root: root, resources: preferred.resources)
        for file in preferred.resources { try data.write(to: store.file(file.filename)) }
        var checked = false
        for try await event in try await store.prepare() {
            if case .preparing(let progress) = event, progress == 1 { checked = true }
        }
        XCTAssertTrue(checked)
        let initial = await store.inventory(for: packages)
        XCTAssertEqual(initial.map(\.installed), [true, false])
        let lighterWeights = try XCTUnwrap(lighter.resources.first)
        XCTAssertEqual(initial.last?.missing.map(\.filename), [lighterWeights.filename])

        try data.write(to: store.file(lighterWeights.filename))
        for try await _ in try await store.prepare(lighter.resources) {}
        let both = await store.inventory(for: packages)
        XCTAssertEqual(both.map(\.installed), [true, true])
        XCTAssertEqual(both.first?.reclaimableBytes, Int64(data.count))
        try await store.remove(preferred, from: packages)
        let remaining = await store.inventory(for: packages)
        XCTAssertEqual(remaining.map(\.installed), [false, true])
        try await store.remove(lighter, from: packages)
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.file(shared.filename).path))
    }

    func testFinalUnterminatedTimingLineArrivesBeforeProcessCompletes() async throws {
        let (lines, continuation) = AsyncStream<String>.makeStream()
        try await LocalProcess().run(executable: URL(filePath: "/usr/bin/printf"),
                                     arguments: ["[I] generate_image completed in 38.40s"]) { line in
            continuation.yield(line)
        }
        continuation.finish()
        var received: [String] = []
        for await line in lines { received.append(line) }
        XCTAssertEqual(received, ["[I] generate_image completed in 38.40s"])
    }

    func testChildProcessCancellation() async throws {
        let work = LocalProcess()
        let (started, continuation) = AsyncStream<String>.makeStream()
        let task = Task {
            defer { continuation.finish() }
            try await work.run(executable: URL(filePath: "/bin/sh"),
                               arguments: ["-c", "echo started && exec /bin/sleep 60"]) { line in
                continuation.yield(line)
            }
        }
        for await line in started {
            XCTAssertEqual(line, "started")
            break
        }
        task.cancel()
        do {
            try await task.value
            XCTFail("Expected cancellation")
        } catch is CancellationError {}
    }

    func testDownloadsAndVerifiesRealModelResource() async throws {
        guard ProcessInfo.processInfo.environment["IMAGESTUDIO_CHECK_DOWNLOAD"] == "1" else {
            throw XCTSkip("Set TEST_RUNNER_IMAGESTUDIO_CHECK_DOWNLOAD=1 to validate one real model resource.")
        }
        let resource = try XCTUnwrap(StableDiffusionEngine.resources.last)
        let root = testRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = ManagedModelStore(root: root, resources: [resource])
        var receivedDownloadProgress = false
        for try await event in try await store.prepare() {
            if case .downloading(let fraction) = event, fraction > 0 { receivedDownloadProgress = true }
        }
        XCTAssertTrue(receivedDownloadProgress)
        let missing = await store.missing()
        XCTAssertTrue(missing.isEmpty)
    }

    func testReadsLazyTensorLoadsAndGenerationTime() {
        var timing = MetalGenerationTiming()
        timing.record("[I] generate_image 512x512", elapsed: .milliseconds(1250))
        timing.record("[I] loading tensors completed, taking 6.20s (read: 6.17s)", elapsed: .seconds(10))
        timing.record("[I] loading tensors completed, taking 13.44s (read: 13.40s)", elapsed: .seconds(30))
        timing.record("[I] sampling completed, taking 25.47s --- image.cpp", elapsed: .seconds(39))
        timing.record("[I] generate_image completed in 38.40s --- image.cpp", elapsed: .seconds(40))
        XCTAssertEqual(timing.startupSeconds, 1.25)
        XCTAssertEqual(timing.tensorLoadSeconds ?? 0, 19.64, accuracy: 0.001)
        XCTAssertEqual(timing.samplingSeconds, 25.47)
        XCTAssertEqual(timing.generationSeconds, 38.40)
    }

    @MainActor
    func testMetalGenerationAndThreeEdits() async throws {
        guard ProcessInfo.processInfo.environment["IMAGESTUDIO_MEASURE_SEQUENCE"] == "1" else {
            throw XCTSkip("Set TEST_RUNNER_IMAGESTUDIO_MEASURE_SEQUENCE=1 with the verified Q4_K model installed.")
        }
        let root = testRoot()
        let suite = "Reverreal.Benchmark." + UUID().uuidString
        let preferences = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer {
            preferences.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: root)
        }
        let models = StudioStore.applicationSupport.appending(path: "Models")
        let engine = StableDiffusionEngine(executable: StableDiffusionEngine.bundledExecutable, modelRoot: models)
        let store = StudioStore(root: root)
        let studio = StudioModel(store: store, preferences: preferences, nextSeed: { 5418 }) { _, _ in engine }
        await studio.start()
        studio.modelID = StableDiffusionEngine.modelID
        studio.edgeOverride = 512
        _ = try XCTUnwrap(studio.currentModel, "Install and verify Equilibrado in Reverreal first")
        let prompts = ["Una taza roja de cerámica sobre una mesa de roble, fotografía con luz natural.",
                       "Cambia el color de la taza a azul cobalto y conserva el encuadre.",
                       "Añade una cuchara de metal junto a la taza.",
                       "Cambia el fondo por una pared verde y conserva la taza y la cuchara."]
        var previous: UUID?
        for (index, prompt) in prompts.enumerated() {
            let conversation = try XCTUnwrap(studio.selected)
            studio.setDraft(prompt, for: conversation.id)
            if previous != nil { studio.intent = .edit }
            let start = ContinuousClock.now
            studio.send(in: conversation)
            let id = try XCTUnwrap(studio.active?.id, studio.message ?? "Request did not start")
            while studio.active != nil { try await Task.sleep(for: .milliseconds(50)) }
            let elapsed = start.duration(to: .now).secondsValue
            let turn = try XCTUnwrap(studio.selected?.turns.last)
            XCTAssertEqual(turn.id, id)
            XCTAssertEqual(turn.request.reference?.asset.id, previous)
            let image = try XCTUnwrap(turn.result, turn.detail ?? "Missing persisted image")
            XCTAssertEqual(image.width, 512)
            XCTAssertEqual(image.height, 512)
            let timing = try XCTUnwrap(turn.metalTiming)
            let startup = try XCTUnwrap(timing.startupSeconds)
            let load = try XCTUnwrap(timing.tensorLoadSeconds)
            let sampling = try XCTUnwrap(timing.samplingSeconds)
            let inference = try XCTUnwrap(timing.generationSeconds)
            let preview = try XCTUnwrap(turn.firstPreviewSeconds)
            print("METAL_SEQUENCE turn=\(index + 1) seed=\(turn.request.options.seed) startup=\(startup) tensors=\(load) sampling=\(sampling) inference=\(inference) preview=\(preview) saved=\(elapsed)")
            let attachment = XCTAttachment(contentsOfFile: store.url(for: image.id))
            attachment.name = "Turno-\(index + 1).png"
            attachment.lifetime = .keepAlways
            add(attachment)
            previous = id
        }
        let reopened = try await StudioStore(root: root).open()
        XCTAssertEqual(reopened.first?.turns.map(\.status), Array(repeating: .completed, count: 4))
        XCTAssertEqual(reopened.first?.turns.compactMap(\.metalTiming).count, 4)
    }

    func testIntegratedMetalWithExactLocalResources() async throws {
        let env = ProcessInfo.processInfo.environment
        let freshInstall = env["IMAGESTUDIO_CHECK_FULL_INSTALL"] == "1"
        guard freshInstall || env["IMAGESTUDIO_LOCAL_MODELS"] != nil else {
            throw XCTSkip("Select a full download or set TEST_RUNNER_IMAGESTUDIO_LOCAL_MODELS.")
        }
        let modelID = env["IMAGESTUDIO_LOCAL_MODEL_ID"] ?? StableDiffusionEngine.modelID
        let package = try XCTUnwrap(StableDiffusionEngine.catalog.first { $0.id == modelID })
        let root = testRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let modelRoot = root.appending(path: "Models")
        try DurableFile.createPrivateDirectory(at: modelRoot)
        if !freshInstall, let path = env["IMAGESTUDIO_LOCAL_MODELS"] {
            let source = URL(filePath: path, directoryHint: .isDirectory)
            for file in package.resources {
                try FileManager.default.copyItem(at: source.appending(path: file.filename),
                                                 to: modelRoot.appending(path: file.filename))
            }
        }
        let engine = StableDiffusionEngine(executable: StableDiffusionEngine.bundledExecutable,
                                           modelRoot: modelRoot)
        for try await _ in try await engine.prepareModel(id: modelID) {}
        let inventory = try await engine.inventory()
        let model = try XCTUnwrap(inventory.installed.first)
        XCTAssertEqual(model.id, modelID)
        let options = GenerationOptions(modelID: model.id, width: 512, height: 512,
                                        steps: model.steps, guidance: model.guidance, shift: model.shift,
                                        sampler: model.sampler, seed: 5418, strength: 1, style: .general)
        let prompt = "An editorial photograph of a red ceramic cup on a warm oak table."
        let request = CreationRequest(originalPrompt: prompt, preparedPrompt: prompt, reference: nil,
                                      referenceMode: .none, options: options)
        let store = StudioStore(root: root.appending(path: "Library"))
        let conversation = try await store.create()
        let id = UUID()
        _ = try await store.begin(request, id: id, in: conversation.id)
        var image: CGImage?
        var progress = 0
        var previews = 0
        let start = ContinuousClock.now
        for try await event in try await engine.generate(id: id, request: request, reference: nil) {
            switch event {
            case .progress(_, let fraction):
                if fraction != nil { progress += 1 }
            case .metalTiming: break
            case .preview(let frame):
                XCTAssertLessThan(frame.width, Int(options.width))
                previews += 1
            case .image(let result):
                image = result
            }
        }
        let result = try XCTUnwrap(image)
        XCTAssertEqual(result.width, 512)
        XCTAssertEqual(result.height, 512)
        XCTAssertGreaterThan(progress, 0)
        XCTAssertGreaterThan(previews, 0)
        _ = try await store.complete(id, in: conversation.id, image: result)
        let reopened = try await StudioStore(root: root.appending(path: "Library")).open()
        XCTAssertEqual(reopened.first?.turns.first?.result?.id, id)
        let png = try Data(contentsOf: store.url(for: id))
        let attachment = XCTAttachment(data: png, uniformTypeIdentifier: "public.png")
        attachment.name = "ImageStudio autónomo"
        attachment.lifetime = .keepAlways
        add(attachment)
        print("Integrated Metal \(ContinuousClock.now - start), \(progress) sampling events")
    }
}

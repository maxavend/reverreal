import CoreGraphics
import Foundation
import XCTest
@testable import ImageStudio

final class RealDrawThingsTests: XCTestCase {
    func testGenerateEditAndReopenWithRealKlein() async throws {
        let engine = try configuredEngine()
        let inventory = try await engine.inventory()
        XCTAssertTrue(inventory.installed.contains { $0.id == ModelRegistry.preferredID },
                      "Missing files: \(inventory.missingPreferredFiles)")

        let root = testRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = StudioStore(root: root)
        let conversation = try await store.create()

        let original = request(text: "An editorial photograph of a vivid red ceramic cup on a warm oak table. A soft shadow falls to the right. Side view, natural light, clean ivory wall.")
        let first = try await create(original, using: engine, store: store, conversation: conversation.id)
        let firstReference = ImageReference(asset: first, sourceTurnID: first.id)
        let revision = request(reference: firstReference,
                               text: "Make the ceramic cup cobalt blue. Keep the oak table, shadow, and composition unchanged.",
                               seed: 5419)
        let edited = try await create(revision, using: engine, store: store, conversation: conversation.id)

        let reopened = try await StudioStore(root: root).open()
        let turns = try XCTUnwrap(reopened.first?.turns)
        XCTAssertEqual(turns.map(\.status), [.completed, .completed])
        XCTAssertEqual(turns.last?.request.reference, firstReference)
        XCTAssertNotEqual(first.id, edited.id)
        let firstPNG = try Data(contentsOf: store.url(for: first.id))
        let revisedPNG = try Data(contentsOf: store.url(for: edited.id))
        XCTAssertNotEqual(firstPNG, revisedPNG)
        for (name, png) in [("01-original", firstPNG), ("02-edited", revisedPNG)] {
            let attachment = XCTAttachment(data: png, uniformTypeIdentifier: "public.png")
            attachment.name = name
            attachment.lifetime = .keepAlways
            add(attachment)
        }
        if let path = ProcessInfo.processInfo.environment["IMAGESTUDIO_REAL_OUTPUT"] {
            let folder = URL(fileURLWithPath: path, isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try firstPNG.write(to: folder.appending(path: "01-original.png"), options: .atomic)
            try revisedPNG.write(to: folder.appending(path: "02-edited.png"), options: .atomic)
        }
    }

    func testRealStreamCancellationAndReconnect() async throws {
        let engine = try configuredEngine()
        let id = UUID()
        let events = try await engine.generate(id: id, request: request(), reference: nil)
        var requestedCancellation = false
        do {
            for try await event in events {
                switch event {
                case .progress(_, let fraction):
                    if fraction != nil, !requestedCancellation {
                        requestedCancellation = true
                        await engine.cancel(id)
                    }
                case .metalTiming, .preview: break
                case .image:
                    XCTFail("Received a result after requesting cancellation")
                }
            }
            XCTFail("The cancelled RPC ended without a cancellation error")
        } catch is CancellationError {
            XCTAssertTrue(requestedCancellation)
        }
        let inventory = try await engine.inventory()
        XCTAssertTrue(inventory.installed.contains { $0.id == ModelRegistry.preferredID })
    }

    private func configuredEngine() throws -> DrawThingsEngine {
        let environment = ProcessInfo.processInfo.environment
        guard let port = environment["IMAGESTUDIO_REAL_PORT"].flatMap(Int.init) else {
            throw XCTSkip("Set TEST_RUNNER_IMAGESTUDIO_REAL_PORT to a Draw Things gRPC listener with FLUX.3 Klein (4-bit S).")
        }
        return DrawThingsEngine(port: port, sharedSecret: environment["IMAGESTUDIO_REAL_SECRET"],
                                timeout: .seconds(600), bundledSpecs: DrawThingsEngine.bundledCatalog())
    }

    private func create(_ request: CreationRequest, using engine: DrawThingsEngine,
                        store: StudioStore, conversation: UUID) async throws -> ImageAsset {
        let id = UUID()
        let start = ContinuousClock.now
        _ = try await store.begin(request, id: id, in: conversation)
        let source: CGImage?
        if let reference = request.reference {
            source = try await store.referenceImage(reference, options: request.options, mode: request.referenceMode)
        } else { source = nil }
        let events = try await engine.generate(id: id, request: request, reference: source)
        var progressEvents = 0
        var image: CGImage?
        for try await event in events {
            switch event {
            case .progress(_, let fraction):
                if fraction != nil { progressEvents += 1 }
            case .metalTiming, .preview: break
            case .image(let result): image = result
            }
        }
        let result = try XCTUnwrap(image)
        XCTAssertEqual(result.width, Int(request.options.width))
        XCTAssertEqual(result.height, Int(request.options.height))
        XCTAssertGreaterThan(progressEvents, 0)
        let updated = try await store.complete(id, in: conversation, image: result)
        print("Real Klein \(request.referenceMode.rawValue): \(ContinuousClock.now - start), \(progressEvents) progress events")
        return try XCTUnwrap(updated.turns.last?.result)
    }
}

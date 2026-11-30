import XCTest
@testable import ImageStudio

final class HubCatalogTests: XCTestCase {
    let revision = String(repeating: "a", count: 40)
    let digest = String(repeating: "b", count: 64)

    func testRecommendationsReflectMemoryDiskAndEditingSupport() throws {
        let packages = StableDiffusionEngine.catalog
        let inventory = packages.map { ManagedModelStatus(package: $0, missing: $0.resources, reclaimableBytes: 0) }
        func list(_ gib: Int, disk: Int64 = 20_000_000_000, pressure: Bool = false) -> [HubRecommendation] {
            HubRecommendation.ranked(for: HardwareProfile(memory: UInt64(gib) << 30, appleSilicon: true),
                                     freeDisk: disk, inventory: inventory, memoryConstrained: pressure)
        }
        let small = list(8)
        XCTAssertEqual(small.map(\.title), ["DreamShaper 6.31"])
        XCTAssertEqual(small.first?.capability, ReferenceMode.none.creationCapability)
        let mac16 = list(16)
        XCTAssertEqual(mac16.first?.title, "DreamShaper 6.31")
        let edits = mac16.filter { $0.capability == ReferenceMode.instruction.creationCapability }
        XCTAssertEqual(edits.map(\.target), [.managed(StableDiffusionEngine.lighterModelID), .managed(StableDiffusionEngine.modelID)])
        let roomy = list(32).filter { $0.capability == ReferenceMode.instruction.creationCapability }
        XCTAssertEqual(roomy.first?.target, .managed(StableDiffusionEngine.modelID))
        XCTAssertEqual(list(32, pressure: true).filter { $0.capability == ReferenceMode.instruction.creationCapability }.first?.target,
                       .managed(StableDiffusionEngine.lighterModelID))
        XCTAssertTrue(list(16, disk: 1_000_000_000).isEmpty)
        XCTAssertTrue(HubRecommendation.ranked(for: HardwareProfile(memory: 16 << 30, appleSilicon: false),
                                               freeDisk: nil, inventory: inventory, memoryConstrained: false).isEmpty)
        guard case .repository(let repo) = small.first?.target else { return XCTFail("Expected a pinned file") }
        XCTAssertEqual(repo.filename, "DreamShaper_6.31_BakedVae_pruned.safetensors")
        XCTAssertEqual(repo.revision?.count, 40)

        let installed = ManagedModelStatus(package: try XCTUnwrap(packages.first), missing: [], reclaimableBytes: 1)
        let ready = HubRecommendation.ranked(for: HardwareProfile(memory: 16 << 30, appleSilicon: true),
                                             freeDisk: 0, inventory: [installed], memoryConstrained: false)
        XCTAssertEqual(ready.map(\.target), [.managed(installed.id)])
    }

    private func fixture(_ siblings: String, gated: String = "false") -> Data {
        Data("""
        {"id":"creator/model","sha":"\(revision)","gated":\(gated),"private":false,"siblings":[\(siblings)]}
        """.utf8)
    }

    private func sibling(_ name: String, bytes: Int64 = 2_000_000_000) -> String {
        """
        {"rfilename":"\(name)","size":\(bytes),"lfs":{"sha256":"\(digest)"}}
        """
    }

    func testPinnedCandidatesOmitDiffusersComponentsAndKeepMixedRepositoryVariants() throws {
        let data = fixture([sibling("text_encoder/model.safetensors"), sibling("variants/SDXL (fp16).safetensors"),
                            sibling("checkpoint.safetensors"), sibling("variant.lora.safetensors"), sibling("../bad.safetensors"),
                            sibling("unet/weights.safetensors")].joined(separator: ","))
        let files = try HuggingFaceCatalog.decodeFiles(data)
        XCTAssertEqual(files.count, 3)
        XCTAssertEqual(files.map(\.name).last, "variant.lora.safetensors")
        let plain = try XCTUnwrap(files.first { $0.name.hasPrefix("variants") })
        XCTAssertEqual(plain.sha256, digest)
        let url = try HuggingFaceCatalog.resolveURL(plain)
        XCTAssertEqual(url.host(), "huggingface.co")
        XCTAssertEqual(url.path(percentEncoded: false), "/creator/model/resolve/\(revision)/variants/SDXL (fp16).safetensors")
        XCTAssertNotNil(files.last?.issue)
        XCTAssertNil(plain.architecture)
    }

    func testPastedFileURLKeepsRevisionAndSubfolder() throws {
        let repo = try HuggingFaceCatalog.linkedRepository("https://huggingface.co/creator/model/resolve/\(revision)/versions/floral.safetensors?download=true")
        XCTAssertEqual(repo.id, "creator/model")
        XCTAssertEqual(repo.revision, revision)
        XCTAssertEqual(repo.filename, "versions/floral.safetensors")
        let floral = try XCTUnwrap(HuggingFaceCatalog.decodeFiles(fixture(sibling("floral.safetensors"))).first)
        XCTAssertNil(floral.issue)
        XCTAssertThrowsError(try HuggingFaceCatalog.linkedRepository("https://example.org/creator/model"))
    }

    func testRestrictedModelsAndComponentsOnlyAreActionableErrors() {
        XCTAssertThrowsError(try HuggingFaceCatalog.decodeFiles(fixture(sibling("checkpoint.safetensors"), gated: "\"manual\"")))
        XCTAssertThrowsError(try HuggingFaceCatalog.decodeFiles(fixture(sibling("vae/diffusion_pytorch_model.safetensors"))))
    }

    func testDiskRequiresTransferAndInstallationCopyAndRAMRemainsAnEstimate() throws {
        let file = try XCTUnwrap(HuggingFaceCatalog.decodeFiles(fixture(sibling("model.safetensors"))).first)
        let small = HardwareProfile(memory: 4 * 1_073_741_824, appleSilicon: true, metalWorkingSet: 1024)
        let tight = HuggingFaceCatalog.assessment(for: file, hardware: small, availableDisk: 6_000_000_000)
        XCTAssertTrue(tight.canDownload)
        XCTAssertTrue(tight.summary.contains("RAM ajustada"))
        XCTAssertTrue(tight.summary.contains("Metal"))
        XCTAssertTrue(tight.summary.contains("pendiente"))
        XCTAssertFalse(HuggingFaceCatalog.assessment(for: file, hardware: small, availableDisk: 3_000_000_000).canDownload)
        let noMetal = HardwareProfile(memory: 16 << 30, appleSilicon: true, metalAvailable: false)
        XCTAssertFalse(HuggingFaceCatalog.assessment(for: file, hardware: noMetal, availableDisk: nil).canDownload)
        let intel = HardwareProfile(memory: 32 * 1_073_741_824, appleSilicon: false)
        XCTAssertFalse(HuggingFaceCatalog.assessment(for: file, hardware: intel, availableDisk: nil).canDownload)
    }

    func testUnverifiableFileCannotBeInstalled() throws {
        let data = fixture(#"{"rfilename":"model.safetensors","size":42}"#)
        let file = try XCTUnwrap(HuggingFaceCatalog.decodeFiles(data).first)
        XCTAssertFalse(HuggingFaceCatalog.assessment(for: file, hardware: .current, availableDisk: nil).canDownload)
    }
}

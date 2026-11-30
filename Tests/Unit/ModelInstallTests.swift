import Foundation
import XCTest
@testable import ImageStudio

final class ModelInstallTests: XCTestCase {
    func testDiskEstimateSkipsWeightsAwaitingVerificationAndCountsRestartedDownloads() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        try DurableFile.createPrivateDirectory(at: root)
        let resource = ModelResource(filename: "weights.gguf", source: root, bytes: 10, sha256: "unused")
        let store = ManagedModelStore(root: root, resources: [resource])
        let package = ManagedModelPackage(model: StableDiffusionEngine.model, label: "Model", detail: "", resources: [resource])
        try Data(repeating: 1, count: 8).write(to: root.appending(path: ".weights.gguf.partial"))
        let partial = await store.inventory(for: [package])
        XCTAssertEqual(partial.first?.downloadBytes, 10)
        try Data(repeating: 1, count: 10).write(to: root.appending(path: "weights.gguf"))
        let existing = await store.inventory(for: [package])
        XCTAssertEqual(existing.first?.downloadBytes, 0)
        XCTAssertEqual(existing.first?.missingBytes, 10)
    }

    func testImportReopensDeduplicatesAndRemovesOnlyPrivateCopy() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        try DurableFile.createPrivateDirectory(at: root)
        let source = root.appending(path: "My checkpoint.safetensors")
        try fixture(.sd1).write(to: source)
        let library = root.appending(path: "library")
        let store = ImportedCheckpointStore(root: library)
        let id = try store.install(from: source) { _ in }
        let reopened = ImportedCheckpointStore(root: library)
        let status = try XCTUnwrap(reopened.inventory().first)
        XCTAssertTrue(status.installed)
        XCTAssertTrue(status.package.isImported)
        XCTAssertEqual(status.package.model.referenceMode, .none)
        XCTAssertEqual(status.package.model.name, "My checkpoint")
        XCTAssertEqual(try store.install(from: source) { _ in }, id)
        XCTAssertEqual(try reopened.inventory().count, 1)

        let copy = try reopened.readyFile(id: id)
        try Data([0]).write(to: copy)
        XCTAssertFalse(try XCTUnwrap(reopened.inventory().first).installed)
        XCTAssertThrowsError(try reopened.readyFile(id: id))
        XCTAssertEqual(try reopened.install(from: source) { _ in }, id)
        XCTAssertTrue(try XCTUnwrap(reopened.inventory().first).installed)
        try reopened.remove(id: id)
        XCTAssertTrue(try reopened.inventory().isEmpty)
        XCTAssertTrue(FileManager.default.fileExists(atPath: source.path))
    }

    func testReadsSDXLAndRejectsPartialTruncatedAndAdapterFiles() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        try DurableFile.createPrivateDirectory(at: root)
        let source = root.appending(path: "test.safetensors")
        func inspect(_ data: Data) throws -> CheckpointArchitecture {
            try data.write(to: source)
            let handle = try FileHandle(forReadingFrom: source)
            defer { try? handle.close() }
            return try CheckpointArchitecture.inspect(handle, bytes: Int64(data.count))
        }
        XCTAssertEqual(try inspect(fixture(.sdxl)), .sdxl)
        XCTAssertThrowsError(try inspect(fixture(.sdxl, excluding: "conditioner.embedders.1.model.token_embedding.weight")))
        XCTAssertThrowsError(try inspect(fixture(.sd1).dropLast()))
        let adapter = try JSONSerialization.data(withJSONObject: ["lora_unet_projection.lora_down.weight": [:]])
        XCTAssertThrowsError(try CheckpointArchitecture.inspect(header: adapter, payloadBytes: 1)) { error in
            XCTAssertTrue(error.localizedDescription.contains("LoRA"))
        }
        XCTAssertThrowsError(try ImportedCheckpointStore(root: root).remove(id: "checkpoint-../../directory"))
    }

    /// Only the architecture markers carry meaningful shapes; no real weights are required.
    private func fixture(_ family: CheckpointArchitecture, excluding: String? = nil) throws -> Data {
        let unet = "model.diffusion_model."
        var shapes = [unet + "input_blocks.0.0.weight": [320, 4, 3, 3],
                      unet + "out.2.weight": [4, 320, 3, 3],
                      unet + "input_blocks.4.1.transformer_blocks.0.attn2.to_k.weight": [640, family == .sd1 ? 768 : 2048]]
        var keys = ["time_embed.0.weight", "middle_block.0.in_layers.2.weight", "middle_block.2.out_layers.3.weight"]
        let down = family == .sd1 ? [1, 2, 4, 5, 7, 8, 10, 11] : [1, 2, 4, 5, 7, 8]
        keys += down.map { "input_blocks.\($0).0.in_layers.2.weight" }
        keys += (0..<(family == .sd1 ? 12 : 9)).map { "output_blocks.\($0).0.out_layers.3.weight" }
        for key in keys { shapes[unet + key] = [1] }
        for key in ["encoder.conv_in.weight", "encoder.conv_out.weight", "decoder.conv_in.weight",
                    "decoder.conv_out.weight", "quant_conv.weight", "post_quant_conv.weight"] {
            shapes["first_stage_model." + key] = [1]
        }
        let clip = (family == .sd1 ? "cond_stage_model.transformer." : "conditioner.embedders.0.transformer.") + "text_model."
        shapes[clip + "embeddings.token_embedding.weight"] = [1]
        shapes[clip + "final_layer_norm.weight"] = [1]
        for i in 0..<12 { shapes[clip + "encoder.layers.\(i).self_attn.k_proj.weight"] = [1] }
        if family == .sdxl {
            let second = "conditioner.embedders.1.model."
            for key in ["token_embedding.weight", "ln_final.weight"] { shapes[second + key] = [1] }
            shapes[unet + "label_emb.0.0.weight"] = [1]
            for i in 0..<32 { shapes[second + "transformer.resblocks.\(i).attn.in_proj_weight"] = [1] }
        }
        if let excluding { shapes.removeValue(forKey: excluding) }
        var tensors = [String: Any]()
        var offset = 0
        for key in shapes.keys.sorted() {
            let shape = try XCTUnwrap(shapes[key])
            let end = offset + shape.reduce(2, *)
            tensors[key] = ["dtype": "F16", "shape": shape, "data_offsets": [offset, end]] as [String: Any]
            offset = end
        }
        let header = try JSONSerialization.data(withJSONObject: tensors, options: .sortedKeys)
        var length = UInt64(header.count).littleEndian
        var data = withUnsafeBytes(of: &length) { Data($0) }
        data.append(header)
        data.append(Data(repeating: 0, count: offset))
        return data
    }
}

import CryptoKit
import Darwin
import Foundation

/// The single-file, original-checkpoint layouts supported by the local import flow.
enum CheckpointArchitecture: String, Codable {
    case sd1 = "Stable Diffusion 1.x"
    case sdxl = "SDXL Base"

    private struct Tensor: Decodable {
        let dtype: String
        let shape: [Int64]
        let data_offsets: [Int64]
    }

    private struct TensorHeader: Decodable {
        let tensors: [String: Tensor]

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            let keys = container.allKeys.filter { $0.stringValue != "__metadata__" }
            if keys.contains(where: { key in
                let name = key.stringValue
                return name.hasPrefix("lora_") || name.contains(".lora_down.") || name.contains(".lora_A.")
            }) {
                throw StudioError.generation("Este archivo es un adaptador LoRA. Elige el checkpoint completo del modelo base.")
            }
            var values = [String: Tensor](minimumCapacity: keys.count)
            for key in keys {
                values[key.stringValue] = try container.decode(Tensor.self, forKey: key)
            }
            tensors = values
        }

        private struct CodingKeys: CodingKey {
            var stringValue: String
            init?(stringValue: String) { self.stringValue = stringValue }
            var intValue: Int? { nil }
            init?(intValue: Int) { return nil }
        }
    }

    static func inspect(_ file: FileHandle, bytes: Int64) throws -> Self {
        let invalid = StudioError.generation("El archivo safetensors está dañado o incompleto. Vuelve a descargarlo.")
        try file.seek(toOffset: 0)
        guard let prefix = try file.read(upToCount: 8), prefix.count == 8 else { throw invalid }
        let length = prefix.withUnsafeBytes { UInt64(littleEndian: $0.loadUnaligned(as: UInt64.self)) }
        guard bytes > 8, length > 0, length <= 32 * 1024 * 1024, length < UInt64(bytes - 8),
              let header = try file.read(upToCount: Int(length)), header.count == Int(length) else { throw invalid }
        return try inspect(header: header, payloadBytes: bytes - 8 - Int64(length))
    }

    static func inspect(header: Data, payloadBytes: Int64) throws -> Self {
        let invalid = StudioError.generation("El archivo safetensors está dañado o incompleto. Vuelve a descargarlo.")
        guard !header.isEmpty, header.count <= 32 * 1024 * 1024, payloadBytes > 0 else { throw invalid }
        let tensors: [String: Tensor]
        do { tensors = try JSONDecoder().decode(TensorHeader.self, from: header).tensors }
        catch is DecodingError { throw invalid }
        guard !tensors.isEmpty else { throw invalid }
        let elementBytes: [String: Int64] = ["F32": 4, "F16": 2, "BF16": 2, "I64": 8, "I32": 4, "F64": 8,
                                             "U8": 1, "I8": 1, "BOOL": 1, "I16": 2, "U16": 2, "U32": 4, "U64": 8]
        var ranges = [(Int64, Int64)]()
        for tensor in tensors.values {
            guard var size = elementBytes[tensor.dtype] else {
                throw StudioError.generation("El checkpoint usa una precisión incompatible. Elige una versión FP16, BF16 o FP32.")
            }
            guard tensor.data_offsets.count == 2 else { throw invalid }
            for dimension in tensor.shape {
                let (next, overflow) = size.multipliedReportingOverflow(by: dimension)
                guard dimension >= 0, !overflow else { throw invalid }
                size = next
            }
            let lower = tensor.data_offsets[0], upper = tensor.data_offsets[1]
            guard lower >= 0, lower <= upper, upper <= payloadBytes, upper - lower == size else { throw invalid }
            if size > 0 { ranges.append((lower, upper)) }
        }
        var end: Int64 = 0
        for range in ranges.sorted(by: { $0.0 < $1.0 }) {
            guard range.0 == end else { throw invalid }
            end = range.1
        }
        guard end == payloadBytes else { throw invalid }

        let unet = "model.diffusion_model."
        let unsupported = StudioError.generation("Elige un checkpoint completo SD 1.x o SDXL Base de texto a imagen en un solo archivo .safetensors.")
        guard tensors[unet + "input_blocks.0.0.weight"]?.shape == [320, 4, 3, 3],
              tensors[unet + "out.2.weight"]?.shape == [4, 320, 3, 3] else { throw unsupported }
        let attentionKey = unet + "input_blocks.4.1.transformer_blocks.0.attn2.to_k.weight"
        let architecture: Self
        switch tensors[attentionKey]?.shape {
        case [640, 768]: architecture = .sd1
        case [640, 2048]: architecture = .sdxl
        default: throw unsupported
        }
        var required = [unet + "time_embed.0.weight", unet + "middle_block.0.in_layers.2.weight",
                        unet + "middle_block.2.out_layers.3.weight"]
        let downBlocks = architecture == .sd1 ? [1, 2, 4, 5, 7, 8, 10, 11] : [1, 2, 4, 5, 7, 8]
        required += downBlocks.map { unet + "input_blocks.\($0).0.in_layers.2.weight" }
        required += (0..<(architecture == .sd1 ? 12 : 9)).map { unet + "output_blocks.\($0).0.out_layers.3.weight" }
        required += ["encoder.conv_in.weight", "encoder.conv_out.weight", "decoder.conv_in.weight",
                     "decoder.conv_out.weight", "quant_conv.weight", "post_quant_conv.weight"].map { "first_stage_model." + $0 }
        let clip = (architecture == .sd1 ? "cond_stage_model.transformer." : "conditioner.embedders.0.transformer.") + "text_model."
        required += [clip + "embeddings.token_embedding.weight", clip + "final_layer_norm.weight"]
        required += (0..<12).map { clip + "encoder.layers.\($0).self_attn.k_proj.weight" }
        if architecture == .sdxl {
            let second = "conditioner.embedders.1.model."
            required += [second + "token_embedding.weight", second + "ln_final.weight", unet + "label_emb.0.0.weight"]
            required += (0..<32).map { second + "transformer.resblocks.\($0).attn.in_proj_weight" }
        }
        required += [attentionKey, unet + "input_blocks.0.0.weight", unet + "out.2.weight"]
        guard required.allSatisfy({ tensors[$0] != nil }) else {
            throw StudioError.generation("El checkpoint está incompleto. Busca una versión que incluya el UNet, el VAE y los codificadores de texto en el mismo archivo.")
        }
        let supportedTypes: Set<String> = ["F16", "BF16", "F32"]
        guard required.allSatisfy({ key in tensors[key].map { supportedTypes.contains($0.dtype) } == true }) else {
            throw StudioError.generation("Elige un checkpoint cuyos pesos sean FP16, BF16 o FP32.")
        }
        return architecture
    }
}

/// Each fully published directory is one model. A local copy keeps it usable if the source moves.
struct ImportedCheckpointStore: Sendable {
    private struct Receipt: Codable {
        let digest: String
        let name: String
        let architecture: CheckpointArchitecture
        let bytes: Int64
        let modified: Date
    }

    static let prefix = "checkpoint-"
    private static let weightName = "model.safetensors"
    let root: URL

    private func status(in directory: URL) -> ManagedModelStatus? {
        let digest = directory.lastPathComponent
        guard Self.isDigest(digest),
              let data = try? Data(contentsOf: directory.appending(path: "model.json")),
              let receipt = try? JSONDecoder().decode(Receipt.self, from: data),
              receipt.digest == digest, receipt.bytes > 0 else { return nil }
        let file = directory.appending(path: Self.weightName)
        let values = try? file.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey])
        let bytes = Int64(values?.fileSize ?? 0)
        let ready = values?.isRegularFile == true && bytes == receipt.bytes && values?.contentModificationDate == receipt.modified
        let model = ImageModel(id: Self.prefix + digest, name: receipt.name, referenceMode: .none,
                               steps: receipt.architecture == .sd1 ? 25 : 30, guidance: receipt.architecture == .sd1 ? 7 : 5,
                               shift: 1, sampler: .euler, communityRecommended: false, requiredFiles: [Self.weightName])
        let resource = ModelResource(filename: Self.weightName, source: file, bytes: receipt.bytes, sha256: digest)
        let package = ManagedModelPackage(model: model, label: receipt.name,
                                          detail: "\(receipt.architecture.rawValue) · Texto a imagen",
                                          resources: [resource], isImported: true)
        return ManagedModelStatus(package: package, missing: ready ? [] : [resource], reclaimableBytes: bytes)
    }

    func inventory() throws -> [ManagedModelStatus] {
        guard FileManager.default.fileExists(atPath: root.path) else { return [] }
        let directories = try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])
        return directories.compactMap(status(in:)).sorted { ($0.package.label, $0.id) < ($1.package.label, $1.id) }
    }

    private static func isDigest(_ value: String) -> Bool {
        value.utf8.count == 64 && value.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
    }

    private func directory(for id: String) throws -> URL {
        guard id.hasPrefix(Self.prefix) else { throw StudioError.missingModel }
        let digest = String(id.dropFirst(Self.prefix.count))
        guard Self.isDigest(digest) else { throw StudioError.missingModel }
        return root.appending(path: digest)
    }

    func readyFile(id: String) throws -> URL {
        let directory = try directory(for: id)
        guard status(in: directory)?.installed == true else { throw StudioError.missingModel }
        return directory.appending(path: Self.weightName)
    }

    func remove(id: String) throws {
        let directory = try directory(for: id)
        guard FileManager.default.fileExists(atPath: directory.path) else { throw StudioError.missingModel }
        try FileManager.default.removeItem(at: directory)
    }

    func install(from source: URL, progress: @Sendable (Double) -> Void) throws -> String {
        guard source.isFileURL, source.pathExtension.lowercased() == "safetensors" else {
            throw StudioError.generation("Elige un checkpoint completo con extensión .safetensors.")
        }
        let scoped = source.startAccessingSecurityScopedResource()
        defer { if scoped { source.stopAccessingSecurityScopedResource() } }
        let attributes = try source.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
        guard attributes.isRegularFile == true, let size = attributes.fileSize else { throw StudioError.invalidModelFile }
        let input = try FileHandle(forReadingFrom: source)
        defer { try? input.close() }
        try Task.checkCancellation()
        let architecture = try CheckpointArchitecture.inspect(input, bytes: Int64(size))
        try input.seek(toOffset: 0)
        try DurableFile.createPrivateDirectory(at: root)
        let work = root.appending(path: ".install-\(UUID().uuidString)")
        try DurableFile.createPrivateDirectory(at: work)
        defer { try? FileManager.default.removeItem(at: work) }
        let file = work.appending(path: Self.weightName)
        // On APFS a private copy can share storage with the downloaded file. Across
        // volumes, hash while copying so the fallback also reads the weights once.
        let cloned = clonefile(source.path, file.path, 0) == 0
        let reader: FileHandle
        let writer: FileHandle?
        if cloned {
            DurableFile.restrictToOwner(file)
            reader = try FileHandle(forReadingFrom: file)
            writer = nil
        } else {
            guard FileManager.default.createFile(atPath: file.path, contents: nil, attributes: [.posixPermissions: 0o600]) else {
                throw StudioError.generation("No se pudo crear la copia del modelo. Comprueba el espacio libre.")
            }
            reader = input
            writer = try FileHandle(forWritingTo: file)
        }
        defer {
            if cloned { try? reader.close() }
            try? writer?.close()
        }
        var hash = SHA256()
        var copied: Int64 = 0
        var lastPercent = -1
        while let chunk = try reader.read(upToCount: 4 * 1024 * 1024), !chunk.isEmpty {
            try Task.checkCancellation()
            do { try writer?.write(contentsOf: chunk) }
            catch let error as CocoaError where error.code == .fileWriteOutOfSpace { throw StudioError.diskFull }
            hash.update(data: chunk)
            copied += Int64(chunk.count)
            let fraction = min(1, Double(copied) / Double(size))
            let percent = Int(fraction * 100)
            if percent != lastPercent { progress(fraction); lastPercent = percent }
        }
        guard copied == size else { throw StudioError.invalidModelFile }
        try writer?.synchronize()
        // Check the copy itself in case the source changed while being read.
        let verifiedInput = try FileHandle(forReadingFrom: file)
        defer { try? verifiedInput.close() }
        guard try CheckpointArchitecture.inspect(verifiedInput, bytes: copied) == architecture else { throw StudioError.invalidModelFile }
        let digest = hash.finalize().map { String(format: "%02x", $0) }.joined()
        let id = Self.prefix + digest
        let destination = root.appending(path: digest)
        try Task.checkCancellation()
        if status(in: destination)?.installed == true { return id }
        guard let modified = try file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate else {
            throw StudioError.invalidModelFile
        }
        let receipt = Receipt(digest: digest, name: source.deletingPathExtension().lastPathComponent,
                              architecture: architecture, bytes: copied, modified: modified)
        try DurableFile.write(JSONEncoder().encode(receipt), to: work.appending(path: "model.json"), temporaryPrefix: ".receipt")
        try Task.checkCancellation()
        if FileManager.default.fileExists(atPath: destination.path) {
            // Exchange both directories in one operation, including the verification receipt.
            guard renamex_np(work.path, destination.path, UInt32(RENAME_SWAP)) == 0 else {
                throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
            }
        } else {
            try FileManager.default.moveItem(at: work, to: destination)
        }
        return id
    }
}

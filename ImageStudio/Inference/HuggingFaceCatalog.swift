import CryptoKit
import Foundation

struct HubRepository: Identifiable, Hashable, Sendable {
    let id: String
    var revision: String? = nil
    var filename: String? = nil
}

struct HubModelFile: Identifiable, Equatable, Sendable {
    let repository: String
    let revision: String
    let name: String
    let bytes: Int64?
    let sha256: String?
    var architecture: CheckpointArchitecture?
    var issue: String?
    var id: String { "\(repository)@\(revision)/\(name)" }
}

struct HubAssessment: Sendable {
    let summary: String
    let canDownload: Bool
}

enum HuggingFaceCatalog {
    private struct Listing: Decodable {
        let id: String
        let `private`: Bool?
    }

    private struct RepositoryDetail: Decodable {
        struct Sibling: Decodable {
            struct LFS: Decodable { let sha256: String? }
            let rfilename: String
            let size: Int64?
            let lfs: LFS?
        }

        let id: String
        let sha: String
        let siblings: [Sibling]
        let `private`: Bool?
        let gated: Gate?

        struct Gate: Decodable {
            let restricted: Bool
            init(from decoder: Decoder) throws {
                let value = try decoder.singleValueContainer()
                if let flag = try? value.decode(Bool.self) { restricted = flag }
                else { restricted = try value.decode(String.self).lowercased() != "false" }
            }
        }
    }

    private static let host = URL(string: "https://huggingface.co")!
    private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 45
        config.timeoutIntervalForResource = 24 * 60 * 60
        return URLSession(configuration: config)
    }()

    static func search(_ query: String) async throws -> [HubRepository] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let exact: HubRepository?
        if term.contains("://") { exact = try linkedRepository(term) }
        else if term.contains("/"), validRepoID(term) { exact = HubRepository(id: term) }
        else { exact = nil }
        if var exact {
            // Exact IDs also work for public checkpoints whose owners omitted the task tag.
            let listing = try JSONDecoder().decode(Listing.self, from: try await metadata(infoURL(exact)))
            guard validRepoID(listing.id), listing.private != true else { return [] }
            exact = HubRepository(id: listing.id, revision: exact.revision, filename: exact.filename)
            return [exact]
        }
        var components = URLComponents(url: host.appending(path: "api/models"), resolvingAgainstBaseURL: false)!
        var params = [URLQueryItem(name: "pipeline_tag", value: "text-to-image"),
                      URLQueryItem(name: "sort", value: term.isEmpty ? "trendingScore" : "downloads"),
                      URLQueryItem(name: "direction", value: "-1"), URLQueryItem(name: "limit", value: "30")]
        if !term.isEmpty { params.append(URLQueryItem(name: "search", value: term)) }
        components.queryItems = params
        guard let url = components.url else { throw StudioError.generation("El nombre de búsqueda no es válido.") }
        let entries = try JSONDecoder().decode([Listing].self, from: try await metadata(url))
        var seen = Set<String>()
        return entries.filter { $0.private != true }.map(\.id)
            .filter { validRepoID($0) && seen.insert($0).inserted }.map { HubRepository(id: $0) }
    }

    static func files(in repository: HubRepository) async throws -> [HubModelFile] {
        guard validRepoID(repository.id) else { throw StudioError.invalidModelFile }
        let info = infoURL(repository).appending(queryItems: [URLQueryItem(name: "blobs", value: "true")])
        let data = try await metadata(info)
        try Task.checkCancellation()
        let files = try decodeFiles(data)
        guard let target = repository.filename else { return files }
        guard let file = files.first(where: { $0.name == target }) else {
            throw StudioError.generation("El archivo del enlace no está disponible como checkpoint .safetensors completo en esa revisión.")
        }
        return [file]
    }

    private static func infoURL(_ repo: HubRepository) -> URL {
        let info = host.appending(path: "api/models").appending(path: repo.id)
        guard let revision = repo.revision else { return info }
        return info.appending(component: "revision").appending(component: revision)
    }

    static func linkedRepository(_ text: String) throws -> HubRepository {
        guard let url = URL(string: text), ["huggingface.co", "www.huggingface.co"].contains(url.host?.lowercased()),
              url.scheme?.lowercased() == "https" else {
            throw StudioError.generation("Introduce un nombre de modelo o un enlace https de Hugging Face.")
        }
        let parts = url.pathComponents.filter { $0 != "/" }
        let id = parts.prefix(2).joined(separator: "/")
        guard parts.count >= 2, validRepoID(id), validPath(parts) else {
            throw StudioError.generation("El enlace debe apuntar al repositorio o al archivo del modelo.")
        }
        if parts.count == 2 { return HubRepository(id: id) }
        if parts.count == 4, parts[2] == "tree" { return HubRepository(id: id, revision: parts[3]) }
        if parts.count >= 5, ["resolve", "blob"].contains(parts[2]) {
            return HubRepository(id: id, revision: parts[3], filename: parts.dropFirst(4).joined(separator: "/"))
        }
        throw StudioError.generation("Copia el enlace principal del repositorio o el enlace de su archivo .safetensors.")
    }

    static func decodeFiles(_ data: Data) throws -> [HubModelFile] {
        let detail = try JSONDecoder().decode(RepositoryDetail.self, from: data)
        guard detail.private != true, detail.gated?.restricted != true else {
            throw StudioError.generation("Este repositorio requiere acceso con una cuenta. Elige un modelo público de acceso libre.")
        }
        guard validRepoID(detail.id), hex(detail.sha, count: 40) else { throw StudioError.invalidModelFile }
        let components = Set(["unet", "vae", "text_encoder", "text_encoder_2", "text_encoder_3", "transformer",
                              "image_encoder", "safety_checker", "controlnet"])
        let candidates = detail.siblings.compactMap { sibling -> HubModelFile? in
            let path = sibling.rfilename
            let parts = path.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
            guard validPath(parts), let filename = parts.last?.lowercased(), filename.hasSuffix(".safetensors"),
                  components.isDisjoint(with: parts.dropLast().map { $0.lowercased() }) else { return nil }
            var issue: String?
            let adapter = filename.range(of: #"(^|[^a-z0-9])lora([^a-z0-9]|$)"#, options: .regularExpression) != nil
            if adapter || ["inpainting", "controlnet", "refiner", "ip-adapter"].contains(where: filename.contains)
                || filename.range(of: #"-\d{5}-of-\d{5}"#, options: .regularExpression) != nil {
                issue = "Este archivo es un adaptador, una variante especializada o un fragmento. Elige un checkpoint completo SD 1.x o SDXL Base."
            }
            if sibling.size == nil || !hex(sibling.lfs?.sha256 ?? "", count: 64) {
                issue = "Hugging Face no publica el tamaño y la firma SHA-256 necesarios para verificar este archivo."
            }
            return HubModelFile(repository: detail.id, revision: detail.sha, name: path, bytes: sibling.size,
                                sha256: sibling.lfs?.sha256, issue: issue)
        }
        guard !candidates.isEmpty else {
            throw StudioError.generation("El repositorio no contiene un checkpoint .safetensors de archivo único. Reverreal admite Stable Diffusion 1.x y SDXL Base con los codificadores y el VAE incluidos.")
        }
        return candidates.sorted {
            if ($0.issue == nil) != ($1.issue == nil) { return $0.issue == nil }
            if $0.bytes != $1.bytes { return ($0.bytes ?? .max) < ($1.bytes ?? .max) }
            return $0.name < $1.name
        }
    }

    static func assessment(for file: HubModelFile, hardware: HardwareProfile, availableDisk: Int64?) -> HubAssessment {
        if let issue = file.issue { return .init(summary: issue, canDownload: false) }
        guard hardware.appleSilicon else {
            return .init(summary: "El motor Metal incluido necesita un Mac con Apple Silicon.", canDownload: false)
        }
        guard hardware.metalAvailable else {
            return .init(summary: "Metal no está disponible en este Mac para la generación local.", canDownload: false)
        }
        guard let bytes = file.bytes, bytes > 8, bytes <= (Int64.max - 512_000_000) / 2 else {
            return .init(summary: "El tamaño del archivo no se pudo verificar.", canDownload: false)
        }
        let disk = bytes * 2 + 512_000_000 // original transfer plus validated copy, with working space
        let diskDescription = ByteCountFormatter.string(fromByteCount: disk, countStyle: .file)
        if let free = availableDisk, free < disk {
            let freeDescription = ByteCountFormatter.string(fromByteCount: max(0, free), countStyle: .file)
            return .init(summary: "Espacio insuficiente. Se necesitan \(diskDescription) durante la instalación y hay \(freeDescription) disponibles.", canDownload: false)
        }
        // Estimate for a single 512px image. Includes model weights plus an allowance
        // for activations, Metal buffers and macOS. Peak use varies with other apps and resolution.
        let estimate = estimatedMemoryGiB(bytes: bytes, architecture: file.architecture)
        let architecture = file.architecture.map { "Formato verificado · \($0.rawValue)." } ?? "Arquitectura pendiente de verificar."
        let ram = hardware.gibibytes < estimate
            ? "RAM ajustada. Este Mac tiene \(hardware.gibibytes) GiB y la estimación a 512 px es \(estimate) GiB."
            : "A 512 px se estiman \(estimate) de \(hardware.gibibytes) GiB de RAM."
        let metalTight = exceedsMetalBudget(bytes: bytes, architecture: file.architecture, hardware: hardware)
        let metal = metalTight ? " La carga estimada supera el presupuesto orientativo de Metal." : ""
        let storage = availableDisk == nil
            ? "Necesita \(diskDescription) de disco. Espacio libre sin verificar."
            : "Espacio suficiente para los \(diskDescription) de instalación."
        return .init(summary: "\(architecture) \(ram)\(metal) \(storage)", canDownload: true)
    }

    static func exceedsMetalBudget(bytes: Int64, architecture: CheckpointArchitecture?, hardware: HardwareProfile) -> Bool {
        let allowance = (architecture == .sdxl ? 2.5 : 1.5) * 1_073_741_824
        return hardware.metalWorkingSet.map { Double(bytes) + allowance > Double($0) } ?? false
    }

    static func estimatedMemoryGiB(bytes: Int64, architecture: CheckpointArchitecture?) -> Int {
        Int(ceil(Double(bytes) / 1_073_741_824 + (architecture == .sdxl ? 7 : 5)))
    }

    /// Check the immutable artifact's native tensor layout without downloading the weights.
    static func inspect(_ file: HubModelFile) async throws -> HubModelFile {
        if let reason = file.issue { throw StudioError.generation(reason) }
        guard let size = file.bytes, size > 8 else { throw StudioError.invalidModelFile }
        let url = try resolveURL(file)
        let prefix = try await range(0...7, of: url, size: size)
        let length = prefix.withUnsafeBytes { UInt64(littleEndian: $0.loadUnaligned(as: UInt64.self)) }
        guard length > 0, length <= 32 * 1024 * 1024, length < UInt64(size - 8) else {
            throw StudioError.generation("La cabecera safetensors es incompatible o está dañada.")
        }
        let header = try await range(8...(7 + Int64(length)), of: url, size: size)
        var inspected = file
        inspected.architecture = try CheckpointArchitecture.inspect(header: header, payloadBytes: size - 8 - Int64(length))
        return inspected
    }

    static func download(_ file: HubModelFile, to directory: URL, progress: @escaping @Sendable (Double) -> Void) async throws -> URL {
        if let issue = file.issue { throw StudioError.generation(issue) }
        guard let size = file.bytes, size > 8, let hash = file.sha256, hex(hash, count: 64) else {
            throw StudioError.invalidModelFile
        }
        if file.architecture == nil { _ = try await inspect(file) }
        try Task.checkCancellation()
        let url = try resolveURL(file)
        try DurableFile.createPrivateDirectory(at: directory)
        let filename = String(file.name.split(separator: "/").last!)
        let destination = directory.appending(component: filename)
        let transfer = HubDownloadProgress(size: size, progress: progress)
        let (temporary, response) = try await session.download(from: url, delegate: transfer)
        defer { try? FileManager.default.removeItem(at: temporary) }
        try check(response)
        try Task.checkCancellation()
        let attrs = try temporary.resourceValues(forKeys: [.fileSizeKey])
        guard attrs.fileSize == Int(size) else { throw StudioError.invalidModelFile }
        let reader = try FileHandle(forReadingFrom: temporary)
        defer { try? reader.close() }
        var digest = SHA256()
        while let block = try reader.read(upToCount: 4 * 1024 * 1024), !block.isEmpty {
            try Task.checkCancellation()
            digest.update(data: block)
        }
        guard digest.finalize().map({ String(format: "%02x", $0) }).joined() == hash.lowercased() else {
            throw StudioError.generation("El archivo descargado no coincide con la firma SHA-256 de Hugging Face. Reintenta la instalación.")
        }
        try Task.checkCancellation()
        try FileManager.default.moveItem(at: temporary, to: destination)
        DurableFile.restrictToOwner(destination)
        progress(1)
        return destination
    }

    private static func range(_ range: ClosedRange<Int64>, of url: URL, size: Int64) async throws -> Data {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)
        request.setValue("bytes=\(range.lowerBound)-\(range.upperBound)", forHTTPHeaderField: "Range")
        request.setValue("identity", forHTTPHeaderField: "Accept-Encoding")
        let (bytes, response) = try await session.bytes(for: request)
        defer { bytes.task.cancel() } // also stops a CDN which ignores Range and returns the entire model
        try check(response, expected: 206)
        let expectedRange = "bytes \(range.lowerBound)-\(range.upperBound)/\(size)"
        guard (response as? HTTPURLResponse)?.value(forHTTPHeaderField: "Content-Range") == expectedRange else {
            throw StudioError.downloadFailed("El servidor no permitió verificar la cabecera del modelo.")
        }
        let count = Int(range.upperBound - range.lowerBound + 1)
        var data = Data(capacity: count)
        for try await byte in bytes {
            guard data.count < count else { throw StudioError.invalidModelFile }
            data.append(byte)
        }
        guard data.count == count else { throw StudioError.invalidModelFile }
        return data
    }

    static func resolveURL(_ file: HubModelFile) throws -> URL {
        let parts = file.name.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        guard validRepoID(file.repository), hex(file.revision, count: 40), validPath(parts) else {
            throw StudioError.invalidModelFile
        }
        let root = host.appending(path: file.repository).appending(component: "resolve").appending(component: file.revision)
        return parts.reduce(root) { $0.appending(component: $1) }
    }

    private static func metadata(_ url: URL) async throws -> Data {
        let (data, response) = try await session.data(from: url)
        try check(response)
        return data
    }

    private static func check(_ response: URLResponse, expected: Int = 200) throws {
        guard let http = response as? HTTPURLResponse, http.statusCode == expected else {
            switch (response as? HTTPURLResponse)?.statusCode {
            case 401, 403: throw StudioError.downloadFailed("Este modelo requiere acceso autorizado. Elige un repositorio público de acceso libre.")
            case 404: throw StudioError.downloadFailed("El modelo o el archivo ya no está disponible en Hugging Face.")
            case 429: throw StudioError.downloadFailed("Hugging Face recibió demasiadas solicitudes. Vuelve a intentarlo en unos minutos.")
            default: throw StudioError.downloadFailed("Hugging Face no pudo completar la solicitud. Vuelve a intentarlo.")
            }
        }
    }

    private static func validRepoID(_ value: String) -> Bool {
        let parts = value.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        return (1...2).contains(parts.count) && validPath(parts)
            && parts.allSatisfy { $0.range(of: #"^[A-Za-z0-9_-][A-Za-z0-9._-]*$"#, options: .regularExpression) != nil }
    }

    private static func validPath(_ parts: [String]) -> Bool {
        !parts.isEmpty && parts.allSatisfy {
            !$0.isEmpty && $0 != "." && $0 != ".." && !$0.contains("\\")
                && $0.rangeOfCharacter(from: .controlCharacters) == nil
        }
    }

    private static func hex(_ text: String, count: Int) -> Bool {
        text.utf8.count == count && text.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
    }
}

private final class HubDownloadProgress: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    let size: Int64
    let progress: @Sendable (Double) -> Void
    private let lock = NSLock()
    private var lastPercent = -1

    init(size: Int64, progress: @escaping @Sendable (Double) -> Void) {
        self.size = size
        self.progress = progress
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
                    totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        if totalBytesWritten > size { downloadTask.cancel(); return }
        let fraction = Double(totalBytesWritten) / Double(size)
        let percent = Int(fraction * 100)
        let changed = lock.withLock {
            guard percent > lastPercent else { return false }
            lastPercent = percent
            return true
        }
        if changed { progress(fraction) }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {}
}

import CoreGraphics
import Foundation
import OSLog
import UniformTypeIdentifiers

actor StudioStore {
    private struct Library: Codable {
        var version = 1
        var conversations: [Conversation] = []
        var drafts: [UUID: ImageReference] = [:]
    }

    /// Attached photos are stored at most this large on their longer side.
    static let maximumReferenceEdge = 2048

    let root: URL
    private var library: Library?
    private let logger = Logger(subsystem: "cl.maxavend.ImageStudio", category: "Library")

    init(root: URL) { self.root = root }

    static var applicationSupport: URL {
        URL.applicationSupportDirectory.appending(path: "ImageStudio", directoryHint: .isDirectory)
    }

    private var manifest: URL { root.appending(path: "Library.json") }
    private nonisolated var assets: URL { root.appending(path: "Images", directoryHint: .isDirectory) }

    nonisolated func url(for id: UUID) -> URL { assets.appending(path: "\(id.uuidString).png") }

    func open() throws -> [Conversation] {
        if let library { return library.conversations }
        try DurableFile.createPrivateDirectory(at: root)
        try DurableFile.createPrivateDirectory(at: assets)
        var state = Library()
        if FileManager.default.fileExists(atPath: manifest.path) {
            state = try JSONDecoder().decode(Library.self, from: Data(contentsOf: manifest))
            guard state.version == 1 else { throw StudioError.invalidLibrary }
        } else {
            let contents = try FileManager.default.contentsOfDirectory(at: assets, includingPropertiesForKeys: nil)
            // A missing manifest must not make surviving user data eligible for cleanup.
            guard contents.allSatisfy(Self.isWriteResidue) else { throw StudioError.invalidLibrary }
        }
        var recovered = false
        for conversation in state.conversations.indices {
            for index in state.conversations[conversation].turns.indices {
                var turn = state.conversations[conversation].turns[index]
                guard turn.status == .generating else { continue }
                let resultURL = url(for: turn.id)
                if FileManager.default.fileExists(atPath: resultURL.path) {
                    // The PNG was published before a quit or a metadata write error.
                    let image = try ImageFiles.image(at: resultURL)
                    turn.result = ImageAsset(id: turn.id, name: "Imagen generada",
                                             width: image.width, height: image.height)
                    turn.status = .completed
                } else {
                    turn.status = .interrupted
                    turn.detail = "La aplicación se cerró antes de guardar el resultado."
                }
                turn.finishedAt = .now
                state.conversations[conversation].turns[index] = turn
                recovered = true
            }
        }
        if recovered { try commit(state) } else { library = state }
        cleanUnusedFiles(state)
        return state.conversations
    }

    func draftReferences() throws -> [UUID: ImageReference] {
        _ = try open()
        return library?.drafts ?? [:]
    }

    func create() throws -> Conversation {
        var state = try snapshot()
        let conversation = Conversation(id: UUID(), title: "Nueva conversación", updatedAt: .now)
        state.conversations.append(conversation)
        try commit(state)
        return conversation
    }

    func rename(_ id: UUID, to title: String) throws -> Conversation {
        var state = try snapshot()
        let index = try Self.index(id, in: state)
        let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return state.conversations[index] }
        state.conversations[index].title = String(name.prefix(100))
        try commit(state)
        return state.conversations[index]
    }

    func delete(_ id: UUID) throws {
        var state = try snapshot()
        state.conversations.removeAll { $0.id == id }
        state.drafts[id] = nil
        try commit(state)
        cleanUnusedFiles(state)
    }

    func setDraftReference(_ reference: ImageReference?, in conversation: UUID) throws {
        var state = try snapshot()
        _ = try Self.index(conversation, in: state)
        state.drafts[conversation] = reference
        try commit(state)
        cleanUnusedFiles(state)
    }

    func importReference(_ source: URL, in conversation: UUID) throws -> ImageReference {
        var state = try snapshot()
        _ = try Self.index(conversation, in: state)
        let access = source.startAccessingSecurityScopedResource()
        defer { if access { source.stopAccessingSecurityScopedResource() } }
        // The engine works in sRGB, so a Display P3 photo is converted once here.
        let image = try ImageFiles.standardRGB(ImageFiles.image(at: source, maxPixel: Self.maximumReferenceEdge))
        let asset = try publish(image, id: UUID(), name: source.lastPathComponent)
        let reference = ImageReference(asset: asset, sourceTurnID: nil)
        state.drafts[conversation] = reference
        do {
            try commit(state)
        } catch {
            try? FileManager.default.removeItem(at: url(for: asset.id))
            throw error
        }
        cleanUnusedFiles(state)
        return reference
    }

    func begin(_ request: CreationRequest, id: UUID, in conversation: UUID) throws -> Conversation {
        var state = try snapshot()
        let index = try Self.index(conversation, in: state)
        if let reference = request.reference, !FileManager.default.fileExists(atPath: url(for: reference.asset.id).path) {
            throw StudioError.missingImage
        }
        let date = Date.now
        let turn = Turn(id: id, date: date, request: request, status: .generating)
        if state.conversations[index].turns.isEmpty, state.conversations[index].title == "Nueva conversación" {
            // A conversation that starts by enlarging a photo is named after the photo.
            var basis = request.originalPrompt
            if let upscale = request.upscale, let reference = request.reference, reference.sourceTurnID == nil {
                let name = URL(filePath: reference.asset.name).deletingPathExtension().lastPathComponent
                basis = upscale.preset == .restore4K ? "Restauración 4K de \(name)" : "Ampliación de \(name)"
            }
            let words = basis.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            state.conversations[index].title = words.count > 50 ? String(words.prefix(49)) + "…" : words
        }
        state.conversations[index].turns.append(turn)
        state.conversations[index].updatedAt = date
        try commit(state)
        return state.conversations[index]
    }

    func complete(_ id: UUID, in conversation: UUID, image: CGImage,
                  metalTiming: MetalGenerationTiming? = nil, firstPreviewSeconds: Double? = nil) throws -> Conversation {
        var state = try snapshot()
        let index = try Self.index(conversation, in: state)
        let turn = try Self.turnIndex(id, in: state.conversations[index])
        let upscale = state.conversations[index].turns[turn].request.upscale
        let name = upscale?.preset == .restore4K ? "Imagen restaurada a 4K"
            : (upscale != nil ? "Imagen ampliada" : "Imagen generada")
        let asset = try publish(image, id: id, name: name)
        state.conversations[index].turns[turn].metalTiming = metalTiming
        state.conversations[index].turns[turn].firstPreviewSeconds = firstPreviewSeconds
        state.conversations[index].turns[turn].result = asset
        state.conversations[index].turns[turn].status = .completed
        state.conversations[index].turns[turn].finishedAt = .now
        try commit(state)
        return state.conversations[index]
    }

    func end(_ id: UUID, in conversation: UUID, status: Turn.Status, detail: String? = nil) throws -> Conversation {
        var state = try snapshot()
        let index = try Self.index(conversation, in: state)
        let turn = try Self.turnIndex(id, in: state.conversations[index])
        // Keep a complete PNG recoverable when saving its metadata failed.
        if FileManager.default.fileExists(atPath: url(for: id).path) {
            throw StudioError.generation("La imagen se guardó. Reinicia Reverreal para recuperar su entrada en el historial.")
        }
        state.conversations[index].turns[turn].status = status
        state.conversations[index].turns[turn].detail = detail
        state.conversations[index].turns[turn].finishedAt = .now
        try commit(state)
        return state.conversations[index]
    }

    /// The PNG bytes of a stored image, for the pasteboard and for dragging it out.
    func data(for image: ImageAsset) throws -> Data {
        let file = url(for: image.id)
        guard FileManager.default.fileExists(atPath: file.path) else { throw StudioError.missingImage }
        return try Data(contentsOf: file, options: .mappedIfSafe)
    }

    func referenceImage(_ reference: ImageReference, options: GenerationOptions, mode: ReferenceMode) throws -> CGImage {
        let image = try ImageFiles.image(at: url(for: reference.asset.id), maxPixel: Self.maximumReferenceEdge)
        if mode == .imageToImage {
            return try ImageFiles.fitted(image, width: Int(options.samplingCanvas.width), height: Int(options.samplingCanvas.height))
        }
        // Kontext supplies the original aspect ratio. Draw Things resizes the reference internally.
        return image
    }

    func export(_ image: ImageAsset, to destination: URL, format: UTType) throws {
        let access = destination.startAccessingSecurityScopedResource()
        defer { if access { destination.stopAccessingSecurityScopedResource() } }
        let original = url(for: image.id)
        guard FileManager.default.fileExists(atPath: original.path) else { throw StudioError.missingImage }
        let data = try format == .png
            ? Data(contentsOf: original, options: .mappedIfSafe)
            : ImageFiles.encode(ImageFiles.image(at: original), format: format)
        do { try data.write(to: destination, options: .atomic) }
        catch let error as CocoaError where error.code == .fileWriteOutOfSpace {
            throw StudioError.diskFull
        }
    }

    func storageBytes() throws -> Int64 {
        let keys: [URLResourceKey] = [.fileSizeKey]
        let files = try FileManager.default.contentsOfDirectory(at: assets, includingPropertiesForKeys: keys)
        return try files.reduce(Int64(0)) { total, file in
            total + Int64(try file.resourceValues(forKeys: Set(keys)).fileSize ?? 0)
        }
    }

    private func publish(_ image: CGImage, id: UUID, name: String) throws -> ImageAsset {
        let data = try ImageFiles.encode(image)
        let capacity = try? root.resourceValues(forKeys: [.volumeAvailableCapacityKey]).volumeAvailableCapacity
        if let capacity, capacity < data.count { throw StudioError.diskFull }
        try DurableFile.write(data, to: url(for: id), temporaryPrefix: ".imagestudio")
        return ImageAsset(id: id, name: name, width: image.width, height: image.height)
    }

    private func snapshot() throws -> Library {
        _ = try open()
        guard let library else { throw StudioError.invalidLibrary }
        return library
    }

    private func commit(_ state: Library) throws {
        try DurableFile.write(JSONEncoder().encode(state), to: manifest, temporaryPrefix: ".imagestudio")
        library = state
    }

    private static func index(_ id: UUID, in state: Library) throws -> Int {
        guard let index = state.conversations.firstIndex(where: { $0.id == id }) else { throw StudioError.invalidLibrary }
        return index
    }

    private static func turnIndex(_ id: UUID, in conversation: Conversation) throws -> Int {
        guard let index = conversation.turns.firstIndex(where: { $0.id == id && $0.status == .generating })
        else { throw StudioError.invalidLibrary }
        return index
    }

    private func cleanUnusedFiles(_ state: Library) {
        var live = Set(state.drafts.values.map(\.asset.id))
        for turn in state.conversations.flatMap(\.turns) {
            if let asset = turn.request.reference?.asset { live.insert(asset.id) }
            if let asset = turn.result { live.insert(asset.id) }
            if turn.status == .generating { live.insert(turn.id) }
        }
        do {
            let files = try FileManager.default.contentsOfDirectory(at: assets, includingPropertiesForKeys: nil)
            for file in files {
                if file.pathExtension == "png", let id = UUID(uuidString: file.deletingPathExtension().lastPathComponent),
                   !live.contains(id) {
                    try FileManager.default.removeItem(at: file)
                } else if Self.isWriteResidue(file) {
                    try FileManager.default.removeItem(at: file)
                }
            }
            for file in try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
            where Self.isWriteResidue(file) {
                try FileManager.default.removeItem(at: file)
            }
        } catch {
            logger.error("Library cleanup will be retried: \(error.localizedDescription, privacy: .private)")
        }
    }

    private static func isWriteResidue(_ url: URL) -> Bool {
        url.lastPathComponent.hasPrefix(".imagestudio-") && url.pathExtension == "tmp"
    }
}

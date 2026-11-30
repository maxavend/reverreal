import CryptoKit
import Foundation

struct ModelResource: Sendable {
    let filename: String
    let source: URL
    let bytes: Int64
    let sha256: String
}

struct ManagedModelPackage: Identifiable, Sendable {
    let model: ImageModel
    let label: String
    let detail: String
    let resources: [ModelResource]
    var isImported = false
    /// Set for packages that enlarge images. Their `model` only carries the identity and files.
    var upscaler: ImageUpscaler? = nil

    var id: String { model.id }
}

struct ManagedModelStatus: Identifiable, Sendable {
    let package: ManagedModelPackage
    let missing: [ModelResource]
    let reclaimableBytes: Int64
    var pendingDownloadBytes: Int64? = nil

    var id: String { package.id }
    var installed: Bool { missing.isEmpty }
    var totalBytes: Int64 { package.resources.reduce(0) { $0 + $1.bytes } }
    var missingBytes: Int64 { missing.reduce(0) { $0 + $1.bytes } }
    var downloadBytes: Int64 { pendingDownloadBytes ?? missingBytes }
}

protocol ManagedImageGenerationEngine: ImageGenerationEngine {
    func prepareModel(id: String) async throws -> AsyncThrowingStream<InstallationEvent, Error>
    func cancelPreparation() async
    func removeModel(id: String) async throws
}

protocol ImportingImageGenerationEngine: ManagedImageGenerationEngine {
    func importModel(from source: URL, progress: @escaping @Sendable (Double) -> Void) async throws -> String
}

/// Engines that can enlarge a stored image with one of their managed upscalers.
protocol UpscalingImageEngine: ManagedImageGenerationEngine {
    /// `source` is the reference's file in the library. The stream ends with the enlarged image.
    func upscale(id: UUID, request: CreationRequest, source: URL) async throws
        -> AsyncThrowingStream<GenerationEvent, Error>
}

enum InstallationEvent: Sendable {
    case downloading(Double)
    case preparing(Double)
}

actor ManagedModelStore {
    private struct Verification: Codable, Equatable {
        let sha256: String
        let bytes: Int64
        let modified: Date
    }

    let root: URL
    let resources: [ModelResource]
    private var preparing: Task<Void, Never>?

    init(root: URL, resources: [ModelResource]) {
        self.root = root
        self.resources = resources
    }

    nonisolated func file(_ name: String) -> URL { root.appending(path: name) }

    func missing() -> [ModelResource] {
        resources.filter { !isVerified($0) }
    }

    func inventory(for packages: [ManagedModelPackage]) -> [ManagedModelStatus] {
        packages.map { package in
            let removable = removableResources(package.resources, retaining: otherResources(for: package, in: packages))
            let missing = package.resources.filter { !isVerified($0) }
            // Published files with matching sizes are verified in place. Partial downloads
            // are restarted by ModelTransfer, so their full transfer still needs space.
            let download = missing.filter { (try? fileSize(file($0.filename))) != $0.bytes }
            return ManagedModelStatus(package: package, missing: missing,
                                      reclaimableBytes: removable.reduce(0) { total, resource in
                                          total + max(0, (try? fileSize(file(resource.filename))) ?? 0)
                                      }, pendingDownloadBytes: download.reduce(0) { $0 + $1.bytes })
        }
    }

    func verifyReady(_ package: ManagedModelPackage) throws {
        try ensureIdle()
        guard package.resources.allSatisfy(isVerified) else { throw StudioError.missingModel }
    }

    func ensureIdle() throws {
        guard preparing == nil else { throw StudioError.busy }
    }

    func prepare(_ selected: [ModelResource]? = nil) throws -> AsyncThrowingStream<InstallationEvent, Error> {
        guard preparing == nil else { throw StudioError.busy }
        let (stream, continuation) = AsyncThrowingStream<InstallationEvent, Error>.makeStream(
            bufferingPolicy: .bufferingNewest(2)
        )
        let task = Task {
            defer { preparing = nil }
            do {
                try await install(selected ?? resources) { continuation.yield($0) }
                continuation.finish()
            } catch {
                continuation.finish(throwing: Self.friendly(error))
            }
        }
        preparing = task
        continuation.onTermination = { _ in task.cancel() }
        return stream
    }

    func cancel() async {
        guard let preparing else { return }
        preparing.cancel()
        await preparing.value
    }

    func remove(_ package: ManagedModelPackage, from packages: [ManagedModelPackage]) throws {
        guard preparing == nil else { throw StudioError.busy }
        for resource in removableResources(package.resources, retaining: otherResources(for: package, in: packages)) {
            for url in [verificationURL(resource), file(resource.filename), file(".\(resource.filename).partial")]
            where FileManager.default.fileExists(atPath: url.path) {
                try FileManager.default.removeItem(at: url)
            }
        }
    }

    private func otherResources(for package: ManagedModelPackage, in packages: [ManagedModelPackage]) -> [[ModelResource]] {
        packages.filter { $0.id != package.id }.map(\.resources)
    }

    private func removableResources(_ candidates: [ModelResource], retaining otherModels: [[ModelResource]]) -> [ModelResource] {
        let removing = Set(candidates.map(\.filename))
        let retained = Set(otherModels.filter { resources in
            resources.contains { resource in
                !removing.contains(resource.filename) && FileManager.default.fileExists(atPath: file(resource.filename).path)
            }
        }.joined().map(\.filename))
        return candidates.filter { !retained.contains($0.filename) }
    }

    private func install(_ selected: [ModelResource], report: @escaping @Sendable (InstallationEvent) -> Void) async throws {
        try DurableFile.createPrivateDirectory(at: root)
        let remaining = selected.filter { !isVerified($0) }
        let total = remaining.reduce(0) { $0 + $1.bytes }
        guard total > 0 else { return }
        let downloads = remaining.filter { (try? fileSize(file($0.filename))) != $0.bytes }
        try checkCapacity(for: downloads.reduce(0) { $0 + $1.bytes })
        var finishedBytes: Int64 = 0
        for resource in remaining {
            try Task.checkCancellation()
            let destination = file(resource.filename)
            let staging = file(".\(resource.filename).partial")
            if FileManager.default.fileExists(atPath: destination.path),
               (try? fileSize(destination)) == resource.bytes {
                do {
                    try validate(destination, resource: resource, report: report)
                    try markVerified(resource, destination: destination)
                    finishedBytes += resource.bytes
                    continue
                } catch StudioError.invalidModelFile {
                    // A same-size damaged file can be replaced by the verified download.
                }
            }
            try checkCapacity(for: resource.bytes)
            let offset = finishedBytes
            if FileManager.default.fileExists(atPath: staging.path) { try FileManager.default.removeItem(at: staging) }
            defer { try? FileManager.default.removeItem(at: staging) }
            let transfer = ModelTransfer(destination: staging) { bytes in
                report(.downloading(Double(offset + min(resource.bytes, bytes)) / Double(total)))
            }
            try await transfer.download(resource.source)
            try Task.checkCancellation()
            DurableFile.restrictToOwner(staging)
            try validate(staging, resource: resource, report: report)
            try DurableFile.rename(from: staging, to: destination)
            try markVerified(resource, destination: destination)
            finishedBytes += resource.bytes
        }
    }

    private func checkCapacity(for bytes: Int64) throws {
        guard bytes > 0 else { return }
        let capacity = try root.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
            .volumeAvailableCapacityForImportantUsage
        if let capacity, capacity < bytes + 300_000_000 { throw StudioError.diskFull }
    }

    private func validate(_ url: URL, resource: ModelResource,
                          report: @Sendable (InstallationEvent) -> Void) throws {
        guard try fileSize(url) == resource.bytes else { throw StudioError.invalidModelFile }
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hasher = SHA256()
        var verified: Int64 = 0
        var lastPercent = -1
        while let chunk = try handle.read(upToCount: 4 * 1024 * 1024), !chunk.isEmpty {
            try Task.checkCancellation()
            hasher.update(data: chunk)
            verified += Int64(chunk.count)
            let fraction = Double(verified) / Double(resource.bytes)
            let percent = Int(fraction * 100)
            if percent > lastPercent {
                lastPercent = percent
                report(.preparing(fraction))
            }
        }
        let hex = hasher.finalize().map { String(format: "%02x", $0) }.joined()
        guard hex == resource.sha256 else { throw StudioError.invalidModelFile }
    }

    private func fileSize(_ url: URL) throws -> Int64 {
        let values = try url.resourceValues(forKeys: [.fileSizeKey])
        return Int64(values.fileSize ?? -1)
    }

    private func verification(for resource: ModelResource, at url: URL) throws -> Verification {
        let values = try url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey, .isRegularFileKey])
        guard values.isRegularFile == true, values.fileSize == Int(resource.bytes),
              let modified = values.contentModificationDate else { throw StudioError.invalidModelFile }
        return Verification(sha256: resource.sha256, bytes: resource.bytes, modified: modified)
    }

    private func markVerified(_ resource: ModelResource, destination: URL) throws {
        let verification = try verification(for: resource, at: destination)
        try DurableFile.write(JSONEncoder().encode(verification), to: verificationURL(resource),
                              temporaryPrefix: ".verify")
    }

    private func isVerified(_ resource: ModelResource) -> Bool {
        guard let data = try? Data(contentsOf: verificationURL(resource)),
              let saved = try? JSONDecoder().decode(Verification.self, from: data),
              let current = try? verification(for: resource, at: file(resource.filename))
        else { return false }
        return saved == current
    }

    private func verificationURL(_ resource: ModelResource) -> URL {
        file(".\(resource.filename).verified")
    }

    private static func friendly(_ error: Error) -> Error {
        if let error = error as? URLError {
            if error.code == .cancelled { return CancellationError() }
            return StudioError.downloadFailed(error.localizedDescription)
        }
        if let error = error as? CocoaError, error.code == .fileWriteOutOfSpace { return StudioError.diskFull }
        if error is CancellationError || error is StudioError { return error }
        return StudioError.downloadFailed(error.localizedDescription)
    }
}

/// Owns a single URLSession download. The temporary URL is moved before the delegate returns.
private final class ModelTransfer: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    private let destination: URL
    private let report: @Sendable (Int64) -> Void
    private let lock = NSLock()
    private var task: URLSessionDownloadTask?
    private var continuation: CheckedContinuation<Void, Error>?
    private var result: Result<Void, Error>?
    private var cancelled = false

    init(destination: URL, report: @escaping @Sendable (Int64) -> Void) {
        self.destination = destination
        self.report = report
    }

    func download(_ source: URL) async throws {
        try await withTaskCancellationHandler {
            try Task.checkCancellation()
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                lock.withLock {
                    guard !cancelled else {
                        continuation.resume(throwing: CancellationError())
                        return
                    }
                    self.continuation = continuation
                    let session = URLSession(configuration: .ephemeral, delegate: self, delegateQueue: nil)
                    let task = session.downloadTask(with: source)
                    self.task = task
                    task.resume()
                }
            }
        } onCancel: {
            self.lock.withLock {
                self.cancelled = true
                self.task?.cancel()
            }
        }
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                    didWriteData bytesWritten: Int64, totalBytesWritten: Int64,
                    totalBytesExpectedToWrite: Int64) {
        report(totalBytesWritten)
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask,
                    didFinishDownloadingTo location: URL) {
        let transfer: Result<Void, Error>
        if (downloadTask.response as? HTTPURLResponse)?.statusCode == 200 {
            transfer = Result { try FileManager.default.moveItem(at: location, to: destination) }
        } else {
            transfer = .failure(StudioError.downloadFailed("El servidor no devolvió el archivo solicitado."))
        }
        lock.withLock { result = transfer }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        let (continuation, completed) = lock.withLock {
            let continuation = self.continuation
            let completed = result
            self.continuation = nil
            self.task = nil
            return (continuation, completed)
        }
        session.finishTasksAndInvalidate()
        if let error { continuation?.resume(throwing: error) }
        else if let completed { continuation?.resume(with: completed) }
        else { continuation?.resume(throwing: StudioError.invalidModelFile) }
    }
}

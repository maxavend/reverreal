import Foundation

/// Runs a bundled, short-lived inference helper and drains its output as it works.
final class LocalProcess: @unchecked Sendable {
    private let process = Process()
    private let pipe = Pipe()
    private let lock = NSLock()
    private var cancelled = false
    private var buffer = Data()
    private var lastError: String?

    func run(executable: URL, arguments: [String], onLine: @escaping @Sendable (String) -> Void) async throws {
        try await withTaskCancellationHandler {
            try Task.checkCancellation()
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                lock.withLock {
                    guard !cancelled else {
                        continuation.resume(throwing: CancellationError())
                        return
                    }
                    process.executableURL = executable
                    process.arguments = arguments
                    process.standardOutput = pipe
                    process.standardError = pipe
                    process.standardInput = FileHandle.nullDevice
                    let drained = DispatchGroup()
                    drained.enter()
                    process.terminationHandler = { [self] process in
                        process.terminationHandler = nil
                        drained.notify(queue: .global(qos: .userInitiated)) { [self] in
                            let (cancelled, detail) = lock.withLock { (cancelled, lastError) }
                            if cancelled {
                                continuation.resume(throwing: CancellationError())
                            } else if process.terminationStatus == 0 {
                                continuation.resume()
                            } else {
                                let reason = detail?.lowercased() ?? ""
                                if reason.contains("out of memory") || reason.contains("failed to allocate")
                                    || reason.contains("allocation failed") {
                                    continuation.resume(throwing: StudioError.insufficientMemory)
                                } else {
                                    continuation.resume(throwing: StudioError.generation(
                                        "El motor local se detuvo (\(process.terminationStatus)). \(detail ?? "Prueba con una imagen más pequeña.")"
                                    ))
                                }
                            }
                        }
                    }
                    do {
                        try process.run()
                        // Exit can arrive before the pipe delivers the final timing lines.
                        DispatchQueue.global(qos: .userInitiated).async { [self] in
                            defer { drained.leave() }
                            let handle = pipe.fileHandleForReading
                            while true {
                                let data = handle.availableData
                                if data.isEmpty { break }
                                consume(data, onLine: onLine)
                            }
                            consume(Data([10]), onLine: onLine)
                        }
                    } catch {
                        process.terminationHandler = nil
                        drained.leave()
                        continuation.resume(throwing: StudioError.generation(
                            "No se pudo iniciar el motor local. \(error.localizedDescription)"
                        ))
                    }
                }
            }
        } onCancel: {
            self.stop()
        }
    }

    private func stop() {
        lock.withLock {
            cancelled = true
            if process.isRunning { process.terminate() }
        }
    }

    private func consume(_ data: Data, onLine: @Sendable (String) -> Void) {
        guard !data.isEmpty else { return }
        lock.withLock {
            for byte in data {
                if byte == 10 || byte == 13 {
                    if !buffer.isEmpty {
                        let line = String(decoding: buffer, as: UTF8.self)
                        if line.hasPrefix("[E]") { lastError = String(line.prefix(280)) }
                        onLine(line)
                        buffer.removeAll(keepingCapacity: true)
                    }
                } else if buffer.count < 8192 {
                    buffer.append(byte)
                }
            }
        }
    }
}

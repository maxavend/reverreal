import AppKit
import CoreGraphics
import SwiftUI

@main
struct ImageStudioApp: App {
    @State private var studio: StudioModel
    @NSApplicationDelegateAdaptor(StudioAppDelegate.self) private var appDelegate

    init() {
        #if DEBUG
        if let review = DesignReview.makeStudio() {
            studio = review
            return
        }
        let catalog = DrawThingsEngine.bundledCatalog()
        if let testID = ProcessInfo.processInfo.environment["IMAGESTUDIO_UI_TEST"],
           let id = UUID(uuidString: testID),
           let preferences = UserDefaults(suiteName: "ImageStudio.UI.\(id.uuidString)") {
            let root = FileManager.default.temporaryDirectory.appending(path: "ImageStudio-\(id.uuidString)")
            let useRealEngine = ProcessInfo.processInfo.environment["IMAGESTUDIO_UI_REAL_ENGINE"] == "1"
            let stubGeneration = ProcessInfo.processInfo.environment["IMAGESTUDIO_UI_STUB_GENERATION"] == "1"
            studio = StudioModel(store: StudioStore(root: root), preferences: preferences) { port, secret in
                if useRealEngine {
                    return DrawThingsEngine(port: port, sharedSecret: secret, bundledSpecs: catalog)
                }
                return OfflineTestEngine(stubGeneration: stubGeneration)
            }
            return
        }
        if ProcessInfo.processInfo.environment["IMAGESTUDIO_DEVELOPMENT_GRPC"] == "1" {
            studio = StudioModel(store: StudioStore(root: StudioStore.applicationSupport)) { port, secret in
                DrawThingsEngine(port: port, sharedSecret: secret, bundledSpecs: catalog)
            }
            return
        }
        #endif
        let root = StudioStore.applicationSupport
        studio = StudioModel(store: StudioStore(root: root)) { _, _ in
            StableDiffusionEngine(executable: StableDiffusionEngine.bundledExecutable,
                                  modelRoot: root.appending(path: "Models", directoryHint: .isDirectory))
        }
    }

    var body: some Scene {
        Window("Reverreal", id: "studio") {
            RootView(studio: studio)
                .tint(StudioPalette.accent)
                .preferredColorScheme(testColorScheme)
                .task { appDelegate.studio = studio }
                .frame(minWidth: 690, minHeight: 460)
        }
        .defaultSize(width: 1080, height: 730)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("Nueva conversación") { Task { await studio.createConversation() } }
                    .keyboardShortcut("n")
                    .disabled(!studio.isLibraryOpen || studio.isCreatingConversation)
            }
        }
        Settings {
            StudioSettings(studio: studio)
                .tint(StudioPalette.accent)
                .preferredColorScheme(testColorScheme)
        }
    }

    private var testColorScheme: ColorScheme? {
        #if DEBUG
        let environment = ProcessInfo.processInfo.environment
        if environment["IMAGESTUDIO_UI_TEST"] != nil {
            switch environment["IMAGESTUDIO_UI_APPEARANCE"] {
            case "light": return .light
            case "dark": return .dark
            default: break
            }
        }
        #endif
        return nil
    }
}

@MainActor private final class StudioAppDelegate: NSObject, NSApplicationDelegate {
    weak var studio: StudioModel?

    #if DEBUG
    func applicationDidFinishLaunching(_ notification: Notification) {
        DesignReview.start()
    }
    #endif

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let studio, studio.engineBusy || studio.isInstallingModel else { return .terminateNow }
        Task {
            await studio.finishBeforeQuitting()
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }
}

#if DEBUG
private struct OfflineTestEngine: ManagedImageGenerationEngine {
    let stubGeneration: Bool

    func inventory() -> EngineInventory {
        let catalog = StableDiffusionEngine.catalog.map { package in
            let installed = stubGeneration && package.id == StableDiffusionEngine.modelID
            return ManagedModelStatus(package: package, missing: installed ? [] : package.resources, reclaimableBytes: 0)
        }
        return EngineInventory(installed: catalog.filter(\.installed).map(\.package.model),
                               missingPreferredFiles: stubGeneration ? [] : StableDiffusionEngine.model.requiredFiles,
                               managedModels: catalog)
    }

    func prepareModel(id: String) throws -> AsyncThrowingStream<InstallationEvent, Error> {
        throw StudioError.downloadFailed("Sin conexión en la prueba de interfaz.")
    }

    func cancelPreparation() {}
    func removeModel(id: String) {}

    func generate(id: UUID, request: CreationRequest, reference: CGImage?) throws
        -> AsyncThrowingStream<GenerationEvent, Error>
    {
        guard stubGeneration else { throw StudioError.noModel }
        let width = Int(request.options.width)
        let height = Int(request.options.height)
        let space = CGColorSpaceCreateDeviceRGB()
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                      bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue),
              let gradient = CGGradient(colorSpace: space,
                                        colorComponents: [0.21, 0.39, 0.38, 1, 0.95, 0.69, 0.41, 1],
                                        locations: [0, 1], count: 2) else { throw StudioError.noOutput }
        context.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: width, y: height), options: [])
        guard let image = context.makeImage() else { throw StudioError.noOutput }

        return AsyncThrowingStream { continuation in
            let task = Task {
                continuation.yield(.progress("Cargando el modelo", fraction: nil))
                try await Task.sleep(for: .seconds(1))
                continuation.yield(.progress("Creando la imagen", fraction: 0.42))
                continuation.yield(.preview(image))
                try await Task.sleep(for: .seconds(5))
                continuation.yield(.image(image))
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    func cancel(_ id: UUID) {}
}
#endif

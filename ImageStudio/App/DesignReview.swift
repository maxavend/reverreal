#if DEBUG
import AppKit
import ImageIO
import OSLog
import SwiftUI

/// Debug-only visual review. Launch Reverreal with
///
///     -ReverrealDesignCapture <folder> -ReverrealDesignLibrary <folder> -ReverrealDesignScenario <steps>
///     [-ReverrealDesignAppearance light|dark] [-ReverrealDesignWindowSize 1280x800]
///     [-ReverrealDesignSetup needsModel|downloading|verifying]
///     [-ReverrealDesignReplay <name>] [-ReverrealDesignReplayStop loading|<0…1>|done]
///     [-ReverrealDesignComposite YES] [-ReverrealDesignForceActive YES]
///
/// to drive the real windows into a known state, capture each visible window to PNG and
/// quit. Both folders are names inside the app's temporary directory, so the sandboxed
/// app can read the library and write the captures. The library is a copy of a seeded
/// library; the review never reads or changes the person's own. `<steps>` is a
/// `+`-separated list such as `open:0+presets` or `open:2+details:1`.
/// `Scripts/portfolio/capture.py` shows a complete run.
@MainActor
enum DesignReview {
    struct Step: Sendable {
        let action: String
        let value: String
    }

    static let command = Notification.Name("Reverreal.DesignReview.Command")
    private static let logger = Logger(subsystem: "cl.maxavend.ImageStudio", category: "design-review")
    private static var arguments: UserDefaults { .standard }
    private static weak var studio: StudioModel?

    static var isActive: Bool { captureDirectory != nil }
    private static var forcesActive: Bool { arguments.bool(forKey: "ReverrealDesignForceActive") }

    private static var captureDirectory: URL? {
        arguments.string(forKey: "ReverrealDesignCapture").map {
            FileManager.default.temporaryDirectory.appending(path: $0, directoryHint: .isDirectory)
        }
    }

    /// The studio for a review run: the seeded library copy, its own preferences, the
    /// real model inventory and generations replayed from a recorded run.
    static func makeStudio() -> StudioModel? {
        guard isActive, let name = arguments.string(forKey: "ReverrealDesignLibrary") else { return nil }
        let root = FileManager.default.temporaryDirectory.appending(path: name, directoryHint: .isDirectory)
        let suite = "ImageStudio.DesignReview"
        UserDefaults.standard.removePersistentDomain(forName: suite)
        guard let preferences = UserDefaults(suiteName: suite) else { return nil }
        let modelRoot = StudioStore.applicationSupport.appending(path: "Models", directoryHint: .isDirectory)
        let engine = DesignEngine(
            real: StableDiffusionEngine(executable: StableDiffusionEngine.bundledExecutable, modelRoot: modelRoot),
            replays: root.appending(path: "Replays", directoryHint: .isDirectory),
            setup: arguments.string(forKey: "ReverrealDesignSetup"),
            replay: arguments.string(forKey: "ReverrealDesignReplay"),
            stop: arguments.string(forKey: "ReverrealDesignReplayStop") ?? "done"
        )
        let seed = arguments.string(forKey: "ReverrealDesignSeed").flatMap(UInt32.init) ?? 2741
        let model = StudioModel(store: StudioStore(root: root), preferences: preferences, nextSeed: { seed }) { _, _ in engine }
        studio = model
        return model
    }

    static func start() {
        guard let directory = captureDirectory else { return }
        let scenario = arguments.string(forKey: "ReverrealDesignScenario") ?? "launch"
        let steps = scenario.split(separator: "+").map { token -> Step in
            let parts = token.split(separator: ":", maxSplits: 1).map(String.init)
            return Step(action: parts[0], value: parts.count > 1 ? parts[1] : "")
        }

        switch arguments.string(forKey: "ReverrealDesignAppearance") {
        case "dark": NSApp.appearance = NSAppearance(named: .darkAqua)
        case "light": NSApp.appearance = NSAppearance(named: .aqua)
        default: break
        }

        if forcesActive { drawFrontWindowAsActive() }

        Task { @MainActor in
            try? await Task.sleep(for: .seconds(2.5))
            // With forced activity the app never takes focus from the person using the Mac.
            if !forcesActive { NSApp.activate() }
            resizeMainWindow()
            refreshActiveAppearance()
            for step in steps {
                await perform(step)
                refreshActiveAppearance()
                try? await Task.sleep(for: .seconds(step.action == "wait" ? Double(step.value) ?? 1 : 0.9))
            }
            try? await Task.sleep(for: .seconds(1.2))
            if placeWindowsOnSharpestScreen() {
                try? await Task.sleep(for: .seconds(0.8))
            }
            if !forcesActive {
                for _ in 0..<10 where !NSApp.isActive {
                    NSRunningApplication.current.activate(options: [.activateAllWindows])
                    try? await Task.sleep(for: .seconds(0.3))
                }
                NSApp.activate()
            }
            // A blinking insertion point would show in some captures and not others.
            if steps.allSatisfy({ $0.action != "keepFocus" }) { mainWindow?.makeFirstResponder(nil) }
            refreshActiveAppearance()
            // Activation refreshes the model inventory; let it settle.
            try? await Task.sleep(for: .seconds(1.2))
            let name = String(scenario.replacingOccurrences(of: ":", with: "-").suffix(120))
            if arguments.bool(forKey: "ReverrealDesignComposite") {
                captureComposited(into: directory, name: name)
            } else {
                capture(into: directory, name: name)
            }
            // `terminate` waits for open sheets and alerts; the review owns no user data.
            exit(0)
        }
    }

    private static func perform(_ step: Step) async {
        guard let studio else { return }
        switch step.action {
        case "wait":
            break
        case "capture":
            if let directory = captureDirectory, !step.value.isEmpty {
                captureComposited(into: directory, name: step.value)
            }
        case "open":
            let sorted = studio.sortedConversations
            if let index = Int(step.value), sorted.indices.contains(index) { studio.selectedID = sorted[index].id }
        case "new":
            await studio.createConversation()
        case "title":
            // A conversation the person named before sending, so its title is not the cut-off prompt.
            if let id = studio.selectedID { await studio.rename(id, title: step.value) }
        case "type":
            if let id = studio.selectedID { studio.setDraft(step.value, for: id) }
        case "editImage":
            guard let conversation = studio.selected, let turn = turn(step.value, in: conversation),
                  let asset = turn.result else { return }
            await studio.chooseReference(ImageReference(asset: asset, sourceTurnID: turn.id), in: conversation.id)
        case "attach":
            // Attaches a seeded image as if the person had dropped a file named `value`.
            guard let conversation = studio.selected,
                  let source = studio.conversations.flatMap(\.turns).compactMap(\.result).first else { return }
            let named = ImageAsset(id: source.id, name: step.value, width: source.width, height: source.height)
            await studio.chooseReference(ImageReference(asset: named, sourceTurnID: nil), in: conversation.id)
        case "restore4K":
            if let conversation = studio.selected, let reference = studio.reference(for: conversation) {
                studio.restore4K(reference, in: conversation.id)
            }
        case "waitForUpscale":
            let deadline = ContinuousClock.now.advanced(by: .seconds(900))
            while let job = studio.active, step.value.isEmpty || !job.label.hasPrefix(step.value) {
                guard ContinuousClock.now < deadline else { return }
                try? await Task.sleep(for: .milliseconds(200))
            }
        case "quality":
            if let value = GenerationQuality(rawValue: step.value) { studio.quality = value }
        case "format":
            if let value = CanvasSize(rawValue: step.value) { studio.format = value }
        case "edge":
            studio.edgeOverride = Int32(step.value)
        case "style":
            if let value = CreationStyle(rawValue: step.value) { studio.style = value }
        case "send":
            if let conversation = studio.selected { studio.send(in: conversation) }
        case "prepare":
            studio.prepareModel()
        case "settingsEnd":
            // Scrolls the Settings form to its last section.
            guard let window = frontWindow, let root = window.contentView else { return }
            func scrollViews(in view: NSView) -> [NSScrollView] {
                (view as? NSScrollView).map { [$0] } ?? view.subviews.flatMap(scrollViews(in:))
            }
            for scroll in scrollViews(in: root) {
                guard let document = scroll.documentView else { continue }
                let y = document.isFlipped ? max(0, document.bounds.height - scroll.contentView.bounds.height) : 0
                scroll.contentView.scroll(to: NSPoint(x: 0, y: y))
                scroll.reflectScrolledClipView(scroll.contentView)
            }
        case "hubRecommendation":
            guard let item = studio.hubRecommendations.first(where: { $0.title.localizedCaseInsensitiveContains(step.value) }),
                  case .repository(let repo) = item.target else { return }
            studio.selectHub(repo)
        case "hubFile":
            if let file = studio.hubFiles.first(where: { $0.name.localizedCaseInsensitiveContains(step.value) }) {
                studio.inspectHubFile(file)
            }
        default:
            NotificationCenter.default.post(
                name: command,
                object: nil,
                userInfo: ["action": step.action, "value": step.value]
            )
        }
    }

    /// A turn of `conversation` by index, or `last`.
    static func turn(_ value: String, in conversation: Conversation) -> Turn? {
        if value == "last" { return conversation.turns.last }
        guard let index = Int(value), conversation.turns.indices.contains(index) else { return nil }
        return conversation.turns[index]
    }

    private static var mainWindow: NSWindow? {
        NSApp.windows.first {
            $0.isVisible && $0.canBecomeMain && $0.identifier?.rawValue.contains("Settings") != true
        }
    }

    private static func resizeMainWindow() {
        guard let value = arguments.string(forKey: "ReverrealDesignWindowSize"),
              let window = mainWindow else { return }
        let parts = value.split(separator: "x").compactMap { Double($0) }
        guard parts.count == 2 else { return }
        window.setContentSize(NSSize(width: parts[0], height: parts[1]))
        window.center()
        placeWindowsOnSharpestScreen()
    }

    /// Moves every window to the screen with the highest backing scale, so captures
    /// come out at Retina resolution even when the main display is not.
    @discardableResult
    private static func placeWindowsOnSharpestScreen() -> Bool {
        guard let screen = NSScreen.screens.max(by: { $0.backingScaleFactor < $1.backingScaleFactor }) else {
            return false
        }
        var moved = false
        for window in NSApp.windows where window.isVisible && window.sheetParent == nil && window.parent == nil
            && window.screen != screen && window.frame.width > 160 {
            let area = screen.visibleFrame
            window.setFrameOrigin(NSPoint(x: area.midX - window.frame.width / 2,
                                          y: max(area.minY, area.midY - window.frame.height / 2)))
            moved = true
        }
        return moved
    }

    private static func write(_ image: CGImage, to directory: URL, name: String) {
        let url = directory.appendingPathComponent("\(name).png".replacingOccurrences(of: "/", with: "-"))
        do {
            try NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: url)
        } catch {
            logger.error("Design capture failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// Every visible window as its own PNG, with sheets and popovers on their own.
    private static func capture(into directory: URL, name: String) {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let windows = NSApp.windows.filter { $0.isVisible && $0.frame.width > 60 && $0.frame.height > 40 }
        for (index, window) in windows.enumerated() {
            guard let image = image(of: window, drawsViews: false) else { continue }
            write(image, to: directory, name: "\(name)-\(index)")
        }
    }

    private static func image(of window: NSWindow, drawsViews: Bool) -> CGImage? {
        if !drawsViews, let composited = compositedImage(of: window), !isBlank(composited) {
            return composited
        }
        // A locked screen composites every window as a blank sheet; draw the views
        // directly then (without glass or vibrancy, but with the real layout).
        guard let frameView = window.contentView?.superview ?? window.contentView,
              let drawn = frameView.bitmapImageRepForCachingDisplay(in: frameView.bounds) else { return nil }
        frameView.cacheDisplay(in: frameView.bounds, to: drawn)
        return drawn.cgImage
    }

    /// Each top-level window with its sheets and popovers drawn on top, where they appear
    /// on screen. Popovers can reach past the window's edge; the canvas grows to fit them.
    private static func captureComposited(into directory: URL, name: String) {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let drawsViews = arguments.string(forKey: "ReverrealDesignRenderer") == "view"
        func attached(to window: NSWindow) -> [NSWindow] {
            NSApp.windows.filter { $0.isVisible && ($0.sheetParent === window || $0.parent === window) }
                .flatMap { [$0] + attached(to: $0) }
        }
        let topLevel = NSApp.windows.filter {
            $0.isVisible && $0.sheetParent == nil && $0.parent == nil && $0.frame.width > 160 && $0.frame.height > 80
        }
        for window in topLevel {
            guard let base = image(of: window, drawsViews: drawsViews) else { continue }
            let scale = CGFloat(base.width) / window.frame.width
            let children = attached(to: window)
            let bounds = children.reduce(window.frame) { $0.union($1.frame) }
            guard let context = CGContext(
                data: nil, width: Int(bounds.width * scale), height: Int(bounds.height * scale),
                bitsPerComponent: 8, bytesPerRow: 0,
                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { continue }
            func place(_ frame: NSRect) -> CGRect {
                CGRect(x: (frame.minX - bounds.minX) * scale, y: (frame.minY - bounds.minY) * scale,
                       width: frame.width * scale, height: frame.height * scale)
            }
            context.draw(base, in: place(window.frame))
            for child in children {
                guard let overlay = image(of: child, drawsViews: drawsViews) else { continue }
                context.draw(overlay, in: place(child.frame))
            }
            guard let stacked = context.makeImage() else { continue }
            let suffix = window === mainWindow ? "" : "-settings"
            write(stacked, to: directory, name: name + suffix)
        }
    }

    private static func isBlank(_ image: CGImage) -> Bool {
        let representation = NSBitmapImageRep(cgImage: image)
        guard let first = representation.colorAt(x: 0, y: 0) else { return true }
        let step = max(1, min(image.width, image.height) / 24)
        for x in stride(from: 0, to: image.width, by: step) {
            for y in stride(from: 0, to: image.height, by: step) where representation.colorAt(x: x, y: y) != first {
                return false
            }
        }
        return true
    }

    /// The window as WindowServer composites it, with real Liquid Glass, vibrancy and
    /// selection. An app may capture its own windows without Screen Recording access;
    /// the call is looked up at runtime because the SDK no longer exposes it to Swift.
    private static func compositedImage(of window: NSWindow) -> CGImage? {
        typealias Capture = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
        guard let number = UInt32(exactly: window.windowNumber),
              let handle = dlopen(nil, RTLD_NOW),
              let symbol = dlsym(handle, "CGWindowListCreateImage") else { return nil }
        let capture = unsafeBitCast(symbol, to: Capture.self)
        let includingWindow: UInt32 = 1 << 3
        let boundsIgnoreFramingAndBestResolution: UInt32 = (1 << 0) | (1 << 3)
        guard let image = capture(.null, includingWindow, number, boundsIgnoreFramingAndBestResolution)?
            .takeRetainedValue(), image.width > 1 else { return nil }
        return image
    }
}

extension DesignReview {
    /// macOS lets an app activate itself only when the person is not using another one,
    /// so a review that runs while they work would capture inactive windows. With
    /// `-ReverrealDesignForceActive YES` the front window (and its sheet) report themselves
    /// as key and main, and the app as active, so their controls draw as when focused.
    fileprivate static func drawFrontWindowAsActive() {
        func exchange(_ type: AnyClass, _ original: Selector, _ replacement: Selector) {
            guard let a = class_getInstanceMethod(type, original),
                  let b = class_getInstanceMethod(type, replacement) else { return }
            method_exchangeImplementations(a, b)
        }
        exchange(NSWindow.self, #selector(getter: NSWindow.isKeyWindow), #selector(getter: NSWindow.designReviewIsKeyWindow))
        exchange(NSWindow.self, #selector(getter: NSWindow.isMainWindow), #selector(getter: NSWindow.designReviewIsMainWindow))
        exchange(NSApplication.self, #selector(getter: NSApplication.isActive), #selector(getter: NSApplication.designReviewIsActive))
        exchange(NSApplication.self, #selector(getter: NSApplication.keyWindow), #selector(getter: NSApplication.designReviewKeyWindow))
        exchange(NSApplication.self, #selector(getter: NSApplication.mainWindow), #selector(getter: NSApplication.designReviewMainWindow))
        // Controls ask the window for these private states rather than its key status.
        for name in ["_hasActiveAppearance", "_hasActiveAppearanceIgnoringKeyFocus", "_hasKeyAppearance", "_hasMainAppearance",
                     "_hasActiveControls", "hasKeyAppearance", "_isKeyWindow", "_isKeyWindowIgnoringFocus"] {
            let selector = NSSelectorFromString(name)
            guard let method = class_getInstanceMethod(NSWindow.self, selector) else { continue }
            let block: @convention(block) (NSWindow) -> Bool = { window in
                MainActor.assumeIsolated {
                    guard let front = DesignReview.frontWindow else { return false }
                    var chain = window
                    while let parent = chain.sheetParent ?? chain.parent { chain = parent }
                    return chain === front
                }
            }
            method_setImplementation(method, imp_implementationWithBlock(block))
        }
        if let method = class_getInstanceMethod(NSApplication.self, NSSelectorFromString("_isActiveApp")) {
            let block: @convention(block) (NSApplication) -> Bool = { _ in true }
            method_setImplementation(method, imp_implementationWithBlock(block))
        }
    }

    /// The Settings window while it is open, otherwise the main window.
    static var frontWindow: NSWindow? {
        NSApp.windows.first { $0.isVisible && $0.identifier?.rawValue.contains("Settings") == true }
            ?? NSApp.windows.first { $0.isVisible && $0.canBecomeMain && $0.sheetParent == nil && $0.parent == nil }
    }

    /// Asks every window to redraw with its (possibly forced) active state.
    fileprivate static func refreshActiveAppearance() {
        guard forcesActive else { return }
        NotificationCenter.default.post(name: NSApplication.didBecomeActiveNotification, object: NSApp)
        for window in NSApp.windows where window.isVisible {
            if window.isMainWindow { NotificationCenter.default.post(name: NSWindow.didBecomeMainNotification, object: window) }
            if window.isKeyWindow { NotificationCenter.default.post(name: NSWindow.didBecomeKeyNotification, object: window) }
            func invalidate(_ view: NSView) {
                view.needsDisplay = true
                view.subviews.forEach(invalidate)
            }
            (window.contentView?.superview ?? window.contentView).map(invalidate)
        }
    }
}

extension NSWindow {
    @objc fileprivate var designReviewIsKeyWindow: Bool {
        MainActor.assumeIsolated {
            guard var key = DesignReview.frontWindow else { return false }
            while let sheet = key.attachedSheet { key = sheet }
            return self === key
        }
    }

    @objc fileprivate var designReviewIsMainWindow: Bool {
        MainActor.assumeIsolated { self === DesignReview.frontWindow }
    }
}

extension NSApplication {
    @objc fileprivate var designReviewIsActive: Bool { true }

    @objc fileprivate var designReviewKeyWindow: NSWindow? {
        MainActor.assumeIsolated {
            guard var key = DesignReview.frontWindow else { return nil }
            while let sheet = key.attachedSheet { key = sheet }
            return key
        }
    }

    @objc fileprivate var designReviewMainWindow: NSWindow? {
        MainActor.assumeIsolated { DesignReview.frontWindow }
    }
}

extension View {
    /// Lets the debug design review drive this view into a known state.
    func onDesignReviewCommand(perform action: @escaping (DesignReview.Step) -> Void) -> some View {
        onReceive(NotificationCenter.default.publisher(for: DesignReview.command)) { notification in
            guard let name = notification.userInfo?["action"] as? String else { return }
            action(DesignReview.Step(action: name, value: notification.userInfo?["value"] as? String ?? ""))
        }
    }
}

/// Reads the real model inventory, never installs or removes anything, and replays a
/// generation recorded with the same engine: its real low-resolution previews, step by
/// step, and its saved result.
private actor DesignEngine: UpscalingImageEngine {
    let real: StableDiffusionEngine
    let replays: URL
    let setup: String?
    let replay: String?
    let stop: String
    private var held: [AsyncThrowingStream<GenerationEvent, Error>.Continuation] = []
    private var heldSetup: AsyncThrowingStream<InstallationEvent, Error>.Continuation?

    init(real: StableDiffusionEngine, replays: URL, setup: String?, replay: String?, stop: String) {
        self.real = real
        self.replays = replays
        self.setup = setup
        self.replay = replay
        self.stop = stop
    }

    func inventory() async throws -> EngineInventory {
        guard setup != nil else { return try await real.inventory() }
        let catalog = StableDiffusionEngine.catalog.map {
            ManagedModelStatus(package: $0, missing: $0.resources, reclaimableBytes: 0)
        }
        return EngineInventory(installed: [], missingPreferredFiles: StableDiffusionEngine.model.requiredFiles,
                               managedModels: catalog)
    }

    func prepareModel(id: String) throws -> AsyncThrowingStream<InstallationEvent, Error> {
        let (stream, continuation) = AsyncThrowingStream<InstallationEvent, Error>.makeStream()
        continuation.yield(setup == "verifying" ? .preparing(0.64) : .downloading(0.42))
        heldSetup = continuation
        return stream
    }

    func cancelPreparation() {
        heldSetup?.finish(throwing: CancellationError())
        heldSetup = nil
    }

    func removeModel(id: String) {}

    func generate(id: UUID, request: CreationRequest, reference: CGImage?) throws
        -> AsyncThrowingStream<GenerationEvent, Error>
    {
        let folder = replays.appending(path: replay ?? "", directoryHint: .isDirectory)
        let previews = (0..<64).compactMap { index in
            Self.image(at: folder.appending(path: String(format: "preview-%03d.png", index)))
        }
        let result = Self.image(at: folder.appending(path: "result.png"))
        let steps = Int(request.options.steps)
        let label = request.reference == nil ? "Creando la imagen" : "Editando la imagen"
        let stop = self.stop
        let (stream, continuation) = AsyncThrowingStream<GenerationEvent, Error>.makeStream()
        held.append(continuation)
        Task {
            continuation.yield(.progress("Cargando el modelo", fraction: nil))
            guard stop != "loading" else { return }
            try? await Task.sleep(for: .seconds(0.6))
            continuation.yield(.progress("Preparando la descripción", fraction: nil))
            try? await Task.sleep(for: .seconds(0.4))
            let target = stop == "done" ? 1 : min(1, max(0, Double(stop) ?? 1))
            let last = Int((Double(steps) * target).rounded())
            for step in 0...max(0, last) {
                continuation.yield(.progress(label, fraction: Double(step) / Double(max(1, steps))))
                // The helper writes a preview every two steps.
                if step > 0, step % 2 == 0, previews.indices.contains(step / 2 - 1) {
                    continuation.yield(.preview(previews[step / 2 - 1]))
                }
                try? await Task.sleep(for: .seconds(0.12))
            }
            guard stop == "done", let result else { return }
            continuation.yield(.progress("Revelando la imagen", fraction: nil))
            try? await Task.sleep(for: .seconds(0.3))
            continuation.yield(.image(result))
            continuation.finish()
        }
        return stream
    }

    func upscale(id: UUID, request: CreationRequest, source: URL) async throws
        -> AsyncThrowingStream<GenerationEvent, Error>
    {
        try await real.upscale(id: id, request: request, source: source)
    }

    func cancel(_ id: UUID) async {
        held.forEach { $0.finish(throwing: CancellationError()) }
        held = []
        await real.cancel(id)
    }

    private static func image(at url: URL) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }
}
#endif

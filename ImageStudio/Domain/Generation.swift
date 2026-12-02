import CoreGraphics
import Foundation

enum CreationStyle: String, CaseIterable, Codable, Identifiable, Sendable {
    case general, photo, illustration
    var id: Self { self }

    var title: String {
        switch self {
        case .general: "General"
        case .photo: "Fotografía"
        case .illustration: "Ilustración"
        }
    }

    var symbol: String {
        switch self {
        case .general: "sparkle"
        case .photo: "camera"
        case .illustration: "paintbrush.pointed"
        }
    }
}

enum CanvasSize: String, CaseIterable, Codable, Identifiable, Sendable {
    case square, landscape, portrait, wide, tall
    var id: Self { self }
    var title: String {
        switch self {
        case .square: "Cuadrada · 1:1"
        case .landscape: "Horizontal · 4:3"
        case .portrait: "Vertical · 3:4"
        case .wide: "Panorámica · 16:9"
        case .tall: "Vertical amplia · 9:16"
        }
    }

    func pixels(edge: Int32) -> (width: Int32, height: Int32) {
        let short = edge * 3 / 4
        let wideShort = edge * 9 / 16
        switch self {
        case .square: return (edge, edge)
        case .landscape: return (edge, short)
        case .portrait: return (short, edge)
        case .wide: return (edge, wideShort)
        case .tall: return (wideShort, edge)
        }
    }
}

enum GenerationQuality: String, CaseIterable, Identifiable, Sendable {
    case draft, standard, detail

    var id: Self { self }
    var title: String {
        switch self {
        case .draft: "Borrador"
        case .standard: "Estándar"
        case .detail: "Detalle"
        }
    }

    func steps(for model: ImageModel) -> Int32 {
        switch self {
        case .draft: max(1, model.steps / 2)
        case .standard: model.steps
        case .detail: model.steps + max(1, model.steps / 2)
        }
    }
}

enum ImageSampler: String, Codable, Sendable {
    case euler, ddimTrailing, eulerTrailing, dpmTrailing, dpmKarras, uniPCTrailing
}

struct GenerationOptions: Codable, Equatable, Sendable {
    var modelID: String
    var width: Int32
    var height: Int32
    var steps: Int32
    var guidance: Float
    var shift: Float
    var sampler: ImageSampler
    var seed: UInt32
    var strength: Float
    var style: CreationStyle

    // Both native backends use a 64-pixel grid. Round up so the final crop needs no upscaling.
    var samplingCanvas: (width: Int32, height: Int32) {
        ((width + 63) / 64 * 64, (height + 63) / 64 * 64)
    }

    func finalImage(from image: CGImage) throws -> CGImage {
        let w = Int(width), h = Int(height)
        if image.width == w, image.height == h { return image }
        let canvas = samplingCanvas
        guard image.width == Int(canvas.width), image.height == Int(canvas.height),
              let crop = image.cropping(to: CGRect(x: (image.width - w) / 2, y: (image.height - h) / 2,
                                                   width: w, height: h)) else { throw StudioError.invalidImage }
        return crop
    }
}

enum ReferenceMode: String, Codable, Sendable {
    case none, imageToImage, instruction

    var creationCapability: String {
        switch self {
        case .none: "Solo creación desde texto"
        case .imageToImage: "Crea y edita con imagen de referencia"
        case .instruction: "Crea y edita con instrucciones"
        }
    }
}

struct ImageModel: Identifiable, Equatable, Sendable {
    let id: String
    let name: String
    let referenceMode: ReferenceMode
    let steps: Int32
    let guidance: Float
    let shift: Float
    let sampler: ImageSampler
    let communityRecommended: Bool
    let requiredFiles: [String]
}

struct EngineInventory: Sendable {
    let installed: [ImageModel]
    let missingPreferredFiles: [String]
    let managedModels: [ManagedModelStatus]

    init(installed: [ImageModel], missingPreferredFiles: [String], managedModels: [ManagedModelStatus] = []) {
        self.installed = installed
        self.missingPreferredFiles = missingPreferredFiles
        self.managedModels = managedModels
    }
}

struct ImageAsset: Identifiable, Codable, Equatable, Sendable {
    let id: UUID
    let name: String
    let width: Int
    let height: Int
}

struct ImageReference: Codable, Equatable, Sendable {
    let asset: ImageAsset
    let sourceTurnID: UUID?
}

/// Enlarging an existing image. For a preset, `factor` applies to the restoration pass.
struct UpscaleOptions: Codable, Equatable, Sendable {
    enum Preset: String, Codable, Sendable {
        case restore4K

        static let restore4KTitle = "Restaurar a 4K"
    }

    var modelID: String
    var factor: Int
    var preset: Preset? = nil

    static func label(factor: Int) -> String { "Ampliar ×\(factor)" }
}

struct CreationRequest: Codable, Equatable, Sendable {
    let originalPrompt: String
    let preparedPrompt: String
    let reference: ImageReference?
    let referenceMode: ReferenceMode
    let options: GenerationOptions
    /// Present when the turn enlarges `reference` instead of sampling a new image.
    /// Libraries written before upscaling existed decode it as nil.
    var upscale: UpscaleOptions? = nil
}

struct Turn: Identifiable, Codable, Equatable, Sendable {
    enum Status: String, Codable, Sendable {
        case generating, completed, cancelled, failed, interrupted
    }

    let id: UUID
    let date: Date
    let request: CreationRequest
    var status: Status
    var result: ImageAsset?
    var detail: String?
    var finishedAt: Date?
    var metalTiming: MetalGenerationTiming?
    var firstPreviewSeconds: Double?
}

struct Conversation: Identifiable, Codable, Equatable, Sendable {
    let id: UUID
    var title: String
    var updatedAt: Date
    var turns: [Turn] = []
}

/// All durations are seconds. Tensor loads can occur inside conditioning, sampling and decoding.
struct MetalGenerationTiming: Codable, Equatable, Sendable {
    var startupSeconds: Double?
    var tensorLoadSeconds: Double?
    var samplingSeconds: Double?
    var generationSeconds: Double?

    mutating func record(_ line: String, elapsed: Duration) {
        let start = "[I] generate_image "
        if line.hasPrefix(start), line.dropFirst(start.count).first?.isNumber == true {
            startupSeconds = elapsed.secondsValue
        } else if let duration = Self.seconds(in: line, after: "[I] loading tensors completed, taking ") {
            tensorLoadSeconds = (tensorLoadSeconds ?? 0) + duration
        } else if let duration = Self.seconds(in: line, after: "[I] sampling completed, taking ") {
            samplingSeconds = duration
        } else if let duration = Self.seconds(in: line, after: "[I] generate_image completed in ") {
            generationSeconds = duration
        }
    }

    private static func seconds(in line: String, after prefix: String) -> Double? {
        guard line.hasPrefix(prefix) else { return nil }
        let tail = line.dropFirst(prefix.count)
        guard let end = tail.firstIndex(of: "s"), let value = Double(tail[..<end]),
              value.isFinite, value >= 0 else { return nil }
        return value
    }
}

extension Duration {
    var secondsValue: Double {
        Double(components.seconds) + Double(components.attoseconds) / 1e18
    }
}

enum GenerationEvent: Sendable {
    case progress(String, fraction: Double?)
    case metalTiming(MetalGenerationTiming)
    case preview(CGImage)
    case image(CGImage)
}

protocol ImageGenerationEngine: Sendable {
    func inventory() async throws -> EngineInventory
    func generate(id: UUID, request: CreationRequest, reference: CGImage?) async throws
        -> AsyncThrowingStream<GenerationEvent, Error>
    func cancel(_ id: UUID) async
}

enum StudioError: LocalizedError, Equatable {
    case disconnected(String), authentication, noModel, busy, timedOut, noOutput
    case missingModel, unsupportedReference, invalidImage, insufficientMemory, diskFull
    case invalidLibrary, missingImage, generation(String)
    case invalidModelFile, downloadFailed(String), runtimeUnavailable
    case noUpscaler

    var errorDescription: String? {
        switch self {
        case .noUpscaler: "Descarga un modelo de ampliación en Modelos para ampliar imágenes."
        case .disconnected(let reason): "No se pudo conectar con Draw Things. \(reason)"
        case .authentication: "El servidor solicita su clave compartida. Introdúcela en Ajustes."
        case .noModel: "Descarga un modelo compatible en Draw Things y vuelve a comprobar."
        case .busy: "Espera a que termine la operación activa."
        case .timedOut: "El motor dejó de responder. Vuelve a intentarlo o prueba con un tamaño menor."
        case .noOutput: "El motor terminó la solicitud sin devolver una imagen."
        case .missingModel: "Falta uno de los archivos del modelo. Comprueba su estado en Modelos."
        case .unsupportedReference: "El modelo actual no admite referencias. Elige un modelo compatible en Ajustes o quita la referencia para generar desde texto."
        case .invalidImage: "El archivo no es una imagen compatible o no se pudo leer."
        case .insufficientMemory: "El motor se quedó sin memoria. Prueba con un tamaño menor o cierra otras aplicaciones."
        case .diskFull: "No hay suficiente espacio en disco. Libera espacio e inténtalo de nuevo."
        case .invalidLibrary: "No se pudo leer el historial. Los archivos siguen en la ubicación de almacenamiento."
        case .missingImage: "El archivo de imagen ya no está disponible en la biblioteca."
        case .invalidModelFile: "El archivo del modelo no pasó la verificación. Vuelve a preparar el modelo."
        case .downloadFailed(let reason): "No se pudo descargar el modelo. \(reason)"
        case .runtimeUnavailable: "Esta compilación no incluye el motor local. Vuelve a instalar Reverreal."
        case .generation(let reason): reason
        }
    }
}

enum GenerationIntent: String, Sendable {
    case automatic, create, edit
}

struct PromptPreparationService {
    static func reference(explicit: ImageReference?, latest: ImageReference?, intent: GenerationIntent, original: String)
        -> ImageReference?
    {
        switch intent {
        case .create: return nil
        case .edit: return explicit ?? latest
        case .automatic:
            if let explicit { return explicit }
            return isEditInstruction(original) ? latest : nil
        }
    }

    static func isEditInstruction(_ original: String) -> Bool {
        let words = original
            .folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
            .split(whereSeparator: { !$0.isLetter })
        let fillers: Set<Substring> = ["por", "favor", "ahora", "solo", "puedes", "podrias", "please", "now", "just", "can", "you", "could"]
        let command = words.drop(while: { fillers.contains($0) })
        let verbs: Set<Substring> = [
            "cambia", "cambialo", "cambiala", "cambiar", "modifica", "modificar", "edita", "editar",
            "ajusta", "reemplaza", "quita", "elimina", "agrega", "anade", "pon", "convierte", "manten",
            "conserva", "hazlo", "hazla", "change", "add", "remove", "replace", "edit", "keep"
        ]
        if let verb = command.first, verbs.contains(verb) { return true }
        let phrase = command.prefix(2).joined(separator: " ")
        return ["haz que", "make it", "turn it"].contains(phrase)
    }

    static func prepare(_ original: String, style: CreationStyle, reference: ImageReference?,
                        mode: ReferenceMode, priorPrompt: String?, useExactText: Bool) -> String {
        let text = original.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !useExactText else { return text }
        if reference != nil {
            if mode == .imageToImage, let priorPrompt {
                return "\(priorPrompt)\n\nModificación solicitada: \(text)"
            }
            return text
        }
        switch style {
        case .general: return text
        case .photo: return "\(text)\nEstilo visual: fotografía realista."
        case .illustration: return "\(text)\nEstilo visual: ilustración."
        }
    }
}

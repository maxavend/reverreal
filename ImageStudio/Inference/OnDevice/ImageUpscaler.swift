import Foundation

/// A model that enlarges an existing image. The bundled helper runs it in a mode of its own.
struct ImageUpscaler: Identifiable, Equatable, Sendable {
    enum Method: Equatable, Sendable {
        /// ESRGAN and MoSR weights. The image is processed in tiles at a fixed native scale,
        /// so memory stays flat and time grows with the area.
        case tiled(nativeFactor: Int)
        /// SeedVR2 one-step restoration. It accepts any integer factor and works on the
        /// whole output at once, so memory grows with the output size.
        case restoration
    }

    static let factors = [2, 4]

    let id: String
    let name: String
    let method: Method
    /// Physical memory the model needs to be offered at all.
    let minimumGibibytes: Int

    /// The longest output side this Mac should attempt with the model.
    func maximumOutputEdge(for hardware: HardwareProfile) -> Int {
        switch method {
        case .tiled: 8192
        case .restoration:
            switch hardware.gibibytes {
            case ..<24: 2048
            case ..<48: 3072
            default: 4096
            }
        }
    }

    func isSupported(on hardware: HardwareProfile) -> Bool {
        hardware.appleSilicon && hardware.metalAvailable && hardware.gibibytes >= minimumGibibytes
    }

    func guidance(for hardware: HardwareProfile) -> String {
        guard hardware.gibibytes >= minimumGibibytes else {
            return "Necesita \(minimumGibibytes) GB de memoria. Este Mac tiene \(hardware.gibibytes) GB."
        }
        let edge = maximumOutputEdge(for: hardware)
        switch method {
        case .tiled:
            return "Trabaja por teselas con poca memoria. Hasta \(edge) px por lado."
        case .restoration:
            return "Reconstruye la imagen completa en la memoria. Hasta \(edge) px por lado en este Mac."
        }
    }

    static func outputSize(of asset: ImageAsset, factor: Int) -> (width: Int, height: Int) {
        (asset.width * factor, asset.height * factor)
    }
}

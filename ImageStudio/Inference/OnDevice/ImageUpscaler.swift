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
    /// Author and license, shown next to the model. CC BY 4.0 requires the attribution.
    var credit = ""
    var license: URL? = nil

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

    struct Restoration4KPlan: Sendable {
        static let outputEdge = 3840
        static let enlargementFactor = 4

        let input: (width: Int, height: Int)
        let output: (width: Int, height: Int)
        let restorationFactor: Int

        init?(asset: ImageAsset) {
            guard asset.width > 0, asset.height > 0 else { return nil }
            let longestSide = max(asset.width, asset.height)
            let restorationEdge = Self.outputEdge / Self.enlargementFactor
            // Feed SeedVR2 as many original pixels as fit its working size. Small
            // sources can use its native enlargement; larger photos use restoration at ×1.
            let factor = [4, 2, 1].first { longestSide <= restorationEdge / $0 } ?? 1
            self.restorationFactor = factor

            func size(longEdge: Int) -> (width: Int, height: Int) {
                let scale = Double(longEdge) / Double(longestSide)
                return (max(1, Int((Double(asset.width) * scale).rounded())),
                        max(1, Int((Double(asset.height) * scale).rounded())))
            }
            self.input = size(longEdge: restorationEdge / factor)
            self.output = size(longEdge: Self.outputEdge)
        }
    }

    static func outputSize(of asset: ImageAsset, factor: Int) -> (width: Int, height: Int) {
        (asset.width * factor, asset.height * factor)
    }
}

import Foundation
import Metal

struct HardwareProfile: Sendable {
    let memory: UInt64
    let appleSilicon: Bool
    var metalWorkingSet: UInt64? = nil
    var chipName: String? = nil
    var metalAvailable = true

    static var current: Self {
        #if arch(arm64)
        let appleSilicon = true
        #else
        let appleSilicon = false
        #endif
        let device = MTLCreateSystemDefaultDevice()
        return Self(memory: ProcessInfo.processInfo.physicalMemory, appleSilicon: appleSilicon,
                    metalWorkingSet: device?.recommendedMaxWorkingSetSize, chipName: device?.name,
                    metalAvailable: device != nil)
    }

    var gibibytes: Int { Int(memory / (1024 * 1024 * 1024)) }
    var defaultEdge: Int32 { gibibytes <= 16 ? 512 : 768 }
}

enum ModelRegistry {
    static let preferredID = "flux_3_klein_i4x.ckpt"

    private struct Spec: Decodable {
        let name: String
        let file: String
        let version: String
        let modifier: String?
        let textEncoder: String?
        let autoencoder: String?
        let clipEncoder: String?
        let imageEncoder: String?
        let t5Encoder: String?
        let diffusionMapping: String?
        let additionalClipEncoders: [String]?
        let stageModels: [String]?
        let remoteApiModelConfig: Remote?

        struct Remote: Decodable {}

        var supportedModel: ImageModel? {
            guard remoteApiModelConfig == nil, modifier == nil || modifier == "none" || modifier == "kontext"
            else { return nil }
            let parameters: (ReferenceMode, Int32, Float, Float, ImageSampler)
            switch version {
            case "flux3_5b":
                let base = file.contains("_base_")
                parameters = (.instruction, base ? 50 : 16, base ? 4 : 1, 16, .ddimTrailing)
            case "flux2_4b", "flux2_9b":
                let base = file.contains("_base_")
                parameters = (.instruction, base ? 24 : 4, base ? 4 : 1, 3, .eulerTrailing)
            case "zImage", "z_image":
                let turbo = file.localizedCaseInsensitiveContains("turbo")
                parameters = (.imageToImage, turbo ? 8 : 28, turbo ? 1 : 4, 3, .uniPCTrailing)
            case "sdxl_base", "sdxlBase", "sdxl_base_v0.9", "v1":
                let turbo = file.localizedCaseInsensitiveContains("turbo")
                parameters = (.imageToImage, turbo ? 4 : 24, turbo ? 1 : 5, 1, .dpmKarras)
            default:
                return nil
            }
            let mainFiles = [
                file, textEncoder ?? (version == "v1" ? "clip_vit_l14_f16.ckpt" : "open_clip_vit_h14_f16.ckpt"),
                autoencoder ?? "vae_ft_mse_840000_f16.ckpt"
            ]
            let optionalFiles = [clipEncoder, imageEncoder, t5Encoder, diffusionMapping].compactMap { $0 }
            let files = mainFiles + optionalFiles + (additionalClipEncoders ?? []) + (stageModels ?? [])
            return ImageModel(
                id: file, name: name, referenceMode: parameters.0, steps: parameters.1,
                guidance: parameters.2, shift: parameters.3, sampler: parameters.4,
                communityRecommended: file == ModelRegistry.preferredID, requiredFiles: Array(Set(files)).sorted()
            )
        }
    }

    static func inventorySpecs(from data: Data) -> [ImageModel] {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        return ((try? decoder.decode([Spec].self, from: data)) ?? []).compactMap(\.supportedModel)
    }

    static func recommend(_ models: [ImageModel], hardware: HardwareProfile) -> ImageModel? {
        if hardware.appleSilicon, hardware.gibibytes >= 16,
           let klein = models.first(where: \.communityRecommended) {
            return klein
        }
        return models.first { $0.id.contains("flux_2_klein_4b_q6p") }
            ?? models.first { $0.id.contains("turbo") }
            ?? models.first
    }
}

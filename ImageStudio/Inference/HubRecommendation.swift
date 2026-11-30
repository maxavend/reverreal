import Foundation

/// Only suggest exact artifacts with a known execution path in Reverreal.
struct HubRecommendation: Identifiable {
    enum Target: Hashable {
        case managed(String)
        case repository(HubRepository)
    }

    let title: String
    let reason: String
    let capability: String
    let sourceRepositoryID: String
    let target: Target
    var id: Target { target }

    private static let checkpoints: [(title: String, file: HubModelFile)] = [
        ("DreamShaper 6.31", HubModelFile(
            repository: "Lykon/DreamShaper", revision: "228d79cb20811466f5c5710aa91f05dabd0b8a14",
            name: "DreamShaper_6.31_BakedVae_pruned.safetensors", bytes: 2_132_625_894,
            sha256: "853e7e85c46be9ad4815666cd335545df32dab5e0d22afe5ccc6ad9bda834b52", architecture: .sd1
        )),
        ("Stable Diffusion XL Base 1.0", HubModelFile(
            repository: "stabilityai/stable-diffusion-xl-base-1.0", revision: "462165984030d82259a11f4367a4eed129e94a7b",
            name: "sd_xl_base_1.0.safetensors", bytes: 6_938_078_334,
            sha256: "31e35c80fc4829d14f90153f4c74cd59c90b779f6afe05a74cd6120b893f7e5b", architecture: .sdxl
        ))
    ]

    static func ranked(for hardware: HardwareProfile, freeDisk: Int64?, inventory: [ManagedModelStatus],
                       memoryConstrained: Bool) -> [Self] {
        guard hardware.appleSilicon, hardware.metalAvailable else { return [] }
        var candidates: [(item: Self, installed: Bool, tight: Bool, preference: Int)] = []
        for (title, file) in checkpoints {
            guard let bytes = file.bytes, let digest = file.sha256 else { continue }
            let installed = inventory.first { $0.id == ImportedCheckpointStore.prefix + digest && $0.installed }
            let estimate = HuggingFaceCatalog.estimatedMemoryGiB(bytes: bytes, architecture: file.architecture)
            let assessment = HuggingFaceCatalog.assessment(for: file, hardware: hardware, availableDisk: freeDisk)
            guard installed != nil || assessment.canDownload, hardware.gibibytes >= estimate else { continue }
            let repo = HubRepository(id: file.repository, revision: file.revision, filename: file.name)
            let target: Target = installed.map { .managed($0.id) } ?? .repository(repo)
            let tight = estimate * 5 > hardware.gibibytes * 4 || (memoryConstrained && file.architecture == .sdxl)
                || HuggingFaceCatalog.exceedsMetalBudget(bytes: bytes, architecture: file.architecture, hardware: hardware)
            let reason = "A 512 px se estiman \(estimate) GiB de RAM."
            candidates.append((Self(title: title, reason: reason, capability: ReferenceMode.none.creationCapability,
                                    sourceRepositoryID: file.repository, target: target), installed != nil, tight, file.architecture == .sd1 ? 0 : 3))
        }

        // The managed bundles were exercised with 16 GiB. Below that, keep them available
        // in the manager but do not promise a good experience on the discovery screen.
        if hardware.gibibytes >= 16 {
            for status in inventory where !status.package.isImported {
                guard status.installed || status.downloadBytes == 0 || freeDisk.map({ $0 >= status.downloadBytes + 300_000_000 }) != false
                else { continue }
                let model = status.package.model
                let light = model.id == StableDiffusionEngine.lighterModelID
                let preferLight = memoryConstrained || hardware.gibibytes < 24
                let reason = light ? "Pesos más ligeros. Probado en un M5 de 16 GB." : "Generación y edición probadas en un M5 de 16 GB."
                let item = Self(title: status.package.label, reason: reason, capability: model.referenceMode.creationCapability,
                                sourceRepositoryID: "leejet/flux-3-image-klein-GGUF", target: .managed(model.id))
                candidates.append((item, status.installed, memoryConstrained, light == preferLight ? 1 : 2))
            }
        }
        return candidates.sorted { lhs, rhs in
            if lhs.tight != rhs.tight { return !lhs.tight }
            if lhs.installed != rhs.installed { return lhs.installed }
            return lhs.preference < rhs.preference
        }.map(\.item)
    }
}

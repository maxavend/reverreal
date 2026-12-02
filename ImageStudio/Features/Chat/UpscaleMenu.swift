import SwiftUI

/// One way to enlarge an image: an installed upscaler and a factor.
struct UpscaleChoice: Identifiable {
    let status: ManagedModelStatus
    let upscaler: ImageUpscaler
    let factor: Int
    let size: (width: Int, height: Int)
    /// Why this choice cannot run on this image and Mac, or nil.
    let blocker: String?

    var id: String { "\(status.id)-\(factor)" }
    var title: String { StudioModel.upscaleTitle(for: upscaler, factor: factor) }
    var summary: String { blocker ?? "\(size.width) × \(size.height) px" }
}

extension StudioModel {
    /// Every factor of every installed upscaler, in catalog order.
    func upscaleChoices(for asset: ImageAsset) -> [UpscaleChoice] {
        upscalers.filter(\.installed).flatMap { status -> [UpscaleChoice] in
            guard let upscaler = status.package.upscaler else { return [] }
            return ImageUpscaler.factors.map { factor in
                UpscaleChoice(status: status, upscaler: upscaler, factor: factor,
                              size: ImageUpscaler.outputSize(of: asset, factor: factor),
                              blocker: upscaleBlocker(asset, status: status, factor: factor))
            }
        }
    }
}

/// Enlarges or restores an image. A model that is not installed points to Modelos,
/// where its download shows progress and can be cancelled, instead of starting a
/// multi-gigabyte transfer from a menu.
struct UpscaleMenu: View {
    let studio: StudioModel
    let reference: ImageReference
    let conversation: UUID
    /// Runs before the enlargement starts or Modelos opens, so a sheet can close first.
    var leave: () -> Void = {}

    var body: some View {
        Menu("Mejorar", systemImage: "arrow.up.left.and.arrow.down.right") {
            restoration4KAction
            Divider()
            ForEach(studio.upscalers) { status in
                Section(status.package.label) {
                    if status.installed {
                        ForEach(studio.upscaleChoices(for: reference.asset).filter { $0.status.id == status.id }) { choice in
                            Button {
                                leave()
                                studio.upscale(reference, in: conversation, modelID: choice.status.id, factor: choice.factor)
                            } label: {
                                Text("\(choice.title) · \(choice.summary)")
                            }
                            .disabled(choice.blocker != nil || !studio.canChangeModels)
                        }
                    } else {
                        Button {
                            leave()
                            studio.showsModels = true
                        } label: {
                            Text(downloadLabel(for: status))
                        }
                    }
                }
            }
        }
        .menuStyle(.button)
        .disabled(!studio.canUpscale || studio.upscalers.isEmpty)
        .accessibilityLabel("Mejorar imagen")
        .help("Ampliar o restaurar esta imagen")
    }

    @ViewBuilder private var restoration4KAction: some View {
        if let plan = ImageUpscaler.Restoration4KPlan(asset: reference.asset) {
            let blocker = studio.restoration4KBlocker
            let dimensions = "\(plan.output.width) × \(plan.output.height) px"
            Button {
                leave()
                studio.restore4K(reference, in: conversation)
            } label: {
                Label("\(UpscaleOptions.Preset.restore4KTitle) · \(dimensions)", systemImage: "sparkles")
            }
            .disabled(blocker != nil || !studio.canChangeModels || studio.isChangingReference)
            if let blocker {
                if studio.restoration4KModels.contains(where: { !$0.installed }) {
                    Button("Preparar modelos para 4K…") {
                        leave()
                        studio.showsModels = true
                    }
                } else {
                    Text(blocker)
                }
            }
        }
    }

    private func downloadLabel(for status: ManagedModelStatus) -> String {
        if status.downloadBytes == 0 { return "Verificar \(status.package.model.name) en Modelos…" }
        let size = ByteCountFormatter.string(fromByteCount: status.downloadBytes, countStyle: .file)
        return "Descargar \(status.package.model.name) en Modelos… (\(size))"
    }
}

import SwiftUI

struct ManagedSetupView: View {
    let studio: StudioModel
    var showsHub = true

    var body: some View {
        if let progress = studio.installation {
            ModelPreparationProgress(progress: progress, cancel: studio.cancelModelPreparation)
        } else {
            switch studio.connection {
            case .checking:
                ProgressView("Comprobando los archivos del modelo").controlSize(.small)
            case .ready:
                Label("Modelo listo para generar", systemImage: "checkmark.circle")
                    .foregroundStyle(StudioPalette.accent)
                if let model = studio.currentModel {
                    LabeledContent("Modelo", value: model.name)
                }
            case .needsModel:
                setup
            case .unavailable(let reason):
                Label("Motor local no disponible", systemImage: "exclamationmark.triangle")
                    .font(.headline)
                Text(reason).foregroundStyle(StudioPalette.mutedInk).fixedSize(horizontal: false, vertical: true)
                Button("Volver a comprobar") { Task { await studio.refresh() } }
            }
        }
    }

    private var setup: some View {
        let assessment = studio.managedModels.first.map { studio.managedAssessment(for: $0) }
        return Group {
            Text("Prepara el modelo local").font(.headline).accessibilityAddTraits(.isHeader)
            Text("Reverreal descargará \(studio.managedModelSize) para crear y editar imágenes en este Mac. Luego podrás trabajar sin conexión.")
                .foregroundStyle(StudioPalette.mutedInk)
                .fixedSize(horizontal: false, vertical: true)
            if let assessment {
                Text(assessment.summary)
                    .font(.caption)
                    .foregroundStyle(StudioPalette.mutedInk)
                    .fixedSize(horizontal: false, vertical: true)
            }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) { setupActions(canDownload: assessment?.canDownload != false) }
                VStack(alignment: .leading, spacing: 8) { setupActions(canDownload: assessment?.canDownload != false) }
            }
            if showsHub { HubBrowserButton(studio: studio, completionTitle: "Volver al chat") }
            if let error = studio.modelError {
                Label(error.reason, systemImage: "exclamationmark.triangle")
                    .font(.callout)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
        }
    }

    @ViewBuilder private func setupActions(canDownload: Bool) -> some View {
        Button(studio.installationPaused ? "Continuar preparación" : "Descargar modelo") {
            studio.prepareModel()
        }
        .buttonStyle(.borderedProminent)
        .tint(StudioPalette.controlAccent)
        .disabled(!studio.canChangeModels || !canDownload)
        .accessibilityIdentifier("prepareModel")
        if let url = URL(string: "https://huggingface.co/black-forest-labs/flux-3-image-klein/blob/main/LICENSE.md") {
            StudioLink("Licencia del modelo", destination: url)
        }
    }
}

struct ModelPreparationProgress: View {
    let progress: InstallationEvent
    let cancel: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            switch progress {
            case .downloading(let fraction):
                ProgressView("Descargando el modelo", value: min(1, max(0, fraction)))
            case .preparing(let fraction):
                if fraction == 0 { ProgressView("Preparando los archivos") }
                else { ProgressView("Verificando los archivos", value: min(1, max(0, fraction))) }
            }
            Button("Cancelar preparación", action: cancel)
                .tint(StudioPalette.accent)
        }
        .controlSize(.small)
        .tint(StudioPalette.accent)
    }
}

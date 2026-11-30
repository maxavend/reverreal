import AppKit
import SwiftUI

struct ConnectionView: View {
    let studio: StudioModel

    var body: some View {
        if studio.managesModels {
            ManagedSetupView(studio: studio)
        } else {
            legacyConnection
        }
    }

    @ViewBuilder private var legacyConnection: some View {
        switch studio.connection {
        case .ready:
            LabeledContent("Conectado a Draw Things", value: "Este Mac")
            if let model = studio.currentModel {
                LabeledContent("Modelo activo", value: model.name)
            }
            if !studio.missingPreferredFiles.isEmpty {
                Text("Para usar FLUX.3 Klein (4-bit S), descárgalo en Draw Things y comprueba de nuevo.")
                    .foregroundStyle(StudioPalette.mutedInk)
            }
            actions
        case .checking:
            ProgressView("Buscando Draw Things en este Mac")
                .controlSize(.small)
        case .needsModel:
            Label("Descarga un modelo en Draw Things", systemImage: "arrow.down.circle")
                .font(.headline)
            Text(recommendation)
                .foregroundStyle(StudioPalette.mutedInk)
                .fixedSize(horizontal: false, vertical: true)
            actions
        case .unavailable(let reason):
            Label("Conecta Draw Things", systemImage: "cpu")
                .font(.headline)
            Text(reason)
                .foregroundStyle(StudioPalette.mutedInk)
                .fixedSize(horizontal: false, vertical: true)
            Text("En la configuración de Draw Things, busca «Servidor API» y habilita gRPC. Si el puerto es distinto, cámbialo en Ajustes de Reverreal.")
                .foregroundStyle(StudioPalette.mutedInk)
                .fixedSize(horizontal: false, vertical: true)
            actions
        }
    }

    private var recommendation: String {
        if studio.hardware.appleSilicon, studio.hardware.gibibytes >= 16 {
            return "Para los \(studio.hardware.gibibytes) GB de este Mac, empieza con FLUX.3 Klein (4-bit S). Cuando acabe la descarga en Draw Things, vuelve a comprobar."
        }
        return "Empieza con una variante compacta de FLUX.2 Klein o Z Image Turbo. Cuando acabe la descarga en Draw Things, vuelve a comprobar."
    }

    private var actions: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) { connectionActions }
            VStack(alignment: .leading, spacing: 8) { connectionActions }
        }
        .controlSize(.regular)
    }

    @ViewBuilder private var connectionActions: some View {
        if let drawThings = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.liuliu.draw-things") {
            Button("Abrir Draw Things") { NSWorkspace.shared.open(drawThings) }
        } else if let url = URL(string: "https://drawthings.ai/downloads/") {
            StudioLink("Obtener Draw Things", destination: url)
        }
        Button("Comprobar conexión") { Task { await studio.refresh() } }
            .disabled(studio.engineBusy)
            .accessibilityIdentifier("checkConnection")
        SettingsLink { Text("Ajustes…") }
    }
}

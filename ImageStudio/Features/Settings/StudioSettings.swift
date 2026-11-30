import AppKit
import SwiftUI

struct StudioSettings: View {
    @Bindable var studio: StudioModel
    @State private var port = ""
    @State private var sharedSecret = ""
    @State private var configuring = false

    var body: some View {
        Form {
            Section("Motor local") {
                if !studio.managesModels { ConnectionView(studio: studio) }
                LabeledContent("Memoria física") {
                    Text("\(studio.hardware.gibibytes) GB").monospacedDigit()
                }
                if studio.memoryPressure.contains(.warning) || studio.memoryPressure.contains(.critical) {
                    Label("macOS indica presión de memoria", systemImage: "exclamationmark.triangle")
                        .foregroundStyle(StudioPalette.mutedInk)
                }
            }
            .listRowBackground(StudioPalette.surface)
            if studio.managesModels {
                Section("Modelos compatibles") { ManagedModelsSection(studio: studio, groupsRows: false) }
                    .listRowBackground(StudioPalette.surface)
            }
            if !studio.models.isEmpty {
                Section("Generación") {
                    GenerationControls(studio: studio)
                    Toggle("Enviar el texto tal como lo escribo", isOn: $studio.useExactText)
                }
                .listRowBackground(StudioPalette.surface)
            }
            if !studio.managesModels {
                Section("Conexión avanzada") {
                    LabeledContent("Dirección", value: "127.0.0.1")
                    TextField("Puerto gRPC", text: $port)
                    SecureField("Clave compartida (opcional)", text: $sharedSecret)
                    Text("La clave se mantiene en memoria durante esta sesión.")
                        .font(.caption).foregroundStyle(StudioPalette.mutedInk)
                    Button("Aplicar y comprobar") {
                        guard let value = Int(port) else { return }
                        configuring = true
                        Task {
                            await studio.configure(port: value, sharedSecret: sharedSecret)
                            configuring = false
                        }
                    }
                    .disabled(configuring || studio.connection == .checking || studio.engineBusy
                              || !(1...65535).contains(Int(port) ?? 0))
                }
                .listRowBackground(StudioPalette.surface)
            }
            Section("Almacenamiento") {
                if let used = studio.storageUsage {
                    LabeledContent("Imágenes guardadas") {
                        Text(ByteCountFormatter.string(fromByteCount: used, countStyle: .file)).monospacedDigit()
                    }
                }
                HStack {
                    Button("Mostrar en Finder") { NSWorkspace.shared.activateFileViewerSelecting([studio.store.root]) }
                    Button("Actualizar tamaño") { Task { await studio.updateStorage() } }
                }
                .disabled(!studio.isLibraryOpen)
            }
            .listRowBackground(StudioPalette.surface)
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
        .background(StudioPalette.canvas)
        .frame(width: 540, height: 510)
        .task {
            port = String(studio.port)
            if studio.isLibraryOpen { await studio.updateStorage() }
        }
    }
}

struct GenerationControls: View {
    @Bindable var studio: StudioModel

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Calidad").font(.subheadline.weight(.semibold))
                Picker("Calidad", selection: $studio.quality) {
                    ForEach(GenerationQuality.allCases) { quality in
                        Text(quality.title).tag(quality)
                    }
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .controlSize(.large)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("generationQuality")
            }
            VStack(alignment: .leading, spacing: 8) {
                LabeledContent("Lado mayor") {
                    Picker("Lado mayor", selection: $studio.edgeOverride) {
                        Text("Automático (\(studio.automaticEdge) px)").tag(Int32?.none)
                        ForEach([512, 768, 1024] as [Int32], id: \.self) { edge in
                            Text("\(edge) px").tag(Optional(edge))
                        }
                    }
                    .accessibilityIdentifier("generationEdge")
                    .labelsHidden()
                }
                LabeledContent("Proporción") {
                    Picker("Proporción", selection: $studio.format) {
                        ForEach(CanvasSize.allCases) { format in Text(format.title).tag(format) }
                    }
                    .accessibilityIdentifier("generationRatio")
                    .labelsHidden()
                }
            }
            LabeledContent("Modelo") {
                if studio.models.count > 1 {
                    Picker("Modelo", selection: Binding(get: { studio.modelID }, set: { id in
                        if let id { studio.useModel(id: id) }
                    })) {
                        ForEach(studio.models) { model in Text(model.name).tag(Optional(model.id)) }
                    }
                    .labelsHidden()
                    .disabled(!studio.canChangeModels)
                } else {
                    Text(studio.currentModel?.name ?? "Sin modelo preparado")
                        .multilineTextAlignment(.trailing)
                }
            }
            VStack(alignment: .leading, spacing: 10) {
                Divider()
                LabeledContent("Salida") {
                    let pixels = studio.outputPixels
                    let dimensions = "\(pixels.width) × \(pixels.height) px"
                    if let model = studio.currentModel {
                        Text("\(dimensions) · \(studio.quality.steps(for: model)) pasos")
                    } else {
                        Text(dimensions)
                    }
                }
                .monospacedDigit()
                .font(.callout.weight(.medium))
                .accessibilityIdentifier("generationOutput")
            }
        }
    }
}

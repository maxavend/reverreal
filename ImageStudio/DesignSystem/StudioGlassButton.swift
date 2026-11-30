// Adapted from Comando's GlassCircleButtonStyle under the MIT License.
import SwiftUI

struct StudioGlassButton: ButtonStyle {
    enum Role { case standard, send }
    var role: Role = .standard
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .labelStyle(.iconOnly)
            .font(.system(size: 15, weight: .semibold))
            .foregroundStyle(isEnabled ? foreground : StudioPalette.mutedInk)
            .frame(width: StudioMetrics.controlSize, height: StudioMetrics.controlSize)
            .contentShape(.circle)
            .glassEffect(glass, in: .circle)
    }

    private var foreground: Color {
        switch role {
        case .standard: StudioPalette.ink
        case .send: StudioPalette.graphite
        }
    }

    private var glass: Glass {
        if isEnabled, role == .send {
            return .regular.tint(StudioPalette.solar).interactive()
        }
        let material = Glass.regular.tint(StudioPalette.surface.opacity(0.28))
        return isEnabled ? material.interactive() : material
    }
}

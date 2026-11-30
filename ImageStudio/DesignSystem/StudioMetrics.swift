import SwiftUI

// Conversation geometry follows Comando's transcript, composer and sidebar patterns.
enum StudioMetrics {
    static let maximumContentWidth: CGFloat = 760
    static let contentInset: CGFloat = 24
    static let spacing: CGFloat = 8
    static let exchangeSpacing: CGFloat = 24
    static let corner: CGFloat = 16
    static let controlSize: CGFloat = 36
    static let maximumArtworkEdge: CGFloat = 430
}

struct StudioSheetHeader<Actions: View>: View {
    let title: LocalizedStringKey
    let closeLabel: LocalizedStringKey
    let dismiss: () -> Void
    @ViewBuilder var actions: () -> Actions

    var body: some View {
        HStack(spacing: 10) {
            Text(title)
                .font(.title2.weight(.semibold))
                .foregroundStyle(StudioPalette.ink)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 8)
            actions()
            Button(closeLabel, systemImage: "xmark", action: dismiss)
                .labelStyle(.iconOnly)
                .buttonStyle(.glass)
                .buttonBorderShape(.circle)
                .tint(StudioPalette.mutedInk)
                .help(closeLabel)
                .keyboardShortcut(.cancelAction)
        }
    }
}

struct StudioItemButton: ButtonStyle {
    var corner: CGFloat = 8
    var selected = false
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        Item(label: configuration.label, corner: corner, selected: selected,
             pressed: configuration.isPressed, enabled: isEnabled)
    }

    private struct Item: View {
        let label: ButtonStyleConfiguration.Label
        let corner: CGFloat
        let selected: Bool
        let pressed: Bool
        let enabled: Bool
        @Environment(\.isFocused) private var focused
        @Environment(\.accessibilityShowBorders) private var showBorders
        @State private var hovered = false

        var body: some View {
            let highlighted = enabled && (pressed || hovered || focused)
            label
                .background {
                    RoundedRectangle(cornerRadius: corner)
                        .fill(StudioPalette.accent.opacity(selected ? 0.14 : 0))
                }
                .overlay {
                    RoundedRectangle(cornerRadius: corner)
                        .strokeBorder(highlighted ? StudioPalette.accent : (showBorders ? StudioPalette.mutedInk : .clear),
                                      lineWidth: pressed || focused ? 2 : 1)
                        .allowsHitTesting(false)
                }
                .onHover { hovered = $0 }
        }
    }
}

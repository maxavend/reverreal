import SwiftUI

struct GenerationStatusText: View {
    let label: String
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if reduceMotion {
            Text(label)
                .contentTransition(.identity)
        } else {
            ZStack(alignment: .leading) {
                Text(label)
                    .id(label)
                    .transition(.asymmetric(
                        insertion: StatusTextOffset.transition(from: 4).animation(Self.motion.delay(Self.duration)),
                        removal: StatusTextOffset.transition(from: -4).animation(Self.motion)
                    ))
            }
            .animation(Self.motion, value: label)
        }
    }

    private static let duration = 0.15
    private static let motion = Animation.easeInOut(duration: duration)
}

private struct StatusTextOffset: ViewModifier {
    let offset: CGFloat

    func body(content: Content) -> some View {
        content
            .opacity(offset == 0 ? 1 : 0)
            .blur(radius: abs(offset) / 2)
            .offset(y: offset)
    }

    static func transition(from offset: CGFloat) -> AnyTransition {
        .modifier(active: Self(offset: offset), identity: Self(offset: 0))
    }
}

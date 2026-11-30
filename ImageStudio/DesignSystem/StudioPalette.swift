import SwiftUI

enum StudioPalette {
    static let canvas = Color("StudioCanvas")
    static let surface = Color("StudioSurface")
    static let prompt = Color("StudioPrompt")
    static let ink = Color("StudioInk")
    static let mutedInk = Color("StudioMutedInk")
    static let divider = Color("StudioDivider")
    static let accent = Color("StudioAccent")
    static let controlAccent = Color("AccentColor")

    static let solar = Color(red: 198 / 255, green: 146 / 255, blue: 85 / 255)
    static let graphite = Color(white: 36 / 255)
}

struct StudioLink: View {
    let title: LocalizedStringKey
    let destination: URL

    init(_ title: LocalizedStringKey, destination: URL) {
        self.title = title
        self.destination = destination
    }

    var body: some View {
        Link(destination: destination) {
            Text(title)
                .underline()
                .foregroundStyle(StudioPalette.accent)
        }
    }
}

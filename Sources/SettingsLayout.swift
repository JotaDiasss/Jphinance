import SwiftUI

struct SettingsCard<Content: View>: View {
    let title: String
    let icon: String
    let content: Content

    init(_ title: String, icon: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.icon = icon
        self.content = content()
    }

    var body: some View {
        Panel(fillHeight: true) {
            Label {
                Text(title)
            } icon: {
                Image(systemName: icon).foregroundStyle(Color.mintLeaf)
            }
            .font(.title3.bold())
            .accessibilityAddTraits(.isHeader)
            content
        }
    }
}

struct SettingsActions<Content: View>: View {
    let content: Content

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(minimum: 145, maximum: 190), spacing: 8), count: 2),
                  alignment: .leading, spacing: 8) {
            content
        }
        .frame(maxWidth: 388, alignment: .leading)
        .buttonStyle(SettingsButtonStyle())
    }
}

struct SettingsButtonStyle: ButtonStyle {
    var primary = false
    @Environment(\.isEnabled) private var enabled
    @Environment(\.colorScheme) private var colorScheme
    @State private var hovering = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .semibold))
            .multilineTextAlignment(.center)
            .lineLimit(2)
            .foregroundStyle(primary ? (colorScheme == .dark ? Color.carbon : .white) : Color.primary)
            .padding(.horizontal, 8)
            .frame(maxWidth: .infinity)
            .frame(height: 38)
            .background(
                primary ? Color.mintLeaf : Color.primary.opacity(hovering ? 0.13 : 0.07),
                in: RoundedRectangle(cornerRadius: 9)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 9)
                    .strokeBorder(Color.primary.opacity(!primary && hovering ? 0.16 : 0.07))
                    .allowsHitTesting(false)
            }
            .contentShape(RoundedRectangle(cornerRadius: 9))
            .onHover { hovering = $0 }
            .opacity(enabled ? (configuration.isPressed ? 0.78 : 1) : 0.45)
    }
}

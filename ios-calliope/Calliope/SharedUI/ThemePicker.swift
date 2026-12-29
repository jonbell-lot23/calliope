import SwiftUI

/// Settings: the colour themes as small swatches of their own paper and accent. The change shows at once.
struct ThemePicker: View {
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        LabeledContent("Colour") {
            HStack(spacing: 14) {
                ForEach(ColourTheme.allCases) { swatch($0) }
            }
        }
    }

    private func swatch(_ t: ColourTheme) -> some View {
        let on = ThemeChoice.shared.theme == t
        let c = t.colours
        return Button { ThemeChoice.shared.choose(t) } label: {
            VStack(spacing: 5) {
                Text("Aa").font(.system(size: 17, weight: .semibold, design: .serif))
                    .foregroundStyle(color(c.accent))
                    .frame(width: 54, height: 36)
                    .background(color(c.paper), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .strokeBorder(on ? color(c.accent) : Color.primary.opacity(0.15), lineWidth: on ? 2 : 1))
                Text(t.title).font(.caption2.weight(on ? .semibold : .regular))
                    .foregroundStyle(on ? Color.primary : .secondary).lineLimit(1).fixedSize()
            }
            .contentShape(Rectangle())
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(t.title)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func color(_ p: ColourTheme.Pair) -> Color {
        let c = scheme == .dark ? p.dark : p.light
        return Color(red: c.r, green: c.g, blue: c.b)
    }
}

/// The accent for every control in a window, following the chosen theme.
struct ThemeTint: ViewModifier {
    func body(content: Content) -> some View { content.tint(Theme.accent) }
}

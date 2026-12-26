import SwiftUI

/// The app's only source of colours, type sizes and radii (ADR-020). Views name a role
/// and never a number, so the redesign can change a role once for the whole app.
enum AtelierPalette {
    static let background = Color(red: 0.062, green: 0.075, blue: 0.09)
    static let panel = Color(red: 0.092, green: 0.108, blue: 0.126)
    static let raised = Color(red: 0.135, green: 0.153, blue: 0.174)
    static let line = Color.white.opacity(0.07)
    /// Subtle surfaces on top of a panel: raised (`fill`) or recessed (`well`).
    static let fill = Color.white.opacity(0.06)
    static let fillStrong = Color.white.opacity(0.12)
    static let well = Color.black.opacity(0.18)
    /// Behind text that lies on a photo.
    static let scrim = Color.black.opacity(0.72)

    /// Text, from most to least prominent.
    static let ink = Color.white.opacity(0.9)
    static let inkSoft = Color.white.opacity(0.7)
    static let muted = Color(red: 0.55, green: 0.60, blue: 0.65)

    /// Selected or changed by the user.
    static let accent = Color(red: 0.78, green: 0.88, blue: 0.58)
    static let attention = Color.orange.opacity(0.9)
    static let danger = Color.red.opacity(0.9)
}

enum AtelierRadius {
    static let small: CGFloat = 4
    static let medium: CGFloat = 6
}

enum AtelierTextSize: CGFloat {
    case micro = 8
    case caption = 9
    case label = 10
    case body = 11
    case heading = 12
    case title = 15
    case display = 20
    /// Decorative symbols, not text.
    case icon = 26
    case hero = 39
}

extension Font {
    static func atelier(_ size: AtelierTextSize, weight: Font.Weight = .regular,
                        design: Font.Design = .default) -> Font {
        .system(size: size.rawValue, weight: weight, design: design)
    }
}

extension View {
    /// Explanatory text below a heading or control.
    func hintText() -> some View {
        font(.atelier(.caption)).foregroundColor(AtelierPalette.muted)
            .lineSpacing(3).fixedSize(horizontal: false, vertical: true)
    }
}

import SwiftUI

/// The app's only source of colours, type sizes and radii (ADR-020). Views name a role
/// and never a number, so the redesign can change a role once for the whole app.
/// The new interface (ADR-021) uses a neutral grey room, so the surroundings do not
/// tint how colours look, and larger text. The previous one keeps its appearance.
enum AtelierTheme {
    case classic, workspace
    /// Set by `InterfaceStore` only; the whole window is rebuilt when it changes.
    static var current = AtelierTheme.classic
    static var isWorkspace: Bool { current == .workspace }
    static var increasesContrast: Bool { NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast }
    /// Short enough never to be waited for; none when the user asked for less motion.
    static var motion: Animation? {
        NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? nil : .easeOut(duration: 0.16)
    }
    /// Distance between the rows of a panel.
    static func spacing(_ classic: CGFloat) -> CGFloat { isWorkspace ? 4 : classic }
    /// The default to compare a slider with. The previous interface compares with zero.
    static func neutral(_ value: Double) -> Double? { isWorkspace ? value : nil }
}

enum AtelierPalette {
    static var background: Color { AtelierTheme.current == .classic ? classicBackground : neutralBackground }
    static var panel: Color { AtelierTheme.current == .classic ? classicPanel : neutralPanel }
    /// Navigation around the work: darker than the settings panel, so that the photo
    /// comes first and its settings second. The step replaces dividing lines.
    static let chrome = Color(white: 0.12)
    static var raised: Color { AtelierTheme.current == .classic ? classicRaised : neutralRaised }
    static var line: Color { AtelierTheme.current == .classic ? classicLine : neutralLine }
    /// Subtle surfaces on top of a panel: raised (`fill`) or recessed (`well`).
    static let fill = Color.white.opacity(0.06)
    static let fillButton = Color.white.opacity(0.085)
    static let fillStrong = Color.white.opacity(0.12)
    /// Parts of sliders and switches.
    static let track = Color.white.opacity(0.18)
    static let knob = Color(white: 0.86)
    static let knobQuiet = Color(white: 0.52)
    static let neutralValue = Color.white.opacity(0.4)
    static let well = Color.black.opacity(0.18)
    /// Behind text that lies on a photo.
    static let scrim = Color.black.opacity(0.72)

    /// Text, from most to least prominent.
    static let ink = Color.white.opacity(0.9)
    static let inkSoft = Color.white.opacity(0.7)
    static var muted: Color { AtelierTheme.current == .classic ? classicMuted : neutralMuted }

    /// Values still at their default: readable when looked for, quiet otherwise.
    static var faint: Color { Color(white: AtelierTheme.increasesContrast ? 0.7 : 0.44) }
    /// Around the selected photo or style. White, because a colour would tint it.
    static let selection = Color.white.opacity(0.92)
    static let selectionSoft = Color.white.opacity(0.4)

    /// Selected or changed by the user.
    static let accent = Color(red: 0.78, green: 0.88, blue: 0.58)
    /// Text that acts when clicked.
    static var link: Color { AtelierTheme.isWorkspace ? inkSoft : accent }
    static let attention = Color.orange.opacity(0.9)
    static let danger = Color.red.opacity(0.9)

    private static let classicBackground = Color(red: 0.062, green: 0.075, blue: 0.09)
    private static let neutralBackground = Color(white: 0.095)
    private static let classicPanel = Color(red: 0.092, green: 0.108, blue: 0.126)
    private static let neutralPanel = Color(white: 0.15)
    private static let classicRaised = Color(red: 0.135, green: 0.153, blue: 0.174)
    private static let neutralRaised = Color(white: 0.225)
    private static let classicMuted = Color(red: 0.55, green: 0.60, blue: 0.65)
    private static var neutralMuted: Color { Color(white: AtelierTheme.increasesContrast ? 0.78 : 0.6) }
    private static let classicLine = Color.white.opacity(0.07)
    private static var neutralLine: Color { .white.opacity(AtelierTheme.increasesContrast ? 0.2 : 0.06) }
}

enum AtelierRadius {
    static let small: CGFloat = 4
    static let medium: CGFloat = 6
    static let large: CGFloat = 8
    static let capsule: CGFloat = 99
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

    var points: CGFloat {
        guard AtelierTheme.current == .workspace else { return rawValue }
        switch self {
        case .micro, .caption: return 11
        case .label: return 12
        case .body: return 12
        case .heading: return 13
        case .title: return 15
        case .display, .icon, .hero: return rawValue
        }
    }
}

/// Symbols of the new interface.
enum AtelierIconSize: CGFloat {
    case arrow = 9
    case small = 11
    case medium = 13
    case large = 16
}

extension Font {
    static func atelierIcon(_ size: AtelierIconSize, weight: Font.Weight = .regular) -> Font {
        .system(size: size.rawValue, weight: weight)
    }

    static func atelier(_ size: AtelierTextSize, weight: Font.Weight = .regular,
                        design: Font.Design = .default) -> Font {
        // Figures of equal width line up without the look of code.
        AtelierTheme.isWorkspace && design == .monospaced
            ? .system(size: size.points, weight: weight).monospacedDigit()
            : .system(size: size.points, weight: weight, design: design)
    }
}

extension View {
    /// Explanatory text below a heading or control.
    func hintText(_ spacing: CGFloat = 3) -> some View { modifier(HintModifier(spacing: spacing)) }

    /// What the app found or did. Unlike a hint it is always shown.
    func statusText() -> some View {
        font(.atelier(.caption)).foregroundColor(AtelierPalette.muted)
            .lineSpacing(3).fixedSize(horizontal: false, vertical: true)
    }
}

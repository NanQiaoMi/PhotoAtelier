import SwiftUI

/// Controls shared by all inspector panels.

struct PanelSeparator: View {
    var spacing: CGFloat = 14
    var body: some View {
        if !AtelierTheme.isWorkspace {
            Rectangle().fill(AtelierPalette.line).frame(height: 1).padding(.vertical, spacing)
        }
    }
}

struct PanelHeading: View {
    let title: String
    var icon: String?
    var size: AtelierTextSize = .label
    var spacing: CGFloat = 8

    var body: some View {
        PanelTitle {
            Group {
                if let icon { Label(title, systemImage: icon) } else { Text(title) }
            }
            .font(.atelier(size, weight: .medium)).foregroundColor(AtelierPalette.ink)
            .padding(.bottom, spacing)
        }
    }
}

/// Heading of a retouching module, with a reset button once the module is in use.
struct ModuleHeader: View {
    let title: String
    let icon: String
    let isActive: Bool
    let reset: () -> Void

    var body: some View {
        PanelTitle {
            HStack {
                Label(title, systemImage: icon)
                    .font(.atelier(.body, weight: .semibold)).foregroundColor(AtelierPalette.ink)
                Spacer()
                if isActive {
                    Button("重置", action: reset)
                        .font(.atelier(.caption)).buttonStyle(.plain).foregroundColor(AtelierPalette.muted)
                }
            }
        }
    }
}

struct AdjustmentSlider: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    /// The value that changes nothing. Guessed from the range if not given.
    var neutral: Double?
    var suffix = ""
    var percent = false
    /// Shows a plus sign for positive values.
    var signed = true
    /// False for settings such as a brush size, which are never "changed".
    var marksChange = true

    private var guessedNeutral: Double {
        neutral ?? ((range.lowerBound > 0.3 && range.upperBound < 1.8) || range == 0...2 ? 1 : 0)
    }

    private var isModified: Bool {
        // The previous interface treats saturation (0…2) as neutral at 0.
        let guess = AtelierTheme.isWorkspace ? guessedNeutral
            : neutral ?? (range.lowerBound > 0.3 && range.upperBound < 1.8 ? 1 : 0)
        return abs(value - guess) > 0.005
    }

    private var compactText: String {
        if !isModified && marksChange && guessedNeutral == 0 { return "0" }
        if percent { return "\(Int((value * 100).rounded()))%" }
        // Around 1 the change matters, not the factor.
        if !isModified && guessedNeutral == 1 && suffix.isEmpty { return "0" }
        if guessedNeutral == 1 && suffix.isEmpty { return String(format: "%+.0f%%", (value - 1) * 100) }
        return String(format: signed && range.lowerBound < 0 ? "%+.2f" : "%.2f", value) + suffix
    }

    /// From the number as it is shown to the value it stands for.
    private func parse(_ number: Double) -> Double {
        if percent { return number / 100 }
        return guessedNeutral == 1 && suffix.isEmpty ? 1 + number / 100 : number
    }

    private var valueText: String {
        percent ? "\(Int((value * 100).rounded()))%"
            : String(format: signed ? "%+.2f" : "%.2f", value) + suffix
    }

    var body: some View {
        if AtelierTheme.isWorkspace {
            LineSlider(title: title, value: $value, range: range,
                       neutral: marksChange && range.contains(guessedNeutral) ? guessedNeutral : nil,
                       text: compactText, isModified: isModified && marksChange, parse: parse)
        } else {
            classic
        }
    }

    private var classic: some View {
        VStack(spacing: 6) {
            HStack {
                Text(title)
                    .font(.atelier(.label, weight: isModified ? .medium : .regular))
                    .foregroundColor(isModified ? .white : AtelierPalette.inkSoft)
                Spacer()
                Text(valueText)
                    .font(.atelier(.caption, design: .monospaced))
                    .foregroundColor(isModified ? AtelierPalette.accent : AtelierPalette.muted)
            }
            Slider(value: $value, in: range).controlSize(.mini)
        }.padding(.bottom, 13)
    }
}

struct HistogramView: View {
    let bins: [Double]
    var body: some View {
        if AtelierTheme.isWorkspace { smooth } else { classic }
    }

    /// Without a frame: the shape itself is enough to see where the photo's tones lie.
    private var smooth: some View {
        Canvas { context, size in
            guard bins.count > 1 else { return }
            let points = bins.enumerated().map { index, value in
                CGPoint(x: Double(index) / Double(bins.count - 1) * size.width, y: (size.height - 1) * (1 - value * 0.94))
            }
            var curve = Path(); curve.move(to: points[0])
            for (point, next) in zip(points, points.dropFirst()) {
                curve.addQuadCurve(to: CGPoint(x: (point.x + next.x) / 2, y: (point.y + next.y) / 2), control: point)
            }
            curve.addLine(to: points[points.count - 1])
            var area = curve
            area.addLine(to: .init(x: size.width, y: size.height)); area.addLine(to: .init(x: 0, y: size.height))
            area.closeSubpath()
            context.fill(area, with: .linearGradient(.init(colors: [.white.opacity(0.3), .white.opacity(0.1)]),
                                                     startPoint: .zero, endPoint: .init(x: 0, y: size.height)))
            context.stroke(curve, with: .color(.white.opacity(0.45)), lineWidth: 1)
            context.fill(Path(CGRect(x: 0, y: size.height - 1, width: size.width, height: 1)),
                         with: .color(AtelierPalette.fillStrong))
        }
    }

    private var classic: some View {
        Canvas { context, size in
            guard bins.count > 1 else { return }
            var shape = Path()
            shape.move(to: .init(x: 0, y: size.height))
            for (index, value) in bins.enumerated() {
                shape.addLine(to: .init(x: Double(index) / Double(bins.count - 1) * size.width,
                                       y: size.height * (1 - value * 0.92)))
            }
            shape.addLine(to: .init(x: size.width, y: size.height)); shape.closeSubpath()
            let color = AtelierPalette.accent
            context.fill(shape, with: .linearGradient(.init(colors: [color.opacity(0.4), color.opacity(0.06)]), startPoint: .zero, endPoint: .init(x: 0, y: size.height)))
            context.stroke(shape, with: .color(color.opacity(0.55)), lineWidth: 0.7)
            for fraction in [0.25, 0.5, 0.75] {
                let x = size.width * fraction
                var line = Path(); line.move(to: .init(x: x, y: 0)); line.addLine(to: .init(x: x, y: size.height))
                context.stroke(line, with: .color(.white.opacity(0.06)), lineWidth: 1)
            }
        }.background(AtelierPalette.well).clipShape(RoundedRectangle(cornerRadius: AtelierRadius.small))
    }
}

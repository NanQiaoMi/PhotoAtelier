import SwiftUI

/// Controls shared by all inspector panels.

struct PanelSeparator: View {
    var spacing: CGFloat = 14
    var body: some View {
        Rectangle().fill(AtelierPalette.line).frame(height: 1).padding(.vertical, spacing)
    }
}

struct PanelHeading: View {
    let title: String
    var icon: String?
    var size: AtelierTextSize = .label
    var spacing: CGFloat = 8

    var body: some View {
        Group {
            if let icon { Label(title, systemImage: icon) } else { Text(title) }
        }
        .font(.atelier(size, weight: .medium)).foregroundColor(AtelierPalette.ink)
        .padding(.bottom, spacing)
    }
}

/// Heading of a retouching module, with a reset button once the module is in use.
struct ModuleHeader: View {
    let title: String
    let icon: String
    let isActive: Bool
    let reset: () -> Void

    var body: some View {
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

    private var isModified: Bool {
        let guess: Double = (range.lowerBound > 0.3 && range.upperBound < 1.8) ? 1 : 0
        return abs(value - (neutral ?? guess)) > 0.005
    }

    private var valueText: String {
        percent ? "\(Int((value * 100).rounded()))%"
            : String(format: signed ? "%+.2f" : "%.2f", value) + suffix
    }

    var body: some View {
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
        Canvas { context, size in
            guard bins.count > 1 else { return }
            var shape = Path()
            shape.move(to: .init(x: 0, y: size.height))
            for (index, value) in bins.enumerated() {
                shape.addLine(to: .init(x: Double(index) / Double(bins.count - 1) * size.width,
                                       y: size.height * (1 - value * 0.92)))
            }
            shape.addLine(to: .init(x: size.width, y: size.height)); shape.closeSubpath()
            context.fill(shape, with: .linearGradient(.init(colors: [AtelierPalette.accent.opacity(0.4), AtelierPalette.accent.opacity(0.06)]), startPoint: .zero, endPoint: .init(x: 0, y: size.height)))
            context.stroke(shape, with: .color(AtelierPalette.accent.opacity(0.55)), lineWidth: 0.7)
            for fraction in [0.25, 0.5, 0.75] {
                let x = size.width * fraction
                var line = Path(); line.move(to: .init(x: x, y: 0)); line.addLine(to: .init(x: x, y: size.height))
                context.stroke(line, with: .color(.white.opacity(0.06)), lineWidth: 1)
            }
        }.background(AtelierPalette.well).clipShape(RoundedRectangle(cornerRadius: AtelierRadius.small))
    }
}

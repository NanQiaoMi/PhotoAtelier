import SwiftUI

/// Controls of the new interface. Shared panels keep their old look in the previous
/// interface: `AtelierTheme` decides which of the two is drawn.

// MARK: - Section

/// A titled part of a panel that can be folded. Remembers whether it was open.
struct PanelSection<Content: View>: View {
    let title: String
    var isModified = false
    /// Set for effects that can be switched off without losing their values.
    var isBypassed: Bool?
    var toggleBypass: () -> Void = {}
    var reset: (() -> Void)?
    let content: Content
    @AppStorage private var isOpen: Bool

    init(_ title: String, isModified: Bool = false, startsOpen: Bool = false, isBypassed: Bool? = nil,
         toggleBypass: @escaping () -> Void = {}, reset: (() -> Void)? = nil,
         @ViewBuilder content: () -> Content) {
        self.title = title
        self.isModified = isModified
        self.isBypassed = isBypassed
        self.toggleBypass = toggleBypass
        self.reset = reset
        self.content = content()
        _isOpen = AppStorage(wrappedValue: startsOpen, "panel.\(title).open")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Button { isOpen.toggle() } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "chevron.right")
                            .font(.atelierIcon(.arrow, weight: .semibold)).foregroundColor(AtelierPalette.muted)
                            .rotationEffect(.degrees(isOpen ? 90 : 0)).frame(width: 10)
                        Text(title).font(.atelier(.heading, weight: .semibold)).foregroundColor(AtelierPalette.ink)
                        if isModified {
                            Circle().fill(isBypassed == true ? AtelierPalette.muted : AtelierPalette.accent)
                                .frame(width: 5, height: 5).accessibilityLabel("已调整")
                        }
                        Spacer(minLength: 0)
                    }.frame(height: 38).contentShape(Rectangle())
                }
                .buttonStyle(.plain).accessibilityValue(isOpen ? "已展开" : "已收起")
                if isModified, let isBypassed {
                    icon(isBypassed ? "eye.slash" : "eye", isBypassed ? "恢复“\(title)”" : "暂时关闭“\(title)”",
                         action: toggleBypass)
                }
                if isModified, let reset { icon("arrow.counterclockwise", "重置“\(title)”", action: reset) }
            }
            if isOpen {
                VStack(alignment: .leading, spacing: 4) { content }
                    .opacity(isBypassed == true ? 0.4 : 1).padding(.bottom, 16)
            }
        }
        .overlay(alignment: .bottom) { Rectangle().fill(AtelierPalette.line).frame(height: 1) }
    }

    private func icon(_ name: String, _ help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: name).font(.atelierIcon(.small)).foregroundColor(AtelierPalette.inkSoft)
                .frame(width: 22, height: 22).contentShape(Rectangle())
        }.buttonStyle(.plain).help(help).accessibilityLabel(help)
    }
}

// MARK: - Slider

/// Name, track and value in one line. Filled from the neutral value, so the direction
/// and size of a change can be read without the number. Double-click restores it.
struct LineSlider: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    let neutral: Double?
    let text: String
    let isModified: Bool
    @Environment(\.isEnabled) private var isEnabled
    @State private var hovering = false

    /// Long names carry an explanation in brackets; it moves to the tooltip.
    private var shortTitle: String {
        let name = String(title.prefix { !"（(".contains($0) }).trimmingCharacters(in: .whitespaces)
        guard name.count > 8, let and = name.firstIndex(of: "与") else { return name }
        return String(name[..<and])
    }

    var body: some View {
        HStack(spacing: 10) {
            Text(shortTitle).font(.atelier(.label)).foregroundColor(isModified ? AtelierPalette.ink : AtelierPalette.inkSoft)
                .lineLimit(1).minimumScaleFactor(0.85).frame(width: 88, alignment: .leading)
            track
            Text(text).font(.atelier(.caption)).monospacedDigit().lineLimit(1)
                .foregroundColor(isModified ? AtelierPalette.accent : AtelierPalette.muted)
                .frame(width: 46, alignment: .trailing)
        }
        .frame(height: 26).opacity(isEnabled ? 1 : 0.4)
        .accessibilityElement().accessibilityLabel(title).accessibilityValue(text)
        .accessibilityAdjustableAction { direction in
            let step = (range.upperBound - range.lowerBound) / 40
            switch direction {
            case .increment: set(value + step)
            case .decrement: set(value - step)
            @unknown default: break
            }
        }
    }

    private var track: some View {
        GeometryReader { geometry in
            let width = max(1, geometry.size.width - 12)
            let x = position(value) * width
            let origin = position(neutral ?? range.lowerBound) * width
            ZStack(alignment: .leading) {
                Capsule().fill(AtelierPalette.fillStrong).frame(height: 3).padding(.horizontal, 6)
                Capsule().fill(isModified ? AtelierPalette.accent : AtelierPalette.neutralValue)
                    .frame(width: abs(x - origin), height: 3).offset(x: 6 + min(x, origin))
                Circle().fill(hovering && isEnabled ? Color.white : AtelierPalette.knob).frame(width: 12, height: 12)
                    .shadow(color: .black.opacity(0.4), radius: 1, y: 0.5).offset(x: x)
            }
            .frame(maxHeight: .infinity).contentShape(Rectangle())
            // One gesture for both: a separate double-tap would hold back the drag.
            .gesture(DragGesture(minimumDistance: 0).onChanged { drag in
                if let neutral, NSApp.currentEvent?.clickCount == 2, abs(drag.translation.width) < 2 { return set(neutral) }
                set(range.lowerBound + Double((drag.location.x - 6) / width) * (range.upperBound - range.lowerBound))
            })
            .onHover { hovering = $0 }
        }
    }

    private func position(_ value: Double) -> CGFloat {
        CGFloat((min(max(value, range.lowerBound), range.upperBound) - range.lowerBound) / (range.upperBound - range.lowerBound))
    }

    private func set(_ new: Double) {
        guard isEnabled else { return }
        value = min(range.upperBound, max(range.lowerBound, new))
    }
}

// MARK: - Toggle, button, disclosure, segments

struct AtelierToggle: ToggleStyle {
    enum Classic { case `switch`, checkbox }
    let classic: Classic
    init(_ classic: Classic) { self.classic = classic }

    func makeBody(configuration: Configuration) -> some View {
        if AtelierTheme.isWorkspace {
            Button { configuration.isOn.toggle() } label: {
                HStack(spacing: 10) {
                    configuration.label.font(.atelier(.label)).foregroundColor(AtelierPalette.inkSoft)
                        .multilineTextAlignment(.leading)
                    Spacer(minLength: 0)
                    Capsule().fill(configuration.isOn ? AtelierPalette.accent : AtelierPalette.track)
                        .frame(width: 26, height: 15)
                        .overlay(alignment: configuration.isOn ? .trailing : .leading) {
                            Circle().fill(configuration.isOn ? Color.black.opacity(0.75) : AtelierPalette.knob).padding(2)
                        }
                }.frame(minHeight: 26).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityRepresentation { Toggle(isOn: configuration.$isOn) { configuration.label } }
        } else if classic == .switch {
            Toggle(configuration).toggleStyle(.switch)
        } else {
            Toggle(configuration).toggleStyle(.checkbox)
        }
    }
}

struct FlatButtonStyle: ButtonStyle {
    var isProminent = false

    func makeBody(configuration: Configuration) -> some View {
        Face(configuration: configuration, isProminent: isProminent)
    }

    private struct Face: View {
        let configuration: Configuration
        let isProminent: Bool
        @Environment(\.isEnabled) private var isEnabled
        @State private var hovering = false

        var body: some View {
            configuration.label
                .font(.atelier(.label, weight: isProminent ? .semibold : .regular)).lineLimit(1)
                .foregroundColor(isProminent ? .black.opacity(0.85) : AtelierPalette.ink)
                .padding(.horizontal, 11).frame(minHeight: 26)
                .background(RoundedRectangle(cornerRadius: AtelierRadius.medium)
                    .fill(isProminent ? AtelierPalette.accent : AtelierPalette.raised))
                .brightness(configuration.isPressed ? -0.06 : hovering && isEnabled ? 0.05 : 0)
                .opacity(isEnabled ? 1 : 0.4)
                .onHover { hovering = $0 }
        }
    }
}

struct FlatDisclosureStyle: DisclosureGroupStyle {
    func makeBody(configuration: Configuration) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Button { configuration.isExpanded.toggle() } label: {
                HStack(spacing: 6) {
                    configuration.label.font(.atelier(.label)).foregroundColor(AtelierPalette.muted)
                    Image(systemName: "chevron.right").font(.atelierIcon(.arrow, weight: .semibold))
                        .foregroundColor(AtelierPalette.muted)
                        .rotationEffect(.degrees(configuration.isExpanded ? 90 : 0))
                    Spacer(minLength: 0)
                }.frame(minHeight: 24).contentShape(Rectangle())
            }.buttonStyle(.plain)
            if configuration.isExpanded { configuration.content }
        }
    }
}

/// One choice out of a few, each marked when it holds changes.
struct SegmentBar<Value: Hashable>: View {
    let options: [(value: Value, title: String)]
    @Binding var selection: Value
    var isMarked: (Value) -> Bool = { _ in false }

    var body: some View {
        HStack(spacing: 2) {
            ForEach(options, id: \.value) { option in
                let isSelected = selection == option.value
                Button { selection = option.value } label: {
                    HStack(spacing: 4) {
                        Text(option.title).font(.atelier(.label, weight: isSelected ? .medium : .regular)).lineLimit(1)
                        if isMarked(option.value) {
                            Circle().fill(AtelierPalette.accent).frame(width: 4, height: 4)
                        }
                    }
                    .foregroundColor(isSelected ? AtelierPalette.ink : AtelierPalette.muted)
                    .padding(.horizontal, 8).frame(maxWidth: .infinity, minHeight: 24)
                    .background(RoundedRectangle(cornerRadius: AtelierRadius.medium).fill(isSelected ? AtelierPalette.raised : .clear))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain).accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
        .padding(2).background(RoundedRectangle(cornerRadius: AtelierRadius.medium).fill(AtelierPalette.well))
    }
}

/// Label on the left, menu on the right.
struct ChoiceRow<Value: Hashable>: View {
    let title: String
    @Binding var selection: Value
    let options: [(value: Value, title: String)]

    var body: some View {
        HStack(spacing: 10) {
            if !title.isEmpty {
                Text(title).font(.atelier(.label)).foregroundColor(AtelierPalette.inkSoft).fixedSize()
                Spacer(minLength: 0)
            }
            Menu {
                Picker(title, selection: $selection) {
                    ForEach(options, id: \.value) { Text($0.title).tag($0.value) }
                }.pickerStyle(.inline).labelsHidden()
            } label: {
                Text(options.first { $0.value == selection }?.title ?? "—").font(.atelier(.label)).lineLimit(1)
            }
            .menuStyle(.borderlessButton).tint(AtelierPalette.ink).fixedSize()
            // The system leaves a margin after the arrow.
            .padding(.trailing, -6).accessibilityLabel(title)
        }.frame(maxWidth: .infinity, minHeight: 26, alignment: .trailing)
    }
}

/// A choice in a shared panel: a system picker in the previous interface.
struct PanelPicker<Value: Hashable>: View {
    let title: String
    @Binding var selection: Value
    let options: [(value: Value, title: String)]
    let isSegmented: Bool

    init(_ title: String, selection: Binding<Value>, options: [(Value, String)], isSegmented: Bool = false) {
        self.title = title
        _selection = selection
        self.options = options.map { (value: $0.0, title: $0.1) }
        self.isSegmented = isSegmented
    }

    var body: some View {
        if !AtelierTheme.isWorkspace {
            Picker(title, selection: $selection) {
                ForEach(options, id: \.value) { Text($0.title).tag($0.value) }
            }
        } else if isSegmented {
            SegmentBar(options: options, selection: $selection).padding(.bottom, 4)
        } else {
            ChoiceRow(title: title, selection: $selection, options: options)
        }
    }
}

// MARK: - Modifiers for shared panels

extension View {
    /// Spacing of the previous interface; the new one spaces rows evenly itself.
    func classicPadding(_ edges: Edge.Set, _ length: CGFloat) -> some View {
        padding(edges, AtelierTheme.isWorkspace ? 0 : length)
    }

    @ViewBuilder func panelButtonStyle(prominent: Bool = false) -> some View {
        if AtelierTheme.isWorkspace { buttonStyle(FlatButtonStyle(isProminent: prominent)) }
        else if prominent { buttonStyle(.borderedProminent) }
        else { buttonStyle(.bordered) }
    }
}

/// Title of a whole panel. The new interface names it in the section header instead.
struct PanelTitle<Content: View>: View {
    @ViewBuilder let content: Content
    var body: some View { if !AtelierTheme.isWorkspace { content } }
}

/// Long explanations. The new interface shows them only on request.
struct HintModifier: ViewModifier {
    var spacing: CGFloat = 3
    @AppStorage(HintModifier.key) private var showsHints = false
    static let key = "interface.showsHints"

    func body(content: Content) -> some View {
        if showsHints || !AtelierTheme.isWorkspace {
            content.font(.atelier(.caption)).foregroundColor(AtelierPalette.muted)
                .lineSpacing(spacing).fixedSize(horizontal: false, vertical: true)
        }
    }
}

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

    @State private var hovering = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 2) {
                // The title lines up with the rows below it; the arrow stays out of the way.
                Button { withAnimation(AtelierTheme.motion) { isOpen.toggle() } } label: {
                    HStack(spacing: 7) {
                        Text(title).font(.atelier(.heading, weight: .semibold)).foregroundColor(AtelierPalette.ink)
                        if isModified {
                            Circle().fill(isBypassed == true ? AtelierPalette.muted : AtelierPalette.accent)
                                .frame(width: 5, height: 5).accessibilityLabel("已调整")
                        }
                        Spacer(minLength: 0)
                    }.frame(height: 40).contentShape(Rectangle())
                }
                .buttonStyle(.plain).accessibilityValue(isOpen ? "已展开" : "已收起")
                if isModified, let isBypassed {
                    icon(isBypassed ? "eye.slash" : "eye", isBypassed ? "恢复“\(title)”" : "暂时关闭“\(title)”",
                         action: toggleBypass)
                }
                if isModified, let reset { icon("arrow.counterclockwise", "重置“\(title)”", action: reset) }
                Image(systemName: "chevron.right").font(.atelierIcon(.arrow, weight: .semibold))
                    .foregroundColor(hovering ? AtelierPalette.inkSoft : AtelierPalette.faint)
                    .rotationEffect(.degrees(isOpen ? 90 : 0)).frame(width: 14, height: 40, alignment: .trailing).padding(.leading, 4)
                    .contentShape(Rectangle())
                    .onTapGesture { withAnimation(AtelierTheme.motion) { isOpen.toggle() } }
                    .accessibilityHidden(true)
            }.onHover { hovering = $0 }
            if isOpen {
                VStack(alignment: .leading, spacing: 4) { content }
                    .opacity(isBypassed == true ? 0.4 : 1).padding(.bottom, 18)
                    .transition(.opacity)
            }
        }
        .overlay(alignment: .bottom) { Rectangle().fill(AtelierPalette.line).frame(height: 1) }
    }

    private func icon(_ name: String, _ help: String, action: @escaping () -> Void) -> some View {
        IconButton(name, help, isOn: false, size: .small, action: action)
    }
}

// MARK: - Slider

/// Name, track and value in one line. Filled from the neutral value, so the direction
/// and size of a change can be read without the number. Untouched rows recede.
/// Double-click restores the default, Shift drags finely, a click on the value types it.
struct LineSlider: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    let neutral: Double?
    let text: String
    let isModified: Bool
    var parse: (Double) -> Double = { $0 }
    @Environment(\.isEnabled) private var isEnabled
    @State private var hovering = false
    @State private var typed: String?
    @FocusState private var isTyping: Bool

    /// Long names carry an explanation in brackets; it moves to the tooltip.
    private var shortTitle: String {
        let name = String(title.prefix { !"（(".contains($0) }).trimmingCharacters(in: .whitespaces)
        guard name.count > 8, let and = name.firstIndex(of: "与") else { return name }
        return String(name[..<and])
    }

    var body: some View {
        HStack(spacing: 10) {
            Text(shortTitle).font(.atelier(.label))
                .foregroundColor(isModified || hovering && isEnabled ? AtelierPalette.ink : AtelierPalette.inkSoft)
                .lineLimit(1).minimumScaleFactor(0.85).frame(width: 88, alignment: .leading)
            SliderTrack(value: $value, range: range, neutral: neutral, isModified: isModified,
                        isActive: hovering && isEnabled)
            number.frame(width: 48, height: 20, alignment: .trailing)
        }
        .frame(height: 26).opacity(isEnabled ? 1 : 0.4)
        .contentShape(Rectangle()).onHover { hovering = $0 }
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

    @ViewBuilder private var number: some View {
        if typed != nil {
            TextField("", text: Binding(get: { typed ?? "" }, set: { typed = $0 }))
                .textFieldStyle(.plain).multilineTextAlignment(.trailing).font(.atelier(.caption)).monospacedDigit()
                .padding(.horizontal, 4).frame(height: 20)
                .background(RoundedRectangle(cornerRadius: AtelierRadius.small).fill(AtelierPalette.well))
                .focused($isTyping).onAppear { isTyping = true }
                .onSubmit { commit() }.onExitCommand { typed = nil }
                .onChange(of: isTyping) { focused in if !focused { commit() } }
        } else {
            Text(text).font(.atelier(.caption)).monospacedDigit().lineLimit(1)
                .foregroundColor(isModified ? AtelierPalette.accent
                                 : hovering && isEnabled ? AtelierPalette.inkSoft
                                 : text == "0" ? AtelierPalette.faint : AtelierPalette.muted)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing).contentShape(Rectangle())
                .onTapGesture { if isEnabled { typed = text.filter { "0123456789.-".contains($0) } } }
        }
    }

    private func commit() {
        guard let entry = typed else { return }
        typed = nil
        if let number = Double(entry.trimmingCharacters(in: .whitespaces)), number.isFinite { set(parse(number)) }
    }

    private func set(_ new: Double) {
        guard isEnabled else { return }
        value = min(range.upperBound, max(range.lowerBound, new))
    }
}

struct SliderTrack: View {
    @Binding var value: Double
    let range: ClosedRange<Double>
    var neutral: Double?
    var isModified = false
    var isActive = false
    @Environment(\.isEnabled) private var isEnabled
    /// Where the pointer was last, and the value it stands for.
    @State private var last: (x: CGFloat, value: Double)?

    var body: some View {
        GeometryReader { geometry in
            let width = max(1, geometry.size.width - 12)
            let x = position(value) * width
            let origin = position(neutral ?? range.lowerBound) * width
            let isGrabbed = last != nil
            ZStack(alignment: .leading) {
                Capsule().fill(AtelierPalette.fillStrong).frame(height: 2).padding(.horizontal, 6)
                // The middle of a two-sided track, so that "back to zero" has a target.
                if origin > 0 && origin < width {
                    Capsule().fill(AtelierPalette.track).frame(width: 1, height: 7).offset(x: 5.5 + origin)
                }
                Capsule().fill(isModified ? AtelierPalette.accent : AtelierPalette.neutralValue)
                    .frame(width: abs(x - origin), height: 2).offset(x: 6 + min(x, origin))
                Circle().fill(isGrabbed || isActive ? Color.white : isModified ? AtelierPalette.knob : AtelierPalette.knobQuiet)
                    .frame(width: 12, height: 12).scaleEffect(isGrabbed || isActive ? 1 : isModified ? 0.84 : 0.67)
                    .shadow(color: .black.opacity(0.35), radius: 1, y: 0.5).offset(x: x)
            }
            .animation(AtelierTheme.motion, value: isActive)
            .frame(maxHeight: .infinity).contentShape(Rectangle())
            // One gesture for both: a separate double-tap would hold back the drag.
            .gesture(DragGesture(minimumDistance: 0).onChanged { drag in
                if let neutral, NSApp.currentEvent?.clickCount == 2, abs(drag.translation.width) < 2 { return set(neutral) }
                let span = range.upperBound - range.lowerBound
                if let last {
                    let speed = (NSApp.currentEvent?.modifierFlags ?? NSEvent.modifierFlags).contains(.shift) ? 0.2 : 1
                    let new = last.value + Double((drag.location.x - last.x) / width) * span * speed
                    self.last = (drag.location.x, new)
                    set(new)
                } else if abs(drag.startLocation.x - 6 - x) <= 8 {
                    // Taking hold of the knob beside its centre must not move it.
                    last = (drag.startLocation.x, value)
                } else {
                    let new = range.lowerBound + Double((drag.location.x - 6) / width) * span
                    last = (drag.location.x, new)
                    set(new)
                }
            }.onEnded { _ in last = nil })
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
            Button { withAnimation(AtelierTheme.motion) { configuration.isOn.toggle() } } label: {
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
    /// For actions that are rarely needed: only text until pointed at.
    var isQuiet = false

    func makeBody(configuration: Configuration) -> some View {
        Face(configuration: configuration, isProminent: isProminent, isQuiet: isQuiet)
    }

    private struct Face: View {
        let configuration: Configuration
        let isProminent: Bool
        let isQuiet: Bool
        @Environment(\.isEnabled) private var isEnabled
        @State private var hovering = false

        private var fill: Color {
            let isActive = hovering && isEnabled
            if isProminent { return AtelierPalette.accent }
            if isQuiet { return isActive ? AtelierPalette.fill : .clear }
            return isActive ? AtelierPalette.fillStrong : AtelierPalette.fillButton
        }

        var body: some View {
            configuration.label
                .font(.atelier(.label, weight: isProminent ? .semibold : .regular)).lineLimit(1)
                .foregroundColor(isProminent ? .black.opacity(0.85)
                                 : isQuiet && !hovering ? AtelierPalette.muted : AtelierPalette.ink)
                .padding(.horizontal, isQuiet ? 8 : 11).frame(minHeight: 26)
                .background(RoundedRectangle(cornerRadius: AtelierRadius.medium).fill(fill))
                .brightness(configuration.isPressed ? -0.06 : hovering && isEnabled && isProminent ? 0.05 : 0)
                .opacity(isEnabled ? 1 : 0.4)
                .onHover { hovering = $0 }
        }
    }
}

struct FlatDisclosureStyle: DisclosureGroupStyle {
    func makeBody(configuration: Configuration) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Button { withAnimation(AtelierTheme.motion) { configuration.isExpanded.toggle() } } label: {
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
    @Namespace private var pill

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
                    .background {
                        if isSelected {
                            RoundedRectangle(cornerRadius: AtelierRadius.medium).fill(AtelierPalette.fillStrong)
                                .matchedGeometryEffect(id: "pill", in: pill)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain).accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
        .animation(AtelierTheme.motion, value: selection)
        .padding(2).background(RoundedRectangle(cornerRadius: AtelierRadius.large).fill(AtelierPalette.well))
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

/// One destination in a list at the side.
struct NavigationRow<Label: View>: View {
    let isSelected: Bool
    let action: () -> Void
    @ViewBuilder let label: Label
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            label.font(.atelier(.body, weight: isSelected ? .medium : .regular))
                .foregroundColor(isSelected || hovering ? AtelierPalette.ink : AtelierPalette.inkSoft)
                .padding(.horizontal, 10).frame(maxWidth: .infinity, minHeight: 28, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: AtelierRadius.medium)
                    .fill(isSelected ? AtelierPalette.fillStrong : hovering ? AtelierPalette.fill : .clear))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain).onHover { hovering = $0 }.accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// An empty place that says what to do next.
struct EmptyMessage: View {
    var showsName = false
    let title: String
    let detail: String
    var action: String?
    var perform: () -> Void = {}

    var body: some View {
        VStack(spacing: 8) {
            if showsName {
                Text("光屿").font(.atelier(.icon, weight: .medium, design: .serif)).tracking(6)
                    .foregroundColor(AtelierPalette.faint).padding(.bottom, 22).accessibilityHidden(true)
            }
            Text(title).font(.atelier(.title, weight: .semibold)).foregroundColor(AtelierPalette.ink)
            Text(detail).font(.atelier(.body)).foregroundColor(AtelierPalette.muted)
            if let action {
                Button(action, action: perform).buttonStyle(FlatButtonStyle(isProminent: true)).padding(.top, 12)
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// A preset or starting point, set out in a grid.
struct TileButton: View {
    let title: String
    var icon: String?
    var isSelected = false
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            VStack(spacing: 5) {
                if let icon { Image(systemName: icon).font(.atelierIcon(.large)).frame(height: 18) }
                Text(title).font(.atelier(icon == nil ? .label : .caption)).lineLimit(1).minimumScaleFactor(0.85)
            }
                .foregroundColor(isSelected || hovering ? AtelierPalette.ink : AtelierPalette.inkSoft)
                .frame(maxWidth: .infinity, minHeight: icon == nil ? 30 : 52)
                .background(RoundedRectangle(cornerRadius: AtelierRadius.medium)
                    .fill(isSelected || hovering ? AtelierPalette.fillStrong : AtelierPalette.fill))
                .overlay(RoundedRectangle(cornerRadius: AtelierRadius.medium)
                    .strokeBorder(isSelected ? AtelierPalette.selectionSoft : .clear, lineWidth: 1))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain).onHover { hovering = $0 }.accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// A small whole number.
struct CountRow: View {
    let title: String
    @Binding var value: Int
    let range: ClosedRange<Int>
    var unit = ""

    var body: some View {
        HStack(spacing: 2) {
            Text(title).font(.atelier(.label)).foregroundColor(AtelierPalette.inkSoft)
            Spacer(minLength: 0)
            IconButton("minus", "减少", isOn: false, size: .small) { value -= 1 }.disabled(value <= range.lowerBound)
            Text("\(value)\(unit)").font(.atelier(.label)).monospacedDigit().frame(minWidth: 30)
            IconButton("plus", "增加", isOn: false, size: .small) { value += 1 }.disabled(value >= range.upperBound)
        }
        .frame(minHeight: 26).padding(.trailing, -5)
        .accessibilityElement().accessibilityLabel(title).accessibilityValue("\(value)\(unit)")
        .accessibilityAdjustableAction { direction in
            value = min(range.upperBound, max(range.lowerBound, value + (direction == .increment ? 1 : -1)))
        }
    }
}

/// A sheet: what it is for at the top, its content, and what to do with it at the bottom.
struct SheetFrame<Tools: View, Content: View, Actions: View>: View {
    let title: String
    let size: CGSize
    @ViewBuilder let tools: Tools
    @ViewBuilder let content: Content
    @ViewBuilder let actions: Actions

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Text(title).font(.atelier(.title, weight: .semibold))
                Spacer()
                tools
            }.padding(.horizontal, 20).frame(height: 52)
            content.frame(maxWidth: .infinity, maxHeight: .infinity)
            HStack(spacing: 8) { actions }
                .padding(.horizontal, 20).frame(height: 54).background(AtelierPalette.chrome)
        }
        .frame(width: size.width, height: size.height)
        .background(AtelierPalette.panel).foregroundColor(AtelierPalette.ink)
        // A sheet is a window of its own and does not take these over.
        .tint(AtelierPalette.accent).buttonStyle(FlatButtonStyle()).disclosureGroupStyle(FlatDisclosureStyle())
        .controlSize(.small).preferredColorScheme(.dark)
    }
}

struct SearchField: View {
    let prompt: String
    @Binding var text: String

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").font(.atelierIcon(.small)).foregroundColor(AtelierPalette.muted)
            TextField(prompt, text: $text).textFieldStyle(.plain).font(.atelier(.label))
            if !text.isEmpty { IconButton("xmark", "清除", isOn: false, size: .small) { text = "" } }
        }
        .padding(.leading, 9).padding(.trailing, 3).frame(height: 28)
        .background(RoundedRectangle(cornerRadius: AtelierRadius.medium).fill(AtelierPalette.well))
        .overlay(RoundedRectangle(cornerRadius: AtelierRadius.medium).strokeBorder(AtelierPalette.line))
    }
}

// MARK: - Modifiers for shared panels

extension View {
    /// A ring with a gap, so that the selection never covers the picture.
    func selectionRing(_ color: Color?) -> some View {
        overlay(RoundedRectangle(cornerRadius: AtelierRadius.large).strokeBorder(color ?? .clear, lineWidth: 1.5).padding(-4))
    }

    /// Spacing of the previous interface; the new one spaces rows evenly itself.
    func classicPadding(_ edges: Edge.Set, _ length: CGFloat) -> some View {
        padding(edges, AtelierTheme.isWorkspace ? 0 : length)
    }

    @ViewBuilder func panelField() -> some View {
        if AtelierTheme.isWorkspace {
            textFieldStyle(.plain).font(.atelier(.label)).padding(.horizontal, 8).frame(height: 26)
                .background(RoundedRectangle(cornerRadius: AtelierRadius.medium).fill(AtelierPalette.well))
                .overlay(RoundedRectangle(cornerRadius: AtelierRadius.medium).strokeBorder(AtelierPalette.line))
        } else {
            textFieldStyle(.roundedBorder)
        }
    }

    /// In front of a text field, as wide as the names of the sliders.
    @ViewBuilder func panelFieldLabel() -> some View {
        if AtelierTheme.isWorkspace {
            font(.atelier(.label)).foregroundColor(AtelierPalette.inkSoft).frame(width: 88, alignment: .leading)
        } else {
            font(.atelier(.body))
        }
    }

    /// The system's colour well without its heavy frame.
    @ViewBuilder func panelColorWell() -> some View {
        if AtelierTheme.isWorkspace {
            scaleEffect(1.8).frame(width: 30, height: 16)
                .clipShape(RoundedRectangle(cornerRadius: AtelierRadius.small))
                .overlay(RoundedRectangle(cornerRadius: AtelierRadius.small).strokeBorder(AtelierPalette.track))
                .frame(minHeight: 26)
        } else {
            self
        }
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

import SwiftUI

/// The only colour control in the app: four flat swatches and, optionally, "none".
struct PaintPicker: View {
    let label: String
    @Binding var value: PPColor?
    var allowsNone = true
    var onBegin: () -> Void = {}

    var body: some View {
        HStack(spacing: 6) {
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(width: 58, alignment: .leading)
            HStack(spacing: 4) {
                if allowsNone {
                    swatch(nil)
                }
                ForEach(PPColor.allCases) { colour in
                    swatch(colour)
                }
            }
            Spacer(minLength: 0)
        }
    }

    private func swatch(_ colour: PPColor?) -> some View {
        let selected = value == colour
        return Button {
            onBegin()
            value = colour
        } label: {
            ZStack {
                RoundedRectangle(cornerRadius: 4)
                    .fill(colour?.color ?? Color(nsColor: .textBackgroundColor))
                RoundedRectangle(cornerRadius: 4)
                    .stroke(Color.primary.opacity(0.25), lineWidth: 0.5)
                if colour == nil {
                    Path { p in
                        p.move(to: CGPoint(x: 4, y: 18)); p.addLine(to: CGPoint(x: 18, y: 4))
                    }
                    .stroke(Color.red, lineWidth: 1.5)
                }
                if selected {
                    RoundedRectangle(cornerRadius: 4)
                        .stroke(Color.accentColor, lineWidth: 2.5)
                        .padding(-2)
                }
            }
            .frame(width: 22, height: 22)
        }
        .buttonStyle(.plain)
        .help(colour?.label ?? "None")
    }
}

/// Compact numeric field that commits on return or focus loss.
///
/// `target` identifies what the number belongs to. Clicking another layer selects it before
/// this field loses focus, so what was typed is committed through the binding held since
/// editing began — never to whatever is selected by then.
struct NumberField: View {
    let label: String
    @Binding var value: Double
    var target: AnyHashable
    var range: ClosedRange<Double> = -10_000...10_000
    var step: Double = 1
    var suffix: String = ""
    var onBegin: () -> Void = {}

    @ViewState private var text: String = ""
    /// The text as last filled in from the value; anything else is an edit to commit.
    @ViewState private var shown: String = ""
    @ViewState private var editing: Binding<Double>?
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 4) {
            Text(label)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .frame(width: 16, alignment: .leading)
            TextField("", text: $text)
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 11, design: .monospaced))
                .multilineTextAlignment(.trailing)
                .focused($focused)
                .onSubmit(commit)
                .onChange(of: focused) { _, isFocused in
                    if isFocused { editing = $value } else { commit(); editing = nil }
                }
            Stepper("") {
                onBegin(); value = clamp(value + step); sync()
            } onDecrement: {
                onBegin(); value = clamp(value - step); sync()
            }
            .labelsHidden()
        }
        .onAppear(perform: sync)
        .onChange(of: value) { _, _ in if !focused || text == shown { sync() } }
        .onChange(of: target) { _, _ in
            commit()
            editing = focused ? $value : nil
            sync()
        }
        .onDisappear(perform: commit)
    }

    private func clamp(_ v: Double) -> Double { min(max(v, range.lowerBound), range.upperBound) }

    private func sync() { show(value) }

    private func show(_ v: Double) {
        shown = v == v.rounded() ? String(Int(v.rounded())) : String(format: "%.1f", v)
        text = shown
    }

    private func commit() {
        guard text != shown else { return }
        guard let parsed = Double(text.replacingOccurrences(of: ",", with: ".")), parsed.isFinite else { sync(); return }
        onBegin()
        (editing ?? $value).wrappedValue = clamp(parsed)
        show(clamp(parsed))
    }
}

struct SliderRow: View {
    let label: String
    @Binding var value: Double
    var range: ClosedRange<Double>
    var format: String = "%.2f"
    var onBegin: () -> Void = {}

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            HStack {
                Text(label).font(.caption).foregroundStyle(.secondary)
                Spacer()
                Text(String(format: format, value))
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(.secondary)
            }
            Slider(value: $value, in: range) { editing in if editing { onBegin() } }
                .controlSize(.mini)
        }
    }
}

struct InspectorSection<Content: View>: View {
    let title: String
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title.uppercased())
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.secondary)
                .kerning(0.6)
            content
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        Divider()
    }
}

struct SegmentedIcons<T: Hashable>: View {
    let options: [(value: T, symbol: String, help: String)]
    @Binding var selection: T
    var onBegin: () -> Void = {}

    var body: some View {
        HStack(spacing: 2) {
            ForEach(options, id: \.value) { option in
                Button {
                    onBegin()
                    selection = option.value
                } label: {
                    Image(systemName: option.symbol)
                        .frame(width: 26, height: 20)
                        .background(
                            RoundedRectangle(cornerRadius: 4)
                                .fill(selection == option.value ? Color.accentColor : Color.clear))
                        .foregroundStyle(selection == option.value ? Color.white : Color.primary)
                }
                .buttonStyle(.plain)
                .help(option.help)
            }
        }
    }
}


extension Image {
    /// An SF Symbol that is guaranteed to draw something.
    ///
    /// `Image(systemName:)` renders an unknown name as empty space rather than
    /// complaining, so a symbol that was renamed or is missing on this macOS version
    /// silently produces a blank button. Availability is cached: resolving a name
    /// costs an `NSImage` lookup, and these sit in view bodies.
    static func safeSymbol(_ name: String, fallback: String = "questionmark.square.dashed") -> Image {
        Image(systemName: SymbolAvailability.resolve(name, fallback: fallback))
    }
}

enum SymbolAvailability {
    nonisolated(unsafe) private static var known: [String: Bool] = [:]

    static func exists(_ name: String) -> Bool {
        if let hit = known[name] { return hit }
        let found = NSImage(systemSymbolName: name, accessibilityDescription: nil) != nil
        known[name] = found
        return found
    }

    static func resolve(_ name: String, fallback: String) -> String {
        exists(name) ? name : fallback
    }
}

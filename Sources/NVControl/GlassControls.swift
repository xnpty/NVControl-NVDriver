import SwiftUI

/// All option labels stay on a stationary layer. One lens moves behind them,
/// including when the segments have different widths or use another language.
struct GlassSegments: View {
    var label: String = ""
    let options: [(id: String, label: String)]
    @Binding var selection: String
    var expanded = false
    // Only the selection lens reads the live trackpad position. The settings
    // list stays stable while a gesture is in progress.
    var swipeOffset: Binding<CGFloat> = .constant(0)
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isEnabled) private var isEnabled
    @Namespace private var space
    @State private var frames: [String: CGRect] = [:]
    @GestureState private var drag: CGFloat?
    @State private var hover: String?

    private var height: CGFloat { expanded ? 33 : 24 }
    private var active: String {
        if let drag { return nearest(to: drag) }
        return selection
    }

    private func nearest(to x: CGFloat) -> String {
        options.min {
            abs((frames[$0.id]?.midX ?? 0) - x) < abs((frames[$1.id]?.midX ?? 0) - x)
        }?.id ?? selection
    }

    var body: some View {
        let coordinateSpace = space
        HStack(spacing: 1) {
            ForEach(options, id: \.id) { option in
                Button {
                    if option.id != selection { selection = option.id }
                } label: {
                    Text(verbatim: option.label)
                        .font(.system(size: expanded ? 12.5 : 11.5, weight: .medium))
                        .lineLimit(1)
                        .minimumScaleFactor(0.86)
                        .padding(.horizontal, expanded ? 7 : 10)
                        .frame(minWidth: expanded ? 0 : 34, maxWidth: expanded ? .infinity : nil)
                        .frame(height: height)
                        .foregroundStyle(active == option.id || hover == option.id
                                         ? NVTheme.textPrimary : NVTheme.textSecondary)
                        .background {
                            if hover == option.id, active != option.id {
                                Capsule().fill(Color.white.opacity(0.045))
                            }
                        }
                        .contentShape(Rectangle())
                        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(coordinateSpace)) } action: { rect in
                            if frames[option.id] != rect { frames[option.id] = rect }
                        }
                }
                .buttonStyle(.plain)
                .disableFocusRingIfAvailable()
                .accessibilityLabel(Text(verbatim: label.isEmpty ? option.label : "\(option.label), \(label)"))
                .accessibilityAddTraits(selection == option.id ? .isSelected : [])
                .onHover { inside in
                    if inside { hover = option.id }
                    else if hover == option.id { hover = nil }
                }
            }
        }
        .fixedSize(horizontal: !expanded, vertical: true)
        .background(alignment: .leading) {
            if let rect = frames[selection], let last = options.last.flatMap({ frames[$0.id] }) {
                let displacement = swipeOffset.wrappedValue
                let x = drag.map { $0 - rect.width / 2 } ?? rect.minX + displacement
                let left = min(max(x, 0), max(0, last.maxX - rect.width))
                let moving = drag != nil || displacement != 0
                NVSelectionGlass(corner: height / 2)
                    .overlay {
                        Capsule().fill(Color.white.opacity(moving ? 0.11 : 0.025))
                    }
                    .frame(width: rect.width, height: height)
                    .scaleEffect(x: moving && !reduceMotion ? 1.035 : 1, y: moving && !reduceMotion ? 1.055 : 1)
                    .offset(x: reduceMotion ? (frames[active]?.minX ?? rect.minX) : left)
                    .animation(reduceMotion ? nil : moving ? .interactiveSpring(response: 0.12, dampingFraction: 0.9)
                               : .spring(duration: 0.34, bounce: 0.14), value: left)
                    .animation(reduceMotion ? nil : .smooth(duration: 0.23), value: rect.width)
                    .animation(reduceMotion ? nil : .smooth(duration: 0.15), value: moving)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
        .coordinateSpace(name: space)
        .contentShape(Capsule())
        .highPriorityGesture(
            DragGesture(minimumDistance: 4, coordinateSpace: .named(space))
                .updating($drag) { event, position, _ in
                    guard isEnabled, abs(event.translation.width) > abs(event.translation.height) else { return }
                    position = event.location.x
                }
                .onEnded { event in
                    guard isEnabled, abs(event.translation.width) > abs(event.translation.height) else { return }
                    let id = nearest(to: event.location.x)
                    if id != selection { selection = id }
                }
        )
        .padding(3)
        .background {
            let shape = RoundedRectangle(cornerRadius: (height + 6) / 2, style: .continuous)
            shape.fill(Color.white.opacity(expanded ? 0.055 : 0.038))
                .overlay { shape.strokeBorder(NVTheme.hairline, lineWidth: 1) }
        }
        .accessibilityElement(children: .contain)
        .opacity(isEnabled ? 1 : 0.58)
    }
}

/// Press or drag. The binding owns the final position, so a failed system
/// write cannot leave the thumb in its requested position.
struct GlassSwitch: ToggleStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isEnabled) private var enabled
    @GestureState private var drag: CGFloat?
    @State private var hovered = false

    func makeBody(configuration: Configuration) -> some View {
        let on = configuration.isOn
        let position = drag.map { min(max($0 - 14, 0), 21) } ?? (on ? 21 : 0)
        Button {
            configuration.isOn.toggle()
        } label: {
            ZStack(alignment: .leading) {
                let track = RoundedRectangle(cornerRadius: 14, style: .continuous)
                track
                    .fill(on ? NVTheme.accent.opacity(0.22) : Color.white.opacity(0.085))
                    .overlay {
                        track.strokeBorder(on ? NVTheme.accent.opacity(0.4) : NVTheme.panelEdge)
                    }
                NVSelectionGlass(corner: 12)
                    .overlay {
                        Capsule().fill(LinearGradient(colors: [.white.opacity(0.93), .white.opacity(0.47)],
                                                      startPoint: .top, endPoint: .bottom))
                    }
                    .frame(width: 23, height: 21)
                    .scaleEffect(drag != nil && !reduceMotion ? 1.11 : (hovered && !reduceMotion ? 1.04 : 1))
                    .offset(x: position + 3)
            }
            .frame(width: 50, height: 27)
            .contentShape(Capsule())
            .animation(reduceMotion ? nil : .smooth(duration: 0.14), value: hovered)
            .animation(reduceMotion ? nil : .spring(duration: 0.3, bounce: 0.18), value: on)
            .animation(reduceMotion ? nil : .interactiveSpring(response: 0.12, dampingFraction: 0.92), value: drag)
        }
        .buttonStyle(.plain)
        .opacity(enabled ? 1 : 0.55)
        .onHover { hovered = $0 }
        .highPriorityGesture(
            DragGesture(minimumDistance: 4)
                .updating($drag) { event, position, _ in
                    guard enabled, abs(event.translation.width) > abs(event.translation.height) else { return }
                    position = event.location.x
                }
                .onEnded { event in
                    guard enabled, abs(event.translation.width) > abs(event.translation.height) else { return }
                    let next = event.location.x > 25
                    if next != configuration.isOn { configuration.isOn = next }
                }
        )
        .accessibilityRepresentation { Toggle(configuration).toggleStyle(.switch) }
    }
}

struct GlassSlider: View {
    let title: String
    let valueText: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    @GestureState private var dragging = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isEnabled) private var enabled

    private func set(_ proposed: Double) {
        guard enabled else { return }
        let next = min(range.upperBound, max(range.lowerBound, (proposed * 100).rounded() / 100))
        if next != value { value = next }
    }

    var body: some View {
        GeometryReader { proxy in
            let width = max(proxy.size.width - 26, 1)
            let span = range.upperBound - range.lowerBound
            let fraction = min(1, max(0, (value - range.lowerBound) / span))
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.12))
                    .overlay(alignment: .leading) {
                        Capsule().fill(NVTheme.info.opacity(0.68)).frame(width: 13 + width * fraction)
                    }
                    .frame(height: 5)
                NVSelectionGlass(corner: 10)
                    .overlay {
                        Capsule().fill(LinearGradient(colors: [.white.opacity(0.88), .white.opacity(0.52)],
                                                      startPoint: .top, endPoint: .bottom))
                    }
                    .frame(width: 26, height: 18)
                    .scaleEffect(dragging && !reduceMotion ? 1.11 : 1)
                    .offset(x: width * fraction)
                    .animation(reduceMotion ? nil : .smooth(duration: 0.15), value: dragging)
                    .animation(reduceMotion || dragging ? nil : .smooth(duration: 0.2), value: fraction)
            }
            .frame(height: 24)
            .contentShape(Rectangle())
            .highPriorityGesture(DragGesture(minimumDistance: 1)
                .updating($dragging) { _, active, _ in active = true }
                .onChanged { event in
                    set(range.lowerBound + (event.location.x - 13) / width * span)
                })
            .onTapGesture(coordinateSpace: .local) { location in
                set(range.lowerBound + (location.x - 13) / width * span)
            }
        }
        .frame(height: 24)
        .accessibilityRepresentation {
            Slider(value: $value, in: range, step: 0.01) { Text(title) }
                .accessibilityValue(valueText)
        }
    }
}

/// A menu keeps native keyboard navigation, the checkmark and the native
/// pop-up panel. Only its closed label gets the moving highlight.
struct GlassMenuLabel: View {
    let title: String
    var width: CGFloat?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hover = false

    var body: some View {
        HStack(spacing: 7) {
            Text(verbatim: title).lineLimit(1).minimumScaleFactor(0.8)
                .contentTransition(reduceMotion ? .identity : .opacity)
            if width != nil { Spacer(minLength: 2) }
            Image(systemName: "chevron.up.chevron.down")
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(NVTheme.textSecondary)
        }
        .font(.system(size: 11.5, weight: .medium))
        .foregroundStyle(NVTheme.textPrimary)
        .padding(.horizontal, 12)
        .frame(width: width, height: 29)
        .background {
            NVSelectionGlass(corner: 15)
                .overlay { Capsule().fill(Color.white.opacity(hover ? 0.055 : 0)) }
                .allowsHitTesting(false)
        }
        .onHover { hover = $0 }
        .animation(reduceMotion ? nil : .smooth(duration: 0.18), value: hover)
        .animation(reduceMotion ? nil : .smooth(duration: 0.22), value: title)
    }
}

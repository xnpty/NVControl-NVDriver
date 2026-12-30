import AppKit
import NVControlCore
import SwiftUI

enum NVCoreGraphics {
    static let colorSpace = CGColorSpaceCreateDeviceRGB()

    static func cgColor(_ color: Color) -> CGColor {
        if #available(macOS 14, *) { return color.resolve(in: EnvironmentValues()).cgColor }
        return NSColor(color).cgColor
    }

    static func gradient(_ colors: [Color]) -> CGGradient? {
        let cgColors = colors.map { cgColor($0) } as CFArray
        return CGGradient(colorsSpace: colorSpace, colors: cgColors, locations: nil)
    }
}

extension View {
    @ViewBuilder
    func disableFocusRingIfAvailable() -> some View {
        if #available(macOS 14, *) { focusEffectDisabled() } else { self }
    }
}

/// CoreGraphics backing view for surfaces that need consistent blending.
struct NVCoreGraphicsView: NSViewRepresentable {
    let draw: (CGContext, CGSize) -> Void

    final class FlippedDrawingView: NSView {
        var drawBlock: (CGContext, CGSize) -> Void = { _, _ in }

        override var isFlipped: Bool { true }
        override var isOpaque: Bool { false }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func draw(_ dirtyRect: NSRect) {
            guard bounds.width > 0, bounds.height > 0,
                  let ctx = NSGraphicsContext.current?.cgContext else { return }
            ctx.saveGState()
            ctx.setAllowsAntialiasing(true)
            ctx.setShouldAntialias(true)
            drawBlock(ctx, bounds.size)
            ctx.restoreGState()
        }
    }

    func makeNSView(context: Context) -> FlippedDrawingView {
        let view = FlippedDrawingView()
        view.drawBlock = draw
        return view
    }

    func updateNSView(_ nsView: FlippedDrawingView, context: Context) {
        nsView.drawBlock = draw
        nsView.needsDisplay = true
    }
}

enum NVTheme {
    static let canvasBg = Color(red: 0.021, green: 0.023, blue: 0.026)
    static let sidebarBg = Color(red: 0.057, green: 0.063, blue: 0.069)
    static let surface = Color(red: 0.068, green: 0.073, blue: 0.080)
    static let surfaceElevated = Color(red: 0.116, green: 0.123, blue: 0.129)
    static let controlActive = Color(red: 0.155, green: 0.165, blue: 0.175)

    // Black surfaces keep neon green local to actions and live readings.
    static let accent = Color(red: 0.51, green: 0.905, blue: 0.345)
    static let selection = Color.white.opacity(0.115)
    static let meter = Color(red: 0.656, green: 0.706, blue: 0.732)
    static let temperature = Color(red: 0.59, green: 0.786, blue: 0.556)
    static let info = Color(red: 0.766, green: 0.794, blue: 0.808)
    static let hairline = Color.white.opacity(0.095)
    static let warning = Color(red: 0.958, green: 0.740, blue: 0.426)
    static let danger = Color(red: 1, green: 0.505, blue: 0.47)

    static let textPrimary = Color.white.opacity(0.96)
    static let textSecondary = Color.white.opacity(0.72)
    static let textTertiary = Color.white.opacity(0.55)
    static let onAccent = Color(white: 0.06)

    // A gradient stroke on a large shape can allocate a full-size backing
    // bitmap. Reserve the specular rim for small controls and the selection.
    static let panelEdge = Color.white.opacity(0.135)
    static let glassEdge = LinearGradient(
        colors: [.white.opacity(0.31), .white.opacity(0.13), .white.opacity(0.08), .white.opacity(0.17)],
        startPoint: .topLeading, endPoint: .bottomTrailing
    )
}

/// Data panels use one directional highlight without a blur pass per row.
struct NVSurface: View {
    var corner: CGFloat = 18
    var highlighted = false
    @Environment(\.accessibilityReduceTransparency) private var solid

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: corner, style: .continuous)
        let top = highlighted ? NVTheme.controlActive : NVTheme.surfaceElevated
        let base = LinearGradient(
            colors: [top.opacity(solid ? 1 : 0.67), NVTheme.surface.opacity(solid ? 1 : 0.63)],
            startPoint: .topLeading, endPoint: .bottomTrailing
        )
        shape.fill(base)
            .overlay {
                shape.strokeBorder(highlighted ? Color.white.opacity(0.28) : NVTheme.hairline, lineWidth: 1)
            }
            .allowsHitTesting(false)
    }
}

/// Only the moving selection samples its backdrop. The tab labels stay in
/// the foreground of the navigation stack, outside the glass view.
struct NVSelectionGlass: View {
    var corner: CGFloat = 13
    @Environment(\.accessibilityReduceTransparency) private var solid

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: corner, style: .continuous)
        ZStack {
            if solid {
                shape.fill(NVTheme.controlActive)
            } else {
                #if compiler(>=6.2)
                if #available(macOS 26.0, *) {
                    Color.clear.glassEffect(.regular, in: shape)
                } else {
                    shape.fill(.thinMaterial)
                }
                #else
                shape.fill(.thinMaterial)
                #endif
                shape.fill(LinearGradient(
                    colors: [.white.opacity(0.096), .white.opacity(0.025)],
                    startPoint: .topLeading, endPoint: .bottomTrailing
                ))
            }
            shape.strokeBorder(NVTheme.glassEdge, lineWidth: 1)
        }
    }
}

/// Use opaque fills and a specular edge for controls. A live glass group on
/// NVDriver can sample the text and symbols of the buttons it contains.
struct NVActionBackground: View {
    var corner: CGFloat = 24
    var prominent = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: corner, style: .continuous)
        let colors = prominent
            ? [Color(white: 0.985), Color(white: 0.8)]
            : [Color(white: 0.19), Color(white: 0.115)]
        shape.fill(LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing))
            .overlay { shape.strokeBorder(NVTheme.glassEdge, lineWidth: 1) }
            .allowsHitTesting(false)
    }
}

struct NVActionStyle: ButtonStyle {
    var prominent = false
    var compact = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: compact ? 11.5 : 12.5, weight: .semibold))
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)
            .foregroundStyle(prominent ? NVTheme.onAccent : NVTheme.textPrimary)
            .padding(.horizontal, compact ? 11 : 15)
            .frame(height: compact ? 28 : 34)
            .background { NVActionBackground(prominent: prominent) }
            .contentShape(Capsule())
            .disableFocusRingIfAvailable()
            .opacity(!enabled ? 0.5 : configuration.isPressed ? 0.8 : 1)
            .animation(reduceMotion ? nil : .snappy(duration: 0.16), value: configuration.isPressed)
    }
}

struct NVTileStyle: ButtonStyle {
    var corner: CGFloat = 18
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovering = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .overlay {
                RoundedRectangle(cornerRadius: corner, style: .continuous)
                    .fill(Color.white.opacity(hovering ? 0.055 : 0))
                    .allowsHitTesting(false)
            }
            .contentShape(RoundedRectangle(cornerRadius: corner))
            .disableFocusRingIfAvailable()
            .scaleEffect(reduceMotion || !configuration.isPressed ? 1 : 0.985)
            .offset(y: hovering && !reduceMotion && !configuration.isPressed ? -1 : 0)
            .animation(reduceMotion ? nil : .snappy(duration: 0.18), value: hovering)
            .animation(reduceMotion ? nil : .smooth(duration: 0.14), value: configuration.isPressed)
            .onHover { hovering = $0 }
    }
}

struct ProCard<Content: View>: View {
    var padding: CGFloat = 16
    var isHighlighted: Bool = false
    let content: Content

    init(padding: CGFloat = 16, isHighlighted: Bool = false, @ViewBuilder content: () -> Content) {
        self.padding = padding
        self.isHighlighted = isHighlighted
        self.content = content()
    }

    var body: some View {
        content
            .padding(padding)
            .background { NVSurface(highlighted: isHighlighted) }
    }
}

struct ProGroupCard<Content: View>: View {
    let title: String
    let icon: String
    let content: Content

    init(title: String, icon: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.icon = icon
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 7) {
                Image(systemName: icon)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(NVTheme.info)
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(NVTheme.textPrimary)
                Spacer()
            }
            .padding(.horizontal, 4)

            ProCard(padding: 0) {
                content
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }
}

enum PillTone {
    case neutral
    case positive
    case info
    case warning
    case danger

    var fg: Color {
        switch self {
        case .neutral: return NVTheme.info
        case .positive: return NVTheme.textPrimary
        case .info: return NVTheme.info
        case .warning: return NVTheme.warning
        case .danger: return NVTheme.danger
        }
    }

    var bg: Color {
        switch self {
        case .neutral: return Color.white.opacity(0.075)
        case .positive: return Color.white.opacity(0.065)
        case .info: return NVTheme.info.opacity(0.085)
        case .warning: return NVTheme.warning.opacity(0.14)
        case .danger: return NVTheme.danger.opacity(0.15)
        }
    }
}

struct StatusPill: View {
    let text: String
    var tone: PillTone = .neutral
    var icon: String? = nil

    var body: some View {
        HStack(spacing: 4) {
            if let icon {
                Image(systemName: icon)
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(tone == .positive ? NVTheme.accent : tone.fg)
            }
            Text(text)
                .font(.system(size: 11, weight: .medium))
                .lineLimit(1)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .foregroundStyle(tone.fg)
        .background(tone.bg, in: Capsule())
        .fixedSize(horizontal: true, vertical: false)
    }
}

struct RadialGaugeView: View {
    let title: String
    let valueText: String
    let unitText: String
    let subText: String
    let progress: Double
    var tint: Color = NVTheme.accent
    var size: CGFloat = 96
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                GaugeDial(progress: min(max(progress, 0), 1), tint: tint)
                    .frame(width: size, height: size)
                    .animation(reduceMotion ? nil : .smooth(duration: 0.32), value: progress)
                VStack(spacing: 0) {
                    Text(valueText)
                        .font(.system(size: size * 0.235, weight: .bold, design: .rounded).monospacedDigit())
                        .foregroundStyle(NVTheme.textPrimary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.63)
                        .frame(width: size * 0.7)
                    Text(unitText)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(NVTheme.textSecondary)
                }
            }
            Text(title)
                .font(.system(size: size > 90 ? 13 : 11.5, weight: .semibold))
                .foregroundStyle(NVTheme.textPrimary)
            Text(subText)
                .font(.system(size: 11, design: .rounded).monospacedDigit())
                .foregroundStyle(NVTheme.textSecondary)
                .lineLimit(1)
                .padding(.top, 3)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }
}

private struct GaugeDial: View, Animatable {
    nonisolated var progress: Double
    let tint: Color

    nonisolated var animatableData: Double {
        get { progress }
        set { progress = newValue }
    }

    var body: some View {
        let currentProgress = progress
        let currentTint = tint
        NVCoreGraphicsView { ctx, size in
            let r = min(size.width, size.height) / 2
            let center = CGPoint(x: r, y: r)
            let radius = r * 0.83
            let start = CGFloat.pi * 0.75
            let sweep = CGFloat.pi * 1.5
            let lineWidth = r * 0.115

            func point(_ angle: CGFloat, _ distance: CGFloat) -> CGPoint {
                CGPoint(x: r + distance * cos(angle), y: r + distance * sin(angle))
            }

            func arc(_ fraction: Double) -> CGPath {
                let path = CGMutablePath()
                path.addArc(center: center, radius: radius,
                            startAngle: start,
                            endAngle: start + sweep * CGFloat(fraction),
                            clockwise: false)
                return path
            }

            // Background track
            ctx.saveGState()
            ctx.addPath(arc(1))
            ctx.setStrokeColor(NVCoreGraphics.cgColor(NVTheme.info.opacity(0.115)))
            ctx.setLineWidth(lineWidth)
            ctx.setLineCap(.round)
            ctx.strokePath()
            ctx.restoreGState()

            // Scale ticks
            ctx.saveGState()
            let ticks = CGMutablePath()
            for i in 0...12 {
                let angle = start + sweep * CGFloat(i) / 12
                ticks.move(to: point(angle, r * 0.94))
                ticks.addLine(to: point(angle, r * (i.isMultiple(of: 3) ? 1.0 : 0.977)))
            }
            ctx.addPath(ticks)
            ctx.setStrokeColor(NVCoreGraphics.cgColor(NVTheme.info.opacity(0.4)))
            ctx.setLineWidth(1)
            ctx.strokePath()
            ctx.restoreGState()

            // Active progress arc + tip dot
            if currentProgress > 0 {
                let endAngle = start + sweep * CGFloat(currentProgress)
                let tip = point(endAngle, radius)
                ctx.saveGState()
                ctx.addPath(arc(currentProgress))
                ctx.setLineWidth(lineWidth)
                ctx.setLineCap(.round)
                ctx.replacePathWithStrokedPath()
                ctx.clip()
                if let grad = NVCoreGraphics.gradient([currentTint.opacity(0.64), currentTint]) {
                    ctx.drawLinearGradient(grad, start: point(start, radius), end: tip,
                                           options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
                }
                ctx.restoreGState()

                ctx.setFillColor(NVCoreGraphics.cgColor(.white.opacity(0.90)))
                ctx.fillEllipse(in: CGRect(x: tip.x - 1.8, y: tip.y - 1.8, width: 3.6, height: 3.6))
            }
        }
    }
}

struct NVFlowLayout: Layout {
    var spacing: CGFloat = 6
    var lineSpacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        arrange(subviews, width: proposal.width ?? .infinity)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        _ = arrange(subviews, width: bounds.width, origin: bounds.origin)
    }

    private func arrange(_ subviews: Subviews, width: CGFloat, origin: CGPoint? = nil) -> CGSize {
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0
        var usedWidth: CGFloat = 0
        for item in subviews {
            let size = item.sizeThatFits(.unspecified)
            if x > 0 && x + size.width > width {
                x = 0
                y += rowHeight + lineSpacing
                rowHeight = 0
            }
            if let origin {
                item.place(at: CGPoint(x: origin.x + x, y: origin.y + y), anchor: .topLeading, proposal: .unspecified)
            }
            usedWidth = max(usedWidth, x + size.width)
            rowHeight = max(rowHeight, size.height)
            x += size.width + spacing
        }
        return CGSize(width: usedWidth, height: y + rowHeight)
    }
}

struct SmoothAreaChart: View {
    let values: [Double?]
    let minVal: Double
    let maxVal: Double
    var tint: Color = NVTheme.accent
    let unit: String
    var height: CGFloat = 108
    var showLatest = true
    var capacity: Int = DashboardHistory.capacity

    var body: some View {
        let vals = values
        let lo = minVal
        let hi = maxVal
        let color = tint
        let cap = capacity
        ZStack(alignment: .topTrailing) {
            NVCoreGraphicsView { ctx, size in
                let topPad: CGFloat = 10
                let botPad: CGFloat = 8
                let usableH = max(size.height - topPad - botPad, 10)

                ctx.saveGState()
                ctx.setStrokeColor(NVCoreGraphics.cgColor(.white.opacity(0.05)))
                ctx.setLineWidth(1)
                ctx.setLineDash(phase: 0, lengths: [3, 4])
                for frac in [0.0, 0.5, 1.0] {
                    let y = topPad + CGFloat(frac) * usableH
                    ctx.move(to: CGPoint(x: 0, y: y))
                    ctx.addLine(to: CGPoint(x: size.width, y: y))
                }
                ctx.strokePath()
                ctx.restoreGState()

                guard !vals.isEmpty else { return }
                let span = max(hi - lo, 1)
                let width = max(size.width - 5, 0)
                let slots = max(cap - 1, vals.count - 1, 1)
                let offset = max(slots - (vals.count - 1), 0)
                let stepX = width / CGFloat(slots)
                func point(_ index: Int, _ value: Double) -> CGPoint {
                    let fraction = min(max((value - lo) / span, 0), 1)
                    return CGPoint(x: 2.5 + CGFloat(offset + index) * stepX, y: topPad + (1 - fraction) * usableH)
                }

                let fillGrad = NVCoreGraphics.gradient([color.opacity(0.19), .clear])
                let strokeCG = NVCoreGraphics.cgColor(color)

                // Restart both the line and its fill after a missing reading.
                var index = 0
                while index < vals.count {
                    guard let first = vals[index], first.isFinite else {
                        index += 1
                        continue
                    }
                    let start = point(index, first)
                    var previous = start
                    let strokePath = CGMutablePath()
                    strokePath.move(to: start)
                    index += 1
                    while index < vals.count, let value = vals[index], value.isFinite {
                        let next = point(index, value)
                        let middle = (previous.x + next.x) / 2
                        strokePath.addCurve(to: next,
                                            control1: CGPoint(x: middle, y: previous.y),
                                            control2: CGPoint(x: middle, y: next.y))
                        previous = next
                        index += 1
                    }

                    if let fillGrad, let fillPath = strokePath.mutableCopy() {
                        fillPath.addLine(to: CGPoint(x: previous.x, y: size.height))
                        fillPath.addLine(to: CGPoint(x: start.x, y: size.height))
                        fillPath.closeSubpath()
                        ctx.saveGState()
                        ctx.addPath(fillPath)
                        ctx.clip()
                        ctx.drawLinearGradient(fillGrad,
                                               start: CGPoint(x: 0, y: topPad),
                                               end: CGPoint(x: 0, y: size.height),
                                               options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
                        ctx.restoreGState()
                    }

                    ctx.saveGState()
                    ctx.addPath(strokePath)
                    ctx.setStrokeColor(strokeCG)
                    ctx.setLineWidth(1.5)
                    ctx.setLineCap(.round)
                    ctx.strokePath()
                    ctx.restoreGState()

                    if index == vals.count || start == previous {
                        let r: CGFloat = index == vals.count ? 2.5 : 1.1
                        let dot = CGRect(x: previous.x - r, y: previous.y - r, width: 2 * r, height: 2 * r)
                        ctx.setFillColor(strokeCG)
                        ctx.fillEllipse(in: dot)
                    }
                }
            }
            .frame(height: height)

            if showLatest, let latest = values.last ?? nil {
                Text(String(format: "%.0f %@", latest, unit))
                    .font(.system(size: 10.5, weight: .semibold, design: .rounded).monospacedDigit())
                    .foregroundStyle(NVTheme.textPrimary)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(NVTheme.canvasBg.opacity(0.85), in: Capsule())
                    .overlay(Capsule().strokeBorder(NVTheme.hairline, lineWidth: 1))
                    .padding(4)
            }
        }
    }
}

struct CapacityMeterBar: View {
    let title: String
    let valueLabel: String
    let fraction: Double
    var tint: Color = NVTheme.meter
    var warnsAtCapacity = false

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(title)
                    .font(.system(size: 12))
                    .foregroundStyle(NVTheme.textSecondary)
                Spacer()
                Text(valueLabel)
                    .font(.system(size: 12, weight: .medium, design: .rounded).monospacedDigit())
                    .foregroundStyle(NVTheme.textPrimary)
            }

            let fill = max(min(fraction, 1), 0)
            Capsule().fill(NVTheme.info.opacity(0.12))
                .overlay(alignment: .leading) {
                    MeterFill(fraction: fill)
                        .fill(warnsAtCapacity && fill >= 0.88 ? NVTheme.warning : tint)
                }
                .frame(height: 5)
        }
        .accessibilityElement(children: .combine)
    }
}

private struct MeterFill: Shape {
    var fraction: Double

    func path(in rect: CGRect) -> Path {
        guard fraction > 0 else { return Path() }
        let width = min(rect.width, max(rect.height, rect.width * fraction))
        return Capsule().path(in: CGRect(x: rect.minX, y: rect.minY, width: width, height: rect.height))
    }
}

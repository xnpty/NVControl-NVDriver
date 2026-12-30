import AppKit
import SwiftUI

/// Use the original, multiresolution app artwork at its intended aspect ratio.
struct NVEmblem: View {
    let size: CGFloat
    static let glyph: Image = {
        if let glyph = Bundle.main.image(forResource: NSImage.Name("NvidiaEyeGlyph")) {
            return Image(nsImage: glyph).renderingMode(.template)
        }
        return Image(systemName: "cpu.fill")
    }()

    static let glyphCGImage: CGImage? = {
        guard let img = Bundle.main.image(forResource: NSImage.Name("NvidiaEyeGlyph")) else { return nil }
        var rect = CGRect(origin: .zero, size: img.size)
        return img.cgImage(forProposedRect: &rect, context: nil, hints: nil)
    }()

    private static let appIcon = Image(nsImage:
        Bundle.main.image(forResource: NSImage.Name("AppIcon")) ?? NSApp.applicationIconImage
    )

    var body: some View {
        Self.appIcon
            .renderingMode(.original)
            .resizable()
            .interpolation(.high)
            .antialiased(true)
            .scaledToFit()
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

/// An orthographic projection of the package, substrate and die. No timer,
/// render loop or Metal context is needed to display the resting pose.
struct GPUChipView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var tilt = CGPoint.zero

    var body: some View {
        GeometryReader { proxy in
            ChipDrawing(tilt: reduceMotion ? .zero : tilt, glyphImage: NVEmblem.glyphCGImage)
                .contentShape(.rect)
                .onContinuousHover { phase in
                    guard !reduceMotion else { return }
                    switch phase {
                    case .active(let p):
                        let x = min(1, max(-1, 2 * p.x / max(proxy.size.width, 1) - 1))
                        let y = min(1, max(-1, 2 * p.y / max(proxy.size.height, 1) - 1))
                        withAnimation(.interactiveSpring(response: 0.23, dampingFraction: 0.96)) {
                            tilt = CGPoint(x: x, y: y)
                        }
                    case .ended:
                        withAnimation(.smooth(duration: 0.35)) { tilt = .zero }
                    }
                }
        }
        .accessibilityHidden(true)
    }
}

private struct ChipDrawing: View, Animatable {
    nonisolated var tilt: CGPoint
    let glyphImage: CGImage?

    nonisolated var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(tilt.x, tilt.y) }
        set { tilt = CGPoint(x: newValue.first, y: newValue.second) }
    }

    var body: some View {
        let curTilt = tilt
        let logoCG = glyphImage
        NVCoreGraphicsView { ctx, size in
            let angle = 0.65 + curTilt.x * 0.145
            let elevation = 0.57 - curTilt.y * 0.074
            let s = min(size.width / 219, size.height / 154)
            let origin = CGPoint(x: size.width * 0.51, y: size.height * 0.575)
            let dx = cos(angle) * s
            let dy = sin(angle) * s
            let rise = cos(elevation) * s
            let depth = sin(elevation)
            let green = NVTheme.accent
            let rimGreen = NVTheme.accent

            func point(_ x: CGFloat, _ y: CGFloat, _ z: CGFloat) -> CGPoint {
                CGPoint(x: origin.x + x * dx - y * dy,
                        y: origin.y + (x * dy + y * dx) * depth - z * rise)
            }

            func polygon(_ vertices: [CGPoint]) -> CGPath {
                let path = CGMutablePath()
                if let first = vertices.first {
                    path.move(to: first)
                    for v in vertices.dropFirst() { path.addLine(to: v) }
                    path.closeSubpath()
                }
                return path
            }

            func face(_ r: CGFloat, _ z: CGFloat) -> CGPath {
                polygon([point(-r, -r, z), point(r, -r, z), point(r, r, z), point(-r, r, z)])
            }

            func fillGradient(_ path: CGPath, colors: [Color], from a: CGPoint, to b: CGPoint) {
                guard let grad = NVCoreGraphics.gradient(colors) else { return }
                ctx.saveGState()
                ctx.addPath(path)
                ctx.clip()
                ctx.drawLinearGradient(grad, start: a, end: b,
                                       options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
                ctx.restoreGState()
            }

            func strokeGradient(_ path: CGPath, colors: [Color], from a: CGPoint, to b: CGPoint, lineWidth: CGFloat) {
                guard let grad = NVCoreGraphics.gradient(colors) else { return }
                ctx.saveGState()
                ctx.addPath(path)
                ctx.setLineWidth(lineWidth)
                ctx.replacePathWithStrokedPath()
                ctx.clip()
                ctx.drawLinearGradient(grad, start: a, end: b,
                                       options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
                ctx.restoreGState()
            }

            // Copper traces and vias radiate from all four edges of the PCB.
            let tracks = CGMutablePath()
            let contacts = CGMutablePath()
            for axis in 0..<4 {
                let sign: CGFloat = axis < 2 ? 1 : -1
                func trace(_ u: CGFloat, _ v: CGFloat) -> CGPoint {
                    axis.isMultiple(of: 2) ? point(u * sign, v, 0) : point(v, u * sign, 0)
                }
                for i in -3...3 {
                    let v = CGFloat(i) * 13
                    let length = CGFloat(77 + 7 * ((i + 5 + axis) % 4))
                    let delta: CGFloat = i < 0 ? -17 : 17
                    let end = trace(length + 34, v + delta)
                    tracks.move(to: trace(61, v))
                    tracks.addLine(to: trace(length, v))
                    tracks.addLine(to: trace(length + 17, v + delta))
                    tracks.addLine(to: end)
                    contacts.addEllipse(in: CGRect(x: end.x - 1.4, y: end.y - 1.4, width: 2.8, height: 2.8))
                }
            }
            ctx.saveGState()
            ctx.addPath(tracks)
            ctx.setStrokeColor(NVCoreGraphics.cgColor(NVTheme.info.opacity(0.18)))
            ctx.setLineWidth(0.85)
            ctx.strokePath()
            ctx.addPath(contacts)
            ctx.setFillColor(NVCoreGraphics.cgColor(green.opacity(0.33)))
            ctx.fillPath()
            ctx.addPath(face(66, -2))
            ctx.setFillColor(NVCoreGraphics.cgColor(.black.opacity(0.52)))
            ctx.fillPath()
            ctx.restoreGState()

            // Paint visible side faces in depth order, then their beveled rim.
            func slab(_ r: CGFloat, base: CGFloat, top: CGFloat, colors: [Color], rim: Color) {
                let left = polygon([point(-r, r, base), point(r, r, base), point(r, r, top), point(-r, r, top)])
                let right = polygon([point(r, r, base), point(r, -r, base), point(r, -r, top), point(r, r, top)])
                fillGradient(left, colors: [rim.opacity(0.68), .black.opacity(0.94), rim.opacity(0.40)],
                             from: point(-r, r, top), to: point(r, r, top))
                fillGradient(right, colors: [rim.opacity(0.35), .black.opacity(0.86), rim.opacity(0.74)],
                             from: point(r, -r, top), to: point(r, r, top))
                let cap = face(r, top)
                let light = point(-r + curTilt.x * 30, -r + curTilt.y * 30, top)
                fillGradient(cap, colors: colors, from: light, to: point(r, r, top))
                strokeGradient(cap, colors: [.white.opacity(0.78), rim, rim.opacity(0.45)],
                               from: light, to: point(r, r, top), lineWidth: 1)
            }

            let graphite = Color(red: 0.038, green: 0.046, blue: 0.049)
            let alloy = Color(red: 0.216, green: 0.25, blue: 0.241)
            slab(64, base: 0, top: 6, colors: [alloy, graphite, .black], rim: NVTheme.info)

            let pins = CGMutablePath()
            for i in -13...13 {
                let v = CGFloat(i) * 4.25
                for edge: CGFloat in [-1, 1] {
                    pins.move(to: point(57 * edge, v, 6))
                    pins.addLine(to: point(62 * edge, v, 6))
                    pins.move(to: point(v, 57 * edge, 6))
                    pins.addLine(to: point(v, 62 * edge, 6))
                }
            }
            strokeGradient(pins, colors: [.white.opacity(0.74), alloy, NVTheme.info],
                           from: point(-63, 0, 6), to: point(63, 0, 6), lineWidth: 1.6 * s)

            slab(54, base: 6, top: 15, colors: [alloy, graphite, .black, alloy], rim: .white.opacity(0.76))

            ctx.saveGState()
            ctx.addPath(face(50, 15))
            ctx.setStrokeColor(NVCoreGraphics.cgColor(green.opacity(0.93)))
            ctx.setLineWidth(1.4 * s)
            ctx.strokePath()
            ctx.restoreGState()

            let glass = Color(red: 0.085, green: 0.117, blue: 0.105)
            slab(44, base: 15, top: 28, colors: [NVTheme.info, glass, graphite, glass, alloy], rim: rimGreen)

            ctx.saveGState()
            ctx.addPath(face(40, 28))
            ctx.setStrokeColor(NVCoreGraphics.cgColor(.white.opacity(0.35)))
            ctx.setLineWidth(0.8)
            ctx.strokePath()
            ctx.restoreGState()

            if let logoCG {
                ctx.saveGState()
                ctx.concatenate(CGAffineTransform(a: dx, b: dy * depth, c: -dy, d: dx * depth,
                                                  tx: origin.x, ty: origin.y - 28 * rise))
                // Flip local Y because NSView isFlipped=true while CGContext mask draws bottom-up.
                ctx.scaleBy(x: 1, y: -1)
                let rect = CGRect(x: -35, y: -35, width: 70, height: 70)
                ctx.clip(to: rect, mask: logoCG)
                ctx.setFillColor(NVCoreGraphics.cgColor(.white))
                ctx.fill(rect)
                ctx.restoreGState()
            }

            // A narrow moving specular band on the top glass.
            let glint = (curTilt.x - curTilt.y) * 22
            fillGradient(face(44, 28),
                         colors: [.clear, .white.opacity(0.145), .white.opacity(0.04), .clear],
                         from: point(-38 + glint, 0, 28), to: point(4 + glint, 0, 28))
        }
    }
}

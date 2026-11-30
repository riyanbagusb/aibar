import Cocoa
import CoreGraphics

/// Procedural 30 fps renderer using the curved Google Antigravity logo (`antigravity-gradient-logo.svg`)
/// with multi-color gradient mesh and zero-gravity motion states matching `MascotMood`.
enum AntigravityMascotRenderer {
    private enum Palette {
        static let blue = rgb(0x3186FF)
        static let green = rgb(0x00B95C)
        static let yellow = rgb(0xFFE432)
        static let amber = rgb(0xFBBC04)
        static let red = rgb(0xFC413D)
        static let ice = rgb(0x749BFF)
        static let white = rgb(0xF4F1EA)

        static let fourColors: [CGColor] = [blue, green, yellow, red]
    }

    private struct LCG {
        var state: UInt64
        init(_ seed: Int) {
            state = UInt64(truncatingIfNeeded: seed &* 2_654_435_761 &+ 1_013_904_223) | 1
        }

        mutating func next() -> Double {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Double((state >> 33) & 0xFFFFFF) / Double(0xFFFFFF)
        }
    }

    /// Exact Antigravity arch vector path from the 96x96 icon coordinate space.
    private static func makeArchPath() -> CGPath {
        let p = CGMutablePath()
        p.move(to: CGPoint(x: 85.973, y: 89.344))
        p.addCurve(
            to: CGPoint(x: 91.880, y: 83.438),
            control1: CGPoint(x: 91.223, y: 93.281),
            control2: CGPoint(x: 99.098, y: 90.656)
        )
        p.addCurve(
            to: CGPoint(x: 47.910, y: 4.688),
            control1: CGPoint(x: 70.223, y: 62.438),
            control2: CGPoint(x: 74.817, y: 4.688)
        )
        p.addCurve(
            to: CGPoint(x: 3.942, y: 83.438),
            control1: CGPoint(x: 21.005, y: 4.688),
            control2: CGPoint(x: 25.598, y: 62.438)
        )
        p.addCurve(
            to: CGPoint(x: 9.848, y: 89.344),
            control1: CGPoint(x: -3.933, y: 91.312),
            control2: CGPoint(x: 4.598, y: 93.281)
        )
        p.addCurve(
            to: CGPoint(x: 47.911, y: 51.280),
            control1: CGPoint(x: 30.192, y: 75.563),
            control2: CGPoint(x: 28.880, y: 51.280)
        )
        p.addCurve(
            to: CGPoint(x: 85.973, y: 89.343),
            control1: CGPoint(x: 66.942, y: 51.280),
            control2: CGPoint(x: 65.630, y: 75.562)
        )
        p.closeSubpath()
        return p
    }

    static func draw(
        _ c: CGContext,
        bounds: CGRect,
        mood: MascotMood,
        elapsed: Double,
        compact: Bool
    ) {
        c.saveGState()
        c.clip(to: bounds)

        let iconSize: CGFloat = compact ? 22 : 21
        let scale = iconSize / 96.0

        switch mood {
        case .idle:
            drawIdle(c, bounds: bounds, t: elapsed, scale: scale, compact: compact)
        case .working:
            drawWorking(c, bounds: bounds, t: elapsed, scale: scale, compact: compact)
        case .waiting:
            drawWaiting(c, bounds: bounds, t: elapsed, scale: scale, compact: compact)
        case .done:
            drawDone(c, bounds: bounds, t: elapsed, scale: scale, compact: compact)
        }

        c.restoreGState()
    }

    // MARK: - Moods

    private static func drawIdle(
        _ c: CGContext,
        bounds: CGRect,
        t: Double,
        scale: CGFloat,
        compact: Bool
    ) {
        let hoverY = CGFloat(sin(t * 2.2) * 1.7)
        let driftX: CGFloat = compact ? 0 : CGFloat(sin(t * 0.65) * 8.0)
        let tilt = CGFloat(sin(t * 1.4) * 3.0)
        let centerX = (compact ? bounds.midX : bounds.minX + 26) + driftX
        let centerY = bounds.midY - 0.8 + hoverY

        drawGroundShadow(c, x: centerX, y: bounds.maxY - 3, lift: -hoverY, baseWidth: 16)

        if !compact {
            drawAmbientOrbitalDots(c, center: CGPoint(x: centerX, y: centerY), t: t, count: 2)
        }

        drawGradientArch(
            c,
            center: CGPoint(x: centerX, y: centerY),
            scale: scale,
            rotationDeg: tilt,
            scaleX: 1,
            scaleY: 1 + CGFloat(sin(t * 2.2) * 0.03),
            glowPhase: t
        )
    }

    private static func drawWorking(
        _ c: CGContext,
        bounds: CGRect,
        t: Double,
        scale: CGFloat,
        compact: Bool
    ) {
        let pulse = sin(t * 7.5)
        let hoverY = CGFloat(sin(t * 6.0) * 1.3 - 1.2)
        let centerX = compact ? bounds.midX : bounds.minX + 21
        let centerY = bounds.midY + hoverY
        let tilt: CGFloat = compact ? CGFloat(sin(t * 5.0) * 6.0) : 9.0 + CGFloat(pulse * 2.5)

        drawGroundShadow(c, x: centerX, y: bounds.maxY - 2.5, lift: -hoverY + 1, baseWidth: 18, tint: Palette.blue)

        // Thruster sparks beneath the two arch legs
        drawThrusterParticles(c, origin: CGPoint(x: centerX - 1, y: centerY + 7), t: t, compact: compact)

        // Streaming colored energy blocks to the right when on full stage
        if !compact {
            drawOrbitingBlocks(c, startX: centerX + 14, midY: bounds.midY, maxX: bounds.maxX - 4, t: t)
        }

        drawGradientArch(
            c,
            center: CGPoint(x: centerX, y: centerY),
            scale: scale * (1.0 + CGFloat(abs(pulse) * 0.04)),
            rotationDeg: tilt,
            scaleX: 1,
            scaleY: 1,
            glowPhase: t * 3.0
        )
    }

    private static func drawWaiting(
        _ c: CGContext,
        bounds: CGRect,
        t: Double,
        scale: CGFloat,
        compact: Bool
    ) {
        let beat = t.truncatingRemainder(dividingBy: 1.5)
        let pop = beat < 0.25 ? sin(beat / 0.25 * .pi) : 0.0
        let centerX = compact ? bounds.midX - 2 : bounds.minX + 24
        let centerY = bounds.midY - CGFloat(pop * 2.0)
        let tilt = CGFloat(-6.0 + sin(t * 4.2) * 3.0)

        // Attention pulse halo behind the logo
        let haloAlpha = CGFloat(0.20 + 0.18 * sin(t * 4.5))
        let haloRadius: CGFloat = CGFloat(11.0 + 2.0 * sin(t * 4.5))
        c.saveGState()
        c.setStrokeColor(CGColor(srgbRed: 1.0, green: 0.89, blue: 0.20, alpha: haloAlpha))
        c.setLineWidth(1.5)
        c.strokeEllipse(in: CGRect(
            x: centerX - haloRadius,
            y: centerY - haloRadius,
            width: haloRadius * 2,
            height: haloRadius * 2
        ))
        c.restoreGState()

        drawGradientArch(
            c,
            center: CGPoint(x: centerX, y: centerY),
            scale: scale,
            rotationDeg: tilt,
            scaleX: 1,
            scaleY: 1,
            glowPhase: t * 1.8
        )

        // Bouncing pixel "?" indicator
        let qx = compact ? centerX + 10 : centerX + 20
        let qy = bounds.midY - 7 - CGFloat(pop * 3.2)
        drawQuestionGlyph(c, origin: CGPoint(x: qx, y: qy), wobbleDeg: CGFloat(sin(t * 5.0) * 10.0))
    }

    private static func drawDone(
        _ c: CGContext,
        bounds: CGRect,
        t: Double,
        scale: CGFloat,
        compact: Bool
    ) {
        let burstDuration = 2.6
        let centerX = compact ? bounds.midX : bounds.minX + 30

        if t < burstDuration {
            // Joyful anti-gravity leap + squash & stretch + 4-color burst
            let cycle = t.truncatingRemainder(dividingBy: 0.85) / 0.85
            let arc = sin(cycle * .pi)
            let squash: CGFloat = cycle < 0.15 ? 0.86 : (1.0 + 0.10 * CGFloat(arc))
            let stretchX: CGFloat = cycle < 0.15 ? 1.12 : (1.0 - 0.04 * CGFloat(arc))
            let liftY = CGFloat(arc * 5.0)
            let tilt = CGFloat(sin(t * 7.4) * 14.0)

            drawDoneConfetti(c, center: CGPoint(x: centerX, y: bounds.midY), t: t, compact: compact)
            drawGradientArch(
                c,
                center: CGPoint(x: centerX, y: bounds.midY + 1 - liftY),
                scale: scale,
                rotationDeg: tilt,
                scaleX: stretchX,
                scaleY: squash,
                glowPhase: t * 4.0
            )
        } else {
            // Post-burst celebratory float + twinkling 4-color stars
            let tf = t - burstDuration
            let hoverY = CGFloat(sin(tf * 3.0) * 1.8 - 0.5)
            drawGroundShadow(c, x: centerX, y: bounds.maxY - 2.5, lift: -hoverY, baseWidth: 16, tint: Palette.green)
            drawVictoryStars(c, center: CGPoint(x: centerX, y: bounds.midY), t: tf, compact: compact)
            drawGradientArch(
                c,
                center: CGPoint(x: centerX, y: bounds.midY + hoverY),
                scale: scale,
                rotationDeg: CGFloat(sin(tf * 2.4) * 4.0),
                scaleX: 1,
                scaleY: 1,
                glowPhase: tf * 2.0
            )
        }
    }

    // MARK: - Gradient Logo Rendering

    private static func drawGradientArch(
        _ c: CGContext,
        center: CGPoint,
        scale: CGFloat,
        rotationDeg: CGFloat,
        scaleX: CGFloat,
        scaleY: CGFloat,
        glowPhase: Double
    ) {
        c.saveGState()
        c.translateBy(x: center.x, y: center.y)
        c.rotate(by: rotationDeg * .pi / 180)
        c.scaleBy(x: scale * scaleX, y: scale * scaleY)
        c.translateBy(x: -47.9, y: -48.0)

        c.addPath(makeArchPath())
        c.clip()

        // Base Google Antigravity blue
        c.setFillColor(Palette.blue)
        c.fill(CGRect(x: -10, y: -10, width: 120, height: 120))

        let shimmerX = CGFloat(sin(glowPhase * 1.3) * 5.0)
        let shimmerY = CGFloat(cos(glowPhase * 1.1) * 4.0)

        // Left wing emerald green glow
        drawRadialGlow(
            c,
            color: Palette.green,
            center: CGPoint(x: 16 + shimmerX * 0.5, y: 42 + shimmerY),
            radius: 42
        )
        // Right wing coral-red glow
        drawRadialGlow(
            c,
            color: Palette.red,
            center: CGPoint(x: 78 - shimmerX * 0.5, y: 24 + shimmerY),
            radius: 40
        )
        // Top peak sunny yellow glow
        drawRadialGlow(
            c,
            color: Palette.yellow,
            center: CGPoint(x: 44 + shimmerX, y: 12),
            radius: 30
        )
        // Lower legs light-blue highlight
        drawRadialGlow(
            c,
            color: Palette.ice,
            center: CGPoint(x: 48, y: 80),
            radius: 36,
            alpha: 0.65
        )

        c.restoreGState()
    }

    private static func drawRadialGlow(
        _ c: CGContext,
        color: CGColor,
        center: CGPoint,
        radius: CGFloat,
        alpha: CGFloat = 0.92
    ) {
        guard let comps = color.components, comps.count >= 3 else { return }
        let start = CGColor(srgbRed: comps[0], green: comps[1], blue: comps[2], alpha: alpha)
        let end = CGColor(srgbRed: comps[0], green: comps[1], blue: comps[2], alpha: 0)
        let space = CGColorSpaceCreateDeviceRGB()
        guard let gradient = CGGradient(colorsSpace: space, colors: [start, end] as CFArray, locations: [0, 1]) else {
            return
        }
        c.drawRadialGradient(
            gradient,
            startCenter: center,
            startRadius: 0,
            endCenter: center,
            endRadius: radius,
            options: []
        )
    }

    // MARK: - Effects & Particles

    private static func drawGroundShadow(
        _ c: CGContext,
        x: CGFloat,
        y: CGFloat,
        lift: CGFloat,
        baseWidth: CGFloat,
        tint: CGColor? = nil
    ) {
        let factor = max(0.55, 1.0 - lift * 0.08)
        let w = baseWidth * factor
        let alpha = CGFloat(0.28 * factor)
        c.saveGState()
        if let comps = tint?.components, comps.count >= 3 {
            c.setFillColor(CGColor(srgbRed: comps[0], green: comps[1], blue: comps[2], alpha: alpha))
        } else {
            c.setFillColor(CGColor(srgbRed: 0.35, green: 0.65, blue: 1.0, alpha: alpha))
        }
        c.fillEllipse(in: CGRect(x: x - w / 2, y: y - 1.5, width: w, height: 2.5))
        c.restoreGState()
    }

    private static func drawAmbientOrbitalDots(_ c: CGContext, center: CGPoint, t: Double, count: Int) {
        c.saveGState()
        for i in 0..<count {
            let phase = t * 1.1 + Double(i) * .pi
            let ox = center.x + CGFloat(cos(phase) * 16.0)
            let oy = center.y + CGFloat(sin(phase * 1.3) * 6.0)
            let color = Palette.fourColors[i % Palette.fourColors.count]
            c.setFillColor(color)
            c.fillEllipse(in: CGRect(x: ox - 1, y: oy - 1, width: 2.0, height: 2.0))
        }
        c.restoreGState()
    }

    private static func drawThrusterParticles(_ c: CGContext, origin: CGPoint, t: Double, compact: Bool) {
        let count = compact ? 4 : 6
        c.saveGState()
        for i in 0..<count {
            let age = (t * 2.4 + Double(i) / Double(count)).truncatingRemainder(dividingBy: 1.0)
            var rng = LCG(i * 31 + Int((t * 2.4).rounded(.down)))
            let spread = CGFloat((rng.next() - 0.5) * 13.0)
            let px = origin.x + spread - CGFloat(age * (compact ? 2.0 : 6.0))
            let py = origin.y + CGFloat(age * 6.0)
            let size = CGFloat(2.2 * (1.0 - age * 0.6))
            let color = Palette.fourColors[i % Palette.fourColors.count]
            if let comps = color.components, comps.count >= 3 {
                c.setFillColor(CGColor(srgbRed: comps[0], green: comps[1], blue: comps[2], alpha: CGFloat(1.0 - age)))
            }
            c.fill(CGRect(x: px, y: py, width: size, height: size))
        }
        c.restoreGState()
    }

    private static func drawOrbitingBlocks(_ c: CGContext, startX: CGFloat, midY: CGFloat, maxX: CGFloat, t: Double) {
        let span = max(12, maxX - startX)
        c.saveGState()
        for i in 0..<5 {
            let prog = (t * 0.95 + Double(i) * 0.2).truncatingRemainder(dividingBy: 1.0)
            let x = startX + CGFloat(prog) * span
            let waveY = CGFloat(sin(prog * .pi * 2.0 + Double(i)) * 5.0)
            let y = midY + waveY - 1.5
            let alpha = CGFloat(sin(prog * .pi))
            let color = Palette.fourColors[i % Palette.fourColors.count]
            if let comps = color.components, comps.count >= 3 {
                c.setFillColor(CGColor(srgbRed: comps[0], green: comps[1], blue: comps[2], alpha: alpha * 0.95))
            }
            let size: CGFloat = (i % 2 == 0) ? 3.2 : 2.4
            c.fill(CGRect(x: x, y: y, width: size, height: size))
        }
        c.restoreGState()
    }

    private static func drawQuestionGlyph(
        _ c: CGContext,
        origin: CGPoint,
        wobbleDeg: CGFloat
    ) {
        let pattern = [
            ".###.",
            "#...#",
            "....#",
            "..##.",
            "..#..",
            ".....",
            "..#..",
        ]
        let px: CGFloat = 1.6
        let w = px * 5
        let h = px * 7
        c.saveGState()
        c.translateBy(x: origin.x + w / 2, y: origin.y + h)
        c.rotate(by: wobbleDeg * .pi / 180)
        c.translateBy(x: -w / 2, y: -h)
        c.setFillColor(Palette.yellow)
        var rects: [CGRect] = []
        for (r, row) in pattern.enumerated() {
            for (col, ch) in row.enumerated() where ch == "#" {
                rects.append(CGRect(x: CGFloat(col) * px, y: CGFloat(r) * px, width: px, height: px))
            }
        }
        c.beginPath()
        c.addRects(rects)
        c.fillPath()
        c.restoreGState()
    }

    private static func drawDoneConfetti(_ c: CGContext, center: CGPoint, t: Double, compact: Bool) {
        let wavePeriod = 0.85
        let waveIdx = Int(t / wavePeriod)
        let age = (t - Double(waveIdx) * wavePeriod) / wavePeriod
        let count = compact ? 8 : 14

        c.saveGState()
        var rng = LCG(waveIdx * 97 + 13)
        for i in 0..<count {
            let ang = -Double.pi * (0.1 + 0.8 * rng.next())
            let speed = (compact ? 18.0 : 32.0) + 18.0 * rng.next()
            let dx = CGFloat(cos(ang) * speed * age)
            let dy = CGFloat(sin(ang) * speed * age + 24.0 * age * age)
            let x = center.x + dx
            let y = center.y - 2 + dy
            let color = Palette.fourColors[i % Palette.fourColors.count]
            let alpha = CGFloat(max(0, 1.0 - age))
            if let comps = color.components, comps.count >= 3 {
                c.setFillColor(CGColor(srgbRed: comps[0], green: comps[1], blue: comps[2], alpha: alpha))
            }
            let sz: CGFloat = age < 0.5 ? 2.6 : 1.8
            c.fill(CGRect(x: x, y: y, width: sz, height: sz))
        }
        c.restoreGState()
    }

    private static func drawVictoryStars(_ c: CGContext, center: CGPoint, t: Double, compact: Bool) {
        let offsets: [(CGFloat, CGFloat)] = compact
            ? [(-11, -7), (11, -7)]
            : [(-14, -7), (15, -8), (24, 1), (-16, 4)]

        c.saveGState()
        for (idx, off) in offsets.enumerated() {
            let twinkle = 0.45 + 0.55 * abs(sin(t * 3.4 + Double(idx) * 1.1))
            let color = Palette.fourColors[idx % Palette.fourColors.count]
            if let comps = color.components, comps.count >= 3 {
                c.setFillColor(CGColor(srgbRed: comps[0], green: comps[1], blue: comps[2], alpha: CGFloat(twinkle)))
            }
            let r = CGFloat(1.4 + twinkle * 1.1)
            let cx = center.x + off.0
            let cy = center.y + off.1
            // Crisp 4-point mini sparkle
            c.fill(CGRect(x: cx - r, y: cy - 0.5, width: r * 2, height: 1.0))
            c.fill(CGRect(x: cx - 0.5, y: cy - r, width: 1.0, height: r * 2))
        }
        c.restoreGState()
    }

    private static func rgb(_ value: UInt32) -> CGColor {
        CGColor(
            srgbRed: CGFloat((value >> 16) & 0xFF) / 255,
            green: CGFloat((value >> 8) & 0xFF) / 255,
            blue: CGFloat(value & 0xFF) / 255,
            alpha: 1
        )
    }
}

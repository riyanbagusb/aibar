import Cocoa
import CoreGraphics
#if canImport(AIBarCore)
import AIBarCore
#endif

enum MascotMood: String, Sendable, Equatable, CaseIterable {
    case idle
    case working
    case waiting
    case done

    var menuTitle: String {
        switch self {
        case .idle: return "Idle (Walk)"
        case .working: return "Working (Hammer & Bricks)"
        case .waiting: return "Waiting (Shrug ?)"
        case .done: return "Done (Confetti & Flag)"
        }
    }
}

/// Procedural 30 fps pixel mascot renderer (ported from nokzon/touchbar-claude)
/// supporting distinct color palettes for Claude Code and Antigravity CLI.
enum MascotRenderer {
    struct ArmPose {
        var dx: CGFloat = 0
        var dy: CGFloat = 0
        var rot: CGFloat = 0
    }

    enum EyeStyle {
        case normal
        case happy
    }

    struct Pose {
        var gx: CGFloat = 0
        var gy: CGFloat = 0
        var bodyDX: CGFloat = 0
        var bodyDY: CGFloat = 0
        var bodyRot: CGFloat = 0
        var bodySY: CGFloat = 1
        var eyeDX: CGFloat = 0
        var eyeDY: CGFloat = 0
        var blink: CGFloat = 1
        var eyes: EyeStyle = .normal
        var lArm = ArmPose()
        var rArm = ArmPose()
        var legRot: [CGFloat] = [0, 0, 0, 0]
        var legSY: [CGFloat] = [1, 1, 1, 1]
        var legLift: [CGFloat] = [0, 0, 0, 0]
        var rArmHidden = false
        var rArmReach: CGFloat = 0
        var legUpperDX: CGFloat = 0
        var legHipPivot = false
    }

    private struct Palette {
        let body: CGColor
        let eye: CGColor
        let confetti: [CGColor]

        static func forProvider(_ provider: AIProvider) -> Palette {
            switch provider {
            case .claude:
                return Palette(
                    body: rgb(0xD97757),
                    eye: rgb(0x2A1B16),
                    confetti: [rgb(0xD97757), rgb(0xC46686), rgb(0x6A9BCC)]
                )
            case .antigravity:
                return Palette(
                    body: rgb(0x4B8BF5),
                    eye: rgb(0x0E1B33),
                    confetti: [rgb(0x4B8BF5), rgb(0x5BD2D9), rgb(0xF2C14E)]
                )
            }
        }
    }

    private enum G {
        static let body = CGRect(x: 11, y: 0, width: 85, height: 60)
        static let lArm = CGRect(x: 0, y: 22, width: 22, height: 22)
        static let rArm = CGRect(x: 85, y: 22, width: 22, height: 22)
        static let lPivot = CGPoint(x: 11, y: 33)
        static let rPivot = CGPoint(x: 96, y: 33)
        static let eyeX: [CGFloat] = [20, 76]
        static let eyeY: CGFloat = 12
        static let eyeSize: CGFloat = 11
        static let legX: [CGFloat] = [11, 32, 64, 85]
        static let legW: CGFloat = 11
        static let hip: CGFloat = 60
        static let ground: CGFloat = 86
        static let bodyPivot = CGPoint(x: 53.5, y: 60)
        static let viewTop: CGFloat = -21
        static let viewUnits: CGFloat = 110
    }

    private enum Colors {
        static let wood = rgb(0x8A5A3B)
        static let steel = rgb(0xA7AFB8)
        static let steelDark = rgb(0x7D858F)
        static let brick = rgb(0xC9B8A6)
        static let brickNew = rgb(0xF0DCC4)
        static let gold = rgb(0xF2C14E)
        static let flagDark = rgb(0x4A4A4A)
        static let paper = rgb(0xF4F1EA)
        static let white = rgb(0xFFFFFF)
    }

    private static func rgb(_ value: UInt32) -> CGColor {
        CGColor(
            srgbRed: CGFloat((value >> 16) & 0xFF) / 255,
            green: CGFloat((value >> 8) & 0xFF) / 255,
            blue: CGFloat(value & 0xFF) / 255,
            alpha: 1
        )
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

    private static let walkDistance: CGFloat = 55
    private static let lookDuration = 3.4
    private static let walkDuration = 1.5
    private static let restDuration = 0.6
    private static let restAfterWalk = 1.8
    private static let idleHalf = restDuration + lookDuration + walkDuration + restAfterWalk
    private static let idleLoop = idleHalf * 2

    private static let hammerPeriod = 0.72
    private static let hammerImpact = 0.58

    private static let celebrateDuration = 3.0
    private static let stompFrame = 0.125

    private static let flagFrame = 0.08
    private enum FlagShape { case limp, half, edge, right, left, leftHigh }
    private struct FlagKey { let shape: FlagShape; let sway: CGFloat; let hand: CGFloat; let lhand: CGFloat }

    private static let flagRise: [FlagKey] = [
        FlagKey(shape: .limp, sway: 0, hand: 0, lhand: 0),
        FlagKey(shape: .half, sway: 0, hand: 0, lhand: 0),
        FlagKey(shape: .edge, sway: -2, hand: -1, lhand: 0),
    ]

    private static let flagLoop: [FlagKey] = [
        FlagKey(shape: .right, sway: -5, hand: -3, lhand: 4),
        FlagKey(shape: .right, sway: -5, hand: -4, lhand: 4),
        FlagKey(shape: .edge, sway: 0, hand: 0, lhand: 0),
        FlagKey(shape: .edge, sway: 0, hand: 0, lhand: 0),
        FlagKey(shape: .left, sway: 4, hand: 3, lhand: 0),
        FlagKey(shape: .left, sway: 4, hand: 4, lhand: 0),
        FlagKey(shape: .leftHigh, sway: 4, hand: 5, lhand: 0),
        FlagKey(shape: .leftHigh, sway: 0, hand: 5, lhand: 0),
        FlagKey(shape: .edge, sway: 0, hand: 0, lhand: 0),
    ]

    private static let burstY: [CGFloat] = [-65, -72, -76, -70, -58, -42, -22, 0]
    private static let burstFrames: [[(CGFloat, CGFloat, Int)]] = [
        [(43, 39, 0), (55, 39, 0), (103, 44, 1), (91, 56, 1), (18, 72, 2), (18, 84, 2),
         (56, 72, 1), (56, 84, 1), (103, 86, 0), (91, 98, 0), (30, 109, 2), (42, 121, 2),
         (113, 119, 2), (101, 131, 2)],
        [(67, 20, 0), (79, 20, 0), (135, 20, 1), (147, 20, 1), (67, 46, 1), (79, 58, 1),
         (19, 51, 2), (31, 63, 2), (114, 85, 0), (126, 85, 0), (54, 109, 2), (66, 109, 2),
         (149, 121, 2), (161, 133, 2)],
        [(81, 21, 0), (69, 33, 0), (149, 32, 1), (161, 44, 1), (69, 65, 1), (81, 65, 1),
         (12, 78, 2), (24, 78, 2), (116, 86, 0), (128, 98, 0), (55, 109, 2), (43, 121, 2),
         (163, 127, 2), (163, 139, 2)],
        [(73, 26, 0), (73, 38, 0), (204, 34, 1), (204, 46, 1), (67, 66, 1), (55, 78, 1),
         (17, 92, 2), (140, 92, 0), (152, 92, 0), (37, 119, 2), (37, 131, 2),
         (198, 136, 2), (186, 148, 2)],
        [(70, 56, 0), (82, 68, 0), (204, 88, 1), (70, 109, 1), (17, 120, 2), (157, 127, 0),
         (32, 154, 2), (198, 172, 2), (186, 184, 2)],
        [(59, 99, 0), (189, 127, 1), (17, 193, 2), (177, 222, 2)],
        [(17, 149, 0), (147, 176, 1)],
        [(17, 203, 1)],
    ]

    private static let questionGlyph = [
        ".###.",
        "#...#",
        "....#",
        "..##.",
        "..#..",
        ".....",
        "..#..",
    ]

    /// Draws the animated mascot into a flipped `NSGraphicsContext` / `CGContext`.
    static func draw(
        _ c: CGContext,
        bounds: CGRect,
        provider: AIProvider,
        mood: MascotMood,
        elapsed: Double,
        compact: Bool
    ) {
        let palette = Palette.forProvider(provider)
        let s0 = bounds.height / G.viewUnits
        let top = viewTop(mood: mood, t: elapsed)
        let s = bounds.height / (G.ground + 3 - top)
        let keepCentre = G.body.midX * (s0 - s)

        let baseX: CGFloat
        if compact {
            baseX = bounds.minX + (bounds.width - 107 * s0) / 2
        } else {
            baseX = bounds.minX + 6 + 18 * s0
        }
        let x0 = baseX + keepCentre

        c.saveGState()
        c.clip(to: bounds)
        c.translateBy(x: x0, y: bounds.minY - top * s)
        c.scaleBy(x: s, y: s)
        drawStage(c, palette: palette, mood: mood, t: elapsed, compact: compact)
        c.restoreGState()
    }

    private static func drawStage(
        _ c: CGContext,
        palette: Palette,
        mood: MascotMood,
        t: Double,
        compact: Bool
    ) {
        switch mood {
        case .idle:
            var p = idlePose(t)
            if compact { p.gx = 0 }
            drawMascot(c, p, palette: palette)

        case .waiting:
            drawMascot(c, waitingPose(t), palette: palette)
            drawBubble(c, t, palette: palette)

        case .working:
            if !compact {
                drawWall(c, t)
            }
            drawMascot(c, workingPose(t), palette: palette, prop: { ctx in
                drawHammer(ctx, palette: palette)
            })
            drawSparks(c, t)

        case .done:
            drawConfetti(c, t, palette: palette)
            if t < celebrateDuration {
                drawStompSprite(c, Int(t / stompFrame) % 8, palette: palette)
            } else {
                let tf = t - celebrateDuration
                drawMascot(c, flagPose(tf), palette: palette, bodyProp: { ctx in
                    drawFlag(ctx, tf, palette: palette)
                })
            }
        }
    }

    private static func viewTop(mood: MascotMood, t: Double) -> CGFloat {
        guard mood == .done else { return G.viewTop }
        let celebrateTop: CGFloat = -80
        if t <= celebrateDuration { return celebrateTop }
        return CGFloat(lerp(Double(celebrateTop), -38, power2InOut(seg(t - celebrateDuration, 0, 0.35))))
    }

    // MARK: - Math Helpers

    private static func clamp01(_ x: Double) -> Double { min(1, max(0, x)) }
    private static func seg(_ t: Double, _ a: Double, _ b: Double) -> Double { clamp01((t - a) / (b - a)) }
    private static func power2Out(_ x: Double) -> Double { 1 - (1 - x) * (1 - x) }
    private static func power2InOut(_ x: Double) -> Double { x < 0.5 ? 2 * x * x : 1 - pow(-2 * x + 2, 2) / 2 }
    private static func power3In(_ x: Double) -> Double { x * x * x }
    private static func sineOut(_ x: Double) -> Double { sin(x * .pi / 2) }
    private static func power1InOut(_ x: Double) -> Double { power2InOut(x) * 0.5 + x * 0.5 }
    private static func lerp(_ a: Double, _ b: Double, _ k: Double) -> Double { a + (b - a) * k }
    private static func rad(_ deg: CGFloat) -> CGFloat { deg * .pi / 180 }

    private static func mod(_ a: Double, _ b: Double) -> Double {
        let r = a.truncatingRemainder(dividingBy: b)
        return r < 0 ? r + b : r
    }

    // MARK: - Poses

    private static func breathe(_ p: inout Pose, _ t: Double) {
        let b = sin(t * 2 * .pi / 2.8)
        p.bodySY = 1 + 0.02 * CGFloat(b)
        p.lArm.dy -= 0.7 * CGFloat(b)
        p.rArm.dy -= 0.7 * CGFloat(b)
    }

    private static func blink(_ p: inout Pose, _ t: Double) {
        let bt = mod(t, 3.7)
        if bt > 3.56 || (Int(t / 3.7) % 3 == 2 && bt > 3.30 && bt < 3.42) {
            p.blink = 0.15
        }
    }

    private static func lean(_ p: inout Pose, _ k: Double) {
        let a = CGFloat(abs(k))
        let s: CGFloat = k < 0 ? -1 : 1
        p.eyeDX += 3 * s * a
        p.bodyRot += 3 * s * a
        p.bodyDX += 3 * s * a
        p.bodyDY -= 5 * a
        let rot: [CGFloat] = k < 0 ? [-7, -8, -8, -9] : [9, 8, 8, 7]
        let sy: [CGFloat] = k < 0 ? [0.35, 0.3, 0.2, 0.15] : [0.15, 0.2, 0.3, 0.35]
        for i in 0..<4 {
            p.legRot[i] += rot[i] * a
            p.legSY[i] += sy[i] * a
        }
    }

    private static func idlePose(_ t: Double) -> Pose {
        var p = Pose()
        let lt = mod(t, idleLoop)
        let goingBack = lt >= idleHalf
        let u = goingBack ? lt - idleHalf : lt
        let dir: CGFloat = goingBack ? -1 : 1
        let startX: CGFloat = goingBack ? walkDistance : 0
        p.gx = startX

        if u < restDuration {
            breathe(&p, u)
            blink(&p, t)
            return p
        }

        let v = u - restDuration
        if v < lookDuration {
            var k = 0.0
            if v < 1.0 {
                k = -power2Out(seg(v, 0, 0.35))
            } else if v < 2.0 {
                k = lerp(-1, 1, power2InOut(seg(v, 1.0, 1.35)))
            } else {
                k = 1 - power2Out(seg(v, 2.0, 2.3))
            }
            lean(&p, k)
            if v < 2.3 { blink(&p, t) }
            if v >= 2.3 { p.eyeDY = CGFloat(4 * power2Out(seg(v, 2.3, 2.45))) }
            if v >= 2.55 && v < 2.65 {
                let c = power3In(seg(v, 2.55, 2.65))
                p.bodyDY = CGFloat(8 * c)
                p.lArm.dy = CGFloat(4 * c)
                p.rArm.dy = CGFloat(4 * c)
            } else if v >= 2.65 && v < 3.15 {
                let h = v < 2.9 ? sineOut(seg(v, 2.65, 2.9)) : 1 - power3In(seg(v, 2.9, 3.15))
                p.gy = CGFloat(-14 * h)
                p.gx += dir * CGFloat(6 * seg(v, 2.65, 3.15))
            } else if v >= 3.15 {
                let c = power2Out(seg(v, 3.15, 3.4))
                p.gx += dir * 6
                p.bodyDY = CGFloat(9 * c)
                p.lArm.dy = CGFloat(-2 * c)
                p.rArm.dy = CGFloat(-2 * c)
                p.legHipPivot = true
                p.eyeDY = CGFloat(4 * (1 - c))
                p.eyeDX = 4 * dir * CGFloat(c)
            }
            return p
        }

        let w = v - lookDuration
        if w < walkDuration {
            let prog = power1InOut(seg(w, 0, walkDuration - 0.2))
            p.gx += dir * (6 + (walkDistance - 6) * CGFloat(prog))
            p.legHipPivot = true
            let phase = w / 0.26 * 2 * .pi
            let standUp = seg(w, walkDuration - 0.2, walkDuration)
            let low = 9 * (1 - power2Out(standUp))
            p.bodyDY = CGFloat(low + 1.5 * abs(sin(phase)) * (1 - standUp))
            p.eyeDX = 4 * dir
            for i in 0..<4 {
                let s = sin(phase + (i % 2 == 0 ? 0 : .pi)) * (1 - standUp)
                let up: CGFloat = s > 0.15 ? 7 : 0
                p.legLift[i] = CGFloat(low) + up
            }
            p.lArm.dy = CGFloat(-2 * (1 - standUp))
            p.rArm.dy = p.lArm.dy
        } else {
            p.gx = startX + dir * walkDistance
            breathe(&p, w - walkDuration)
            blink(&p, t)
        }
        return p
    }

    private static func hammerAngle(_ u: Double) -> Double {
        if u < 0.34 { return lerp(95, -35, power2Out(u / 0.34)) }
        if u < 0.48 { return -35 - 5 * sin(.pi * (u - 0.34) / 0.14) }
        if u < hammerImpact { return lerp(-35, 95, power3In((u - 0.48) / 0.10)) }
        return 95 - 10 * sin(.pi * (u - hammerImpact) / (hammerPeriod - hammerImpact))
    }

    private static func workingPose(_ t: Double) -> Pose {
        var p = Pose()
        let u = mod(t, hammerPeriod)
        let ang = hammerAngle(u)
        p.rArm.rot = CGFloat(ang)
        p.bodyRot = CGFloat((ang - 30) / 65 * 2.5)
        p.bodyDX = CGFloat((ang - 30) / 65 * 1.5)
        if u >= hammerImpact {
            let k = 1 - (u - hammerImpact) / (hammerPeriod - hammerImpact)
            p.bodySY = 1 - 0.05 * CGFloat(k)
            p.lArm.dy = 2 * CGFloat(k)
        }
        p.eyes = .normal
        p.eyeDX = 3
        p.rArmReach = 11
        for i in 0..<4 { p.legRot[i] = p.bodyRot * 0.8 }
        return p
    }

    private static func waitingPose(_ t: Double) -> Pose {
        var p = Pose()
        breathe(&p, t)
        blink(&p, t)
        p.eyeDY = -2
        let u = mod(t, 1.6)
        var lift = 0.0
        if u < 0.14 { lift = power2Out(u / 0.14) }
        else if u < 0.55 { lift = 1 }
        else if u < 0.68 { lift = lerp(1, -0.45, power3In(seg(u, 0.55, 0.68))) }
        else if u < 0.84 { lift = lerp(-0.45, 0.15, power2Out(seg(u, 0.68, 0.84))) }
        else if u < 0.96 { lift = lerp(0.15, 0, power2InOut(seg(u, 0.84, 0.96))) }
        p.lArm.dx = -11
        p.rArm.dx = 11
        let handsLower: CGFloat = 9
        p.lArm.dy += handsLower - CGFloat(8 * lift)
        p.rArm.dy += handsLower - CGFloat(8 * lift)
        p.bodyDY -= CGFloat(3 * max(0, lift))
        p.eyeDY -= CGFloat(1 * max(0, lift))
        return p
    }

    private static func flagKey(_ tf: Double) -> FlagKey {
        let step = Int(tf / flagFrame)
        return step < flagRise.count
            ? flagRise[step]
            : flagLoop[(step - flagRise.count) % flagLoop.count]
    }

    private static func flagPose(_ tf: Double) -> Pose {
        var p = Pose()
        let k = flagKey(tf)
        p.eyes = .happy
        p.rArmHidden = true
        p.bodyDX = k.sway
        p.legUpperDX = k.sway
        p.lArm.dx = -11
        p.lArm.dy = 10 + k.lhand
        return p
    }

    private static func flagCells(_ shape: FlagShape) -> [(Int, Int)] {
        var cells: [(Int, Int)] = []
        func column(_ c: Int, _ top: Int, _ bottom: Int, ragged: Bool = false) {
            guard bottom >= top else { return }
            for r in top...bottom where !(ragged && (r - top) % 2 == 1) {
                cells.append((c, r))
            }
        }
        switch shape {
        case .limp:
            column(1, 0, 4)
            column(2, 1, 5, ragged: true)
        case .half:
            for c in 1...5 { column(c, c / 2, c / 2 + 3, ragged: c == 5) }
        case .edge:
            column(-1, 0, 3)
            for c in 1...4 { column(c, c / 3, 5 - c / 2, ragged: c == 4) }
        case .right:
            for c in 1...7 {
                let top = max(0, (c - 2) / 2)
                column(c, top, top + 3, ragged: c == 7)
            }
        case .left:
            for c in 1...6 {
                let top = c <= 4 ? 0 : c - 4
                let bottom = c <= 3 ? 3 : c
                column(-c, top, bottom, ragged: c == 6)
            }
        case .leftHigh:
            for c in 1...7 {
                let top = c >= 4 ? -1 : 0
                let bottom = c <= 3 ? 4 : 3
                column(-c, top, bottom, ragged: c == 7)
            }
        }
        return cells
    }

    // MARK: - Drawing

    private static func applyArm(_ c: CGContext, _ a: ArmPose, pivot: CGPoint) {
        c.translateBy(x: a.dx, y: a.dy)
        c.translateBy(x: pivot.x, y: pivot.y)
        c.rotate(by: rad(a.rot))
        c.translateBy(x: -pivot.x, y: -pivot.y)
    }

    private static func applyBody(_ c: CGContext, _ p: Pose) {
        c.translateBy(x: p.bodyDX, y: p.bodyDY)
        c.translateBy(x: G.bodyPivot.x, y: G.bodyPivot.y)
        c.rotate(by: rad(p.bodyRot))
        c.scaleBy(x: 1, y: p.bodySY)
        c.translateBy(x: -G.bodyPivot.x, y: -G.bodyPivot.y)
    }

    private static func drawMascot(
        _ c: CGContext,
        _ p: Pose,
        palette: Palette,
        prop: ((CGContext) -> Void)? = nil,
        bodyProp: ((CGContext) -> Void)? = nil
    ) {
        c.saveGState()
        c.translateBy(x: p.gx, y: p.gy)

        c.saveGState()
        c.clip(to: CGRect(x: -60, y: -80, width: 300, height: 80 + G.ground))
        c.setFillColor(palette.body)
        for i in 0..<4 {
            c.saveGState()
            if p.legHipPivot {
                c.translateBy(x: G.legX[i] + G.legW / 2, y: G.hip + p.bodyDY)
                c.rotate(by: rad(p.legRot[i]))
                let len = G.ground - G.hip - p.legLift[i]
                c.fill(CGRect(x: -G.legW / 2, y: -6, width: G.legW, height: len + 6))
                c.restoreGState()
                continue
            }
            c.translateBy(x: G.legX[i] + G.legW / 2, y: G.ground)
            c.rotate(by: rad(p.legRot[i]))
            c.scaleBy(x: 1, y: p.legSY[i])
            let full = G.ground - G.hip + 6
            if p.legUpperDX != 0 {
                let foot: CGFloat = 9
                c.fill(CGRect(x: -G.legW / 2, y: -foot, width: G.legW, height: foot))
                c.fill(CGRect(x: -G.legW / 2 + p.legUpperDX, y: -full, width: G.legW, height: full - foot + 0.5))
            } else {
                c.fill(CGRect(x: -G.legW / 2, y: -full, width: G.legW, height: full - p.legLift[i]))
            }
            c.restoreGState()
        }
        c.restoreGState()

        c.saveGState()
        applyBody(c, p)
        c.setFillColor(palette.body)
        var arms = [(p.lArm, G.lArm, G.lPivot)]
        if !p.rArmHidden {
            var r = G.rArm
            r.size.width += p.rArmReach
            arms.append((p.rArm, r, G.rPivot))
        }
        for (arm, rect, pivot) in arms {
            c.saveGState()
            applyArm(c, arm, pivot: pivot)
            c.fill(rect)
            c.restoreGState()
        }
        c.fill(G.body)
        drawEyes(c, p, palette: palette)
        bodyProp?(c)
        if let prop {
            c.saveGState()
            applyArm(c, p.rArm, pivot: G.rPivot)
            prop(c)
            c.restoreGState()
        }
        c.restoreGState()
        c.restoreGState()
    }

    private static func drawEyes(_ c: CGContext, _ p: Pose, palette: Palette) {
        c.setFillColor(palette.eye)
        for ex in G.eyeX {
            let x = ex + p.eyeDX
            let y = G.eyeY + p.eyeDY
            switch p.eyes {
            case .normal:
                let h = G.eyeSize * p.blink
                c.fill(CGRect(x: x, y: y + (G.eyeSize - h) / 2, width: G.eyeSize, height: h))
            case .happy:
                let cx = (ex < G.body.midX ? G.body.midX - 24 : G.body.midX + 24) + p.eyeDX
                let hy = G.body.minY + 8.5 + p.eyeDY
                c.fill(CGRect(x: cx - 6, y: hy, width: 12, height: 6))
                c.fill(CGRect(x: cx - 12, y: hy + 6, width: 6, height: 6))
                c.fill(CGRect(x: cx + 6, y: hy + 6, width: 6, height: 6))
            }
        }
    }

    private static func drawHammer(_ c: CGContext, palette: Palette) {
        c.setFillColor(Colors.wood)
        c.fill(CGRect(x: 110, y: 4, width: 5, height: 30))
        c.setFillColor(Colors.steel)
        c.fill(CGRect(x: 101, y: -4, width: 23, height: 11))
        c.setFillColor(Colors.steelDark)
        c.fill(CGRect(x: 119, y: -4, width: 5, height: 11))
        // Re-fill arm segment on top so shoulder stays joined at all angles.
        c.setFillColor(palette.body)
        c.fill(CGRect(x: G.rArm.minX, y: G.rArm.minY, width: G.rArm.width + 11, height: G.rArm.height))
    }

    private static func drawFlag(_ c: CGContext, _ tf: Double, palette: Palette) {
        let k = flagKey(tf)
        let g: CGFloat = 6.5
        let handTop: CGFloat = G.rArm.minY
        let hx = G.rArm.minX + k.hand
        c.setFillColor(palette.body)
        c.fill(CGRect(x: hx, y: handTop, width: G.rArm.width, height: G.rArm.height))

        let poleX = hx + 15
        let topShift: CGFloat = k.shape == .leftHigh ? g : 0
        let poleTopY: CGFloat = handTop - 7 * g
        for (col, row) in flagCells(k.shape) {
            c.setFillColor((row + col) % 2 == 0 ? Colors.paper : Colors.flagDark)
            c.fill(CGRect(x: poleX + topShift + CGFloat(col) * g, y: poleTopY + CGFloat(row) * g, width: g, height: g))
        }
        c.setFillColor(Colors.white)
        var y = poleTopY
        while y < handTop {
            let lower = y >= handTop - 3 * g
            c.fill(CGRect(x: lower ? poleX : poleX + topShift, y: y, width: g, height: g + 0.3))
            y += g
        }
    }

    private static func drawWall(_ c: CGContext, _ t: Double) {
        let strikes = t < hammerImpact ? 0 : Int((t - hammerImpact) / hammerPeriod) + 1
        let n = (strikes / 2) % 17
        for i in 0..<n {
            let row = i / 4
            let col = i % 4
            var y = G.ground - CGFloat(row + 1) * 8 + 1
            let x = 135 + CGFloat(col) * 13 + (row % 2 == 1 ? 6 : 0)
            var color = Colors.brick
            if i == n - 1 {
                let landed = hammerImpact + Double(2 * n - 1) * hammerPeriod
                let k = clamp01((t - landed) / 0.16)
                y -= CGFloat(14 * (1 - k) * (1 - k))
                if t - landed < 0.5 { color = Colors.brickNew }
            }
            c.setFillColor(color)
            c.fill(CGRect(x: x, y: y, width: 12, height: 7))
        }
    }

    private static func drawSparks(_ c: CGContext, _ t: Double) {
        guard t >= hammerImpact else { return }
        let k = Int((t - hammerImpact) / hammerPeriod)
        let age = t - (hammerImpact + Double(k) * hammerPeriod)
        guard age < 0.26 else { return }
        var rng = LCG(k)
        for i in 0..<6 {
            let ang = -Double.pi * (0.15 + 0.7 * rng.next())
            let v = 90 + 80 * rng.next()
            let x = 133 + cos(ang) * v * age
            let y = 52 + sin(ang) * v * age + 260 * age * age
            c.setFillColor(i % 2 == 0 ? Colors.gold : Colors.paper)
            let sz: CGFloat = age < 0.15 ? 4 : 3
            c.fill(CGRect(x: (x / 2).rounded() * 2, y: (y / 2).rounded() * 2, width: sz, height: sz))
        }
    }

    private static func drawStompSprite(_ c: CGContext, _ frame: Int, palette: Palette) {
        let p: CGFloat = G.legW
        let mirrored = frame >= 5
        let f = frame >= 4 ? frame - 4 : frame
        func px(_ x: CGFloat) -> CGFloat { mirrored ? 8 - x : x }
        var rects: [CGRect] = []
        func cell(_ x0: CGFloat, _ y0: CGFloat, _ x1: CGFloat, _ y1: CGFloat) {
            let a = px(x0)
            let b = px(x1)
            rects.append(CGRect(
                x: G.body.minX + min(a, b) * p,
                y: G.ground - y1 * p,
                width: abs(b - a) * p,
                height: (y1 - y0) * p
            ))
        }
        var eyes: [(CGFloat, CGFloat)] = []
        if f == 0 {
            for lx in [0, 2, 5, 7] as [CGFloat] { cell(lx, 0, lx + 1, 1.5) }
            cell(0, 1, 8, 6.75)
            cell(-2, 1.75, 0, 3.75)
            cell(8, 1.75, 10, 3.75)
            eyes = [(0.9, 3.75), (5.9, 3.75)]
        } else {
            let reachHigh = f == 2
            let lift: CGFloat = (f == 2 || f == 3) ? 0.3 : 0
            let drop: CGFloat = reachHigh ? -0.25 : 0
            cell(0, 0, 1, 2.6); cell(2, 0, 3, 2.6)
            cell(5, lift, 6, 3.1); cell(7, lift, 8, 3.1)
            cell(0, 2.33 + drop, 2, 8.5 + drop)
            cell(2, 2.33 + drop, 4, 9.0 + drop)
            cell(4, 2.8 + drop, 8, 9.5 + drop)
            if reachHigh {
                cell(7.5, 8.2, 8, 9.6)
                cell(7.9, 8.25, 9.5, 10.45)
                cell(8, 7.9, 9.0, 8.3)
                cell(8, 7.6, 8.5, 7.95)
            } else {
                cell(7.75, 7.5, 9.75, 10.4)
            }
            if reachHigh { cell(-2, 2.9, 0, 4.9) } else { cell(-2, 4.25, 0, 6.3) }
            eyes = [(0.9, 6.45 + drop), (6.0, 7.5 + drop)]
        }
        c.setFillColor(palette.body)
        c.beginPath(); c.addRects(rects); c.fillPath()
        rects.removeAll()
        for (ex, ey) in eyes { cell(ex, ey, ex + 1, ey + 1) }
        c.setFillColor(palette.eye)
        c.beginPath(); c.addRects(rects); c.fillPath()
    }

    private static func drawConfetti(_ c: CGContext, _ t: Double, palette: Palette) {
        let cycle = 8 * stompFrame
        let k: CGFloat = 0.42
        let cellW = 235 * k
        let sq = 12 * k
        for (delay, mirrored) in [(stompFrame, false), (6 * stompFrame, true)] {
            guard t >= delay else { continue }
            let n = floor((t - delay) / cycle)
            let start = delay + n * cycle
            guard start < celebrateDuration else { continue }
            let frame = Int((t - start) / stompFrame)
            guard frame < 8 else { continue }
            let cellX = mirrored ? G.body.midX + 15 - cellW : G.body.midX - 15
            let cellY: CGFloat = -40 + burstY[frame] * 0.6
            for (x, y, col) in burstFrames[frame] {
                let lx = mirrored ? cellW - x * k - sq : x * k
                c.setFillColor(palette.confetti[col % palette.confetti.count])
                c.fill(CGRect(x: cellX + lx, y: cellY + y * k, width: sq, height: sq))
            }
        }
    }

    private static func drawBubble(_ c: CGContext, _ t: Double, palette: Palette) {
        let u = mod(t, 1.6)
        var hop = 0.0
        var tilt = 0.0
        if u < 0.16 { hop = sin(u / 0.16 * .pi / 2) }
        else if u < 0.55 { hop = 1; tilt = 12 * sin((u - 0.16) / 0.39 * 2 * .pi) }
        else if u < 0.7 { hop = 1 - power3In(seg(u, 0.55, 0.7)) * 1.25 }
        else if u < 0.86 { hop = lerp(-0.25, 0, power2Out(seg(u, 0.7, 0.86))) }
        let px: CGFloat = 4
        let w = px * 5
        let h = px * 7
        let origin = CGPoint(x: 114, y: -12 - CGFloat(hop) * 5)
        c.saveGState()
        c.translateBy(x: origin.x + w / 2, y: origin.y + h)
        c.rotate(by: rad(CGFloat(tilt)))
        c.translateBy(x: -w / 2, y: -h)
        c.setFillColor(palette.body)
        var rects: [CGRect] = []
        for (r, row) in questionGlyph.enumerated() {
            for (col, ch) in row.enumerated() where ch == "#" {
                rects.append(CGRect(x: CGFloat(col) * px, y: CGFloat(r) * px, width: px, height: px))
            }
        }
        c.beginPath(); c.addRects(rects); c.fillPath()
        c.restoreGState()
    }
}

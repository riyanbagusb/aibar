import AppKit
#if canImport(AIBarCore)
import AIBarCore
#endif

/// Provider-aware animated glyph for the Touch Bar:
///  - Claude: Anthropic coral 9-ray starburst
///  - Antigravity: electric blue 4-point sparkle
@MainActor
final class AIGlyphView: NSView {
    var provider: AIProvider = .claude {
        didSet {
            if oldValue != provider { needsDisplay = true }
        }
    }

    var isWorking: Bool = false

    private let claudeCoral = NSColor(srgbRed: 0.85, green: 0.47, blue: 0.34, alpha: 1)
    private let antigravityBlue = NSColor(srgbRed: 0.34, green: 0.60, blue: 1.0, alpha: 1)
    private var phase: CGFloat = 0
    nonisolated(unsafe) private var timer: Timer?

    init(frame frameRect: NSRect, provider: AIProvider, isWorking: Bool) {
        self.provider = provider
        self.isWorking = isWorking
        super.init(frame: frameRect)
        timer = Timer.scheduledTimer(withTimeInterval: 1.0 / 12.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.phase += self.isWorking ? 0.20 : 0.07
                self.needsDisplay = true
            }
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not used")
    }

    override var intrinsicContentSize: NSSize {
        NSSize(width: 30, height: 30)
    }

    override func draw(_ dirtyRect: NSRect) {
        switch provider {
        case .claude:
            drawClaudeStarburst()
        case .antigravity:
            drawAntigravitySparkle()
        }
    }

    private func drawClaudeStarburst() {
        let center = CGPoint(x: bounds.midX, y: bounds.midY)
        let amplitude: CGFloat = isWorking ? 0.14 : 0.08
        let breathe = (1.0 - amplitude) + amplitude * sin(phase)
        let rayLength = min(bounds.width, bounds.height) * 0.42 * breathe

        let path = NSBezierPath()
        path.lineWidth = 2
        path.lineCapStyle = .round

        let rayCount = 9
        for i in 0..<rayCount {
            let angle = (CGFloat(i) / CGFloat(rayCount)) * 2 * .pi + phase * 0.15
            path.move(to: CGPoint(
                x: center.x + cos(angle) * rayLength * 0.35,
                y: center.y + sin(angle) * rayLength * 0.35
            ))
            path.line(to: CGPoint(
                x: center.x + cos(angle) * rayLength,
                y: center.y + sin(angle) * rayLength
            ))
        }

        claudeCoral.setStroke()
        path.stroke()
    }

    private func drawAntigravitySparkle() {
        let center = CGPoint(x: bounds.midX, y: bounds.midY)
        let amplitude: CGFloat = isWorking ? 0.16 : 0.07
        let breathe = (1.0 - amplitude) + amplitude * sin(phase)
        let r = min(bounds.width, bounds.height) * 0.42 * breathe
        let inner = r * 0.26

        let path = NSBezierPath()
        let rotation = isWorking ? phase * 0.08 : 0

        func point(angle: CGFloat, radius: CGFloat) -> CGPoint {
            CGPoint(
                x: center.x + cos(angle + rotation) * radius,
                y: center.y + sin(angle + rotation) * radius
            )
        }

        let top = point(angle: .pi / 2, radius: r)
        let right = point(angle: 0, radius: r)
        let bottom = point(angle: -.pi / 2, radius: r)
        let left = point(angle: .pi, radius: r)

        let tr = point(angle: .pi / 4, radius: inner)
        let br = point(angle: -.pi / 4, radius: inner)
        let bl = point(angle: -3 * .pi / 4, radius: inner)
        let tl = point(angle: 3 * .pi / 4, radius: inner)

        path.move(to: top)
        path.curve(to: right, controlPoint1: tr, controlPoint2: tr)
        path.curve(to: bottom, controlPoint1: br, controlPoint2: br)
        path.curve(to: left, controlPoint1: bl, controlPoint2: bl)
        path.curve(to: top, controlPoint1: tl, controlPoint2: tl)
        path.close()

        antigravityBlue.setFill()
        path.fill()
    }

    deinit {
        timer?.invalidate()
    }
}

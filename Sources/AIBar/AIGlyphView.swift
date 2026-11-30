import AppKit
import QuartzCore
#if canImport(AIBarCore)
import AIBarCore
#endif

/// Animated 30 fps Touch Bar view that dispatches between the Claude pixel buddy
/// (`MascotRenderer`) and the Google Antigravity zero-gravity arch (`AntigravityMascotRenderer`).
@MainActor
final class AIGlyphView: NSView {
    var provider: AIProvider = .claude {
        didSet {
            if oldValue != provider {
                needsDisplay = true
            }
        }
    }

    var mood: MascotMood = .idle {
        didSet {
            if oldValue != mood {
                animStart = CACurrentMediaTime()
                needsDisplay = true
            }
        }
    }

    let compact: Bool
    var onTap: (() -> Void)?

    var isAnimationPaused: Bool = false {
        didSet {
            guard oldValue != isAnimationPaused else { return }
            if isAnimationPaused {
                timer?.invalidate()
                timer = nil
            } else {
                startTimer()
                needsDisplay = true
            }
        }
    }

    private var animStart = CACurrentMediaTime()
    nonisolated(unsafe) private var timer: Timer?

    init(frame frameRect: NSRect, provider: AIProvider, mood: MascotMood = .idle, compact: Bool = false) {
        self.provider = provider
        self.mood = mood
        self.compact = compact
        super.init(frame: frameRect)
        wantsLayer = true

        let tap = NSClickGestureRecognizer(target: self, action: #selector(handleTap))
        tap.allowedTouchTypes = .direct
        addGestureRecognizer(tap)

        startTimer()
    }

    private func startTimer() {
        guard timer == nil else { return }
        let timer = Timer(timeInterval: 1.0 / 30.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.needsDisplay = true
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not used")
    }

    override var isFlipped: Bool { true }

    override var intrinsicContentSize: NSSize {
        NSSize(width: compact ? 44 : 76, height: 30)
    }

    func restartAnimation() {
        animStart = CACurrentMediaTime()
        needsDisplay = true
    }

    @objc private func handleTap() {
        onTap?()
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let c = NSGraphicsContext.current?.cgContext else { return }
        let elapsed = max(0, CACurrentMediaTime() - animStart)
        switch provider {
        case .claude:
            MascotRenderer.draw(
                c,
                bounds: bounds,
                provider: .claude,
                mood: mood,
                elapsed: elapsed,
                compact: compact
            )
        case .antigravity:
            AntigravityMascotRenderer.draw(
                c,
                bounds: bounds,
                mood: mood,
                elapsed: elapsed,
                compact: compact
            )
        }
    }

    deinit {
        timer?.invalidate()
    }
}

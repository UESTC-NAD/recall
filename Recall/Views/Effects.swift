import SwiftUI

// MARK: - 背景

#if os(macOS)
import AppKit
private typealias AuroraRepresentable = NSViewRepresentable
private typealias AuroraBase = NSView
private typealias PlatformColor = NSColor
#else
import UIKit
private typealias AuroraRepresentable = UIViewRepresentable
private typealias AuroraBase = UIView
private typealias PlatformColor = UIColor
#endif

/// 会缓慢流动的极光背景：三团光斑，能跟着连击换色 —— 刷得越顺，背景越烫。
///
/// **光斑怎么飘交给 Core Animation，App 自己一帧都不画**（2026-10-17 改）。
/// 原来是 `TimelineView` 每秒 30 次重画一个 `Canvas` 再整屏 `.blur`，
/// 放着不动也吃掉 12% 的 CPU，手机上刷题刷到发烫。先试过拿掉模糊 —— 几乎没降：
/// 贵的不是模糊，是每一帧都把整个窗口重新排一遍版。帧率压到每秒半帧 CPU 就掉到 0.2%，
/// 所以只能让 App 每帧都不插手：光斑做成三层径向渐变，位置用无限循环的关键帧动画，
/// 由系统的渲染进程去跑。柔边靠渐变自己落下去（smoothstep 色标 + 半径放大 1.5 倍 +
/// 亮度压到 0.72），跟原来的模糊版并排画出来比过，看不出差别。
struct AuroraBackground: View {
    /// 主色，通常来自当前连击数。
    var tint: Color = Palette.violet
    /// 0...1，答对的瞬间会短暂拉满，让整屏亮一下。
    var intensity: Double = 0

    var body: some View {
        AuroraLayers(tint: PlatformColor(tint), intensity: intensity)
            .background(Palette.ink)
            .ignoresSafeArea()
            .allowsHitTesting(false)
    }
}

private struct AuroraLayers: AuroraRepresentable {
    var tint: PlatformColor
    var intensity: Double

    #if os(macOS)
    func makeNSView(context: Context) -> AuroraView { AuroraView() }
    func updateNSView(_ view: AuroraView, context: Context) { view.set(tint: tint, intensity: intensity) }
    #else
    func makeUIView(context: Context) -> AuroraView { AuroraView() }
    func updateUIView(_ view: AuroraView, context: Context) { view.set(tint: tint, intensity: intensity) }
    #endif
}

private final class AuroraView: AuroraBase {
    private struct Blob {
        var phase: Double
        var speed: Double
        var scale: Double
        var alpha: Double
        var color: PlatformColor?   // nil = 用连击色
    }

    private static let blobs: [Blob] = [
        Blob(phase: 0.0, speed: 0.11, scale: 0.75, alpha: 0.85, color: nil),
        Blob(phase: 2.1, speed: 0.08, scale: 0.62, alpha: 0.55, color: PlatformColor(Palette.hot)),
        Blob(phase: 4.3, speed: 0.13, scale: 0.55, alpha: 0.45, color: PlatformColor(Palette.cyan)),
    ]

    /// (位置, 亮度)：smoothstep 落到 0，没有硬边，代替原来那层模糊。
    private static let falloff: [(Double, Double)] = stride(from: 0.0, through: 1.0, by: 0.1).map { x in
        let e = 1 - x
        return (x, e * e * (3 - 2 * e))
    }

    private var layers: [CAGradientLayer] = []
    private var tint = PlatformColor(Palette.violet)
    private var intensity = 0.0
    private var laidOutFor: CGSize = .zero

    #if os(macOS)
    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        setUp()
    }
    // 跟 SwiftUI 一样左上角为原点，光斑的轨迹才跟原来一致。
    override var isFlipped: Bool { true }
    override func layout() { super.layout(); relayout() }
    #else
    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        setUp()
    }
    override func layoutSubviews() { super.layoutSubviews(); relayout() }
    #endif

    required init?(coder: NSCoder) { fatalError() }

    #if os(macOS)
    private var host: CALayer { layer! }
    #else
    private var host: CALayer { layer }
    #endif

    private func setUp() {
        for _ in Self.blobs {
            let g = CAGradientLayer()
            g.type = .radial
            g.startPoint = CGPoint(x: 0.5, y: 0.5)
            g.endPoint = CGPoint(x: 1, y: 1)
            g.locations = Self.falloff.map { NSNumber(value: $0.0) }
            host.addSublayer(g)
            layers.append(g)
        }
        paint(animated: false)
    }

    func set(tint: PlatformColor, intensity: Double) {
        guard tint != self.tint || intensity != self.intensity else { return }
        self.tint = tint
        self.intensity = intensity
        paint(animated: true)
    }

    /// 颜色和大小。答对那一下的变亮、变大，半秒缓出（跟原来的 `.easeOut(0.5)` 一样）。
    private func paint(animated: Bool) {
        CATransaction.begin()
        if animated {
            CATransaction.setAnimationDuration(0.5)
            CATransaction.setAnimationTimingFunction(CAMediaTimingFunction(name: .easeOut))
        } else {
            CATransaction.setDisableActions(true)
        }
        for (blob, g) in zip(Self.blobs, layers) {
            let peak = blob.alpha * (0.55 + intensity * 0.45) * 0.72
            let color = blob.color ?? tint
            g.colors = Self.falloff.map { color.withAlphaComponent(peak * $0.1).cgColor }
            g.setAffineTransform(CGAffineTransform(scaleX: 1 + intensity * 0.25, y: 1 + intensity * 0.25))
        }
        CATransaction.commit()
    }

    /// 尺寸变了才重铺轨迹（窗口缩放、手机转屏）。
    ///
    /// 轨迹是原来那条李萨如曲线：x、y 各自一条正弦关键帧动画，两个周期不整除，
    /// 合起来走出来的路永远不重复。`beginTime` 按绝对时间对齐，重铺不会跳一下。
    private func relayout() {
        let size = bounds.size
        guard size.width > 0, size.height > 0, size != laidOutFor else { return }
        laidOutFor = size
        let side = min(size.width, size.height)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for (blob, g) in zip(Self.blobs, layers) {
            let r = side * blob.scale * 1.5
            g.bounds = CGRect(x: 0, y: 0, width: r * 2, height: r * 2)
            g.position = CGPoint(x: size.width * 0.5, y: size.height * 0.42)
            g.removeAllAnimations()
            g.add(Self.wave(key: "position.x", period: 2 * .pi / blob.speed, phase: blob.phase,
                            value: { 0.5 + 0.33 * sin($0) }, scale: size.width), forKey: "x")
            g.add(Self.wave(key: "position.y", period: 2 * .pi / (blob.speed * 0.73), phase: blob.phase * 1.7,
                            value: { 0.42 + 0.34 * cos($0) }, scale: size.height), forKey: "y")
        }
        CATransaction.commit()
    }

    private static func wave(key: String, period: Double, phase: Double,
                             value: (Double) -> Double, scale: CGFloat) -> CAKeyframeAnimation {
        let steps = 48
        let a = CAKeyframeAnimation(keyPath: key)
        a.values = (0...steps).map { i in
            NSNumber(value: value(2 * .pi * Double(i) / Double(steps) + phase) * scale)
        }
        a.calculationMode = .cubic
        a.duration = period
        a.repeatCount = .infinity
        a.isRemovedOnCompletion = false
        // 跟原来一样按「现在是几点」定位置：开哪一屏都接着同一条轨迹。
        let now = CACurrentMediaTime()
        a.beginTime = now - now.truncatingRemainder(dividingBy: period)
        return a
    }
}

// MARK: - 粒子爆炸

/// 一次爆炸的描述。答对时生成，播完就丢。
struct Burst: Equatable, Identifiable {
    let id = UUID()
    var tint: Color
    /// 连击数，越高粒子越多、飞得越远。
    var power: Int
    var origin: UnitPoint = .center
    var startedAt = Date()

    static let duration: TimeInterval = 1.0
}

/// 答对时炸开的彩色粒子 + 一圈冲击波。
struct BurstLayer: View {
    let burst: Burst?

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 60.0, paused: burst == nil)) { timeline in
            Canvas { context, size in
                guard let burst else { return }
                let elapsed = timeline.date.timeIntervalSince(burst.startedAt)
                guard elapsed >= 0, elapsed <= Burst.duration else { return }
                let p = elapsed / Burst.duration
                let center = CGPoint(
                    x: burst.origin.x * size.width,
                    y: burst.origin.y * size.height
                )
                drawShockwave(context, center: center, size: size, p: p, tint: burst.tint)
                drawParticles(context, center: center, size: size, p: p, burst: burst)
            }
            .allowsHitTesting(false)
        }
    }

    private func drawShockwave(_ context: GraphicsContext, center: CGPoint, size: CGSize, p: Double, tint: Color) {
        let ease = 1 - pow(1 - p, 3)
        let radius = min(size.width, size.height) * 0.12 + ease * min(size.width, size.height) * 0.5
        let alpha = max(0, 0.5 - p * 0.6)
        let rect = CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)
        context.stroke(
            Path(ellipseIn: rect),
            with: .color(tint.opacity(alpha)),
            lineWidth: max(1, 10 * (1 - p))
        )
    }

    private func drawParticles(_ context: GraphicsContext, center: CGPoint, size: CGSize, p: Double, burst: Burst) {
        let count = 26 + min(burst.power, 12) * 6
        let reach = min(size.width, size.height) * (0.34 + Double(min(burst.power, 10)) * 0.02)
        let ease = 1 - pow(1 - p, 2.4)
        let palette = [burst.tint, .white, Palette.gold, Palette.cyan]

        for i in 0..<count {
            let angle = Self.noise(i, 1) * 2 * .pi
            let speed = 0.35 + Self.noise(i, 2) * 0.65
            let distance = reach * speed * ease
            // 一点重力，落下来比一直飞出去更像烟花。
            let gravity = reach * 0.55 * p * p * (0.4 + Self.noise(i, 5) * 0.6)
            let x = center.x + cos(angle) * distance
            let y = center.y + sin(angle) * distance + gravity
            let alpha = max(0, 1 - p * 1.15) * (0.5 + Self.noise(i, 3) * 0.5)
            guard alpha > 0.01 else { continue }
            let side = 3 + Self.noise(i, 4) * 7 * (1 - p * 0.5)
            let color = palette[i % palette.count]
            let rect = CGRect(x: x - side / 2, y: y - side / 2, width: side, height: side)
            context.fill(
                Path(roundedRect: rect, cornerRadius: side * 0.35),
                with: .color(color.opacity(alpha))
            )
        }
    }

    /// 确定性伪随机：同一个 i 每帧算出来一样，粒子才不会抖。
    private static func noise(_ i: Int, _ salt: Int) -> Double {
        let x = sin(Double(i) * 127.1 + Double(salt) * 311.7) * 43758.5453
        return x - floor(x)
    }
}

// MARK: - 答错的抖动

/// 左右快速摆几下。`animatableData` 从 0 走到 1 就是一整段抖动。
struct ShakeEffect: GeometryEffect {
    var travel: CGFloat = 10
    var shakes: CGFloat = 3
    var animatableData: CGFloat

    func effectValue(size: CGSize) -> ProjectionTransform {
        let offset = travel * sin(animatableData * .pi * shakes * 2) * (1 - animatableData)
        return ProjectionTransform(CGAffineTransform(translationX: offset, y: 0))
    }
}

// MARK: - 连击

/// 右上角的连击徽章。连击断了就整个消失，别留个「x0」在那。
struct ComboBadge: View {
    let combo: Int

    var body: some View {
        HStack(spacing: 5) {
            Text(symbol)
            Counter(value: combo, size: 16, weight: .heavy)
        }
        .font(.system(size: 15, weight: .heavy, design: .rounded))
        .foregroundStyle(.white)
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(
            Capsule().fill(
                LinearGradient(
                    colors: [Palette.combo(combo), Palette.combo(combo).opacity(0.55)],
                    startPoint: .topLeading, endPoint: .bottomTrailing
                )
            )
        )
        .shadow(color: Palette.combo(combo).opacity(0.55), radius: 12, y: 3)
        .scaleEffect(combo >= 10 ? 1.08 : 1)
        .animation(.spring(duration: 0.35, bounce: 0.5), value: combo)
    }

    private var symbol: String {
        switch combo {
        case ..<3: return "⚡️"
        case 3..<6: return "🔥"
        case 6..<10: return "🚀"
        default: return "👑"
        }
    }
}

// MARK: - 进度条

/// 顶部那条细进度条。
struct DrillProgressBar: View {
    let value: Double
    var tint: Color = Palette.violet

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.14))
                Capsule()
                    .fill(LinearGradient(colors: [tint, tint.opacity(0.6)],
                                         startPoint: .leading, endPoint: .trailing))
                    .frame(width: max(0, min(1, value)) * geo.size.width)
                    .shadow(color: tint.opacity(0.6), radius: 6)
            }
        }
        .frame(height: 6)
        .animation(.spring(duration: 0.45, bounce: 0.2), value: value)
    }
}

/// 卡组列表里的掌握度圆环。
struct MasteryRing: View {
    let value: Double
    var size: CGFloat = 44
    var tint: Color = Palette.good

    var body: some View {
        ZStack {
            Circle().strokeBorder(Color.white.opacity(0.14), lineWidth: 4)
            // 一点没掌握时不画弧线，否则圆头线帽会在顶上留一个小点。
            if value > 0.01 {
                Circle()
                    .trim(from: 0, to: min(1, value))
                    .stroke(tint, style: StrokeStyle(lineWidth: 4, lineCap: .round))
                    .rotationEffect(.degrees(-90))
            }
            Text("\(Int((value * 100).rounded()))")
                .font(.system(size: size * 0.3, weight: .bold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(Palette.textDim)
        }
        .frame(width: size, height: size)
    }
}

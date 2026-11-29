import SwiftUI

/// 全局配色。
///
/// 整个 App 锁死深色：一是刷题多半发生在碎片时间和床上，
/// 二是荧光色的爆炸效果只有压在深底上才有冲击力。
/// 配色。
///
/// 两条模式故意长得不一样：
/// 「刷」沿用闪题那套霓虹 —— 紫、洋红、青，连击越高背景越烫，不亮就刷不下去；
/// 「练」是另一套：低饱和的墨蓝，没有渐变没有光晕，字号更大、行距更宽。
/// 一坐下来眼睛就知道现在是哪种节奏，不需要看标题。
enum Palette {
    static let ink = Color(red: 0.043, green: 0.043, blue: 0.075)
    static let inkSoft = Color(red: 0.086, green: 0.086, blue: 0.137)

    static let violet = Color(red: 0.486, green: 0.361, blue: 1.0)
    static let hot = Color(red: 1.0, green: 0.239, blue: 0.498)
    static let cyan = Color(red: 0.239, green: 0.812, blue: 1.0)
    static let good = Color(red: 0.169, green: 0.878, blue: 0.549)
    static let bad = Color(red: 1.0, green: 0.302, blue: 0.302)
    static let gold = Color(red: 1.0, green: 0.769, blue: 0.239)

    static let text = Color.white
    static let textDim = Color.white.opacity(0.62)
    static let textFaint = Color.white.opacity(0.38)

    /// 卡片、按钮的玻璃底。
    static let surface = Color.white.opacity(0.07)
    static let surfaceStrong = Color.white.opacity(0.12)
    static let hairline = Color.white.opacity(0.12)

    // 给网页用的同一套颜色（`MathView` 里那块跑 MathJax 的浏览器）。
    // 两边分开写是没办法的事：CSS 认不了 SwiftUI 的 Color。改一边记得改另一边。
    static let textHex = "#ffffff"
    static let textDimHex = "rgba(255,255,255,0.62)"
    static let calmTextHex = "#e5eaf0"
    static let calmDimHex = "rgba(229,234,240,0.6)"

    // 「练」用的安静一套。没有荧光色，对比度压低，长时间盯着不累。
    static let calmInk = Color(red: 0.055, green: 0.071, blue: 0.106)
    static let calmSurface = Color(red: 0.102, green: 0.125, blue: 0.176)
    static let calmAccent = Color(red: 0.404, green: 0.624, blue: 0.839)
    static let calmText = Color(red: 0.898, green: 0.918, blue: 0.941)
    static let calmDim = Color(red: 0.898, green: 0.918, blue: 0.941).opacity(0.6)

    /// 某条模式的主色。
    static func accent(_ mode: Mode) -> Color {
        mode == .drill ? violet : calmAccent
    }

    /// 连击越高，主色越往「烫」的方向走。
    static func combo(_ combo: Int) -> Color {
        switch combo {
        case ..<3: return violet
        case 3..<6: return cyan
        case 6..<10: return gold
        default: return hot
        }
    }
}

extension View {
    /// 通用的玻璃卡片底。
    func glassCard(radius: CGFloat = 24, fill: Color = Palette.surface) -> some View {
        background(
            RoundedRectangle(cornerRadius: radius, style: .continuous)
                .fill(fill)
                .overlay(
                    RoundedRectangle(cornerRadius: radius, style: .continuous)
                        .strokeBorder(Palette.hairline, lineWidth: 1)
                )
        )
    }

    /// macOS 上没有触感，这个修饰符在那边是空操作，但写法能共用。
    func tap(_ trigger: some Equatable, _ feedback: SensoryFeedback) -> some View {
        sensoryFeedback(feedback, trigger: trigger)
    }
}

/// 可以随便输的数字框，外加几个常用值的快捷键。
///
/// 之前这里是几个固定档位的分段选择器 —— 但「一份材料该出多少题」
/// 只有用户自己知道，21 道就是 21 道，不该被四舍五入到最近的档。
struct NumberField: View {
    @Binding var value: Int
    var range: ClosedRange<Int> = 1...999
    var suffix: String = ""
    /// 加减号一下走多远。默认 1；token 数那种四位五位的填个大点的，
    /// 不然按一下动 1 等于按不动。
    var stride: Int = 1
    /// 一按就填好的常用值。
    var quick: [Int] = []

    @State private var text = ""
    @FocusState private var editing: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                step(-1, "minus")

                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    TextField("", text: $text)
                        .textFieldStyle(.plain)
                        .font(.system(size: 22, weight: .heavy, design: .rounded))
                        .monospacedDigit()
                        .multilineTextAlignment(.center)
                        .focused($editing)
                        #if os(iOS)
                        .keyboardType(.numberPad)
                        #endif
                        .frame(minWidth: 56)
                        .onChange(of: text) { _, new in
                            // **位数跟着上限走，不能写死 4 位。**
                            // 写死的时候，range 开到 128000 的那一格里
                            // 「16000」会被砍成「1600」—— 一按常用值就当场缩水十倍，
                            // 而且不报错。实测加「思考上限」那一格时撞上的。
                            let digits = String(new.filter(\.isNumber).prefix(String(range.upperBound).count))
                            if digits != new { text = digits; return }
                            // 边打边生效，但别在打字中途把 "1" 弹成下限。
                            if let n = Int(digits), range.contains(n) { value = n }
                        }
                        .onSubmit(commit)
                        .onChange(of: editing) { _, focused in if !focused { commit() } }
                    if !suffix.isEmpty {
                        Text(suffix)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(Palette.textFaint)
                    }
                }
                .frame(maxWidth: .infinity)

                step(1, "plus")
            }
            .padding(.vertical, 8)
            .padding(.horizontal, 10)
            .glassCard(radius: 16)

            if !quick.isEmpty {
                HStack(spacing: 8) {
                    ForEach(quick, id: \.self) { option in
                        Button {
                            value = option
                            text = "\(option)"
                            editing = false
                        } label: {
                            Text("\(option)")
                                .font(.system(size: 12, weight: .semibold, design: .rounded))
                                .monospacedDigit()
                                .foregroundStyle(value == option ? Palette.ink : Palette.textDim)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 6)
                                .background(
                                    Capsule().fill(value == option ? Palette.text : Palette.surface)
                                )
                        }
                        .buttonStyle(.plain)
                    }
                    Spacer()
                }
            }
        }
        .onAppear { text = "\(value)" }
        .onChange(of: value) { _, new in
            if !editing, text != "\(new)" { text = "\(new)" }
        }
    }

    private func step(_ delta: Int, _ icon: String) -> some View {
        Button {
            value = min(range.upperBound, max(range.lowerBound, value + delta * stride))
            text = "\(value)"
        } label: {
            Image(systemName: icon)
                .font(.system(size: 12, weight: .bold))
                .frame(width: 30, height: 30)
                .background(Circle().fill(Palette.surfaceStrong))
                .foregroundStyle(Palette.text)
        }
        .buttonStyle(.plain)
    }

    private func commit() {
        let parsed = Int(text) ?? value
        value = min(range.upperBound, max(range.lowerBound, parsed))
        text = "\(value)"
    }
}

/// 一段等宽数字，避免计数跳动时宽度抖。
struct Counter: View {
    let value: Int
    var size: CGFloat = 17
    var weight: Font.Weight = .bold

    var body: some View {
        Text("\(value)")
            .font(.system(size: size, weight: weight, design: .rounded))
            .monospacedDigit()
            .contentTransition(.numericText())
    }
}

/// 卡片里的小按钮（「问一下」「查词典」）：白字 + 半透明白底的胶囊。
///
/// 原来是紫色的字直接摆在卡片上，而刷那边的卡片底色本身就是紫的，混在一起看不清（用户 2026-10-21 说的）；
/// 字也小，手机上不好点。白色在三种底色（刷的紫、练的灰蓝、回顾）上都看得清。
struct PillButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(Palette.text)
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(Capsule().fill(Color.white.opacity(configuration.isPressed ? 0.26 : 0.16)))
            .overlay(Capsule().strokeBorder(Color.white.opacity(0.22), lineWidth: 1))
            .contentShape(Capsule())
    }
}

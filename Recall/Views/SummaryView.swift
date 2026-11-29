import SwiftUI

/// 刷的结算。
///
/// 主指标是「一遍过」，不是正确率 —— 错题会一直重来直到答对，
/// 正确率最后必然接近满分，看不出任何东西。
struct DrillSummaryView: View {
    let report: DrillReport
    /// 「再学一组」：今天的配额刷完了才有（`SessionTarget.extraGroup`），nil 就不摆。
    var more: (label: String, start: () -> Void)? = nil
    var onDone: () -> Void

    var body: some View {
        VStack(spacing: 22) {
            Spacer()
            Text(report.headline)
                .font(.system(size: 30, weight: .heavy, design: .rounded))
                .foregroundStyle(Palette.text)

            HStack(spacing: 26) {
                stat("\(report.firstTry)/\(report.planned)", "一遍过")
                stat("\(Int(report.firstTryRate * 100))%", "一遍过率")
                stat("\(report.bestCombo)", "最长连击")
                stat(report.elapsedText, "用时")
            }

            if report.flaggedForStudy > 0 {
                VStack(spacing: 6) {
                    Text("有 \(report.flaggedForStudy) 个知识点认都没认出来")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Palette.gold)
                    Text("它们已经排到「练」的队首了 —— 这种光靠刷是刷不会的")
                        .font(.caption)
                        .foregroundStyle(Palette.textDim)
                }
                .padding(14)
                .glassCard(radius: 14)
            }

            if !report.weakTags.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("错得最多的").font(.caption).foregroundStyle(Palette.textDim)
                    ForEach(report.weakTags, id: \.0) { tag, count in
                        Text("· \(tag)　\(count) 次")
                            .font(.system(size: 14))
                            .foregroundStyle(Palette.text)
                    }
                }
                .padding(14)
                .frame(maxWidth: 340, alignment: .leading)
                .glassCard(radius: 14)
            }

            Spacer()
            VStack(spacing: 10) {
                if let more {
                    Button(action: more.start) {
                        VStack(spacing: 2) {
                            Text("再学一组")
                                .font(.system(size: 15, weight: .bold, design: .rounded))
                            Text(more.label).font(.caption2).opacity(0.75)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .background(Capsule().strokeBorder(Palette.violet, lineWidth: 1.5))
                        .foregroundStyle(Palette.text)
                    }
                    .buttonStyle(.plain)
                }
                Button(action: onDone) {
                    Text("回到首页")
                        .font(.system(size: 15, weight: .bold, design: .rounded))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                        .background(Capsule().fill(Palette.violet))
                        .foregroundStyle(.white)
                }
                .buttonStyle(.plain)
                .keyboardShortcut(.defaultAction)
            }
            .frame(maxWidth: 320)
            .padding(.bottom, 28)
        }
        .padding(24)
    }

    private func stat(_ value: String, _ label: String) -> some View {
        VStack(spacing: 3) {
            Text(value).font(.system(size: 22, weight: .heavy, design: .rounded)).foregroundStyle(Palette.text)
            Text(label).font(.caption2).foregroundStyle(Palette.textFaint)
        }
    }
}

/// 练的结算。
///
/// 这里不看正确率 —— 一轮就六道题，分母太小，波动全是噪声。
/// 看的是「有几个是自己独立做出来的」。
struct StudySummaryView: View {
    let report: StudyReport
    var onDone: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            Spacer()
            Text(report.headline)
                .font(.system(size: 26, weight: .bold))
                .foregroundStyle(Palette.calmText)

            VStack(alignment: .leading, spacing: 10) {
                line("独立做出来", "\(report.solved) / \(report.planned)", Palette.good)
                if report.partial > 0 { line("说到一半", "\(report.partial)", Palette.gold) }
                if report.missed > 0 { line("没做出来", "\(report.missed)", Palette.bad) }
                if report.marked > 0 { line("标了想再看", "\(report.marked)", Palette.calmAccent) }
                line("用时", report.elapsedText, Palette.calmDim)
            }
            .padding(18)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 16).fill(Palette.calmSurface))

            if report.comingBackTomorrow > 0 {
                Text("明天会有 \(report.comingBackTomorrow) 道回来找你。今天看过答案就算了，隔一晚才知道记没记住。")
                    .font(.footnote)
                    .foregroundStyle(Palette.calmDim)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer()
            Button(action: onDone) {
                Text("回到首页")
                    .font(.system(size: 15, weight: .semibold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 14)
                    .background(RoundedRectangle(cornerRadius: 12).fill(Palette.calmAccent))
                    .foregroundStyle(.white)
            }
            .buttonStyle(.plain)
            .keyboardShortcut(.defaultAction)
        }
        .padding(26)
        .frame(maxWidth: 520)
    }

    private func line(_ label: String, _ value: String, _ tint: Color) -> some View {
        HStack {
            Text(label).font(.system(size: 14)).foregroundStyle(Palette.calmDim)
            Spacer()
            Text(value).font(.system(size: 17, weight: .semibold)).foregroundStyle(tint)
        }
    }
}

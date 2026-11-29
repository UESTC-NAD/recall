import SwiftUI

/// 一个知识点的全貌：两条进度、要点、公式、挂在它下面的题、做过的记录。
///
/// 这一页也是「题库是知识点而不是题目」这个设计最直观的证据 ——
/// 同一条知识点底下挂着它的各种问法，进度记在知识点上，不记在某一道题上。
struct AtomDetailView: View {
    @Environment(Library.self) private var library
    let atomID: UUID

    private var atom: Atom? { library.atom(atomID) }

    var body: some View {
        ZStack {
            Palette.ink.ignoresSafeArea()
            if let atom {
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        header(atom)
                        tracks(atom)
                        if atom.kind == .word {
                            HStack(spacing: 14) {
                                SpeakButton(word: atom.title, phonetic: atom.phonetic).font(.callout)
                                DictionaryLink(word: atom.title)
                            }
                        }
                        if !atom.statement.isEmpty {
                            section(atom.kind == .word ? "常用释义" : "标准陈述") {
                                if atom.kind == .word {
                                    SelectableText(text: atom.statement)
                                } else {
                                    Text(RichText.line(atom.statement))
                                        .font(.system(size: 15))
                                        .foregroundStyle(Palette.text)
                                        .lineSpacing(5)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                            }
                        }
                        if !atom.points.isEmpty {
                            section("要点（\(atom.points.count) 条）") {
                                VStack(alignment: .leading, spacing: 10) {
                                    ForEach(atom.points) { point in
                                        VStack(alignment: .leading, spacing: 3) {
                                            Text(RichText.line(point.text))
                                                .font(.system(size: 14))
                                                .foregroundStyle(Palette.text)
                                                .fixedSize(horizontal: false, vertical: true)
                                            if !point.keyword.isEmpty {
                                                Text("关键词：\(point.keyword)　常见错法：\(point.distractors.isEmpty ? "（借邻居的）" : point.distractors.joined(separator: "、"))")
                                                    .font(.caption2)
                                                    .foregroundStyle(Palette.textFaint)
                                            }
                                        }
                                    }
                                }
                            }
                        }
                        if let formula = atom.formula {
                            section("公式") {
                                VStack(alignment: .leading, spacing: 6) {
                                    Text(formula.latex)
                                        .font(.system(size: 17, design: .monospaced))
                                        .foregroundStyle(Palette.cyan)
                                    ForEach(formula.symbols) { symbol in
                                        Text("\(symbol.symbol) — \(symbol.meaning)\(symbol.unit.isEmpty ? "" : "（\(symbol.unit)）")")
                                            .font(.system(size: 13))
                                            .foregroundStyle(Palette.textDim)
                                    }
                                }
                            }
                        }
                        if !atom.numeric.isEmpty {
                            section("计算题（\(atom.numeric.count) 道）") {
                                VStack(alignment: .leading, spacing: 8) {
                                    ForEach(atom.numeric) { spec in
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(spec.prompt).font(.system(size: 14)).foregroundStyle(Palette.text)
                                            Text("答案 \(spec.answer.display)　容差 \(spec.answer.tolerance.label)")
                                                .font(.caption2).foregroundStyle(Palette.textFaint)
                                        }
                                    }
                                }
                            }
                        }
                        items(atom)
                        history(atom)
                    }
                    .padding(20)
                    .frame(maxWidth: 760)
                    .frame(maxWidth: .infinity)
                }
            } else {
                Text("这个知识点不在了").foregroundStyle(Palette.textDim)
            }
        }
        .navigationTitle(atom?.title ?? "")
    }

    private func header(_ atom: Atom) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(RichText.line(atom.title))
                .font(.system(size: 24, weight: .bold))
                .foregroundStyle(Palette.text)
            HStack(spacing: 8) {
                Text(atom.kind.label)
                if !atom.chapter.isEmpty { Text(atom.chapter) }
                if !atom.section.isEmpty { Text(atom.section) }
                if let basis = atom.basis {
                    Text(basis.label).foregroundStyle(basis == .marked ? Palette.violet : Palette.gold)
                }
                if let prep = atom.prep {
                    Text("\(prep.label)时抽的").foregroundStyle(prep == .preview ? Palette.cyan : Palette.good)
                }
                ForEach(atom.tags, id: \.self) { Text("#\($0)") }
            }
            .font(.caption)
            .foregroundStyle(Palette.textFaint)
            if !atom.source.label.isEmpty {
                Text("出处：\(atom.source.label)").font(.caption2).foregroundStyle(Palette.textFaint)
            }
        }
    }

    private func tracks(_ atom: Atom) -> some View {
        HStack(spacing: 12) {
            trackCard(atom.recognition, "认得", "刷", Palette.violet)
            trackCard(atom.production, "会做", "练", Palette.calmAccent)
        }
    }

    private func trackCard(_ track: Track, _ title: String, _ mode: String, _ tint: Color) -> some View {
        HStack(spacing: 12) {
            MasteryRing(value: track.progress, size: 40, tint: tint)
            VStack(alignment: .leading, spacing: 2) {
                Text("\(title)（\(mode)）").font(.system(size: 14, weight: .semibold)).foregroundStyle(Palette.text)
                Text(track.isNew ? "还没做过" : "做过 \(track.seen) 次，错 \(track.wrong) 次")
                    .font(.caption2).foregroundStyle(Palette.textDim)
                // 练那条是各道书上的题汇总的：还有没做过的题时到期时间是「很久以前」，照实说「现在就能做」。
                Text(track.isDue(now: .now) ? "现在就能做" : "下次 \(relative(track.dueAt))")
                    .font(.caption2).foregroundStyle(Palette.textFaint)
            }
            Spacer()
        }
        .padding(12)
        .glassCard(radius: 14)
    }

    private func items(_ atom: Atom) -> some View {
        let bucket = library.items(of: atom.id)
        return Group {
            if !bucket.isEmpty {
                section("挂在它下面的题（\(bucket.count) 道）") {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(bucket) { item in
                            HStack(alignment: .top, spacing: 8) {
                                Text(item.kind.label)
                                    .font(.caption2)
                                    .padding(.horizontal, 6).padding(.vertical, 2)
                                    .background(Capsule().fill(Palette.surfaceStrong))
                                    // 颜色按**来源**分：自己拼的归刷（紫），教辅原题归练（青）。
                                    .foregroundStyle(item.origin == .manual ? Palette.calmAccent : Palette.violet)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(RichText.line(item.payload.displayPrompt))
                                        .font(.system(size: 13))
                                        .foregroundStyle(item.retired ? Palette.textFaint : Palette.text)
                                        .strikethrough(item.retired)
                                        .fixedSize(horizontal: false, vertical: true)
                                    Text("\(item.origin.label)　出过 \(item.stats.shown) 次\(item.stats.firstTryRate.map { "，一遍过 \(Int($0 * 100))%" } ?? "")"
                                         + studyDue(item))
                                        .font(.caption2).foregroundStyle(Palette.textFaint)
                                }
                                Spacer(minLength: 0)
                                if !item.retired {
                                    Button {
                                        library.flagItem(item)
                                    } label: {
                                        Text("这题烂").font(.caption2).foregroundStyle(Palette.bad)
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    /// 书上的原题各自排期（`Item.track`），每道题后面写它自己下次什么时候出。
    private func studyDue(_ item: Item) -> String {
        guard item.origin == .manual, !item.retired else { return "" }
        let track = item.studyTrack
        if track.isNew { return "　练：还没做过" }
        return track.dueAt <= .now ? "　练：到期了" : "　练：下次 \(relative(track.dueAt))"
    }

    private func history(_ atom: Atom) -> some View {
        let logs = library.recentLogs.filter { $0.atomID == atom.id }.suffix(8).reversed()
        return Group {
            if !logs.isEmpty {
                section("最近做过") {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(Array(logs)) { log in
                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 8) {
                                    Text(log.mode.label).foregroundStyle(log.mode == .drill ? Palette.violet : Palette.calmAccent)
                                    Text(log.kind.label).foregroundStyle(Palette.textDim)
                                    Text(outcomeText(log.outcome))
                                        .foregroundStyle(log.outcome.isRight ? Palette.good : Palette.bad)
                                    Spacer()
                                    Text(relative(log.at)).foregroundStyle(Palette.textFaint)
                                }
                                .font(.caption)
                                if let scratch = log.scratch, !scratch.isEmpty {
                                    Text("草稿：\(scratch)")
                                        .font(.system(size: 11, design: .monospaced))
                                        .foregroundStyle(Palette.textFaint)
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.caption).foregroundStyle(Palette.textDim)
            content()
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(14)
                .glassCard(radius: 14)
        }
    }

    private func outcomeText(_ outcome: Outcome) -> String {
        switch outcome {
        case .right: return "对"
        case .half: return "半对"
        case .wrong: return "错"
        case .skipped: return "跳过"
        }
    }

    private func relative(_ date: Date) -> String {
        let formatter = RelativeDateTimeFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.unitsStyle = .short
        return formatter.localizedString(for: date, relativeTo: .now)
    }
}

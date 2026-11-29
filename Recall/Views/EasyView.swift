import SwiftUI

/// 「简单题」：他觉得已经会了、标了先不出的那些（用户 2026-10-17 要的）。在这儿放回来，照旧出。
///
/// 刷里标的是知识点，练里标的是那一道书上的题，两摞分开摆 —— 放回来的东西不一样，混在一起看不出放回的是什么。
/// 放回来不动进度：标之前排到哪天，放回来就是哪天（过了就是今天到期）。
struct EasyView: View {
    @Environment(Library.self) private var library
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let atoms = library.easyAtoms()
        let items = library.easyItems()
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("简单题").font(.system(size: 18, weight: .bold)).foregroundStyle(Palette.text)
                Text("\(atoms.count + items.count) 道").font(.caption).foregroundStyle(Palette.textFaint)
                Spacer()
                Button("关上") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            .padding(16)
            Divider().overlay(Palette.hairline)
            if atoms.isEmpty && items.isEmpty {
                Text("没有标成简单的。答对之后点「简单，以后先不出」，就会挪到这儿。")
                    .font(.callout).foregroundStyle(Palette.textFaint)
                    .padding(24)
                Spacer()
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 14) {
                        Text("这些现在都不出。觉得又生疏了，点「放回来」就照旧出。")
                            .font(.caption).foregroundStyle(Palette.textFaint)
                        if !atoms.isEmpty {
                            Text("刷 · 知识点").font(.caption.bold()).foregroundStyle(Palette.violet)
                            ForEach(atoms) { atom in atomCard(atom) }
                        }
                        if !items.isEmpty {
                            Text("练 · 书上的题").font(.caption.bold()).foregroundStyle(Palette.cyan)
                            ForEach(items, id: \.item.id) { pair in itemCard(pair.atom, pair.item) }
                        }
                    }
                    .padding(16)
                    .frame(maxWidth: 760)
                    .frame(maxWidth: .infinity)
                }
            }
        }
        .background(Palette.ink.ignoresSafeArea())
        .windowSize(width: 880, height: 700)
    }

    private func atomCard(_ atom: Atom) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            FormulaText(text: atom.title, font: .system(size: 14, weight: .semibold), size: 14,
                        color: Palette.text, webColor: Palette.textHex, interactive: false)
            if !atom.statement.isEmpty, atom.statement != atom.title {
                FormulaText(text: atom.statement, font: .system(size: 13), size: 13,
                            color: Palette.textDim, webColor: Palette.textDimHex, interactive: false)
            }
            putBack { library.setEasy(atom.id, false) }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard(radius: 12)
    }

    private func itemCard(_ atom: Atom, _ item: Item) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            FormulaText(text: atom.title, font: .system(size: 13, weight: .semibold), size: 13,
                        color: Palette.textDim, webColor: Palette.textDimHex, interactive: false)
            QuestionFace(payload: item.payload, mode: .study, promptSize: 15, figure: item.figure)
            putBack { library.setEasy(item, false) }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassCard(radius: 12)
    }

    private func putBack(_ action: @escaping () -> Void) -> some View {
        HStack {
            Spacer()
            Button("放回来（照旧出）", action: action)
                .buttonStyle(.plain).font(.caption).foregroundStyle(Palette.violet)
        }
    }
}

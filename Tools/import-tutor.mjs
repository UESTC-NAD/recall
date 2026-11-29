#!/usr/bin/env node
// 把「网络安全 · 考场合订本」里的课本习题抽成一份题库草稿。
//
// 为什么从这里抽，而不是把 PDF 丢给模型：
// 合订本里的单选题带着课本自己给的四个选项和解析 —— 干扰项是出题人写的，
// 比任何模型现编的都像真的。一道题里其实藏着一条完整的知识点：
// 「题干 + 正确选项」是要点，另外三个选项就是现成的常见错法。
//
//   node Tools/import-tutor.mjs [合订本.html] [输出.json]
//
// 产物是「宽容格式」的导入文件（见 题库/格式.md），在 App 里用「导入题库」读进去。

import { readFileSync, writeFileSync } from 'node:fs'

const SOURCE = process.argv[2]
  ?? '合订本.html'
// 出处只记**文件名**，不记完整路径。教辅在 iCloud 里，每台设备路径都不一样，
// 存绝对路径的话换台机器整条出处就废了。App 靠「设置里指一次的教辅根目录 + 这个名字」找回来。
const SOURCE_REF = SOURCE.split('/').pop()
const OUT = process.argv[3] ?? '题库/网络安全-课本习题.json'  // 源材料有版权，产物别提交进仓库

const html = readFileSync(SOURCE, 'utf8')

// ── 工具 ────────────────────────────────────────────────────────────

const text = (s) => s
  .replace(/<br\s*\/?>/g, ' ')
  .replace(/<[^>]+>/g, '')
  .replace(/&nbsp;/g, ' ')
  .replace(/&amp;/g, '&')
  .replace(/&lt;/g, '<')
  .replace(/&gt;/g, '>')
  .replace(/&quot;/g, '"')
  .replace(/&#39;/g, "'")
  .replace(/\s+/g, ' ')
  .trim()

/** 章头 `<div class="chead" id="chNN">` 的位置表，用来判断某道题属于哪一章。 */
const chapters = [...html.matchAll(/<div class="chead[^"]*" id="ch(\d+)">([\s\S]{0,600}?)<div class="pos">/g)]
  .map((m) => {
    const number = Number(m[1])
    // 章名在章头的 <h2> 里，章号在 .chead-n 里，拼成「第 3 章 消息认证与身份认证」。
    const name = text(m[2].match(/<h2>([\s\S]*?)<\/h2>/)?.[1] ?? '')
    return { at: m.index, number, title: name ? `第 ${number} 章 ${name}` : `第 ${number} 章` }
  })

const chapterAt = (index) => {
  let found = null
  for (const chapter of chapters) {
    if (chapter.at <= index) found = chapter
    else break
  }
  return found ?? { number: 0, title: '未分章' }
}

/** 题干里的空：课本印的是全角括号加一个表意空格。 */
const BLANK = /（\s*[　\s]*\s*）/

// ── 单项选择题 ──────────────────────────────────────────────────────

const problems = []
const atoms = []

for (const block of html.matchAll(/<div class="mc">([\s\S]*?)<\/div>\s*<\/div>/g)) {
  const body = block[1]
  const head = body.match(/<div class="mc-h">([\s\S]*?)<\/div>/)
  const optionsBlock = body.match(/<div class="mc-o">([\s\S]*?)<\/div>/)
  const answerBlock = body.match(/<div class="mc-a">([\s\S]*?)$/)
  if (!head || !optionsBlock) continue

  const number = text(head[1].match(/<span class="qn">(.*?)<\/span>/)?.[1] ?? '')
  const stem = text(head[1].replace(/<span class="qn">.*?<\/span>/, ''))
  const spans = [...optionsBlock[1].matchAll(/<span( class="ok")?>([\s\S]*?)<\/span>/g)]
  const options = spans.map((s) => text(s[2]).replace(/\s*✓\s*$/, '').replace(/^[A-D][.、]\s*/, ''))
  const answerIndex = spans.findIndex((s) => s[1])
  const explain = answerBlock ? text(answerBlock[1]).replace(/<\/div>\s*$/, '') : ''
  // 解析开头的「B。」是答案字母，留在 note 里有用（原题选项不打乱），
  // 但当知识点的标准陈述用时得去掉 —— 回忆题里冒出一个孤零零的字母很怪。
  const statement = explain.replace(/^[A-D]+\s*[。、．.]\s*/, '')

  const chapter = chapterAt(block.index)
  const label = `${chapter.title} 单选第 ${number} 题`

  if (options.length < 2 || answerIndex < 0) {
    // 合订本里有几道是「三题共用一组选项」的合并块，机器拆不开。
    // 报出来让人自己决定要不要手工补，别硬拆成一道错题。
    problems.push(`${label}：选项或正确答案抽不出来（多半是几道题共用一组选项，需要手工补）`)
    continue
  }

  const atom = {
    title: titleFrom(stem),
    kind: 'fact',
    statement,
    chapter: chapter.title,
    tags: ['课本习题'],
    source: { label, path: SOURCE_REF, anchor: `ch${String(chapter.number).padStart(2, '0')}` },
    points: [],
    items: [{
      kind: 'choice',
      prompt: stem,
      options,
      answerIndex,
      note: explain,
    }],
  }

  // 题干 + 正确选项 = 一条要点；另外三个选项是课本作者写的常见错法。
  // 有了这一条，判断题和别的选择题就都能自动造出来了。
  if (BLANK.test(stem)) {
    atom.points.push({
      text: stem.replace(BLANK, options[answerIndex]).replace(/。\s*$/, ''),
      keyword: options[answerIndex],
      distractors: options.filter((_, i) => i !== answerIndex),
    })
  } else {
    problems.push(`${label}：题干里找不到「（　）」，只能当原题用，出不了判断题`)
  }

  atoms.push(atom)
}

// ── 问答题（答题骨架）───────────────────────────────────────────────

for (const block of html.matchAll(/<div class="qa">([\s\S]*?)<div class="qa-src">([\s\S]*?)<\/div>\s*<\/div>/g)) {
  const body = block[1]
  const head = body.match(/<div class="qa-h">([\s\S]*?)<\/div>/)
  const skeleton = body.match(/<div class="qa-b">([\s\S]*?)<\/div>\s*$/)
  if (!head) continue

  const number = text(head[1].match(/<span class="qn">(.*?)<\/span>/)?.[1] ?? '')
  const question = text(head[1].replace(/<span class="qn">.*?<\/span>/, ''))
  const paragraphs = [...(skeleton?.[1] ?? '').matchAll(/<p[^>]*>([\s\S]*?)<\/p>/g)]
    .map((p) => text(p[1]))
    .filter(Boolean)

  const chapter = chapterAt(block.index)
  const label = `${chapter.title} 问答第 ${number} 题`
  if (paragraphs.length === 0) {
    problems.push(`${label}：答题骨架是空的`)
    continue
  }

  atoms.push({
    title: titleFrom(question),
    kind: 'concept',
    statement: paragraphs.join(' '),
    chapter: chapter.title,
    tags: ['课本习题', '问答'],
    source: { label: `${label} · ${text(block[2])}`, path: SOURCE_REF, anchor: `ch${String(chapter.number).padStart(2, '0')}` },
    // 答题骨架的每一段就是一条要点 —— 自述题按它判命中。
    // 关键词留空：段落里该挖哪个词，机器猜不准，猜错了比不挖更糟。
    points: paragraphs.map((p) => ({ text: p, keyword: '', distractors: [] })),
    items: [{ kind: 'free', prompt: question, note: paragraphs[0] }],
  })
}

/** 拿题干当知识点标题：去掉题号、括号空、结尾标点，太长就截断。 */
function titleFrom(stem) {
  let title = stem
    .replace(BLANK, '')
    .replace(/^以下|^下列|^下面/, '')
    .replace(/[。？?：:，,]\s*$/, '')
    .trim()
  if (title.length > 28) title = title.slice(0, 28) + '…'
  return title
}

// ── 输出 ────────────────────────────────────────────────────────────

// 顶层写死科目名：这份合订本整本都是网络安全。
// 科目是章节上面的那一层，长期会同时开好几门课，每门都有「第 2 章」。
const bundle = { subject: '网络安全', chapter: '', atoms }
writeFileSync(OUT, JSON.stringify(bundle, null, 2) + '\n', 'utf8')

const withKeyword = atoms.filter((a) => a.points.some((p) => p.keyword)).length
const withItems = atoms.filter((a) => a.items?.length).length
console.log(`✅ 抽出 ${atoms.length} 个知识点 → ${OUT}`)
console.log(`   其中 ${withKeyword} 个带关键词（能自动出判断 / 选择）`)
console.log(`   ${withItems} 个带课本原题（标成 manual，出题时优先用）`)
console.log(`   按章分布：`)
const byChapter = {}
for (const a of atoms) byChapter[a.chapter] = (byChapter[a.chapter] ?? 0) + 1
for (const [name, count] of Object.entries(byChapter)) console.log(`     ${name}  ${count}`)
if (problems.length) {
  console.log(`\n⚠️  ${problems.length} 条有毛病（不影响其它条目）：`)
  for (const p of problems.slice(0, 12)) console.log(`   · ${p}`)
  if (problems.length > 12) console.log(`   … 还有 ${problems.length - 12} 条`)
}

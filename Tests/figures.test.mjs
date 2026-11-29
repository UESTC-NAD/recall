// 「问一下」里画图的那份 JS（Recall/Resources/figures.js）：算式、区间、集合式、取样、定范围。
// 画（SVG、canvas）要浏览器，这里只测「算」—— 图画歪了多半是算错了。
// 另外把提示词里给模型看的每一个例子都过一遍：例子自己画不出来，模型照着写也画不出来。
//
// node Tests/figures.test.mjs（run-tests.sh 会跑）
import { createRequire } from 'node:module';
import { readFileSync } from 'node:fs';
const require = createRequire(import.meta.url);
const F = require('../Recall/Resources/figures.js');

const failed = [];
let passed = 0;
function check(ok, name) { ok ? passed++ : failed.push(name); }
const near = (a, b) => Math.abs(a - b) < 1e-9;
const at = (src, vars = {}) => F.compile(src)(vars);

// MARK: 算式
check(at('x^2', { x: 3 }) === 9, '算式：x^2');
check(at('-x^2', { x: 3 }) === -9, '算式：-x^2 是 -(x²)，不是 (-x)²');
check(at('2^-1') === 0.5, '算式：指数可以带负号');
check(at('2^3^2') === 512, '算式：乘方从右往左结合');
check(at('2x+1', { x: 2 }) === 5, '算式：乘号可以省（2x）');
check(at('(x+1)(x-1)', { x: 3 }) === 8, '算式：两个括号挨着是相乘');
check(near(at('sin x', { x: Math.PI / 2 }), 1), '算式：sin x 不加括号也认');
check(near(at('sinx', { x: Math.PI / 2 }), 1), '算式：sinx 连写拆成 sin、x');
check(near(at('2sin(x)cos(x)', { x: 0.3 }), Math.sin(0.6)), '算式：2sin(x)cos(x)');
check(near(at('e^x', { x: 1 }), Math.E), '算式：e 是常数');
check(near(at('exp(2)'), Math.E ** 2), '算式：exp');
check(at('|x-3|', { x: 1 }) === 2, '算式：|x| 当绝对值');
check(near(at('π/2'), Math.PI / 2) && near(at('pi'), Math.PI), '算式：π 和 pi 都认');
check(near(at('x²+x³', { x: 2 }), 12), '算式：²、³ 这种上标字认');
check(near(at('√x', { x: 9 }), 3) && near(at('sqrt(x)', { x: 9 }), 3), '算式：√ 和 sqrt 都认');
check(near(at('\\sin(x)+\\pi', { x: 0 }), Math.PI), '算式：顺手写成 \\sin、\\pi 也认');
check(near(at('1+cos(θ)', { t: 0 }), 2) && near(at('1+cos(theta)', { theta: Math.PI }), 0), '算式：θ、theta 都认，跟 t 互通');
check(near(at('log(2, 8)'), 3) && near(at('ln(e)'), 1), '算式：ln、带底数的 log');
check(Number.isNaN(at('ln(x)', { x: -1 })), '算式：没定义的地方是 NaN（不画），不报错');
check(near(at('3*x - 2/x', { x: 2 }), 5), '算式：显式乘除');
check(near(at('phi(0)'), 1 / Math.sqrt(2 * Math.PI)), '算式：phi 是标准正态密度');
let threw = false; try { F.compile('\\frac{1}{x}'); } catch { threw = true; }
check(threw, '算式：认不出的（\\frac）当场报错 → 摆原文，不画一张假图');
threw = false; try { F.compile('x^'); } catch { threw = true; }
check(threw, '算式：没写完的当场报错');

// MARK: 数
check(near(F.num('2*pi'), 2 * Math.PI) && F.num(3) === 3, '数：写成式子也行');
check(F.num('-inf') === -Infinity && F.num('+∞') === Infinity, '数：无穷大');

// MARK: 区间
let iv = F.interval('(1, 3]');
check(iv.a === 1 && iv.b === 3 && iv.openA && !iv.openB, '区间：(1, 3] 左开右闭');
iv = F.interval('[0, +∞)');
check(iv.a === 0 && iv.b === Infinity && !iv.openA && iv.openB, '区间：[0, +∞)');
iv = F.interval('（-inf，2）');
check(iv.a === -Infinity && iv.b === 2 && iv.openA && iv.openB, '区间：全角括号和逗号也认');

// MARK: 集合式（韦恩图的阴影）
const names = ['A', 'B', 'C'];
const m = (a, b, c) => [a, b, c];
const S = (t) => F.setExpr(t, names);
check(S('A∩B')(m(1, 1, 0)) && !S('A∩B')(m(1, 0, 0)), '集合：交');
check(S('A∪B')(m(0, 1, 0)) && !S('A∪B')(m(0, 0, 1)), '集合：并');
check(S("A'")(m(0, 1, 0)) && !S("A'")(m(1, 0, 0)), "集合：A' 是补集");
check(S('Ā')(m(0, 0, 0)) && S('\\overline{A}')(m(0, 1, 1)), '集合：Ā、\\overline{A} 也是补集');
check(S('A-B')(m(1, 0, 0)) && !S('A-B')(m(1, 1, 0)), '集合：差');
check(S('AB')(m(1, 1, 0)) && !S('AB')(m(1, 0, 0)), '集合：AB 连写是交（事件的积）');
check(S("(A∪B)'")(m(0, 0, 1)) && !S("(A∪B)'")(m(1, 0, 0)), '集合：括号');
check(S('A^c')(m(0, 1, 0)), '集合：A^c 是补集');
threw = false; try { S('A∩D'); } catch { threw = true; }
check(threw, '集合：图上没有的集合当场报错');

// MARK: 取样：断开的地方不许连起来
const tan = F.compile('tan(x)');
const segs = F.sample((x) => tan({ x }), -3, 3, 600, 10);
check(segs.length >= 3, '取样：tan 在 ±π/2 两侧断开，不画那根假的竖线');
const lnSegs = F.sample((x) => F.compile('ln(x)')({ x }), -2, 3, 100, 5);
check(lnSegs.length === 1 && lnSegs[0][0][0] > 0, '取样：ln 的负半轴没定义，整段跳过');

// MARK: 定范围
let L = F.layoutPlot({ curves: [{ y: 'tan(x)' }], x: [-3, 3] });
check(L.yr[1] - L.yr[0] < 200, '范围：tan 的渐近线不许把整张图压成一根横线');
L = F.layoutPlot({ curves: [{ y: 'x^2' }], x: [-2, 2] });
check(L.yr[0] < 0 && L.yr[1] >= 4, '范围：y 按曲线自己定，x 轴露在图里');
check(!L.equal, '范围：普通函数图不强求等比例');
L = F.layoutPlot({ curves: [{ r: '1+cos(t)', t: [0, '2*pi'] }] });
check(L.equal && L.xr[1] > 2 && L.xr[0] < 0, '范围：极坐标按点自己定、两个方向等比例（圆就是圆）');
L = F.layoutPlot({ bars: [[0, 0.25], [1, 0.5], [2, 0.25]] });
check(L.xr[0] <= -1 && L.xr[1] >= 3 && L.yr[0] <= 0, '范围：竖条图两边各留一格，竖条从 0 长起');
L = F.layoutPlot({ x: ['-pi', '2*pi'], curves: [{ y: 'sin(x)' }] });
check(L.piTicks, '范围：x 范围写成 pi 的倍数时，刻度按 π 标');
L = F.layoutPlot({ curves: [{ y: '1/x' }, { vertical: 0, dashed: true }] });
check(L.xr[0] < 0 && L.xr[1] > 0, '范围：没给 x 时按竖直线、点、定义域定');

// MARK: JSON 宽容
check(F.parseSpec('{"x": [0, 1],}').x[1] === 1, 'JSON：多一个尾逗号也认');
check(F.parseSpec('```plot\n{"x": [0, 1]}\n```').x[0] === 0, 'JSON：套着代码块标记也认');

// MARK: 横着的流程图在窄屏上改竖的
check(F.upright('graph LR\n  A --> B') === 'graph TD\n  A --> B', '流程图：graph LR 改成 graph TD');
check(F.upright('  flowchart RL\nA-->B').startsWith('  flowchart TD'), '流程图：flowchart RL 也改，前面的空格留着');
check(F.upright('graph TD\n  A --> B') === 'graph TD\n  A --> B', '流程图：本来就是竖的不动');
check(F.upright('sequenceDiagram\n  A->>B: LR') === 'sequenceDiagram\n  A->>B: LR', '流程图：时序图不碰，正文里的 LR 也不碰');

// MARK: 提示词里的例子，每一个都得画得出来
const swift = readFileSync(new URL('../Recall/Store/AIPrompts.swift', import.meta.url), 'utf8');
const guide = swift.split('tutorFiguresText = """')[1]?.split('"""')[0] ?? '';
check(guide.length > 0, '提示词：找到了「画图的写法」那一格');
const blocks = [...guide.matchAll(/```(plot|numberline|venn|mermaid)\n([\s\S]*?)```/g)];
check(blocks.filter((b) => b[1] === 'plot').length >= 5, '提示词：函数图至少给了五个例子（曲线、面积、极坐标、向量、分布律）');
for (const [, kind, body] of blocks) {
  try {
    if (kind === 'mermaid') { check(/^(graph|flowchart|sequenceDiagram)/.test(body.trim()), `提示词例子（mermaid）开头是图的种类：${body.slice(0, 20)}`); continue; }
    const spec = F.parseSpec(body);
    if (kind === 'plot') {
      const L2 = F.layoutPlot(spec);
      const drawn = L2.shapes.every((s) => s.segs.some((seg) => seg.length > 1));
      check(drawn, `提示词例子（plot）每条曲线都取得到点：${body.slice(0, 40)}`);
      (spec.fill || []).forEach((f) => [f.under, f.polar, ...(f.between || [])].filter(Boolean).forEach((e) => F.compile(e)));
    } else if (kind === 'numberline') (spec.intervals || []).forEach(F.interval);
    else if (kind === 'venn') (spec.shade || []).forEach((t) => F.setExpr(t, spec.sets));
    passed++;
  } catch (e) {
    failed.push(`提示词例子（${kind}）画不出来：${e.message}｜${body.slice(0, 50)}`);
  }
}

if (failed.length) {
  console.log(`❌ 画图：${failed.length} 项没过（通过 ${passed} 项）：`);
  failed.forEach((f) => console.log('   · ' + f));
  process.exit(1);
}
console.log(`✅ 画图：全部通过（${passed} 项）`);

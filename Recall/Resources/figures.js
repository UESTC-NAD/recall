// 「问一下」里的图（用户 2026-10-17 要的）。
//
// **模型只写描述，图由这里画。** 函数图像尤其如此：曲线是按式子一个点一个点算出来的，
// 不让模型自己写坐标、写 SVG —— 它画歪了（拐点、交点差一截）看着照样像模像样，
// 而他是零基础，分辨不出一张错图。式子写错了顶多画不出来，摆出原文，不会画出一张假图。
//
// 四种图，各认一个代码块的标签（`RichText.figureKind` 那边把别名归到这四个）：
//   plot        函数图像：曲线、阴影面积 / 积分区域、参数方程、极坐标、切线渐近线、点、向量、竖条（分布律）
//   mermaid     流程图、时序图、概率树 —— 交给打包进来的 mermaid.min.js，用到才加载（3 MB）
//   numberline  数轴和区间
//   venn        韦恩图
//
// 纯算的那几样（算式、区间、集合式、取样、定范围）挂在 `Figures` 上，
// `Tests/figures.test.mjs` 用 node 直接测，不用开 App。

var Figures = (function () {
  'use strict';

  var COLORS = ['#7c5cff', '#3dcfff', '#ff3d7f', '#ffc43d', '#2be08c'];

  // MARK: - 算式

  var FUNCS = {
    sin: Math.sin, cos: Math.cos, tan: Math.tan,
    cot: function (x) { return 1 / Math.tan(x); },
    sec: function (x) { return 1 / Math.cos(x); },
    csc: function (x) { return 1 / Math.sin(x); },
    arcsin: Math.asin, arccos: Math.acos, arctan: Math.atan,
    asin: Math.asin, acos: Math.acos, atan: Math.atan,
    arccot: function (x) { return Math.PI / 2 - Math.atan(x); },
    sinh: Math.sinh, cosh: Math.cosh, tanh: Math.tanh,
    sh: Math.sinh, ch: Math.cosh, th: Math.tanh,
    ln: Math.log, lg: Math.log10, exp: Math.exp, sqrt: Math.sqrt, abs: Math.abs,
    floor: Math.floor, ceil: Math.ceil,
    sgn: Math.sign, sign: Math.sign,
    // log(x) 按 ln 算：国内高数教材里光写 log 的多半是自然对数；要底数写 log(2, x)。
    log: function (a, b) { return b === undefined ? Math.log(a) : Math.log(b) / Math.log(a); },
    max: Math.max, min: Math.min,
    // 正态分布：画概率论里那条钟形曲线不用自己写 e 的指数
    phi: function (x) { return Math.exp(-x * x / 2) / Math.sqrt(2 * Math.PI); },
  };
  var CONSTS = { pi: Math.PI, e: Math.E, inf: Infinity, infinity: Infinity };
  var VARS = ['x', 't', 'theta', 'y', 'n', 'k'];
  var NAMES = Object.keys(FUNCS).concat(Object.keys(CONSTS), VARS)
    .sort(function (a, b) { return b.length - a.length; });

  /// 模型爱写的那几种「不是 ASCII 的写法」先揉平。
  function normalize(src) {
    return String(src)
      .replace(/\\left|\\right/g, '')
      .replace(/\\(?=[a-zA-Z])/g, '')          // \sin → sin、\pi → pi
      .replace(/\*\*/g, '^')
      .replace(/[×·⋅]/g, '*').replace(/÷/g, '/').replace(/[−–—]/g, '-')
      .replace(/π/g, 'pi').replace(/[θ]/g, 'theta').replace(/∞/g, 'inf')
      .replace(/√/g, 'sqrt').replace(/²/g, '^2').replace(/³/g, '^3')
      .replace(/[{\[]/g, '(').replace(/[}\]]/g, ')')
      .replace(/\|([^|]+)\|/g, 'abs($1)');
  }

  function tokenize(src) {
    var s = normalize(src).toLowerCase(), out = [], i = 0;
    while (i < s.length) {
      var c = s[i];
      if (/\s/.test(c)) { i++; continue; }
      var num = /^(\d+\.?\d*|\.\d+)(e[+-]?\d+)?/.exec(s.slice(i));
      // 「2e」后面不跟数字时 e 是常数不是科学计数法 —— 上面那个正则已经要求 e 后有数字
      if (num) { out.push({ t: 'num', v: parseFloat(num[0]) }); i += num[0].length; continue; }
      if (/[a-z]/.test(c)) {
        // 最长匹配认得的名字：「sinx」拆成 sin、x，「2xe」拆成 2、x、e
        var hit = null;
        for (var k = 0; k < NAMES.length; k++) {
          if (s.startsWith(NAMES[k], i)) { hit = NAMES[k]; break; }
        }
        if (!hit) throw new Error('认不出「' + s.slice(i).match(/^[a-z]+/)[0] + '」');
        out.push({ t: 'id', v: hit }); i += hit.length; continue;
      }
      if ('+-*/^(),'.indexOf(c) >= 0) { out.push({ t: c }); i++; continue; }
      throw new Error('认不出「' + c + '」');
    }
    return out;
  }

  /// 递归下降，编成一个闭包：`compile("x^2")({x: 3}) === 9`。
  /// 乘号可以省（2x、2sin(x)、(x+1)(x-1)），sin x 不加括号也认（只吃紧跟着的那一项）。
  function compile(src) {
    var toks = tokenize(src), p = 0;
    function peek() { return toks[p]; }
    function eat(t) { if (peek() && peek().t === t) { p++; return true; } return false; }
    function need(t) { if (!eat(t)) throw new Error('少了「' + t + '」'); }

    function expr() {
      var f = term();
      for (;;) {
        if (eat('+')) { f = bin(f, term(), function (a, b) { return a + b; }); }
        else if (eat('-')) { f = bin(f, term(), function (a, b) { return a - b; }); }
        else return f;
      }
    }
    function startsFactor(tk) { return tk && (tk.t === 'num' || tk.t === 'id' || tk.t === '('); }
    function term() {
      var f = unary();
      for (;;) {
        if (eat('*')) f = bin(f, unary(), function (a, b) { return a * b; });
        else if (eat('/')) f = bin(f, unary(), function (a, b) { return a / b; });
        else if (startsFactor(peek())) f = bin(f, power(), function (a, b) { return a * b; });
        else return f;
      }
    }
    function unary() {
      if (eat('-')) { var g = unary(); return function (v) { return -g(v); }; }
      if (eat('+')) return unary();
      return power();
    }
    function power() {
      var base = atom();
      if (eat('^')) { var ex = unary(); return bin(base, ex, Math.pow); }
      return base;
    }
    function atom() {
      var tk = peek();
      if (!tk) throw new Error('式子没写完');
      if (eat('num')) { var n = tk.v; return function () { return n; }; }
      if (eat('(')) { var inner = expr(); need(')'); return inner; }
      if (eat('id')) {
        var name = tk.v;
        if (FUNCS[name]) {
          var fn = FUNCS[name], args = [];
          if (eat('(')) {
            if (!eat(')')) { do { args.push(expr()); } while (eat(',')); need(')'); }
          } else {
            // sin x、ln x：只吃紧跟着的一项（带乘方）。sin x^2 = sin(x²)，跟教材习惯一样
            args.push(power());
          }
          // sin^2(x) 这种写法：函数名后面先跟了 ^
          return function (v) { return fn.apply(null, args.map(function (a) { return a(v); })); };
        }
        if (name in CONSTS) { var c = CONSTS[name]; return function () { return c; }; }
        return function (v) {
          var val = v[name];
          if (val === undefined && name === 'theta') val = v.t;
          if (val === undefined && name === 't') val = v.theta;
          if (val === undefined) throw new Error('式子里的「' + name + '」没有给值');
          return val;
        };
      }
      throw new Error('式子在「' + tk.t + '」这儿断了');
    }
    function bin(a, b, op) { return function (v) { return op(a(v), b(v)); }; }

    var f = expr();
    if (p < toks.length) throw new Error('式子在第 ' + (p + 1) + ' 个记号处多出东西');
    return function (vars) {
      try { var r = f(vars || {}); return typeof r === 'number' ? r : NaN; }
      catch (e) { return NaN; }
    };
  }

  /// 一个数：写成数字或式子都行（"2*pi"、"-inf"、"e^2"）。
  function num(v, fallback) {
    if (typeof v === 'number') return v;
    if (v === undefined || v === null || v === '') return fallback;
    var s = String(v).trim().replace(/^\+/, '');
    if (/^[+-]?(inf|infinity|∞)$/i.test(s.replace('+', ''))) return s[0] === '-' ? -Infinity : Infinity;
    var r = compile(s)({});
    if (!isFinite(r) && Math.abs(r) !== Infinity) throw new Error('「' + v + '」不是个数');
    return r;
  }

  // MARK: - 区间、集合式

  /// "(1, 3]"、"[0, +∞)"、"(-inf, 2)" → {a, b, openA, openB}
  function interval(text) {
    var m = /^\s*([(\[（［])\s*(.+?)\s*[,，]\s*(.+?)\s*([)\]）］])\s*$/.exec(String(text));
    if (!m) throw new Error('「' + text + '」不是区间的写法');
    return {
      a: num(m[2]), b: num(m[3]),
      openA: m[1] === '(' || m[1] === '（' || num(m[2]) === -Infinity,
      openB: m[4] === ')' || m[4] === '）' || num(m[3]) === Infinity,
    };
  }

  /// 韦恩图阴影那一格：A∩B、A∪B、A'、A-B、Ā、A^c、\overline{A}，可以套括号。
  /// 返回一个函数：给它「这个点在哪几个集合里」，答这个点该不该涂。
  function setExpr(text, names) {
    var s = String(text)
      .replace(/\\overline\{([^}]*)\}/g, '!($1)')
      .replace(/\\cap|∩|&&?|且|\\bigcap/g, '&')
      .replace(/\\cup|∪|\|\|?|或|\\bigcup/g, '|')
      .replace(/\\setminus|[−–\\]/g, '-')
      .replace(/\^\s*c\b|\^\s*\{c\}|ᶜ|′/g, "'")
      .replace(/([A-Za-z])̄/g, '!$1')
      .replace(/[ĀĒ]/g, function (c) { return '!' + (c === 'Ā' ? 'A' : 'E'); })
      .replace(/\s+/g, '');
    var p = 0;
    function peek() { return s[p]; }
    function expr() {
      var f = term();
      while (peek() === '|') { p++; var g = term(), a = f; f = (function (a, g) { return function (m) { return a(m) || g(m); }; })(a, g); }
      return f;
    }
    function term() {
      var f = factor();
      for (;;) {
        var c = peek();
        if (c === '&') { p++; var g = factor(), a = f; f = (function (a, g) { return function (m) { return a(m) && g(m); }; })(a, g); }
        else if (c === '-') { p++; var h = factor(), b = f; f = (function (b, h) { return function (m) { return b(m) && !h(m); }; })(b, h); }
        // AB 连写 = A∩B（概率论里事件的积就这么写）
        else if (c && (/[A-Za-z(!]/.test(c))) { var k = factor(), d = f; f = (function (d, k) { return function (m) { return d(m) && k(m); }; })(d, k); }
        else return f;
      }
    }
    function factor() {
      if (peek() === '!') { p++; var g = factor(); return function (m) { return !g(m); }; }
      var f = primary();
      while (peek() === "'") { p++; f = (function (g) { return function (m) { return !g(m); }; })(f); }
      return f;
    }
    function primary() {
      var c = peek();
      if (c === '(') { p++; var f = expr(); if (peek() !== ')') throw new Error('「' + text + '」括号没配上'); p++; return f; }
      if (c === 'Ω' || c === 'U' && names.indexOf('U') < 0 || c === 'S' && names.indexOf('S') < 0) { p++; return function () { return true; }; }
      if (c === '∅') { p++; return function () { return false; }; }
      var i = names.indexOf(c);
      if (i < 0) throw new Error('「' + text + '」里的「' + (c || '') + '」不是图上的集合');
      p++;
      return function (m) { return m[i]; };
    }
    var f = expr();
    if (p < s.length) throw new Error('「' + text + '」没看懂');
    return f;
  }

  // MARK: - 取样、定范围

  /// 一条曲线在一段上取样，**断成几截**：没定义的地方（ln 的负半轴）、
  /// 竖直渐近线两侧（tan 在 π/2 两边一个 +∞ 一个 −∞）不能连起来，
  /// 不然图上会凭空多出一根竖线，像是函数在那儿连续。
  function sample(f, a, b, n, ySpan) {
    var segs = [], cur = [], prev = null;
    for (var i = 0; i <= n; i++) {
      var x = a + (b - a) * i / n, y = f(x);
      if (!isFinite(y)) { if (cur.length) segs.push(cur); cur = []; prev = null; continue; }
      if (prev && ySpan && Math.abs(y - prev[1]) > ySpan * 3 && Math.sign(y) !== Math.sign(prev[1])) {
        if (cur.length) segs.push(cur); cur = [];
      }
      cur.push([x, y]); prev = [x, y];
    }
    if (cur.length) segs.push(cur);
    return segs;
  }

  /// y 的范围：按取到的值定，但**掐掉两头最极端的那一点点**，
  /// 不然 tan、1/x 一条渐近线就把整张图压成一根横线。
  function robustRange(values) {
    var v = values.filter(isFinite).sort(function (a, b) { return a - b; });
    if (!v.length) return [-1, 1];
    var lo = v[Math.floor(v.length * 0.03)], hi = v[Math.ceil(v.length * 0.97) - 1];
    if (v.length < 40) { lo = v[0]; hi = v[v.length - 1]; }
    return [lo, hi];
  }

  /// 好看的刻度间隔：1、2、5 乘 10 的几次方，大约分成 6 格。
  function niceStep(span, target) {
    var raw = span / (target || 6), mag = Math.pow(10, Math.floor(Math.log10(raw))), r = raw / mag;
    return (r < 1.5 ? 1 : r < 3.5 ? 2 : r < 7.5 ? 5 : 10) * mag;
  }

  function fmt(n) {
    var s = Math.abs(n) < 1e-9 ? '0' : (+n.toPrecision(6)).toString();
    return s.replace('-', '−');
  }

  function piLabel(k2) {           // k2 = 几个 π/2
    if (k2 === 0) return '0';
    var neg = k2 < 0, a = Math.abs(k2), s;
    if (a % 2 === 0) s = (a / 2 === 1 ? '' : a / 2) + 'π';
    else s = (a === 1 ? '' : a) + 'π/2';
    return (neg ? '−' : '') + s;
  }

  // MARK: - 画：函数图像

  var SVGNS = 'http://www.w3.org/2000/svg';
  function el(name, attrs, parent) {
    var e = document.createElementNS(SVGNS, name);
    for (var k in attrs) if (attrs[k] !== null && attrs[k] !== undefined) e.setAttribute(k, attrs[k]);
    if (parent) parent.appendChild(e);
    return e;
  }
  /// 带箭头的线段。箭头自己画成三角形 —— `marker` 配 `context-stroke` 那种写法 WebKit 不一定认。
  function arrow(parent, x1, y1, x2, y2, attrs) {
    var color = attrs.stroke, w = attrs['stroke-width'] || 1.5, len = 6 + w * 2;
    var ang = Math.atan2(y2 - y1, x2 - x1), ex = x2 - Math.cos(ang) * len * 0.8, ey = y2 - Math.sin(ang) * len * 0.8;
    el('line', Object.assign({ x1: x1, y1: y1, x2: ex, y2: ey }, attrs), parent);
    var p1 = [x2 - Math.cos(ang - 0.42) * len, y2 - Math.sin(ang - 0.42) * len];
    var p2 = [x2 - Math.cos(ang + 0.42) * len, y2 - Math.sin(ang + 0.42) * len];
    el('path', { d: 'M' + x2 + ',' + y2 + 'L' + p1.join(',') + 'L' + p2.join(',') + 'Z', fill: color,
                 'fill-opacity': attrs['stroke-opacity'] || 1 }, parent);
  }
  // 空心点的「空心」：填成卡片的底色（SVG 属性里写 CSS 变量不保险）
  var HOLLOW = '#1a1a2e';

  function text(parent, x, y, s, attrs) {
    var t = el('text', Object.assign({ x: x, y: y, 'font-size': 11, fill: 'currentColor' }, attrs || {}), parent);
    t.textContent = s;
    return t;
  }

  /// 把 plot 那段描述算成「要画的东西」：每条曲线的点、范围。只算不画，所以测得了。
  function layoutPlot(spec) {
    var curves = (spec.curves || spec.functions || []).map(function (c) {
      return typeof c === 'string' ? { y: c } : c;
    });
    var hasShape = curves.some(function (c) { return c.r !== undefined || c.x !== undefined && c.y !== undefined && c.vertical === undefined; })
      || (spec.vectors || []).length > 0;
    var xr = spec.x ? [num(spec.x[0]), num(spec.x[1])] : null;
    var piTicks = !!(spec.x && /pi|π/.test(String(spec.x[0]) + String(spec.x[1])));

    // 先把参数方程、极坐标的点算出来 —— 它们自己决定 x 的范围
    var shapes = [], xs = [], ys = [];
    curves.forEach(function (c, i) {
      var color = c.color || COLORS[i % COLORS.length];
      if (c.r !== undefined) {
        var rf = compile(c.r), tr = c.t || c.theta || c['θ'] || [0, 2 * Math.PI];
        var ta = num(tr[0]), tb = num(tr[1]);
        var pts = sample(function (t) { return rf({ t: t, theta: t }); }, ta, tb, 720)
          .map(function (seg) { return seg.map(function (p) { return [p[1] * Math.cos(p[0]), p[1] * Math.sin(p[0])]; }); });
        shapes.push({ kind: 'path', segs: pts, color: color, dashed: !!c.dashed, label: c.label });
      } else if (c.x !== undefined && c.y !== undefined) {
        var fx = compile(c.x), fy = compile(c.y), tr2 = c.t || [0, 2 * Math.PI];
        var a2 = num(tr2[0]), b2 = num(tr2[1]), seg = [];
        for (var k = 0; k <= 720; k++) {
          var t = a2 + (b2 - a2) * k / 720, X = fx({ t: t }), Y = fy({ t: t });
          if (isFinite(X) && isFinite(Y)) seg.push([X, Y]);
        }
        shapes.push({ kind: 'path', segs: [seg], color: color, dashed: !!c.dashed, label: c.label });
      }
    });
    shapes.forEach(function (s) { s.segs.forEach(function (sg) { sg.forEach(function (p) { xs.push(p[0]); ys.push(p[1]); }); }); });
    (spec.points || []).forEach(function (p) { xs.push(num(p.at[0])); ys.push(num(p.at[1])); });
    (spec.vectors || []).forEach(function (v) {
      var f = v.from || [0, 0];
      xs.push(num(f[0]), num(v.to[0])); ys.push(num(f[1]), num(v.to[1]));
    });
    var bars = (spec.bars || []).map(function (b) {
      return Array.isArray(b) ? [num(b[0]), num(b[1])] : [num(b.at !== undefined ? b.at : b.x), num(b.p !== undefined ? b.p : b.y)];
    });
    bars.forEach(function (b) { xs.push(b[0]); ys.push(b[1], 0); });
    (spec.fill || []).forEach(function (f) {
      if (f.from !== undefined) xs.push(num(f.from));
      if (f.to !== undefined) xs.push(num(f.to));
    });
    curves.forEach(function (c) { if (c.vertical !== undefined) xs.push(num(c.vertical)); });

    if (!xr) {
      var explicitDomains = curves.filter(function (c) { return c.domain; })
        .map(function (c) { return [num(c.domain[0]), num(c.domain[1])]; });
      explicitDomains.forEach(function (d) { if (isFinite(d[0])) xs.push(d[0]); if (isFinite(d[1])) xs.push(d[1]); });
      if (xs.length) {
        var lo = Math.min.apply(null, xs), hi = Math.max.apply(null, xs);
        if (hi - lo < 1e-9) { lo -= 1; hi += 1; }
        var pad = (hi - lo) * 0.12;
        xr = [lo - pad, hi + pad];
        if (bars.length) xr = [lo - 1, hi + 1];
      } else xr = [-5, 5];
    }

    // 普通函数：在 x 范围（或自己的定义域）上取样
    var explicitYs = [];
    curves.forEach(function (c, i) {
      if (c.r !== undefined || (c.x !== undefined && c.y !== undefined) || c.vertical !== undefined) return;
      var f = compile(c.y !== undefined ? c.y : c.f), d = c.domain;
      var a = Math.max(xr[0], d ? num(d[0]) : -Infinity), b = Math.min(xr[1], d ? num(d[1]) : Infinity);
      var raw = [];
      for (var k = 0; k <= 200; k++) { var y = f({ x: a + (b - a) * k / 200 }); raw.push(y); explicitYs.push(y); }
      shapes.push({ kind: 'fn', f: f, a: a, b: b, color: c.color || COLORS[i % COLORS.length], dashed: !!c.dashed, label: c.label });
    });

    var yr = spec.y ? [num(spec.y[0]), num(spec.y[1])] : null;
    if (!yr) {
      var r = robustRange(explicitYs.concat(ys));
      if (r[1] - r[0] < 1e-9) { r = [r[0] - 1, r[1] + 1]; }
      var padY = (r[1] - r[0]) * 0.12;
      yr = [r[0] - padY, r[1] + padY];
      // 坐标轴尽量露出来：差一点就包进 0
      if (yr[0] > 0 && yr[0] < (yr[1] - yr[0]) * 0.5) yr[0] = -(yr[1] - yr[0]) * 0.05;
      if (yr[1] < 0 && -yr[1] < (yr[1] - yr[0]) * 0.5) yr[1] = (yr[1] - yr[0]) * 0.05;
    }
    var span = yr[1] - yr[0];
    shapes.forEach(function (s) {
      if (s.kind === 'fn') { s.segs = sample(function (x) { return s.f({ x: x }); }, s.a, s.b, 600, span); }
    });
    return { xr: xr, yr: yr, shapes: shapes, curves: curves, bars: bars,
             equal: spec.equal !== undefined ? !!spec.equal : hasShape, piTicks: piTicks };
  }

  function drawPlot(box, spec) {
    var L = layoutPlot(spec);
    var W = Math.min(box.clientWidth || 300, 520);
    var H = Math.round(W * 0.72);
    var m = { l: 34, r: 12, t: 12, b: 24 };
    var xr = L.xr.slice(), yr = L.yr.slice();
    if (L.equal) {
      // 圆就该是圆：按两个方向同一个比例尺，多出来的地方往两边匀
      var sx = (W - m.l - m.r) / (xr[1] - xr[0]);
      H = Math.round(Math.max(W * 0.5, Math.min(W * 1.1, (yr[1] - yr[0]) * sx + m.t + m.b)));
      var sy = (H - m.t - m.b) / (yr[1] - yr[0]), s = Math.min(sx, sy);
      var cx = (xr[0] + xr[1]) / 2, cy = (yr[0] + yr[1]) / 2;
      var hw = (W - m.l - m.r) / s / 2, hh = (H - m.t - m.b) / s / 2;
      xr = [cx - hw, cx + hw]; yr = [cy - hh, cy + hh];
    }
    var X = function (x) { return m.l + (x - xr[0]) / (xr[1] - xr[0]) * (W - m.l - m.r); };
    var Y = function (y) { return H - m.b - (y - yr[0]) / (yr[1] - yr[0]) * (H - m.t - m.b); };
    var svg = el('svg', { width: W, height: H, viewBox: '0 0 ' + W + ' ' + H, class: 'figsvg' });
    var id = 'clip' + Math.random().toString(36).slice(2, 8);
    var defs = el('defs', {}, svg);
    var cp = el('clipPath', { id: id }, defs);
    el('rect', { x: m.l, y: m.t, width: W - m.l - m.r, height: H - m.t - m.b }, cp);

    // 网格和刻度
    var grid = el('g', { stroke: 'currentColor', 'stroke-opacity': 0.1 }, svg);
    var stepX = L.piTicks ? Math.PI / 2 : niceStep(xr[1] - xr[0]);
    if (L.piTicks && (xr[1] - xr[0]) / stepX > 12) stepX = Math.PI;
    var stepY = niceStep(yr[1] - yr[0], 5);
    var axisY = Math.min(Math.max(0, yr[0]), yr[1]), axisX = Math.min(Math.max(0, xr[0]), xr[1]);
    for (var gx = Math.ceil(xr[0] / stepX) * stepX; gx <= xr[1] + 1e-9; gx += stepX) {
      el('line', { x1: X(gx), x2: X(gx), y1: m.t, y2: H - m.b }, grid);
      if (Math.abs(gx) > 1e-9 || axisX !== 0) {
        var lab = L.piTicks ? piLabel(Math.round(gx / (Math.PI / 2))) : fmt(gx);
        text(svg, X(gx), Math.min(H - m.b + 14, Y(axisY) + 14), lab, { 'text-anchor': 'middle', 'fill-opacity': 0.6, 'font-size': 10 });
      }
    }
    for (var gy = Math.ceil(yr[0] / stepY) * stepY; gy <= yr[1] + 1e-9; gy += stepY) {
      el('line', { x1: m.l, x2: W - m.r, y1: Y(gy), y2: Y(gy) }, grid);
      if (Math.abs(gy) > 1e-9) text(svg, Math.max(m.l - 4, X(axisX) - 4), Y(gy) + 3.5, fmt(gy), { 'text-anchor': 'end', 'fill-opacity': 0.6, 'font-size': 10 });
    }
    var ink = getComputedStyle(box).color || '#fff', axisStyle = { stroke: ink, 'stroke-opacity': 0.55, 'stroke-width': 1.2 };
    arrow(svg, m.l, Y(axisY), W - m.r + 6, Y(axisY), axisStyle);
    arrow(svg, X(axisX), H - m.b, X(axisX), m.t - 6, axisStyle);
    text(svg, W - m.r - 2, Y(axisY) - 5, 'x', { 'text-anchor': 'end', 'font-style': 'italic', 'fill-opacity': 0.7 });
    text(svg, X(axisX) + 5, m.t + 9, 'y', { 'font-style': 'italic', 'fill-opacity': 0.7 });
    if (axisX === 0 && axisY === 0) text(svg, X(0) - 4, Y(0) + 13, 'O', { 'text-anchor': 'end', 'fill-opacity': 0.6, 'font-size': 10, 'font-style': 'italic' });

    var plot = el('g', { 'clip-path': 'url(#' + id + ')' }, svg);

    // 阴影：先画，压在曲线底下
    (spec.fill || []).forEach(function (f, i) {
      var color = f.color || COLORS[(i + 1) % COLORS.length], pts = [];
      if (f.polar !== undefined || f.r !== undefined) {
        var rf = compile(f.polar !== undefined ? f.polar : f.r), a = num(f.from, 0), b = num(f.to, 2 * Math.PI);
        pts.push([0, 0]);
        for (var k = 0; k <= 360; k++) {
          var t = a + (b - a) * k / 360, r = rf({ t: t, theta: t });
          if (isFinite(r)) pts.push([r * Math.cos(t), r * Math.sin(t)]);
        }
      } else {
        var top = compile(f.between ? f.between[0] : (f.under !== undefined ? f.under : f.y));
        var bottom = f.between ? compile(f.between[1]) : function () { return 0; };
        var a2 = num(f.from, xr[0]), b2 = num(f.to, xr[1]), n = 300, k2;
        for (k2 = 0; k2 <= n; k2++) { var x = a2 + (b2 - a2) * k2 / n, y = top({ x: x }); if (isFinite(y)) pts.push([x, y]); }
        for (k2 = n; k2 >= 0; k2--) { var x2 = a2 + (b2 - a2) * k2 / n, y2 = bottom({ x: x2 }); if (isFinite(y2)) pts.push([x2, y2]); }
      }
      if (pts.length > 2) {
        el('path', { d: 'M' + pts.map(function (p) { return X(p[0]).toFixed(1) + ',' + Y(p[1]).toFixed(1); }).join('L') + 'Z',
                     fill: color, 'fill-opacity': 0.28, stroke: 'none' }, plot);
        if (f.label) {
          var mx = 0, my = 0; pts.forEach(function (p) { mx += p[0]; my += p[1]; });
          text(plot, X(mx / pts.length), Y(my / pts.length), f.label, { 'text-anchor': 'middle', fill: '#fff', 'font-weight': 600 });
        }
      }
    });

    // 竖条（离散分布的分布律）
    if (L.bars.length) {
      var gap = Infinity;
      for (var bi = 1; bi < L.bars.length; bi++) gap = Math.min(gap, Math.abs(L.bars[bi][0] - L.bars[bi - 1][0]));
      var bw = Math.max(3, Math.min(28, (isFinite(gap) ? gap : 1) * (W - m.l - m.r) / (xr[1] - xr[0]) * 0.45));
      L.bars.forEach(function (b) {
        el('rect', { x: X(b[0]) - bw / 2, y: Math.min(Y(b[1]), Y(0)), width: bw, height: Math.abs(Y(b[1]) - Y(0)),
                     fill: COLORS[0], 'fill-opacity': 0.75, rx: 2 }, plot);
        if (L.bars.length <= 12) text(svg, X(b[0]), Y(b[1]) - 4, fmt(b[1]), { 'text-anchor': 'middle', 'font-size': 10 });
      });
    }

    // 曲线、竖直线
    var labels = [];
    L.shapes.forEach(function (s) {
      s.segs.forEach(function (seg) {
        if (seg.length < 2) return;
        el('path', { d: 'M' + seg.map(function (p) {
          var py = Math.max(-1e4, Math.min(1e4, Y(p[1])));
          return X(p[0]).toFixed(1) + ',' + py.toFixed(1);
        }).join('L'),
          fill: 'none', stroke: s.color, 'stroke-width': 2, 'stroke-dasharray': s.dashed ? '6 4' : null,
          'stroke-linejoin': 'round', 'stroke-linecap': 'round' }, plot);
      });
      if (s.label) {
        // 标在这条线最后一个看得见的点旁边
        var last = null;
        s.segs.forEach(function (seg) { seg.forEach(function (p) {
          if (p[0] >= xr[0] && p[0] <= xr[1] && p[1] >= yr[0] && p[1] <= yr[1]) last = p;
        }); });
        if (last) labels.push({ x: X(last[0]), y: Y(last[1]), s: s.label, color: s.color });
      }
    });
    L.curves.forEach(function (c, i) {
      if (c.vertical === undefined) return;
      var vx = num(c.vertical), color = c.color || COLORS[i % COLORS.length];
      el('line', { x1: X(vx), x2: X(vx), y1: m.t, y2: H - m.b, stroke: color, 'stroke-width': 1.6,
                   'stroke-dasharray': c.dashed === false ? null : '6 4' }, plot);
      if (c.label) labels.push({ x: X(vx) + 4, y: m.t + 12, s: c.label, color: color, anchor: 'start' });
    });
    if ((spec.horizontal || []).length) {
      spec.horizontal.forEach(function (h) {
        var hy = num(typeof h === 'object' ? h.y : h);
        el('line', { x1: m.l, x2: W - m.r, y1: Y(hy), y2: Y(hy), stroke: COLORS[3], 'stroke-width': 1.6, 'stroke-dasharray': '6 4' }, plot);
        if (h.label) labels.push({ x: W - m.r - 4, y: Y(hy) - 5, s: h.label, color: COLORS[3], anchor: 'end' });
      });
    }

    // 向量
    (spec.vectors || []).forEach(function (v, i) {
      var f = v.from || [0, 0], color = v.color || COLORS[(i + 2) % COLORS.length];
      var x1 = X(num(f[0])), y1 = Y(num(f[1])), x2 = X(num(v.to[0])), y2 = Y(num(v.to[1]));
      arrow(svg, x1, y1, x2, y2, { stroke: color, 'stroke-width': 2.2, 'stroke-dasharray': v.dashed ? '6 4' : null });
      if (v.label) labels.push({ x: (x1 + x2) / 2 + 6, y: (y1 + y2) / 2 - 6, s: v.label, color: color, anchor: 'start' });
    });

    // 点
    (spec.points || []).forEach(function (p) {
      var px = X(num(p.at[0])), py = Y(num(p.at[1])), color = p.color || '#fff';
      el('circle', { cx: px, cy: py, r: 3.6, fill: p.hollow ? HOLLOW : color, stroke: color, 'stroke-width': 1.6 }, svg);
      if (p.label) labels.push({ x: px + 6, y: py - 6, s: p.label, color: color, anchor: 'start' });
    });

    // 两条曲线常常在同一个角上收尾（y=x 和 y=x² 都停在右上角），标注会叠成一团：靠太近的往下错开一行
    var placed = [];
    labels.forEach(function (l) {
      for (var tries = 0; tries < 6; tries++) {
        var clash = placed.some(function (q) { return Math.abs(q.y - l.y) < 13 && Math.abs(q.x - l.x) < 60; });
        if (!clash) break;
        l.y += 14;
      }
      placed.push(l);
    });
    labels.forEach(function (l) {
      var anchor = l.anchor || (l.x > W * 0.7 ? 'end' : 'start');
      var t = text(svg, Math.min(W - 2, Math.max(2, l.x + (anchor === 'start' && !l.anchor ? 4 : 0))), Math.max(11, Math.min(H - 4, l.y - 4)), l.s,
                   { fill: l.color, 'text-anchor': anchor, 'font-weight': 600, 'paint-order': 'stroke', stroke: 'rgba(15,15,30,0.85)', 'stroke-width': 3 });
    });
    if (spec.title) {
      var cap = document.createElement('div'); cap.className = 'figcap'; cap.textContent = spec.title;
      box.appendChild(svg); box.appendChild(cap);
    } else box.appendChild(svg);
  }

  // MARK: - 画：数轴

  function drawNumberLine(box, spec) {
    var ivs = (spec.intervals || []).map(interval);
    var pts = (spec.points || []).map(function (p) { return typeof p === 'object' ? p : { at: p }; });
    var finite = [];
    ivs.forEach(function (v) { if (isFinite(v.a)) finite.push(v.a); if (isFinite(v.b)) finite.push(v.b); });
    pts.forEach(function (p) { finite.push(num(p.at)); });
    var range = spec.range ? [num(spec.range[0]), num(spec.range[1])] : null;
    if (!range) {
      var lo = finite.length ? Math.min.apply(null, finite) : -1, hi = finite.length ? Math.max.apply(null, finite) : 1;
      var pad = Math.max(1, (hi - lo) * 0.25);
      range = [lo - pad, hi + pad];
    }
    var W = Math.min(box.clientWidth || 300, 520), rowH = 22, H = 46 + Math.max(1, ivs.length) * rowH;
    var m = 16, base = H - 22;
    var X = function (x) { return m + (Math.max(range[0], Math.min(range[1], x)) - range[0]) / (range[1] - range[0]) * (W - 2 * m); };
    var svg = el('svg', { width: W, height: H, viewBox: '0 0 ' + W + ' ' + H, class: 'figsvg' });
    arrow(svg, 4, base, W - 4, base, { stroke: getComputedStyle(box).color || '#fff', 'stroke-opacity': 0.6, 'stroke-width': 1.3 });
    var step = niceStep(range[1] - range[0], 8);
    for (var t = Math.ceil(range[0] / step) * step; t <= range[1] + 1e-9; t += step) {
      el('line', { x1: X(t), x2: X(t), y1: base - 3, y2: base + 3, stroke: 'currentColor', 'stroke-opacity': 0.45 }, svg);
      text(svg, X(t), base + 15, fmt(t), { 'text-anchor': 'middle', 'fill-opacity': 0.55, 'font-size': 10 });
    }
    // 每个区间一层，往上摞 —— 求交集、并集时一眼看出重叠在哪
    ivs.forEach(function (v, i) {
      var color = COLORS[i % COLORS.length], y = base - 14 - i * rowH;
      var xa = X(v.a), xb = X(v.b);
      el('rect', { x: xa, y: y - 3, width: Math.max(0, xb - xa), height: 6, rx: 3, fill: color, 'fill-opacity': 0.55 }, svg);
      [[v.a, v.openA], [v.b, v.openB]].forEach(function (end) {
        if (!isFinite(end[0])) return;
        el('line', { x1: X(end[0]), x2: X(end[0]), y1: y, y2: base, stroke: color, 'stroke-opacity': 0.5, 'stroke-dasharray': '2 2' }, svg);
        el('circle', { cx: X(end[0]), cy: y, r: 4.2, fill: end[1] ? HOLLOW : color, stroke: color, 'stroke-width': 1.8 }, svg);
      });
      var label = spec.labels && spec.labels[i];
      if (label) text(svg, (xa + xb) / 2, y - 7, label, { 'text-anchor': 'middle', fill: color, 'font-weight': 600 });
    });
    pts.forEach(function (p) {
      var px = X(num(p.at));
      el('circle', { cx: px, cy: base, r: 4, fill: p.hollow ? HOLLOW : '#fff', stroke: '#fff', 'stroke-width': 1.6 }, svg);
      if (p.label) text(svg, px, base - 9, p.label, { 'text-anchor': 'middle', 'font-weight': 600 });
    });
    box.appendChild(svg);
    if (spec.title) { var cap = document.createElement('div'); cap.className = 'figcap'; cap.textContent = spec.title; box.appendChild(cap); }
  }

  // MARK: - 画：韦恩图

  /// 逐个像素问「这一点在哪几个圈里、该不该涂」—— 什么样的集合式都一样画，不用一种一种拼路径。
  function drawVenn(box, spec) {
    var names = (spec.sets || ['A', 'B']).map(String).slice(0, 3);
    if (names.length < 1) throw new Error('sets 里一个集合都没有');
    var shades = (spec.shade || []).map(function (s) { return setExpr(s, names); });
    var W = Math.min(box.clientWidth || 300, 420), H = Math.round(W * (names.length === 3 ? 0.78 : 0.6));
    var r = names.length === 3 ? H * 0.27 : H * 0.32;
    var cs = names.length === 1 ? [[W / 2, H / 2]]
      : names.length === 2 ? [[W / 2 - r * 0.6, H / 2], [W / 2 + r * 0.6, H / 2]]
      : [[W / 2 - r * 0.6, H / 2 - r * 0.38], [W / 2 + r * 0.6, H / 2 - r * 0.38], [W / 2, H / 2 + r * 0.62]];
    var dpr = window.devicePixelRatio || 2;
    var cv = document.createElement('canvas');
    cv.width = W * dpr; cv.height = H * dpr; cv.style.width = W + 'px'; cv.style.height = H + 'px'; cv.className = 'figsvg';
    var g = cv.getContext('2d');
    var img = g.createImageData(cv.width, cv.height), d = img.data;
    var inset = 6 * dpr;
    for (var py = 0; py < cv.height; py++) {
      for (var px = 0; px < cv.width; px++) {
        if (px < inset || py < inset || px > cv.width - inset || py > cv.height - inset) continue;
        var x = px / dpr, y = py / dpr, mem = cs.map(function (c) { var dx = x - c[0], dy = y - c[1]; return dx * dx + dy * dy <= r * r; });
        var on = false;
        for (var s = 0; s < shades.length && !on; s++) on = shades[s](mem);
        if (on) { var o = (py * cv.width + px) * 4; d[o] = 124; d[o + 1] = 92; d[o + 2] = 255; d[o + 3] = 120; }
      }
    }
    g.putImageData(img, 0, 0);
    g.scale(dpr, dpr);
    var color = getComputedStyle(box).color || '#fff';
    g.strokeStyle = color; g.globalAlpha = 0.45; g.lineWidth = 1.2;
    g.strokeRect(6, 6, W - 12, H - 12);
    g.globalAlpha = 0.9; g.lineWidth = 1.8;
    cs.forEach(function (c, i) {
      g.strokeStyle = COLORS[(i + 1) % COLORS.length];
      g.beginPath(); g.arc(c[0], c[1], r, 0, Math.PI * 2); g.stroke();
    });
    g.globalAlpha = 1; g.fillStyle = color; g.font = 'italic 600 14px -apple-system, "PingFang SC", sans-serif';
    g.textAlign = 'center';
    cs.forEach(function (c, i) {
      var dx = c[0] - W / 2, dy = c[1] - H / 2, len = Math.sqrt(dx * dx + dy * dy) || 1;
      var lx = names.length === 1 ? c[0] - r * 0.7 : c[0] + dx / len * r * 0.95, ly = names.length === 1 ? c[1] - r * 0.7 : c[1] + dy / len * r * 0.95;
      g.fillStyle = COLORS[(i + 1) % COLORS.length];
      g.fillText(names[i], Math.min(W - 14, Math.max(14, lx)), Math.min(H - 10, Math.max(22, ly)));
    });
    g.fillStyle = color; g.globalAlpha = 0.6; g.font = 'italic 12px -apple-system, sans-serif'; g.textAlign = 'left';
    g.fillText(spec.universe || 'Ω', 12, 22);
    box.appendChild(cv);
    var cap = document.createElement('div'); cap.className = 'figcap';
    cap.textContent = spec.title || (spec.shade && spec.shade.length ? '阴影：' + spec.shade.join('、') : '');
    if (cap.textContent) box.appendChild(cap);
  }

  // MARK: - 画：流程图（Mermaid）

  var mermaidLoading = null, seq = 0;
  function loadMermaid() {
    if (window.mermaid) return Promise.resolve();
    if (mermaidLoading) return mermaidLoading;
    mermaidLoading = new Promise(function (ok, fail) {
      var s = document.createElement('script');
      s.src = 'mermaid.min.js';
      s.onload = function () {
        window.mermaid.initialize({
          startOnLoad: false, securityLevel: 'strict', theme: 'base',
          fontFamily: '-apple-system, "PingFang SC", "Helvetica Neue", sans-serif',
          themeVariables: {
            darkMode: true, background: 'transparent', fontSize: '13px',
            primaryColor: '#2a2350', primaryTextColor: '#ffffff', primaryBorderColor: '#7c5cff',
            secondaryColor: '#173048', tertiaryColor: '#3a1f33',
            lineColor: '#9aa3b5', textColor: '#e5eaf0', mainBkg: '#2a2350', nodeBorder: '#7c5cff',
            clusterBkg: 'rgba(255,255,255,0.05)', edgeLabelBackground: '#1b1b2e',
            actorBkg: '#2a2350', actorBorder: '#7c5cff', actorTextColor: '#ffffff',
            signalColor: '#e5eaf0', signalTextColor: '#e5eaf0', noteBkgColor: '#3a3320', noteTextColor: '#ffffff',
            noteBorderColor: '#ffc43d', labelBoxBkgColor: '#2a2350', labelTextColor: '#ffffff',
            sequenceNumberColor: '#0b0b13',
          },
          flowchart: { htmlLabels: false, curve: 'basis', useMaxWidth: true },
          sequence: { useMaxWidth: true, mirrorActors: false, wrap: true },
        });
        ok();
      };
      s.onerror = function () { fail(new Error('画流程图的工具没加载上')); };
      document.head.appendChild(s);
    });
    return mermaidLoading;
  }

  /// 横着排的流程图改成竖着排。手机上一栏才三百来宽，十个框从左到右排开，
  /// 缩到放得下时字只剩一两个像素（用户 2026-10-19 在手机上撞到的，DeepSeek 写的 `graph LR`）。
  /// 竖着排，框再多也只是往下长，手指一划就看完了。
  function upright(src) {
    return src.replace(/^(\s*(?:graph|flowchart))\s+(LR|RL)\b/i, '$1 TD');
  }

  /// 字最多缩到原来的几成。再小就看不清了 —— 宁可让图比一栏宽、手指横着拨。
  var MIN_SCALE = 0.8;

  /// 按这一栏实际多宽定图的宽高，**两个都写死成像素**。
  /// 只给宽、高写 auto 的话，WebKit 不按比例算高，给的是默认的 150 —— 图缩小了，底下留一大片空白。
  function fitMermaid(box, svg) {
    var vb = svg.viewBox && svg.viewBox.baseVal;
    if (!vb || !vb.width) return;
    // 原本多宽就最多多宽：窄图不许被撑满一栏、字放大一倍
    var w = Math.min(vb.width, Math.max(box.clientWidth || vb.width, vb.width * MIN_SCALE));
    svg.setAttribute('width', w);
    svg.setAttribute('height', w * vb.height / vb.width);
    svg.style.maxWidth = 'none';
    svg.style.display = 'block';
    svg.style.margin = '0 auto';
  }

  function renderMermaid(box, src) {
    var id = 'mm' + (++seq);
    return window.mermaid.render(id, src.trim()).then(function (out) {
      box.innerHTML = out.svg;
      return box.querySelector('svg');
    }).finally(function () {
      // 出错时它会往 body 里扔一块错误提示，收掉
      var junk = document.getElementById('d' + id); if (junk) junk.remove();
      var junk2 = document.getElementById(id); if (junk2 && !box.contains(junk2)) junk2.remove();
    });
  }

  function drawMermaid(box, src) {
    return loadMermaid().then(function () {
      return renderMermaid(box, src);
    }).then(function (svg) {
      var vb = svg && svg.viewBox && svg.viewBox.baseVal;
      var tight = vb && vb.width && box.clientWidth && box.clientWidth < vb.width * MIN_SCALE;
      // 横着放不下才改竖的：放得下的横图（三四个框）照模型写的来
      if (tight && upright(src) !== src) return renderMermaid(box, upright(src));
      return svg;
    }).then(function (svg) {
      if (!svg) return;
      fitMermaid(box, svg);
      // 宽度会变（Mac 上窗口拉宽拉窄、「问一下」那一栏开合），跟着重算
      if (window.ResizeObserver) new ResizeObserver(function () { fitMermaid(box, svg); }).observe(box);
    });
  }

  // MARK: - 总入口

  function parseSpec(src) {
    var s = src.trim().replace(/^```\w*|```$/g, '').trim();
    try { return JSON.parse(s); }
    catch (e) {
      // 模型偶尔多写一个尾逗号、用中文引号 —— 揉一下再试一次
      var t = s.replace(/[“”]/g, '"').replace(/,\s*([}\]])/g, '$1');
      try { return JSON.parse(t); } catch (e2) { throw new Error('描述不是合法的 JSON（' + e.message + '）'); }
    }
  }

  function fail(box, src, err) {
    box.innerHTML = '';
    var note = document.createElement('div');
    note.className = 'figerr';
    note.textContent = '这张图没画出来（' + (err && err.message || err) + '）。AI 写的原文：';
    var pre = document.createElement('pre'), code = document.createElement('code');
    code.textContent = src; pre.appendChild(code);
    box.appendChild(note); box.appendChild(pre);
  }

  /// 页面里每个 `.fig` 画一遍。返回一个等全部画完的 Promise（流程图要等工具加载）。
  function renderAll(root) {
    var jobs = [];
    Array.prototype.forEach.call(root.querySelectorAll('.fig'), function (box) {
      var kind = box.getAttribute('data-kind'), src = box.textContent;
      box.innerHTML = '';
      try {
        if (kind === 'mermaid') jobs.push(drawMermaid(box, src).catch(function (e) { fail(box, src, e); }));
        else if (kind === 'plot') drawPlot(box, parseSpec(src));
        else if (kind === 'numberline') drawNumberLine(box, parseSpec(src));
        else if (kind === 'venn') drawVenn(box, parseSpec(src));
      } catch (e) { fail(box, src, e); }
    });
    return Promise.all(jobs);
  }

  return {
    compile: compile, num: num, interval: interval, setExpr: setExpr,
    sample: sample, robustRange: robustRange, layoutPlot: layoutPlot, parseSpec: parseSpec, upright: upright,
    renderAll: renderAll,
  };
})();

if (typeof module !== 'undefined') module.exports = Figures;

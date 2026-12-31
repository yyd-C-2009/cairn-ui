# Cairn UI 数学排版契约与实现（R4.3）

模块：`modules/math_typeset`（`types.mbt`、`parser.mbt`、`layout_engine.mbt`、`math_typeset_test.mbt`）。所有公开类型与方法见 `modules/math_typeset/pkg.generated.mbti`。本实现不依赖任何第三方排版引擎；引擎选型与替换说明见 `docs/R4.3-ENGINE-SURVEY.md`。

## 1. 引擎无关公开契约

| 类型/函数 | 说明 |
| --- | --- |
| `MathEngine` | 引擎句柄：`new()`、`version() -> 430`、`supported_commands() -> Array[String]`、`parse(MathSource) -> Result[MathExpression, Array[MathDiagnostic]]`、`layout(MathSource, MathRenderOptions, &@contracts.Measure) -> MathLayout`、`layout_expression(MathExpression, ...)`、`measure(MathLayout) -> MathMetrics`、`build_scene(MathLayout) -> VectorScene`、`release()` |
| 自由函数 | `math_engine_parse`、`math_engine_layout`、`math_engine_measure`、`math_engine_build_scene`、`math_engine_supported_commands`（等价于临时 `MathEngine::new()`） |
| `MathSource` | `Latex(String)` 或 `Ast(MathExprNode)`；`Ast` 允许上层直接提供已解析结构 |
| `MathExpression` | `{root : MathExprNode, source : String}` |
| `MathExprNode` | `MathEmpty`、`MathRow`、`MathAtom(text, cls, style)`、`MathFrac`、`MathSqrt(body, index?)`、`MathScripts(base, sup?, sub?)`、`MathLeftRight(open, close, inner)`、`MathStyle(style, child)`、`MathAccent(name, body)`、`MathSpace(em)`、`MathMatrix(kind, rows)`、`MathText`、`MathBigOp(text, kind, scale)` |
| 枚举 | `MathFontStyle {MathItalic, MathRoman, MathBold, MathBoldItalic, MathText}`；`MathAtomClass {AtomOrd, AtomOp, AtomBin, AtomRel, AtomOpen, AtomClose, AtomPunct, AtomInner}`；`MathBigOpKind {BigSum, BigProd, BigIntegral, BigLim, BigOperatorName, BigPlain}`；`MathMatrixKind {MatrixPlain, MatrixParen, MatrixBracket, MatrixCases, MatrixAligned}` |
| `MathRenderOptions` | 见第 2 节 |
| `MathShrinkPolicy` | `ShrinkToFit`（默认）或 `HorizontalScroll` |
| `MathDiagnostic` | `{code, message, offset}`；`to_string()` 输出 `code@offset: message`；`math_diagnostics_to_string` 汇总 |
| `MathMetrics` | `{width, height, ascent, descent, baseline, math_axis}` |
| `MathLayout` | `{width, height, ascent, descent, baseline, math_axis, ink_bounds, logical_bounds, vector_scene, diagnostics, horizontal_overflow, effective_font_size}`；方法 `metrics()`、`has_errors()`、`diagnostics_line()`、`to_svg(VectorSvgOptions)` |
| `MathAlign` / `math_block_x_offset` | 块级公式在可用宽度内的对齐偏移（左/中/右），**不放大**公式 |
| `MathInlineMetrics` / `math_inline_metrics` | 行内数学与文本共享基线：`ascent = max(text_ascent, math.ascent)`，`descent = max(text_descent, math.descent)`，`baseline_shift = 0` |
| `MathBlockState` | 可编辑公式块状态：`new/set_source/update/visible_layout/error_status`；`update` 失败时保留 `last_good_layout`，`visible_layout()` 在最新布局出错时返回上次成功布局 |

度量来源：布局宽度通过调用方提供的 `&@contracts.Measure` 实际测量（DirectWrite 等），若返回非有限/<=0 宽度则退化为内部的字符宽度估算表（仅作兜底，不应用于正常路径）。

## 2. 单位与缩放定义（`MathRenderOptions`）

| 字段 | 默认 | 当前实现的确切含义 |
| --- | --- | --- |
| `font_size_dip` | 18.0 | 字号，单位 DIP（96 DPI 逻辑像素）。必须有限且 > 0，否则返回 `invalid_font_size` 错误布局 |
| `available_width_dip` | `None`（`with_width(w)` 设置） | 可用宽度（DIP）。仅用于（a）超宽时按 `ShrinkToFit` 等比缩小字号重排，或（b）`HorizontalScroll` 下置 `horizontal_overflow = true` 而不缩小；**短公式绝不放大**。非有限或 ≤0 报 `invalid_available_width` |
| `layout_scale` | 1.0 | 显式缩放系数（乘在 `font_size_dip` 上）。必须有限且 > 0，否则 `invalid_layout_scale` |
| `device_dpi` | 96.0 | **记录字段，当前布局引擎不读取**。DPI 由渲染端统一应用（`FrameSnapshot.scale`，见 VECTOR-GRAPHICS.md 第 3 节） |
| `device_scale` | 1.0 | **记录字段，当前布局引擎不读取**（同上；调用方不要重复缩放） |
| `zoom` | 1.0 | **记录字段，当前布局引擎不读取**；查看器缩放应作用于 `VectorDrawRequest.transform` |
| `display_style` | `default(bool)` 参数 | 显示样式：`true` 从样式级别 0 开始，`\sum/\prod/\lim` 的上下限置于正上方/正下方；`false` 从级别 1 开始（字号缩放仍为 1.0），上下标置于右侧（见第 4 节） |
| `color` | `ThemeForeground` | 画刷，解析后用于所有字形与规则形状；可通过主题重着色（显式色保持不变） |
| `font_family` | `"Segoe UI"` | 传给 `Measure` 与 `VectorText` 的字体族。**未打包数学字体**；字形覆盖取决于系统字体（见第 7 节） |
| `shrink_policy` | `ShrinkToFit` | 超宽策略（见上） |
| `max_nesting_depth` | 32 | 传给 `MathEngine::layout` 的解析嵌套深度上限（`deep_nesting`） |
| `max_source_length` | 65536 | 传给 `MathEngine::layout` 的源码长度上限（`too_long`） |

`MathEngine::parse(source)` 无 options 参数，内部固定使用深度 32 / 长度 65536；`MathSource::Latex` 长度限制以字符数计。命令数上限 `MATH_MAX_COMMANDS = 60000` 为固定值。

`effective_font_size = font_size_dip * layout_scale`（若因超宽缩小，则为 `font_size_dip * (layout_scale * shrink)`）。

## 3. 支持的 LaTeX 子集

### 3.1 命令清单（`math_supported_commands()` 原样）

分组（`math_supported_commands()` 返回 **152** 个命令名，见下表）：

- 结构与分式：`frac`、`dfrac`、`tfrac`、`sqrt`、`left`、`right`、`begin`、`end`
- 字体/文本：`mathbf`、`mathrm`、`mathit`、`mathsf`、`mathcal`、`mathbb`、`operatorname`、`text`
- 重音/上划线：`bar`、`hat`、`tilde`、`vec`、`dot`、`ddot`、`overline`、`underline`
- 大算子/函数名：`sum`、`prod`、`int`、`oint`、`lim`、`limsup`、`liminf`、`sup`、`inf`、`max`、`min`、`sin`、`cos`、`tan`、`cot`、`sec`、`csc`、`arcsin`、`arccos`、`arctan`、`sinh`、`cosh`、`tanh`、`log`、`ln`、`exp`、`det`、`dim`、`ker`
- 希腊字母：`alpha`、`beta`、`gamma`、`delta`、`epsilon`、`varepsilon`、`zeta`、`eta`、`theta`、`vartheta`、`iota`、`kappa`、`lambda`、`mu`、`nu`、`xi`、`pi`、`varpi`、`rho`、`varrho`、`sigma`、`varsigma`、`tau`、`upsilon`、`phi`、`varphi`、`chi`、`psi`、`omega`、`Gamma`、`Delta`、`Theta`、`Lambda`、`Xi`、`Pi`、`Sigma`、`Upsilon`、`Phi`、`Psi`、`Omega`
- 符号/关系：`cdot`、`times`、`div`、`pm`、`mp`、`ge`、`geq`、`le`、`leq`、`ne`、`neq`、`approx`、`equiv`、`sim`、`simeq`、`propto`、`infty`、`partial`、`nabla`、`to`、`rightarrow`、`leftarrow`、`Rightarrow`、`Leftarrow`、`leftrightarrow`、`cdots`、`ldots`、`dots`、`dotsb`、`dotsc`、`forall`、`exists`、`in`、`notin`、`subset`、`subseteq`、`cup`、`cap`、`emptyset`、`varnothing`、`prime`、`angle`、`perp`、`parallel`、`hbar`、`ell`、`Re`、`Im`、`langle`、`rangle`、`lvert`、`rvert`、`lVert`、`rVert`、`mid`、`Vert`、`vert`
- 间距：`,`、`:`、`>`（0.1667em）、`;`（0.2778em）、`!`（-0.1667em）、`\ `（0.3333em）、`quad`（1em）、`qquad`（2em）。其中 `\,`、`\:`、`\>`、`\;`、`\!`、`\ ` 由解析器接受，但不在 `math_supported_commands()` 的命名命令清单中（该清单列出 `quad`、`qquad` 及命名命令）。
- 转义字符：`\{`、`\}`、`\%`、`\&`、`\_`、`\#`、`\$`（同样由解析器接受，不在命名命令清单中）

**行为细节（如实）**：

- `\mathsf`、`\mathcal`、`\mathbb` 解析为 `MathStyle(MathRoman, ...)`：当前只切换为正体（非斜体），**不提供**无衬线/花体/黑板粗体专用字形。
- 未知命令产生诊断 `unknown_command`（不会静默丢弃）；`\\` 在环境外为 `unexpected_row_break`。
- 上标/下标：同一原子重复上/下标分别报 `double_superscript` / `double_subscript`；无底数的 `^`/`_` 报 `missing_script_base`；`'` 解析为 `′` 追加到上标。
- 数字按整体读取（支持小数点）；`{...}` 分组；`\left`/`\right` 定界符支持 `( ) [ ] \{ \} | \langle \rangle \lvert \rvert \lVert \rVert \lfloor \rfloor \lceil \rceil .`（`.` 为空定界符；未知定界符报 `unknown_delimiter`；缺 `\right` 报 `missing_right_delimiter`；孤立 `\right` 报 `unexpected_right`）。
- 环境：`matrix`、`pmatrix`、`bmatrix`、`cases`、`aligned`、`align`、`align*`（后三者为 `MatrixAligned`；`cases` 左对齐并加 `{`；`aligned` 偶数列右对齐、奇数列左对齐；`pmatrix`/`bmatrix` 加圆/方括号）。未支持环境报 `unknown_environment`；`\end{...}` 不匹配报 `mismatched_environment`；环境内缺失结束报 `missing_environment_end`；行数上限 512、列数上限 128（超出报 `too_long`）。
- `\text{...}` 与 `\operatorname{...}` 使用文本组（不解析内部数学命令）。

### 3.2 诊断码

`missing_close_brace`、`missing_right_delimiter`、`unknown_command`、`incomplete_fraction`、`double_superscript`、`double_subscript`、`missing_script_base`、`unexpected_right`、`unexpected_end`、`unknown_environment`、`mismatched_environment`、`missing_environment_end`、`empty_formula`、`too_long`、`deep_nesting`、`missing_close_bracket`、`invalid_argument`、`unknown_delimiter`、`unexpected_row_break`、`unexpected_close_brace`；布局选项校验码：`invalid_font_size`、`invalid_layout_scale`、`invalid_available_width`。`MathLayout::has_errors()` 仅统计 severity 为 Error 的诊断；出错时返回 `math_error_layout`（空场景 + 诊断，尺寸为 0 或最小占位）。

## 4. 排版模型与参数

- **数学轴**：`math_axis(fs) = fs * 0.25`。
- **分数线/规则厚度**：`max(fs * 0.045, 0.5)`。
- **样式级别（level）缩放**：level 0/1 → `1.0`，level 2 → `0.7`，level ≥3 → `0.5`；分式的分子/分母：顶层（level 0）子级为 level 1，否则 `min(level+1, 3)`；上下标子级：level ≤1 → level 2，否则 level 3。`fs = font_size_dip * layout_scale * style_scale(level)`。
- **分式**：分数线沿数学轴居中（`y = -axis - thickness/2`，高度 `thickness`）；分子基线与分母基线由 `gap = 0.12·fs` 与子盒 descent/ascent 推导，分子/分母水平居中，左右各留 `0.08·fs` 内边距。
- **根式**：根号由矢量折线/曲线路径绘制（`MDRule`/`MDPath`），被开方内容按根号高度留边；`\sqrt[n]` 的根指数缩到脚本层级并置于根号左上。
- **上下标**：非 limits 情形上标抬升、下标下沉并缩放；上下标同时存在时竖向错开；当底数为 `BigSum`/`BigProd`/`BigLim` 且 level == 0 时（display/limits 规则：level 0 且这些算子的 `limits_above` 为真），上/下标作为**上下限居中置于算子正上方/正下方**。
- **大算子**：`\int`/`\oint` 字号 `1.55·fs` 且居中于数学轴；`\sum`/`\prod` level 0 时 `1.45·fs`，其余 `1.2·fs`，居中于数学轴并启用上下限；`\lim` 等算子名按文本排版；函数名（`\sin` 等）按 `MathBigOpKind::BigOperatorName`/`BigPlain` 处理。
- **定界符**：`\left`/`\right` 定界符按内容 ascent/descent 选择/缩放字形（`math_make_delimiter` 基于内容高度选择字号与垂直居中），不满足的高度使用缩放后的定界符文本。
- **原子间距（em，乘 fs）**：`Ord↔Op` 0.1667；`Ord/Close/Inner → Bin` 与 `Bin → Ord/Open/Inner` 0.2222；`Ord/Op/Close/Bin/Inner → Rel` 与 `Rel → Ord/Open/Inner` 0.2778；`Punct → Ord/Open` 0.1667；`Ord↔Inner`、`Op→Open/Inner` 0.1667；其余 0。
- **矩阵**：按列最大宽 + 列间距（`fs*0.55`）布局，行间 gap（`fs*0.35`），各行垂直按 ascent/descent 对齐；外层括号为缩放定界符。
- **重音/上下划线**：`bar`/`overline`/`underline` 等由规则或矢量路径实现，居中于内容宽度。
- **输出**：所有字形为 `VectorText`（基线 `y`、字号、粗体/斜体、`font_family`），分数线/根号/重音线为 `VectorItem::Shape`（填充或描边路径）。矩形几何被合并去重（同一公式内同尺寸的分数线复用同一 `vector_path_key`），`VectorScene` 交给 `flatten(theme)` 解析主题色。
- **度量**：`baseline = ascent`（场景坐标 y 向下，内容顶为 0）；`ink_bounds`/`logical_bounds` 来自 `VectorScene`（注意文本包围盒为估算值，见 VECTOR-GRAPHICS.md 第 2 节）。

验收样例（`math_typeset_test.mbt` 中 21 条）均能解析、布局且无诊断，包含：`y=\frac{x^2}{a_n}`、`\frac{1}{1+\frac{1}{x}}`、`\sqrt{x^2+y^2}`、`\sqrt[n]{x}`、`\sum_{i=1}^{n}i^2`、`\prod_{k=1}^{n}k`、`\int_0^\infty e^{-x^2}\,dx`、`\lim_{x\to0}\frac{\sin x}{x}`、`\left(\frac{x+1}{x-1}\right)^2`、`\alpha+\beta=\gamma`、`\mathbf{A}\mathbf{x}=\mathbf{b}`、矩阵 `pmatrix`、`cases`、`aligned`、`\bar{x}=\frac{1}{n}\sum...`、`u_A=\sqrt{\frac{\sum...}{n(n-1)}}`、`u_c^2=\sum_{i,j}\frac{\partial f}{\partial x_i}\frac{\partial f}{\partial x_j}\operatorname{cov}(x_i,x_j)`、`y=(1.234\pm0.005)\,\mathrm{m}` 等。

几何断言：给定 `y=\frac{x^2}{a_n}`，分式条中心位于 `math_axis`（±0.5 DIP 容差），`=` 与 `x` 基线一致，上标基线高于基线、下标低于基线，分子在分式条上方、分母在下方；深色主题下字形与规则形状颜色同时切换（`0xFF1F2937` ↔ `0xFFE6EDF3`）；`\sqrt{y}` 根号产生带描边的路径。

## 5. 块/行内集成

- **块级公式**（`runtime/r4_worksheet.mbt`）：`FormulaBlock` 用 `math_engine_layout(Latex(r4_latex_formula_sample()), opts.with_width(w), measure)` 计算高度（`8 + 12 + layout.height + 6 + 18`）；`build_snapshot` 中把 `layout.vector_scene.flatten(theme)` 包成 `VectorDrawRequest`（平移 `(bx+12, by+12)`，裁剪到块矩形）交给 `GraphicsStack::render_to_backbuffer_with_vectors_detailed`。若排版出错或场景为空则回退到旧的 `R4MathBlock::append_ops` DrawOp 路径。旧 `R4MathBlock` 的 `r4_sample_formula()` 仍保留给回退路径与既有测试。
- **行内数学**：`runtime/r4_showcase.mbt` 的数学页演示了文本 + 行内数学共享基线（使用 `math_inline_metrics` 的 ascent/descent 计算行高），行内公式基线与文本基线一致；`display_style=false` 时上下标仍按级别缩放。**尚未**把行内数学集成到编辑器逐行文本布局中（见第 7 节）。
- **编辑状态**：数学测试页使用 `MathBlockState`，编辑源码时实时重排；源码为空/错误时显示诊断文本，`visible_layout()` 保留上次成功布局（测试页当前在错误时显示红色错误信息而非继续绘制旧布局；`MathBlockState` 本身已提供保留行为，区块级接入可按需要采用）。
- **主题重着色**：默认 `color: ThemeForeground`；`flatten(theme)` 时解析；显式颜色（如诊断红）不受主题影响。

## 6. 测试证据

`modules/math_typeset/math_typeset_test.mbt` 共 8 个测试，覆盖上述验收样例、几何位置断言、主题重着色、诊断与不静默丢命令、可用宽度策略（宽不放大/窄缩小/滚动保持自然宽度且 `horizontal_overflow`）、行内度量/块对齐/命令清单/SVG 导出、`MathEngine` 契约。

基准 `examples/bench-math`（release）实测见 `docs/R4.3.md` 与 `docs/R4.3-ENGINE-SURVEY.md`。

## 7. 已知限制（如实记录）

- 本实现是**文档化的 LaTeX 子集**，不是完整 TeX：不支持宏定义/环境自定义、`\over`、`\mathchoice`、公式编号、`\label`/`\eqref`、化学/单位宏包、`\displaystyle` 命令、`\genfrac`、可变宽矩阵列等；未知命令显式报 `unknown_command`。
- 字体：**不打包字体**；默认使用系统 `Segoe UI`，希腊字母/运算符/数学符号依赖系统字体覆盖。不同 Windows 字体版本下字形宽度与外观可能不同；`Measure` 使用同一字体测量，布局宽度随之变化。未实现 OpenType MATH 表（如 Cambria Math）的拉伸字形/斜体修正；大定界符通过缩放文本近似。缺字形可能渲染为系统缺字框。
- 缓存：布局引擎**没有**持久缓存/带键与版本的缓存；每次 `layout` 都重新解析与布局（`bench-math` 的 `cache_access` 测的是调用方演示用的几何 key 去重查找，不是排版结果缓存）。几何在 Direct2D 侧按内容哈希缓存（见 VECTOR-GRAPHICS.md）。
- 并发：单线程、同步；**没有**后台排版线程/任务队列；长时间复杂公式会阻塞调用线程。
- 诊断位置：大部分诊断的 `offset` 为解析器当前位置，部分结构性错误（如 `missing_close_brace`）指向检测位置而非起始位置；`MathEngine::layout` 对解析失败返回的 `math_error_layout` 的 `source` 为原始文本，`MathEngine::parse` 失败时 `source` 为空。
- `device_dpi`/`device_scale`/`zoom` 未在布局内部生效（由渲染变换处理）；调用方不得把 DPI 同时写进 `font_size_dip`/`layout_scale`。
- `MathBlockState::error_status()` 在存在任何诊断（包括仅 Warning）时返回 `error: ...`，即使 `update` 返回 `Ok`。
- `\mathsf`/`\mathcal`/`\mathbb` 无专用字形（见第 3.1 节）；`\dfrac`/`\tfrac` 与 `\frac` 行为相同（无显示样式强制）。
- 未实现行内数学在编辑器行布局中的嵌入（仅 showcase 的普通文本 + 数学组合演示）；未实现高亮/语法检查编辑器。

## R4.4 更新：MathJax 4 引擎接入（2026-12）

自 R4.4 起，默认生产数学排版优先使用 **MathJax 4（4.1.3）+ New Computer Modern + 常驻 Node.js worker + SVG -> `VectorScene` -> Direct2D**。详见 `docs/MATHJAX-INTEGRATION.md`、`docs/R4.4.md`。

- 新增模块 `modules/mathjax`：
  - `MathJaxClient`：隐藏控制台 Node.js 进程生命周期、UTF-8 JSONL 协议（ping/typeset/typeset_batch/shutdown）、请求 id、非阻塞 poll、stderr 捕获、超时/崩溃诊断。
  - `MathJaxEngine`：worker SVG -> `@svg.svg_parse` -> `@math_typeset.MathLayout`；L1（source+display -> SVG/metrics）与 L2（source+display -> `VectorScene`）有界缓存（256 项 FIFO）；异步队列（去重、64 上限、超时、最多 3 次 worker 重启）。
  - `MathTypesetService`：引擎选择与结果记录（`engine_name`/`engine_version`/`font_family`/`source_version`/`fallback`/`diagnostic`/`cache_hit`/`svg_cache_hit`/`scene_cache_hit`）。
- 度量：`widthEm/heightEm/depthEm/ascentEm/axisEm/exEm/unitsPerEm` 来自真实 MathJax SVG `viewBox` 与字体参数（`x_height=0.442`、`axis_height=0.25`，不假设 `1ex=0.5em`），布局统一换算为 DIP；`baseline = ascent`，`math_axis = (ascentEm - axisEm) * fs`；`available_width_dip` 仍只用于缩小或水平滚动，绝不作为字号/scale。
- `MathRenderOptions` 字段语义、`MathEngine` 原生接口、`MathLayout`/`MathMetrics`/`MathBlockState`/`MathInlineMetrics` 公共契约保持不变；原有 MoonBit LaTeX 子集引擎保留为 `NativeMathEngine`（`engine_name=Native430`）。
- 行内数学继续共享真实基线（`display_style=false`）；独立公式支持左/中/右对齐与超宽策略。
- 显式降级：`--math-engine=native` 强制原生；MathJax 启动不可用时服务记录 `fallback=true` 并输出 `engine=Native430` 状态；MathJax 的 TeX 解析错误不回退，仍报告 MathJax 错误。
- 展示页 `--math-test` 状态栏显示实际引擎：`engine=MathJax4 font=NewComputerModern worker=ready fallback=false`。
- 尚未接入：`modules/chart_adapter` 的数学轴标签仍调用原生引擎（见 `docs/MATHJAX-INTEGRATION.md` 第 9 节）。

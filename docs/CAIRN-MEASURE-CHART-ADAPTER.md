# Cairn-Measure 结构化图表适配器（R4.3）

模块：`modules/chart_adapter`（`types.mbt`、`scene_builder.mbt`、`chart_file_stub.c`、`chart_adapter_test.mbt`）；真实夹具位于 `cairn-ui/fixtures/measure_*.json`。**生产路径直接消费 Cairn-Measure 的 JSON 单元格/图形模型数据，不经过 SVG 渲染回读。**

## 1. 数据来源与夹具生成

- 上游仓库：`C:\workspace\Projects\cairn-measure`，remote `https://github.com/yyd-C-2009/cairn-measure.git`，HEAD `1fef385d899edfe5f58a3bf750483525311fd263`（2026-12-30，`fix(desktop): repair native-gui UIA provider COM contract crash`）。
- 生成方式：在本会话中调用 Cairn-Measure 的批处理入口 `moon run src/batch --target native -- --json <request>`，请求文件写在 `scratch/measure_req*.json`（不在仓库内），其对每个 cell 输出结果 JSON；将需要的结果文件复制为 `cairn-ui/fixtures/measure_<id>.json`。Cairn-Measure 源码**未作任何修改**；其工作树在本会话开始时已有与本轮无关的未提交改动（`README.md`、`native-ui/app/main.mbt` 及若干未跟踪文件）。
- 夹具对应的 cell 源（`scratch/measure_req3.json` 原样）与夹具文件：

| 夹具文件 | cell 源 |
| --- | --- |
| `measure_p_x2.json` | `plot[t^2, t in -2..2]` |
| `measure_p_sin.json` | `plot[Sin[t], t in -6..6]` |
| `measure_p_inv.json` | `plot[1/t, t in -2..2]` |
| `measure_p_tan.json` | `plot[Tan[t], t in -2..2]` |
| `measure_p_sqrt.json` | `plot[Sqrt[t], t in 0..4]` |
| `measure_p_multi.json` | `plot[{Sin[t],Cos[t]}, t in 0..6]` |
| `measure_scatter_lin.json` | 先 `y = {1.0, 2.1, 2.9, 4.2, 5.0}`、`it = t in 0..4`，再 `label["sc", scatter[t, y[t+1], it]]` |
| `measure_scatter_lin_fit.json` | `curve[ref["sc"], {1.02*t + 0.02, 0.2*t^2}]`（引用上一条 label；实际是 1 条线性 + 1 条二次拟合） |
| `measure_fit_nonlinear.json` | `F[t] := 3*exp[-0.4*t]+2`、`ts = {0,1,2,3,4,5,6}`、`ys = {4.86,4.03,3.32,2.76,2.32,2.0,1.78}`、`fitnl[F, ts, ys, {2.5, 0.35, 2.1}, "params=A,k,B"]` |
| `measure_scatter_err.json` | `mx = {1 +/- 0.1 s, 2 +/- 0.15 s, 3 +/- 0.1 s}`、`my = {2.1 +/- 0.2 m, 3.9 +/- 0.25 m, 6.2 +/- 0.3 m}`、`scatter[mx[i], my[i], i in 1..3]` |
| `measure_scatter_missing.json` | `ym = {1, _, 3, 4, _}`、`scatter[t, ym[t+1], t in 0..4]` |
| `measure_scatter_units.json` | `t_u = {0 s, 1 s, 2 s, 3 s, 4 s}`、`d_u = {0 m, 1.2 m, 4.8 m, 10.9 m, 19.6 m}`、`scatter[t_u[i], d_u[i], i in 1..5]` |

Cairn-Measure 语法约束（生成夹具时观察）：`plot` 的区间端点必须为整数；`scatter` 需经 `label[...]` 命名后才可被 `curve[ref["name"], ...]` 引用；后续 cell 通过 `ref[...]` 引用前面的 cell；表达式函数按首字母大写（`Sin`、`Tan`、`Sqrt`、`exp` 等）。

`fixtures/` 中其它 `measure_*.json`（非图表 cell，如 `measure_y.json` 等）已删除，避免与图表夹具混淆；生成它们的请求仍在会话 `scratch/` 中，可复现。

## 2. 接受的 JSON 形态（`ChartDocument::from_json`）

自动识别（`source_kind` / `chart_kind`）：

1. **Cairn-Measure cell result**（`source_kind = "cairn_measure_cell"`）：含 `curves`、`points` 或 `kind`。读取字段：
   - 顶层：`id`、`title`、`kind`、`chartKind`、`xLabel`/`yLabel`、`xUnit`/`yUnit`、`xMin`/`xMax`、`yMin`/`yMax`、`autoXMin`/`autoXMax`、`autoYMin`/`autoYMax`。
   - `curves[]`：`id`、`name`、`expr`、`color`（`#RRGGBB`/`#AARRGGBB` 等十六进制）、`style`（`solid`/`dashed` 等）、`hidden`、`state`、`reason`、`unit`、`legend`、`sampleCount`、`breaks[]`、`segments[].points[{x, y}]`。
   - `points[]`（scatter）：每个点的 `key`（保留为 `row_key`）、`x`/`y` 为类型化值对象 `{kind, value, uncertainty, unit}`，`source`。`x`/`y` 也接受普通数值或嵌套结构（`chart_parse_typed_value`）。不确定性写入 `x_error`/`y_error` 并收集到 `ChartDocument.error_bars`。
   - `fitnl`：`modelName`、`modelFormula`、`params`、`predicted`、`residuals`/`weightedResiduals`、`xValues`/`yValues`、`residualX`/`residualY`、`dof`、`chiSquare`、`status`、`message` 等；残差优先取 `residualX`/`residualY`（成对长度），否则退回 `xValues`/`residuals`；生成 `ResidualSeries {x_values, residuals, label}`。`fitnl` 同时生成拟合曲线（`ChartSeriesKind::ChartFit`）与残差。
2. **图形导出模型**（`source_kind = "figure_export_model"`）：同时含 `curves` 与 `scatter` 对象（`scatter.visible`、`scatter.color`、`scatter.legend`、`scatter.points`）。`chart_kind = "figure_model"`。
3. **仅线段模型**（`source_kind = "segments"`）：含 `segments` 数组与可选 `sampleCount`，构造单条 `ChartLine` 序列。
4. 解析失败诊断：`invalid_json`（JSON 语法/根类型错误）、`invalid_chart`（缺少可识别结构）、`unsupported_chart`（`kind`/`chartKind` 明确为不支持类型）。`ChartDocument::from_file(path)` 以 32 MiB 上限读取 UTF-8（`chart_file_stub.c`），失败返回 `file_read` 诊断；行/列错误不会抛异常。

容错：非有限数值被忽略；`curves[].state != "ok"` 或 `hidden == true` 的曲线不绘制、不参与自动域计算；缺失值（`_`）不产生点；非图表字段（`selectedWindowLo/Hi`、`fit`、`spectrum` 等）当前不解析（保留数据仍可被读取但现在没有对应 UI 元素）。

## 3. 模型（`ChartDocument`）

- `ChartDocument {id, title, x_axis, y_axis, series, scatter?, error_bars, residuals?, annotations, legend, diagnostics, source_kind, chart_kind}`
- `ChartAxis {label, unit, min?, max?, auto_min?, auto_max?}`
- `ChartSeries {id, name, legend, expr, color, style, hidden, state, unit, kind, segments, sample_count, breaks}`
- `ChartSeriesKind {ChartLine, ChartScatter, ChartFit, ChartResidual}`
- `ChartPoint {x, y, x_error, y_error, x_index, row_key}`
- `ChartSegment {points, break_reason}` — 断点原因来自上游 `breaks` 或线段切分（例如极点/间断）。
- `ErrorBar {x, y, x_error, y_error}`；`error_bar_segments()` 生成 x/y 方向的域空间线段（x±xe 与 y±ye），每个方向一条 `ChartSegment`，无误差（0）不生成。
- `ResidualSeries {x_values, residuals, label}`
- `ChartLegend {title, entries}`：由未隐藏曲线与 scatter 的 `legend` 组成。
- `ChartAnnotation`：解析器保留类型与字段（`kind/text/x/y`），当前 Cairn-Measure cell 不含该字段。

## 4. 域（domain）解析

`ChartDocument::resolved_domain()` 只统计可见（`!hidden && state == "ok"`）的曲线点与 scatter 点：

1. 显式 `min`/`max`（`xMin/xMax`、`yMin/yMax`）若均为有限且 `max > min` → 直接采用。
2. 否则使用 `auto_min/auto_max`（`autoXMin/autoXMax`、`autoYMin/autoYMax`）若有效。
3. 否则用数据范围：`chart_expand_range(lo, hi)`（若 `hi > lo` 原样；若 `lo == 0` 扩为 `(-1, 1)`；否则以 `|lo|*0.5` 扩宽；非有限回退 `(0,1)`），再对 x 加 4%、对 y 加 6% 的边距。
4. 完全无数据时回退 `(0, 1)`。

`residual_domain()`：仅当 `residuals` 存在时返回；对残差成对点求范围，y 强制包含 0，按 `chart_expand_range` 扩展后再在上下各加 y 跨度 10% 的边距；无有效点返回 `None`。

`ChartSceneOptions.domain_override : ChartDomain?` 可覆盖主绘图区域（showcase 缩放/平移通过它实现数据空间视图）。

## 5. 场景构建（`ChartDocument::build_scene(options, measure)`）

`ChartSceneOptions::default()`：`width=640`、`height=400`、`theme=light`、`show_axes=true`、`show_grid=true`、`show_legend=true`、`show_residual=false`、`font_size=12`、`margin_left=64`、`margin_right=22`、`margin_top=34`、`margin_bottom=48`、`domain_override=None`、`x_label_tex/y_label_tex/title_tex=None`、`max_points_per_segment=2000`。尺寸 ≤ 20 或非有限返回错误字符串。

- **坐标变换**：`ChartTransform`（来自 `modules/charts`）在数据域 ↔ 绘图区之间线性映射；`ChartSceneResult` 保存 `transform`、`residual_transform` 与 `stats`，并提供 `data_to_screen(x,y)` 与 `screen_to_data(x,y)` 往返。
- **残差面板**：`show_residual` 为真且文档有残差时，总高度按 68% 给主绘图区、间隙 26 DIP、剩余给残差区；主图与残差图各自 `Group` + `VectorClip` 裁剪到自己的矩形。
- **坐标轴与网格**：通过 `@charts.compute_ticks` 生成刻度；网格线使用 `secondary` 主题色 28% 透明度；刻度标签用 `ThemeSecondary`；x 轴标签在下方居中，y 轴标签通过 `rotate_deg(-90)` + 平移竖排；轴标题若以 `$...$` 包裹（长度 ≥ 3）则由 `modules/math_typeset` 排版为数学公式（`math_label_count` 统计），否则按普通文本。
- **曲线**：每条可见序列按线段绘制。点数超过 `max_points_per_segment` 且 x 单调时，用 `@downsampling.downsample_sorted(..., MinMax)` 降采样（保持极值）；不跨越断点/缺口连接（输入已是 `ChartSegment`）；线帽/线连接为 `RoundCap`/`RoundJoin`，`miter_limit=4.0`，`style == "dashed"` 时 dash `[6,4]`；线宽：`ChartFit` 为 1.8 DIP，其它曲线为 1.5 DIP。显式序列颜色保留，主题切换只影响标签/轴/网格色。
- **散点**：半径 3.2 DIP 圆形标记（`chart_circle_path`），坐标在绘图区 ±4 DIP 之外跳过（绘制时仍受绘图区裁剪）；误差棒在对应点处绘制 x/y 线段并带 ±4 DIP 端帽，先于标记绘制（避免遮住标记）。
- **残差图**：零线 + 轴 + y 方向 3 个刻度 + 半径 2.4 的标记，标记颜色 `0xFFDB2777`；同样裁剪到残差区。
- **图例与标题**：图例色块来自序列/散点颜色；标题同样支持 `$...$` 数学排版。
- **统计** `ChartSceneStats`：`series_count`、`source_segments`、`drawn_segments`、`drawn_points`、`scatter_points`、`error_bar_count`、`residual_points`、`tick_count`、`math_label_count`、`clipped_to_plot`。

## 6. 12 条要求样例的覆盖

| # | 要求 | 夹具/测试覆盖 |
| --- | --- | --- |
| 1 | 显式函数作图 | `measure_p_x2.json`（`plot[t^2,...]`） |
| 2 | 正弦 | `measure_p_sin.json` |
| 3 | 含极点断点（1/x） | `measure_p_inv.json`（`p_inv` 源线段 2，极点处断开，不跨界连线） |
| 4 | 间断函数（tan） | `measure_p_tan.json`（在 `-2..2` 区间产生断点） |
| 5 | 根号定义域 | `measure_p_sqrt.json`（`0..4`） |
| 6 | 多曲线/不同颜色 | `measure_p_multi.json`（2 条曲线） |
| 7 | 散点 + 线性拟合 | `measure_scatter_lin.json` + `measure_scatter_lin_fit.json`（`curve[ref["sc"], {1.02*t+0.02, 0.2*t^2}]` 实际为**线性 + 二次**两条拟合曲线，不止线性一条） |
| 8 | 非线性拟合与残差 | `measure_fit_nonlinear.json`（`fitnl`，7 个残差点） |
| 9 | 误差棒（x/y 不确定度） | `measure_scatter_err.json`（3 点，x/y 双向误差，共 6 条误差棒线段） |
| 10 | 缺失值 | `measure_scatter_missing.json`（5 行中 2 个 `_`，3 个有效点） |
| 11 | 单位 | `measure_scatter_err.json`（s/m）与 `measure_scatter_units.json`（s/m，5 点） |
| 12 | 残差面板 | `measure_fit_nonlinear.json` 的残差 + `ChartSceneOptions.show_residual` |

**未覆盖/缺口（如实）**：

- 没有单独的“仅残差”夹具；残差来自 `fitnl`。
- 没有“非线性拟合 + 自动误差棒”组合夹具；误差棒与 `fitnl` 残差是两个单独夹具。
- 缺失数据夹具通过独立 `ym = {1, _, 3, 4, _}` 生成（不是同一 `y` 数据内的缺失），不测试“缺失值 + 拟合”组合。
- `measure_p_tan.json` 的区间为 `-2..2`（Cairn-Measure `plot` 端点须为整数），未覆盖更大的 tan 区间。
- 图表 `legend`、`annotations`、`selectedWindow`、`spectrum` 字段没有真实夹具覆盖。

## 7. 测试证据

`modules/chart_adapter/chart_adapter_test.mbt`（4 个测试，全部读取真实 `fixtures/measure_*.json`）：

1. 函数图（`p_x2`、`p_sin`、`p_inv` 断点且无跨极点线段、`p_tan` 断点、`p_sqrt`、`p_multi` 双曲线/颜色/图例）。
2. 散点/拟合/误差棒/缺失/单位/残差（`scatter_lin` 5 点及 row_key `"1"` 等、`scatter_lin_fit` 2 条曲线、`fit_nonlinear` 7 个残差、`scatter_err` 3 个误差棒与 s/m 单位及双向 6 线段、`scatter_missing` 3 点、`scatter_units`）。
3. 场景构建：数学标签、绘制线段/刻度、`data_to_screen`↔`screen_to_data` 往返、显式序列色保留而标签色随主题变化、残差面板 7 个标记、误差棒 6 条 + 散点 3 个、>1000 点序列降采样上限断言（`max_points_per_segment=200` 时绘制 ≤400 点）。
4. 图形导出模型、仅线段模型、无效 JSON、缺失文件诊断、降采样上限。

另：showcase 冒烟会加载全部 8 个图表夹具，断言每个都有数学标签（`math_labels=2`）并打印实际统计（见 `docs/R4.3.md`）。

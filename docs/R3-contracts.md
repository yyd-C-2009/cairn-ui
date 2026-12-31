# R3 冻结契约

冻结基线：`56b5fcf`（`work/desktop-r21-r3`）。本文件与 `contracts/r3.mbt`、`mocks/r3_mocks.mbt`、`fixtures/` 和 `scripts/check-r3.ps1` 一起构成分发前冻结版本。16 个上层模块只依赖 `contracts/`、`mocks/`（测试）和允许的 R2 后端，同轮模块互不导入。

## 公共约定

- 坐标单位为 DIP，原点左上，右/下为正；后端按 `dpi / 96` 转换物理像素（`r3_dip_to_px` / `r3_px_to_dip`）。
- 矩形左闭右开、上闭下开；空矩形不命中。颜色为直通 sRGB `0xAARRGGBB`。
- 文本存储偏移与文本范围统一使用 UTF-16 code unit，半开区间 `[start, end)`。UTF-16 边界不得落在代理对中间；`r3_slice_utf16` 与 `r3_round_utf16_boundary` 定义转换与拒绝规则。字素边界由 `r3_next_grapheme_boundary` / `r3_prev_grapheme_boundary` 近似（CRLF、组合记号、变体选择符、emoji 修饰符、ZWJ、区域指示符成对）。
- 稳定 ID 为单调递增正整数，0 保留为“无目标”。资源句柄用 `ResourceId(slot, generation)`，代际失效后旧句柄必须拒绝。
- 滚动：`Wheel` 向上为正，120 Windows 单位 = 1 刻度；默认步长 48 DIP/刻度，24 可回退配置；拒绝非正/非有限步长。滚动余量以 DIP 传递，子容器到父容器按“已消费/剩余”守恒；无惯性时停止后不请求下一帧。
- 数据降采样：输入样本 x 单调排列（递增或递减均支持），缺测（`None`/非有限 y）形成分段边界，不得跨段连线；输出保留原始索引并按源索引升序、确定性。可视范围裁剪后分段，负预算报错；总预算取请求值与有效点数较小者，按源段顺序先每段 1 个名额、长度至少 2 的段再 1 个名额，剩余按未分配容量用最大余数法分配（同余数优先原段序），段额度 0 跳过、1 取首点、至少 2 保留两端，容量充足返回原段全部索引。预算小于 2 时退化为端点/原始索引，不伪造数据。
- 图表：缺测点跳过不映射；常数域按最小 epsilon 扩展；映射与逆映射往返误差有界。
- 计时：帧序号单调递增，CPU 时钟与 GPU 查询时间戳分属不同时钟域，不得混减；Present 时长不等于 GPU 执行时间。ETW 事件必须按帧序号关联。
- 资源所有权与线程：所有 GPU/UI 资源由创建线程独占；FFI 只传固定宽度整数/不透明句柄，配对的创建/释放必须成对；跨线程不传 MoonBit GC 指针。测试禁用强制重置系统显卡、禁止覆盖用户剪贴板/文件。
- 组合事务：编辑器的组合（IME）更新不得触发普通 Enter/Space 命令；提交与随后重复字符消息去重；失焦清理组合状态。
- 错误：不得空壳默认成功；失败返回明确错误枚举或字符串，资源仍须释放。每包报告列出未测项，仅模拟不得冒充实机。

## 冻结的共享类型（`contracts/r3.mbt`）

- 常量：`R3_DEFAULT_FONT_SIZE = 16.0`、`R3_DEFAULT_WHEEL_STEP_DIP = 48.0`、`R3_LEGACY_WHEEL_STEP_DIP = 24.0`。
- 文本：`TextRange`、`TextChange`、`TextError`、`trait TextStore`。
- 输入法：`ImePhase`、`ImeEvent`。
- 主题快照：`ThemeSnapshot`。
- 剪贴板：`trait Clipboard`。
- 转换/校验：`r3_is_finite`、`r3_dip_to_px`、`r3_px_to_dip`、`r3_utf16_len`、`r3_codepoint_count`、`r3_is_utf16_boundary`、`r3_slice_utf16`、`r3_next_grapheme_boundary`、`r3_prev_grapheme_boundary`、`r3_round_utf16_boundary`、`r3_positive_finite`。

## 模拟实现（`mocks/r3_mocks.mbt`）

- `FixedMeasure`（实现 `@c.Measure`）：每 UTF-16 单元 8 DIP @16 DIP，行高 1.25 倍。
- `MockTextStore`（实现 `@c.TextStore`）：带撤销/重做与注入失败；范围校验拒绝越界与代理对切分。
- `MockClipboard`（实现 `@c.Clipboard`）：可注入失败与计数。
- `mock_theme(dark)`：固定深浅快照。
- 契约测试：`mocks/r3_mocks_test.mbt`（正常/边界/失败）。

## 固定数据（`fixtures/`）

- `r3_text_sample.txt`：中英文、emoji、组合字符、代理对与 CRLF。
- `r3_scroll_sequence.json`：滚轮序列与 DPI 96/192。
- `r3_chart_points.json`：含缺测点的固定点列。
- `r3_theme_tokens.json`：浅/深色令牌。

## 16 包语义路径映射

| 任务书 | 模块目录 | 公共边界 |
|---|---|---|
| C01 | `modules/controls` | 控件状态 + 主题快照 + 输入 → 新状态/动作/绘制指令 |
| C02 | `modules/containers` | 子项测量 + 约束 + 间距 → 子项矩形/溢出 |
| C03 | `modules/virtual_list` | 稳定键 + 行高索引 + 视口 → 可见区间/偏移/复用计划 |
| C04 | `modules/scrolling` | 归一化增量 + 边界 + 单调时钟 → 位移/剩余/下一帧 |
| C05 | `modules/text_buffer` | 文本存储 + 范围 + 事务 → Rope 快照/修订/变更 |
| C06 | `modules/editor` | 模拟存储 + 命中测量 + 键盘/组合 → 选择/事务/光标矩形 |
| C07 | `modules/theme` | 令牌 + 父样式 + 状态 + 覆盖 → 解析样式/失效类别 |
| C08 | `modules/charts` | 数据域 + 刻度 + 视口 → 轴/刻度/映射/逆映射 |
| C09 | `modules/downsampling` | 有序样本 + 可视域 + 预算 → 原始索引/分段结果 |
| C10 | `modules/math_layout` | 公式树 + 字号 + 字形度量 → 盒模型/基线/绘制指令 |
| D01 | `modules/ime` | TSF/IMM 通知 + 焦点 + 光标矩形 → 预编辑/提交/取消/候选定位 |
| D02 | `modules/system_services` | 剪贴板/文件选择/拖放 → 文本/路径/取消/错误 |
| D03 | `modules/accessibility` | 语义树 + 动作 → UIA 提供程序/属性/模式/事件 |
| D04 | `modules/canvas` | 点线批次 + 裁剪/变换 + 资源代际 → GPU 命令/缓存统计 |
| D05 | `modules/compositor` | 图层树 + 滚动位移 + 损伤 → 纹理复用/局部更新 |
| D06 | `modules/tracing` | 帧序号 + 阶段事件 + CPU/GPU 时钟 → ETW 事件/分阶段耗时 |

## 验收入口

- 单包/全部：`powershell -NoProfile -ExecutionPolicy Bypass -File scripts/check-r3.ps1 -Package C01`（或 `ALL`）。脚本检查目录映射、必要文件、同轮导入、Debug/Release 测试数非零且无失败、报告存在。
- 冻结前检查：`moon check --target native`、`moon build --target native`、`moon test --target native`、`moon test --target native --release`。

---

## R3.1.1 契约增补（向后兼容）

以下为 R3.1.1 父子会话冻结的增量接口，保留原调用与语义：

- 字素：`r3_grapheme_boundaries(s) -> Array[Int32]` 输出包含 `0` 与 UTF-16 总长（空串去重为 `[0]`）的单遍有限状态边界。状态维护前一类、连续区域指示符奇偶、组合扩展与 ZWJ：`1–6` 个区域指示符按对成簇（奇数尾单独成簇），非区域指示符重置；CRLF、代理对（码点扫描）、组合记号、变体选择符、肤色修饰符与 ZWJ 序列保持原有规则。`r3_next/prev_grapheme_boundary` 保持兼容并由同一扫描实现；不使用 KMP/AC/后缀自动机。
- 文本存储 `trait TextStore` 增加行索引/范围读最小接口：`line_count`、`line_start`、`line_end`（内容范围不含 CR/LF/CRLF）、`line_of_offset`、`read_range`、`read_line`（范围/行读不导出全文）。`mocks.MockTextStore` 与 `modules/text_buffer.TextBuffer` 均已实现并保留原方法。
- 行测量/命中：`LineGeometry { line, start_utf16, end_utf16, offsets, xs, width, height, baseline, monotonic }`；`r3_measure_line_geometry(line,start,end,text,measure,font_size)` 预计算 `r3_grapheme_boundaries`，随后单遍字符扫描并用单个复用 `StringBuilder` 增量累积当前字素，到达预计算边界后测量并清空（`reset(keep_capacity=true)`），禁止循环调用 `r3_slice_utf16`；对该函数的传递字符访问 O(n)：边界扫描、扫描累积、簇字符串生成、所有 `measure(cluster)` 字符总量与整行一次 `measure(text)`（在线性度量下）、`xs`/`offsets` 扩容摊销均 O(n)，无递归/无额外全量切片。1000/2000/4000/8000 字符回归见 `contracts/r3_test.mbt`。`r3_hit_line_geometry(geom,x)` 单调时 lower_bound + 相邻距离比较（同距取较早），非单调布局不假设全局单调，退化全停靠点比较。可选 `trait LineHitTester { hit_line(Self, String, Double, Double) -> Result[Int32,String] }` 供 R4 DirectWrite 原生 hit test（比例/连字/双向），结果再按字素吸附。
- 测量 `trait Measure` 签名保持不变。R3 所有上层包同轮互不导入的约束保持不变。

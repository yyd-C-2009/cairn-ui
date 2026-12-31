# R5 迁移报告 · Cairn-Measure 原生桌面应用

范围：`docs/MOON365-R5.md` 的 E01–E12。停在 R6 前：不删除、不替换 Web 端或旧
`native-ui`，不修改共享数值内核，不推送/合并/发布。

- 主仓库：`C:\workspace\Projects\cairnui\cairn-ui`（分支 `work/desktop-r5`，基线
  `4e12403` + 本轮未提交改动）
- 关联仓库：`C:\workspace\Projects\cairn-measure`（HEAD `ce6a706`；本轮未修改其源码，
  仅调用其 `moon` 模块与 `examples/`、运行其 Node 验收；其工作树原有的未提交改动
  —— `README.md`、`native-ui/app/main.mbt`、`src/web/config/language-catalog.json`、
  `src/web/css/app.css`、`src/web/js/shared/units.mjs`、`src/web/js/store.mjs`、
  `tests/acceptance/web-catalog.mjs` 以及未跟踪的 `examples/web-tour.*` 等——保持原样）
- 工具链：`moon 0.1.20261218 (6ec65ea 2026-12-18)`，`Node v24.24.0`

## 1. 交付结构

| 路径 | 内容 |
| --- | --- |
| `apps/cairn-measure/` | 新原生应用独立模块（`yyd-C-2009/cairn-measure-app@0.1.0`），可执行目标 `cairn-measure-app` |
| `apps/cairn-measure/moon.work` | 本地 workspace：`.`、`../..`（Cairn UI）、`../../../../cairn-measure`（关联内核） |
| `apps/cairn-measure/app_*.mbt` | 模型/命令/渲染/循环/事件/导出/拟合/导入/计算/无头回放 |
| `apps/cairn-measure/r5_stub.c` + `r5_native.mbt` | Win32 平台补充：窗口位置/最大化/读数、DPI、临时目录、内核 worker 子进程、文件删除 |
| `apps/cairn-measure/manual/pendulum-r5a.cmeasure` | R5A 人工操作副本（单摆例） |
| `runtime/app_host.mbt` + `runtime/r4_editor.mbt` | 稳定公开宿主接口与编辑器坐标修复复用（主仓前置改动） |
| `modules/directwrite/*` | 括号内补全/参数提示所需的 DirectWrite 辅助（主仓前置改动） |
| `scripts/r5-*.ps1/.mjs` | 可复现检查/构建/Release 打包/回放对照/自动化烟测/应用负载测量 |
| `docs/R5/` | 本迁移报告、矩阵、构建运行说明、人工清单、问题记录、性能证据 |

## 2. 第一阶段（R5A）实机链路

真实 `.cmeasure` 打开 → 编辑变量 → 共享内核重算 → 右侧灰色提示更新 → 另存副本 →
关闭重开一致，已在 Release 构建上打通并发出 `READY_FOR_R5A_MANUAL_TEST`。人工副本为
`apps/cairn-measure/manual/pendulum-r5a.cmeasure`；桌面中文 IME 与跨程序剪贴板由用户在
自己的 Windows 桌面复验并签字。

## 3. E01–E12 摘要

逐项矩阵、证据与缺口见 [`docs/R5/E01-E12-MATRIX.md`](E01-E12-MATRIX.md)。

- **E01 内核适配**：直接链接 `yyd-C-2009/cairn-measure/src/core/protocol` 的
  `handle_request`；交互窗口默认后台子进程执行（`--kernel-worker` 自调用），失败回退同步
  调用；响应按 document ID / version / cell ID / generation 校验，旧结果不覆盖新文档。
- **E02 文档**：新建/打开/保存/另存为/最近文件/拖放/关闭保护；临时文件写入校验后同目录
  原子替换；保留未知字段、数据集、块序、ID、settings、labels、captions、refBindings、view；
  保存期间继续编辑不清除后续 dirty。
- **E03 工作表**：代码/文本/公式块增删、复制、移动、折叠、编辑、撤销重做、焦点切换；
  虚拟列表；公式源码来自当前文档，解析行内/独立/裸 TeX 与 `formulaDisplay`；MathJax 4
  常驻 worker、L1/L2 缓存、VectorScene、主题切换不重请求；worker 启动失败明确降级，
  不报 MathJax 通过；坏 TeX 保留旧预览并标 stale。
- **E04 行结果**：右侧灰色提示按视觉行基线与选区对齐，不进入源码/选区/剪贴板/撤销栈/文件。
- **E05 导入**：内核为唯一 CSV/TSV 解析器（BOM、引号内换行、分隔符、缺测、单位、误差列、
  非法定位）；可滚动列映射表（包含、目标名、单位、误差列循环、类型/缺测/样本）；预览虚拟
  滚动与选择复制（走剪贴板适配器）；取消不写数据集；重开再导入自动合并旧映射；数据集持久化。
- **E06 图表与导出**：plot/curve/scatter、多曲线、误差棒、拟合主曲线、残差开关、图例、单位、
  隐藏系列、自动范围；滚轮翻页、Ctrl+滚轮围绕指针缩放、拖动平移、双击复位；保留断段、
  极值、源索引；SVG（800×480）、`figure_tikz`（要求 `\begin{tikzpicture}`）、`report_latex`
  （要求 `\begin{document}`，已解析 refs）。
- **E07 拟合与光谱**：模型、参数、初值、边界、权重、残差、失败原因；初值显式来源单元格
  并从源码 `fitnl[...] {…}` / `peakfit init=…` 提取补全；单峰/多峰叠加曲线；失败保留原始
  内核诊断，不伪造曲线。
- **E08 补全与帮助**：唯一元数据源 `language-catalog.json`；示例（code → result）、参数
  候选与括号内参数补全；光标决定补全范围；Esc/上下/确认插入/单次撤销；目录缺失或格式错误
  显式降级（空目录 + 诊断），用户符号补全仍可用。
- **E09 命令**：菜单/工具栏/键盘统一分发与可用性（置灰并跳过命中）；`command_available`；
  Ctrl+D 展开/收起详情；无选区不清空剪贴板；复制诊断/详情；自动化使用隔离剪贴板 provider。
- **E10 诊断**：按 cell/区间/版本关联，错误提示区点击定位；区分本行错误、依赖失效、旧值、
  独立有效；失败保留旧值但标记 `stale` 且 `result_version=-1`，不无提示显示过期结果。
- **E11 设置与布局**：窗口位置/尺寸/最大化恢复与保存、DPI、字号、配色、主题、滚动、布局、
  设置持久化；损坏设置回落默认；亮暗切换不重请求 MathJax；小窗口工具栏折两行、侧栏折叠、
  正文保留（460×360 实测 `toolbar_h=64`、`sidebar_w=0`、`content_h=252`）。
- **E12 对照与回放**：headless replay 输出请求并自检文档往返；桌面 app 与浏览器
  `kernel.js` 逐字段对比原始 JSON（数值相对容差 1e-9），15 份文档 PASS（含编辑轨迹
  `pendulum-edited`、`demo-edited`）；r40/r41/r42 真实回归进入白盒测试。

## 4. 可复现验证入口

| 命令 | 内容 |
| --- | --- |
| `scripts/r5-check.ps1 -Mode all` | 主仓 + 新应用 native Debug/Release check/build/test |
| `scripts/r5-build-release.ps1` | 应用 Release 构建并打印 exe 路径 |
| `scripts/r5-automation-smoke.ps1` | 隔离隐藏窗口 6 组冒烟（打开/编辑/计算/保存、公式/主题/降级、导入映射、图表导出、后台计算、小窗布局） |
| `scripts/r5-replay-compare.ps1` | 15 份文档 × 桌面 headless replay vs 浏览器内核逐字段对照 |
| `scripts/r5-bench-app.ps1` | 真实应用负载（打开/编辑、长文档、滚动、图表数据、批量公式、拟合、异步）P50/P95/P99 与峰值内存 |
| `scripts/r5-package.ps1` | 打包 Release exe + catalog + MathJax worker（Node 视为系统已安装依赖） |

最近一次结果见 [`docs/R5/PERFORMANCE.md`](PERFORMANCE.md) 与下方“验证结果”。

## 5. 验证结果（本轮实际执行）

- 新应用 `moon check --target native` / `--release`：0 error；`moon test --target native`
  12/12（Release 12/12）；Release 最新源码构建到 `_build/r5-verify/` 的 exe 通过全部自动化
  （默认 `_build/native/release` 路径被用户运行中的 app 占用，见环境阻塞）。
- 主仓 `moon check --target native` 0 error；`moon test --target native` 515/515；
  `moon test --target native --release` 515/515；`moon check --target native --release`
  通过；`moon build --target native --release` 仅在 `examples/desktop/desktop.exe` 链接
  阶段因用户进程占用失败（7 个 `bench-*` Release exe 已成功链接）。
- `scripts/r5-automation-smoke.ps1`：`R5_AUTOMATION_SMOKE_OK`。
- `scripts/r5-replay-compare.ps1`：`R5_REPLAY_COMPARE_OK docs=15`（含 2 份编辑轨迹）。
- 关联仓 Node 验收（未改其源码）：`core.mjs` 178、`r40.mjs` 79、`r41.mjs` 194、
  `r31.mjs` 79、`r33.mjs` 69、`regression.mjs` 189 全部通过；`nist.mjs`、`cli.mjs` exit 0。
- 可见窗口 Release 烟测：MathJax4 ready、43 项成功、`dirty=false`、`frames=1` 后正常退出。
- 打包布局与降级：打包 exe 从任意 cwd 启动 MathJax ready、`catalog_ok=true`（120 项）、
  43 项成功；缺少 catalog/worker 与损坏 catalog 均显式降级且内核仍成功 43 项。
- 性能：原五项短压测 10/60/3 已复跑，scroll/editor/chart/layout `ok=true`；`bench-mixed`
  wall P95 16 880–16 894 µs > 16 667 µs 且显示证据缺失，状态 **FAIL（未达标）**；WARP 1 轮
  wall P95 18 080 µs 同 FAIL。详见 [`docs/R5/PERFORMANCE.md`](PERFORMANCE.md)。

## 6. 未完成 / 环境阻塞 / 人工项

- 主仓 `moon build --target native --release` 在链接
  `_build/native/release/build/examples/desktop/desktop.exe` 时报 `LNK1104`：该 exe 正被
  用户从资源管理器手动启动的 `desktop.exe --math-test`（PID 29852，Session 1，
  `ParentProcessId` 为 `explorer.exe`）占用。按约束不结束用户进程；同目录下 7 个
  `bench-*` Release exe 均已在该次构建中成功链接。解除占用后重跑即可。
- 新应用默认 Release 输出 `_build/native/release/.../cairn-measure-app.exe` 也被用户从
  终端启动的交互窗口（PID 32024，19:15:55）占用；最新 Release 用
  `--target-dir _build\r5-verify` 构建并验证，打包副本在
  `apps/cairn-measure/_build/r5-package/CairnMeasureR5/`。关闭该窗口后运行
  `scripts/r5-build-release.ps1` 刷新默认路径。
- 人工验收（中文 IME、Ctrl+C/V/X、Win+V 跨程序剪贴板、原生文件对话框、多屏/DPI 切换）
  留用户签字，见 [`docs/R5/MANUAL-CHECKLIST.md`](MANUAL-CHECKLIST.md)。
- 上游/差异与缺口记录见 [`docs/R5/ISSUES.md`](ISSUES.md)。

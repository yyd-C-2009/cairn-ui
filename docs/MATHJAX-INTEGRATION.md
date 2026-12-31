# Cairn UI MathJax 4 集成（R4.4）

本文记录 `cairn-ui` 的数学排版生产链路：MathJax 4 + New Computer Modern + 常驻 Node.js worker + SVG + MoonBit `VectorScene` + Direct2D。原有 MoonBit 自研 LaTeX 解析器与公共契约保留，作为 `NativeMathEngine`（`engine_name=Native430`）与明确降级路径。

## 1. 实际版本与资源

| 项 | 实际值 |
| --- | --- |
| MathJax npm 包 | `mathjax@4.1.3`（官方包，Apache-2.0） |
| 字体包 | `@mathjax/mathjax-newcm-font@4.1.3`（Apache-2.0），`output.font = mathjax-newcm` |
| 字体族记录名 | `NewComputerModern` |
| 本地 Node.js | `v24.24.0`（`C:\nvm4w\nodejs\node.exe`；要求 Node.js 20+） |
| 字体参数（worker ready 消息实测） | `exEm=0.442`（`font.params.x_height`），`axisEm=0.25`（`font.params.axis_height`），SVG `viewBox` 坐标 `unitsPerEm=1000` |
| MathJax 扩展 | 预加载 `base, ams, newcommand, textmacros, require, configmacros`；禁用 `noundefined` 与 `autoload`（未知命令明确报 `TEX_PARSE_ERROR`，公式不能动态加载扩展） |
| SVG 缓存模式 | `svg.fontCache = 'none'`，字形展开为独立 `<path>`；`local` 模式留待后续评估（见第 9 节） |

`tools/mathjax/package-lock.json` 固定依赖版本与 integrity；`node_modules/` 被 `.gitignore` 忽略，不提交。实际安装注册表为 `registry.npmmirror.com`（lockfile 记录 resolved URL），运行时不联网。

## 2. 生产调用链

```
runtime/r4_showcase.mbt / runtime/r4_worksheet.mbt
        │  MathRenderOptions / &@c.Measure / document version
        ▼
modules/mathjax/MathTypesetService
        ├── backend = MathBackendMathJax（默认，worker ready）
        │      └── MathJaxEngine（L1 typeset/SVG 缓存、L2 VectorScene 缓存、异步队列）
        │             └── MathJaxClient（JSONL、超时、stderr 捕获、进程生命周期）
        │                    └── modules/mathjax/mathjax_proc_stub.c
        │                           └── node.exe tools/mathjax/worker.mjs (隐藏控制台)
        │                                  └── MathJax 4 (TeX -> SVG)
        │             └── @svg.svg_parse（真实 MathJax SVG -> VectorScene）
        │                    └── MathLayout（DIP 度量 + VectorScene）
        └── backend = MathBackendNative（`--math-engine=native` 或启动时缺 Node/worker 的明确降级）
               └── modules/math_typeset（原有 MoonBit LaTeX 子集引擎）
```

- `MathTypesetService::layout_latex` 返回 `MathTypesetResult`，记录 `engine_name`、`engine_version`、`font_family`、`source_version`、`fallback`、`diagnostic`、`cache_hit`（另含 `svg_cache_hit`、`scene_cache_hit`）。
- 默认生产后端优先 MathJax。若启动时找不到 Node.js / worker，创建服务时记录 `fallback_active=true` 与具体原因，`engine_status_line()` 输出 `engine=Native430 ... worker=unavailable fallback=true diag=...`。MathJax 的 TeX 语法错误不会静默回退到原生引擎；只有 worker 协议/进程/超时/SVG 适配类故障才做显式降级，结果记录 `engine_name=Native430`、`fallback=true` 并附带故障诊断。
- `runtime/r4_showcase.mbt` 的数学页与 `runtime/r4_worksheet.mbt` 的公式块在原生 provider 路径使用 `MathTypesetService::create(true)`；worksheet 的 mock/隔离测试构造使用原生 `MathTypesetEngine`，避免测试启动 worker。
- 图表 `modules/chart_adapter` 的数学轴标签仍调用原有 `@math_typeset.math_engine_layout`（已知限制，见第 9 节）。

## 3. Worker 协议与生命周期

### 3.1 协议（版本 1，UTF-8 JSON Lines）

- stdin/stdout 每行一个 JSON 对象；stdout 只写协议消息，stderr 写日志。
- 启动后首先发送：
  `{"version":1,"type":"ready","ready":true,"protocolVersion":1,"mathjaxVersion":"4.1.3","font":"mathjax-newcm","fontFamily":"NewComputerModern","exEm":0.442,"axisEm":0.25,"unitsPerEm":1000,"extensions":[...],"initMs":...,"pid":...}`
- 请求字段：`version`、`id`（唯一，回显）、`op`、`source`、`display`、`fontSizeDip`、`documentVersion`。
- 成功响应包含 `svg`、`metrics {widthEm,heightEm,depthEm,ascentEm,axisEm,exEm,unitsPerEm}`、`diagnostics`；错误响应 `ok=false, error{code,message}`。
- 支持 `ping`、`typeset`、`typeset_batch`（最多 128 项）、`shutdown`。
- 限制：源码 20000 字符、单请求行大小、输出 SVG 2 MiB；错误请求不影响后续请求。
- 不得在公式内容中访问 shell、网络或任意文件；worker 仅调用 MathJax 本地模块，没有 `child_process`/网络/文件系统 API 调用。

### 3.2 原生进程宿主（`modules/mathjax/mathjax_proc_stub.c`）

- `CreateProcessW` 以 `CREATE_NO_WINDOW | CREATE_NEW_PROCESS_GROUP` 启动 `node.exe "worker.mjs"`，`STARTF_USESTDHANDLES` + `SW_HIDE`，不会出现额外黑色控制台窗口；不通过 shell 拼接公式。
- 三条匿名管道（stdin/stdout/stderr），父端句柄取消继承；stdout/stderr 各有一个独立读取线程持续消费到有界缓冲区（stdout 16 MiB 保护、stderr 128 KiB 环形保留），避免管道堵塞。
- 子进程放入 Job Object（`JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE`）；关闭时 `TerminateJobObject` + 等待进程/读取线程退出并关闭全部句柄，核对活动进程计数，无孤儿 worker。
- 可执行文件/worker 定位：
  - `CAIRN_NODE` 指定 `node.exe`；否则 `SearchPathW` + 常见安装路径回退。
  - `CAIRN_MATHJAX_WORKER` 指定 `worker.mjs`；否则从当前 EXE 所在目录逐级向上、再从当前工作目录逐级向上搜索 `tools/mathjax/worker.mjs`，因此 Release EXE 可从任意当前目录启动，无需先 `cd`。
- Windows 路径修复：MathJax 4.1.3 `node-main` 在 Windows 下向 ESM 动态 `import()` 传入 `C:/...`；worker 在 `MathJax.config.loader.require` 中通过 `pathToFileURL` 转换为 `file:///...`，使官方包在 Node 24 上离线可用。

### 3.3 异步调度（R4.4-B1）

- `MathJaxEngine::submit_async` 入队（队列上限 64，重复 key 合并），`pump_async` 非阻塞轮询 stdout 行并维护唯一 inflight 请求；`MathJaxClient::poll_async` 不做阻塞读取。
- UI 线程在 `render_frame`/`pump_and_dispatch` 中调用 `pump_async`；有 inflight/队列时主循环改为短暂 sleep 轮询而不是 `wait_for_message`。
- 结果按 `source+display` 缓存键归属；旧公式结果只进入旧键缓存，不会覆盖当前编辑源码的预览。
- 超时（默认 5000 ms）写入 `WORKER_TIMEOUT` 诊断；worker 异常退出时最多重启 3 次（重启后重试 inflight，队列继续），达到上限后清空队列并返回 `WORKER_EXITED` 诊断，不无限重试。
- 展示页初始公式集合在启动阶段同步预热到 L1/L2 缓存；编辑产生的新公式走异步请求，未返回期间保留上一次有效预览并标记 `stale=true`、`preview=pending`。

## 4. SVG 适配审计与兼容性

真实 MathJax 4.1.3 SVG 特征：

- 根 `<svg>` 带 `width="...ex"`、`height="...ex"`、`style="vertical-align: -...ex;"`、`viewBox="0 -ascent width height"`（y 起点为负 = 基线上方高度）、`role="img"`、`focusable="false"`、`xmlns`。
- 顶层 `<g stroke="currentColor" fill="currentColor" stroke-width="0" transform="scale(1,-1)">`；内层 `<g data-mml-node=... data-latex=... transform="translate(...) scale(...)">`。
- 字形与根号/分数线使用 `<path d="...">`（约 1000 单位 = 1em）；分数线/规则线使用 `<rect x y width height>`；`fontCache:none` 时不产生 `<defs>/<use>`。

`modules/svg` 现有解析器已覆盖并通过 35 个真实夹具（`fixtures/mathjax/formula_00.svg`..`formula_34.svg`）：

- `viewBox` 支持负 y 起点；`width/height` 的 `ex` 单位仅作元数据，不影响场景坐标。
- `transform` 列表解析按 `parent.mul(local)` / `acc.mul(t)` 组合，满足 SVG 矩阵乘法顺序（rightmost 先应用）；`scale(1,-1)` 恰好应用一次，嵌套 `translate`/`scale` 正确。
- 属性：忽略无绘制作用的 `data-*`、`aria-*`、`role`、`focusable`、`style` 中未知属性（如 `vertical-align`）；支持 `fill`/`stroke`/`stroke-width`/`fill-rule`/`opacity`/`display`/`visibility`/`color`/`font-*`/`text-anchor`。
- `stroke-width="0"` 按无描边处理；`fill="currentColor"`/`stroke="currentColor"` 保留为 `VectorBrush::CurrentColor`，随 `VectorThemeColors` 明暗主题解析，不需要重新排版。
- `<path>` 全命令、`<rect>`、`<g>`、`<defs>/<use>`（含循环/深度/实例数限制）、`clipPath` 保留原有安全限制：拒绝 `<script>`/事件属性/外部 `href`/`url(...)`/`DOCTYPE`/非法路径/超限输入，未因兼容 MathJax 全面关闭安全检查。
- 规范化仅在 worker 端提取 `<mjx-container>` 内的真实 `<svg>` 元素并序列化，不输出完整 HTML，不改写路径数据/变换/颜色语义。

`modules/svg/mathjax_svg_test.mbt` 对 35 个真实夹具验证：全部解析成功、生成非空几何、几何坐标有限、颜色按主题继承（浅色 `0xFF1F2937` / 深色 `0xFFE6EDF3`）、世界变换行列式均为负（`scale(1,-1)` 只翻转一次）、等比缩放保持比例、负 y `viewBox` 保留。

## 5. 度量与布局

- 内部布局单位：DIP。`fs = font_size_dip * layout_scale`（`ShrinkToFit` 超宽时再乘 `available_width / natural_width`）。`available_width_dip` 仅用于缩小或水平溢出，绝不作为字号/scale。
- MathJax `viewBox` 内部坐标：`widthEm = viewBox.width / 1000`，`ascentEm = -viewBox.y / 1000`，`heightEm = viewBox.height / 1000`，`depthEm = heightEm - ascentEm`。
- `axisEm` 来自 MathJax 字体参数 `axis_height = 0.25`；`exEm` 来自 `x_height = 0.442`（不假设 `1ex = 0.5em`）；字段缺失时 JSON 为 `null` 并写 `METRIC_UNAVAILABLE` 诊断。
- `MathLayout`：`width/height/ascent/descent` 为 DIP；`baseline = ascent`；`math_axis = max((ascentEm - axisEm) * fs, 0)`；`logical_bounds = (0,0,width,height)`；`ink_bounds` 由缩放后的 `VectorScene` 实际几何计算。
- 变换：SVG 坐标 `(x,y)` 经 `scale(fs/unitsPerEm)` 并平移 `(0, ascentEm*fs)` 到布局本地坐标（top-left 原点），唯一一次 DPI 应用仍由 Direct2D 渲染器根据 `FrameSnapshot.scale` 完成。
- 行内数学：`MathRenderOptions(display_style=false)`；展示页行内示例与文本共享真实基线，文本 Ascent/Descent 与数学 ascent/descent 取最大值决定行高，不垂直居中公式包围盒。
- 独立公式：支持左/中/右对齐（`math_block_x_offset`）与超宽 `ShrinkToFit`/`HorizontalScroll`。

## 6. 展示页交互与编辑器

`--math-test` 页面已重做：

- 顶部可点击控件：`Theme`、`Font -`、`Font +`、`Reset`、`Baseline`、`Math Axis`、`Bounds`（点击走正常窗口指针事件与按钮命中检测）。
- 快捷键：`Ctrl+T` 切换主题；`Ctrl+=` / `Ctrl+-` 调整字号；`Ctrl+0` 恢复；不再用 `T/A/B/I/L/R` 单字母快捷键。普通字符（`a b i l t r A B I L T R`、空格、`= - + \ / _ ^ { } [ ] ( ) & % #`、中文/Unicode）进入源码编辑器。
- 源码编辑复用 `R4EditorSession`（`TextBuffer + Editor + DirectWrite` 命中/布局）：鼠标单击定位、插入/删除、左右/上下/Home/End、多行 Enter、拖动选区、`Ctrl+A/C/V/X/Z/Y`、连续空格、LaTeX 反斜杠、中文 Unicode；资源上限 4000 UTF-16（`SHOWCASE_MATH_MAX_SOURCE`，超出截断并状态提示），取消旧的“仅末尾追加 + 240 字符”。
- 错误预览：不完整/非法 LaTeX 时编辑器仍可输入；状态栏 `preview=error stale=true`，预览显示简短红色错误并保留上一次有效公式（重新按当前字号/宽度排版），标注 “preview not updated”；语法恢复后自动更新为 `preview=ok stale=false`。
- 页面布局：工具栏 + 基线对齐行内示例 + 20 条代表性公式双列流式画廊（按真实高度累加，可滚轮滚动，裁剪在画廊区域内）+ 下方源码/预览双栏；窗口缩放与 192 DPI 不重叠/不截断。
- 状态栏示例：
  `MATH_TEST theme=dark font_size=22 source_len=17 preview=ok stale=false engine=MathJax4 font=NewComputerModern worker=ready fallback=false mathjax=4.1.3 fontName=mathjax-newcm exEm=0.442 axisEm=0.25 ...`

## 7. 缓存

- L1（`MathJaxEngine.l1`）：`source + display` -> worker SVG + metrics + 诊断，FIFO 上限 256（可配置）；命中不发送 worker 请求。排版结果以 em 为单位，字号变化可复用。
- L2（`MathJaxEngine.l2`）：`source + display` -> `@svg.svg_parse` 得到的 `VectorScene`（未缩放），FIFO 上限 256；字号/缩放/主题/位置变化复用。
- L3（Direct2D Geometry）：沿用 R4.3 `modules/d2d_renderer` 的 `vector_path_key` 几何缓存，跨帧复用 `ID2D1PathGeometry`；设备丢失重建设备资源但保留 L1/L2（`MathJaxEngine` 与设备无关）。
- L4（主题画刷）：`CurrentColor`/`ThemeForeground` 在 flatten 时按主题解析，主题切换只重算颜色和画刷，不重排版、不调用 worker。
- 改动主题/滚动/平移/缩放/重复渲染均已由 bench 与 showcase smoke 验证 worker 请求增量为 0。

## 8. 性能实测（release，Windows 11，Node v24.24.0，MathJax 4.1.3）

见 `docs/R4.4.md` 中 `bench-math` 实际输出（含启动、1000 简单公式、100 复杂公式、10000 缓存命中、批量 100、高频编辑、主题/滚动/缩放 worker 请求数、崩溃恢复、工作集与活动进程数）。`gpu_geometry_us`/`render_us` 在无窗口的 `bench-math` 中未测量（如实标注），GPU 几何/渲染由 `--showcase-smoke` 像素回读与 R4.3 Direct2D 像素测试覆盖。

工程目标核对：
- 热缓存查询 P95 < 100us：由 `mj_cache_hits_10000` 输出验证。
- 连续滚动已缓存公式新增排版请求 0：`mj_scroll_cached_5000` worker 请求增量。
- 纯主题切换新增排版请求 0：`mj_theme_switch_500` worker 请求增量。
- 快速输入不阻塞 UI 消息循环：编辑路径走 `submit_async`/`pump_async`，不执行阻塞管道读取。
- 关闭窗口无遗留 Node.js worker：进程宿主 Job Object + 活动进程计数在 bench 中检查。

## 9. 已知限制与后续方向

1. **图表轴标签**：`modules/chart_adapter` 的 `$...$` 数学轴标签仍使用原生引擎（未接入 `MathTypesetService`），图表页面因此不启动 worker；后续可给 `ChartSceneOptions` 增加可选引擎句柄。
2. **批量格式化路径**：`bench-math` 的 `typeset_batch` 仅用于性能/协议验证，展示页按单公式请求 + 合并去重。
3. **`fontCache: 'local'`**：`modules/svg` 已支持 `defs/use` 与局部 id 复用，但尚未用 MathJax `local` 输出做完整 35 夹具兼容性和性能对比，默认保持 `none`。
4. **降级粒度**：后台 worker 崩溃重启上限 3 次；达到上限后该服务对后续请求走显式原生降级并保留诊断，不自动重建新 worker。
5. **编辑器 IME**：展示页复用 `R4EditorSession` 的隐藏 IME host；隔离会话的 IME 限制与 R4.3 相同，真人验收需从 Windows 桌面启动。
6. **部署**：当前要求开发机安装 Node.js 20+ 与 `tools/mathjax/node_modules`（`scripts/setup-mathjax.ps1` 安装）。便携部署调查结论：
   - **随应用分发便携 Node runtime**：复制 `node.exe`（及必要 `node_modules`）到应用目录，设置 `CAIRN_NODE`/`CAIRN_MATHJAX_WORKER`；体积约 80–120 MiB，需附带 Node LICENSE。
   - **裁剪依赖**：仅保留 `node_modules/mathjax` 与 `@mathjax/mathjax-newcm-font`（当前 lockfile 仅 2 个包，已较精简）；可评估仅保留 SVG 输出组件/字体 SVG 数据。
   - **资源随应用分发**：安装目录下携带 `tools/mathjax` 与 `node_modules`；EXE 的向上搜索与 `CAIRN_MATHJAX_WORKER` 支持任意 cwd。
   - **嵌入式 JS 引擎**：QuickJS/V8 嵌入可去掉外部 Node，但需要兼容 MathJax 4 的模块加载/DOM lite 依赖，初期成本高。
   - **完全原生替换**：保留 `NativeMathEngine` 契约；长期可回到 MicroTeX + C ABI + 字体资源分发方案（见 `docs/R4.3-ENGINE-SURVEY.md` 集成清单）。
7. **性能采样时间分辨率**：`mathjax_now_us` 使用 QPC 微秒，属于进程内计时；包含 worker 调度抖动。

## 10. 开发环境脚本

```powershell
# 安装/修复（固定 lockfile，不修改系统 Node，不装全局 npm 包）
powershell -NoProfile -ExecutionPolicy Bypass -File scripts/setup-mathjax.ps1

# 只读检查（Node 版本、依赖/字体资源、lockfile、最小 TeX->SVG 测试）
powershell -NoProfile -ExecutionPolicy Bypass -File scripts/check-mathjax.ps1
```

`setup-mathjax.ps1 -Force` 会删除并重装 `tools/mathjax/node_modules`。

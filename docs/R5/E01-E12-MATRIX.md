# R5 E01–E12 前端对照矩阵

状态口径：支持 / 部分 / 缺失 / 上游失败 / 环境阻塞 / 未复核。
“旧 native-ui”为本轮未修改的 `cairn-measure/native-ui` 原型（仅按现有文件与 README
范围判断，本轮未重新实机验收）；“内核”为 `cairn-measure/src/core/protocol` 的
`handle_request`；“新桌面”为 `apps/cairn-measure`（Release 可运行）。

| 项 | Web | 旧 native-ui | 共享内核 | 新桌面 R5 | 证据与备注 |
| --- | --- | --- | --- | --- | --- |
| E01 内核适配 | 支持（`kernel.js`） | 支持（`batch.exe` 子进程，回退进程内 `protocol`） | 支持（`handle_request`） | 支持 | 直接链接 `protocol.handle_request`；交互窗口默认后台子进程（`--kernel-worker`），失败同步回退；请求/响应校验 doc id、version、cell id、generation；`r5-replay-compare` 15 docs PASS；异步 `compute_serial` 1→2 验证 |
| E02 文档：新建/打开/保存/另存/最近/拖放/关闭保护 | 支持 | 支持（未知字段保留、原子另存） | 不适用（应用/前端层） | 支持 | 临时文件写后原子替换，失败保留原件与 dirty；保存期间继续编辑不清除后续 dirty；`.cmeasure` 未知字段、settings、datasets、labels、captions、refBindings、view 保留；损坏文档错误横幅；真实文件保存/重开一致；原生文件对话框为人工项 |
| E03 工作表：块编辑与公式 | 支持 | 部分（代码/文本/图表/拟合；无 MathJax 公式渲染） | 不适用 | 支持 | 代码/文本/公式块增删复制移动折叠、撤销重做、焦点独立；虚拟列表与内容高度；`$…$`/`$$…$$`/`\(…\)`/`\[…\]`/裸 TeX/`formulaDisplay`；MathJax 4 常驻 worker + L1/L2 缓存 + VectorScene；主题切换 worker 请求数不变；注入 worker 启动失败时 `math_engine_ok=false` + `math_fallback=true`（不报 MathJax 通过）；坏 TeX 保留旧预览并标 stale。中文 IME 组合光标跟随按 spec 暂缓 |
| E04 行结果灰色提示 | 支持 | 部分（结果在块内/详情区） | 提供结果/诊断 | 支持 | 右侧灰色提示按可见行基线与源码对齐；滚动/换行/DPI/窄窗不覆盖源码或相邻行；提示不进入源码、选区、剪贴板、撤销栈或文件；Release 可见窗口 192 DPI 烟测 `frames=1`、43 项成功 |
| E05 表格与导入 | 支持 | 部分（`import_data.mbt` 基础导入） | 支持 CSV/TSV 解析、预览、非法数据定位 | 支持 | 内核为唯一解析器；BOM、引号、引号内换行、分隔符切换、表头、缺测标记、单位、误差列、数据集名、排除列；可滚动列映射表 + 预览虚拟滚动（240 行仅显示 200）；选择复制走 `self.clipboard` 适配器；取消不写数据集；坏数据阻止应用并定位（`第 3 行第 2 列数据非法: oops`）；中文路径 `中文数据.csv`；重开再导入自动合并旧映射 |
| E06 科学图表 | 支持 | 部分（`chart_ui.mbt`） | 图表 cell JSON、`figure_tikz`、`report_latex` | 支持 | plot/curve/scatter、多曲线、误差棒、拟合主曲线、残差开关、单位、图例、隐藏系列、自动范围；滚轮翻页、Ctrl+滚轮围绕指针缩放、拖动平移、双击复位；保留断段/极值/源索引；demo SVG 800×480、TikZ 含 `only marks` + fit `addplot`、report 含 document/figure/解析 refs；poles 2 段 `addplot`；隐藏曲线后不导出。图表鼠标交互为人工项 |
| E07 拟合与光谱 | 支持 | 部分（`fit_panel.mbt`） | 支持线性/非线性/ODR/peakfit/光谱 | 支持（初值从源码补显） | 摘要含模型、参数、误差、初值（来源单元格）、边界、权重/误差模型、χ²/dof、残差 RMS、失败原因；`fitnl`、`nist-misra1a`、`r33-spectra`（2 峰）对照；单峰改写保存重开为 1 峰 3 曲线；`max_iter=1` 失败保留原始 `[solve]` 诊断且无伪造曲线。内核 fitnl JSON 无 `initial` 字段 → 由应用从源码提取（见 ISSUES） |
| E08 补全与帮助 | 支持（catalog） | 缺失（旧原型无补全/帮助目录） | 提供 `language-catalog.json` 与符号 | 支持 | 仅从外部 `language-catalog.json` 读取元数据（无第二套硬编码清单）；覆盖 cov/corr/unc/拟合/单位/用户函数/参数/示例；括号内参数补全；光标决定补全范围；Esc/上下/确认插入/单次撤销；不遮挡编辑行；目录缺失或 JSON 格式错误 → 空目录 + 诊断（帮助页错误色显示），用户符号补全不受影响 |
| E09 命令与快捷键 | 支持 | 部分（按钮/少量键） | 不适用 | 支持 | 统一 `execute_command` + `command_available`（菜单/工具栏置灰并跳过命中）；Ctrl+N/O/S、另存为、执行、查找、撤销重做、系统剪贴板适配器、主题；遵循既有快捷键并新增/核对 Ctrl+D 为展开/收起详情（状态提示）；无选区不清空剪贴板；复制诊断/详情；`--isolated` 使用隔离 provider。中文 IME/系统剪贴板真机为人工项 |
| E10 诊断 | 支持 | 部分 | 提供行列与消息诊断 | 支持 | 按 cell/区间/版本关联；错误提示区点击 `diag_locate` 定位源码偏移；单块详情、复制诊断/详情；区分本行错误、依赖失效、旧值与独立有效；失败后依赖旧值显示为 `stale`（`result_version=-1`）并保留旧文本，不当作新结果；不拆分有作用域/副作用的多行代码 |
| E11 设置与主题 | 支持 | 部分 | 不适用 | 支持 | 字号/DPI/配色/主题/布局/滚动/窗口位置尺寸/最大化保存与恢复（`r5_window_rect`/`r5_is_maximized` 读回）；损坏设置回落默认（白盒测试）；亮暗切换不重请求 MathJax（`math_worker_requests` 不变）；460×360 小窗：`toolbar_h=64`、`sidebar_w=0`、`content_h=252`、正文不遮挡；多屏/DPI 切换为人工项 |
| E12 前端对照 | 对照列 | 对照列 | 对照列 | 支持 | headless replay 输出 `request` 与文档往返；与浏览器 `kernel.js` 逐字段比较原始 JSON（数值相对容差 1e-9，未扩大）；15 份文档 PASS（demo/pendulum/poles/fitnl/nist-misra1a/r31-data/r33-spectra/r40-data/r41-functions/r42-for-loop/bindings/t2-axis/web-tour/编辑轨迹 2 份）；r40/r41/r42 真实回归（r42 期望 55/385/25/20/60/30、测量循环 ± 与 m；r40 `1.2 m`/`5`/corr ±1；r41 ≥40 成功） |

## 对照测试的具体操作轨迹

1. **打开→编辑→保存**：`pendulum.cmeasure`（45 块）修改 `c_t1a` 为 `24.30 ± 0.10 s`，
   Release 重新计算结果 `(24.30 ± 0.10) s`、43 项成功、`dirty=false`，保存后重开文档语义一致。
2. **编辑轨迹对照**：`pendulum-edited.cmeasure`、`demo-edited.cmeasure` 由桌面 app 保存后，
   分别经桌面 headless replay 与浏览器 `kernel.js` 执行，逐字段一致。
3. **r40/r41/r42 真实回归**：直接链接内核运行仓库示例，断言真实结果数值/单位/不确定度/
   诊断，并覆盖无头回放往返。
4. **图表导出**：同一演示文档导出 SVG/TikZ/report，验证关键结构与隐藏系列后的差异；
   导出文件均重新读取确认非空且含协议要求环境。
5. **失败与过期**：`max_iter=1` 拟合失败保留原始诊断；依赖块在失败后显示旧值但标记 stale；
   坏 TeX 保留旧公式预览并标 stale；坏 CSV 阻止应用并定位。

# Cairn UI · MoonBit365 唯一执行入口 · R2.1 → R3

在 MoonBit365 打开 C:/workspace/Projects/cairnui/cairn-ui。由同一会话负责实现、测试、审查和本地分阶段提交。只在这个根目录工作，所有新文件、脚本、构建记录和报告放在根内。不要切到其他目录、创建工作树、链接外部源码或调用 DSH。旧 MOON365.md、DSH.md、AGENTS.md 的 R1 分工及 INTEGRATION.md 的首次合并流程已结束。本轮允许跨本仓库模块接线，继续遵守 CONTRACTS.md 的资源所有权。不要推送、发布、合回 main、改其他项目或启动旧任务。用户自己启动会话。

## 0 · 原地接续已验收代码

先读完本文。用 PowerShell 在当前根执行以下只读检查。

```powershell
git rev-parse --show-toplevel
git status --short --branch --untracked-files=all
git rev-parse --verify '71b3ce7^{commit}'
git branch --show-current
git merge-base --is-ancestor 71b3ce7 HEAD
git log --oneline 71b3ce7..HEAD
```

当前已完成同步和分支创建。确认根目录为 C:/workspace/Projects/cairnui/cairn-ui，当前分支为 work/desktop-r21-r3，祖先检查退出码为 0。首次启动应为干净工作区，基线之后已有本文的提交，直接开始基线验证。续跑保留现场，根据日志和报告从未完成项继续。旧 worktree 登记可能指向工作区外，不访问、不修剪、不修复。不要切换分支或重复合并。路径、分支、未知修改有冲突时先报告具体阻塞，禁止 reset、clean、覆盖或自动 stash。每项只暂存明确路径，复核 git diff --cached 和 git diff --cached --check 后提交，禁止 git add .。

读当前分支 README.md、CONTRACTS.md、docs/integration.md、runtime 和 examples/desktop。记录工具版本、硬件、DPI、供电状态（未知写未测）。先建立基线，R2.1 和 R3 结束时各复跑以下全套。脚本先确认使用本根刚构建的 exe。失败保留退出码和最小复现，修复后复跑，不能只看 PASS 字样。

```powershell
moon check --target native
moon build --target native
moon build --target native --release
moon test --target native
moon test --target native --release
powershell -NoProfile -ExecutionPolicy Bypass -File scripts/smoke.ps1
powershell -NoProfile -ExecutionPolicy Bypass -File scripts/perf.ps1
moon run --target native --release examples/desktop -- --warp --smoke
```

基线为两端各 242 项、35 条警告。人工已通过点击、Space、动画、窄窗松手后边距和硬件渲染。保留这些行为。每项先加回归再实现，逐项本地提交，更新 docs/R2.1.md 或 docs/R3.md，报告提交号、命令、结果、限制和复测入口。测试数有变动须说明，禁止弱化断言。

## R2.1 · 桌面体验与可靠性

### 1 · 滚轮（先交付可试用版本）

从 runtime/scene.mbt 的 ev.delta() * 24.0 入手。将默认步长改为 48 DIP/刻度，以运行时配置覆盖，保留 24 可回退。拒绝非正及非有限配置。Win32 层沿用 120 单位归一化，保留小数刻度，不重复乘 DPI。沿用命中区域和上下限，不加惯性，不改变点击、键盘或动画。测试正反一格、四分之一格连续四次、多格、边界反向、列表外、96/192 DPI、纯滚动布局复用。性能对比另跑旧步长或固定相同位移轨迹，避免滚动距离翻倍导致误判。

### 2 · 设备丢失走真实错误路径

检查 modules/dxgi_device、d2d_renderer、texture_pool、runtime/graphics.mbt、app.mbt 与示例 step。保留错误类型及阶段，区分目标重建、设备移除/重置、普通错误。不得靠错误字符串触发重试。将模拟入口已有重建逻辑提取为生产与测试共享路径。捕获绘制、复制、Present、ResizeBuffers 的可恢复错误，在所有者线程停止旧资源使用、释放引用、按当前有效客户区和 DPI 重建、重传纹理、刷新资源代际并从场景重新生成帧。最小化或零尺寸延后。保持滚动、焦点、点击状态，不重复派发输入，不复用旧纹理引用。单次故障最多立即重试一次，持续失败返回可诊断错误并安全关闭。

在正常 step 或 resize 调用点注入一次故障，不直接调用重建函数冒充端到端测试。核对恢复次数、旧 ID 拒绝、恢复后像素和下一次输入，覆盖持续故障与普通错误。硬件与 WARP 分测。受控注入和真实驱动故障分栏，禁止强制重置系统显卡。

### 3 · 队列收尾与验收可信度

复验曾出现 8 submitted / 7 completed 仍 PASS。队列仅异步校验快照，绘制在 UI 线程，不能据此推断丢帧。核对 shutdown、release、poll 的实际顺序与可读期。停产后有界等待并消费完成记录，在销毁前保存最终统计，确保异常路径同样释放，重复 close 安全。不要用固定 sleep 消除竞态。每个成功提交序号只归入一种终态，记录完成、替换、取消、失败及未决，防止重复计数。

普通 smoke 做确定性无替换校验，最终 submitted = completed = 实际提交帧数，未决、失败、取消、替换、校验错均为零。最终校验放在收尾后，示例和 scripts/smoke.ps1 都要拒绝不符结果，加入 8/7 反例。另测 latest-frame 合法替换、积压关窗、超时及重复关闭。连续 10 次 Release 冒烟无漏账或挂起。perf 输出同样区分采样时和收尾后统计。

### 4 · 拖动窗口边缘期间实时重排

先在 modules/win32_window 和 runtime 记录进入/退出尺寸循环、WM_SIZE、实际客户区、布局与 Present 时间，确认阻塞位置。目标为拖动中内容按新尺寸重排，文字和按钮保持 DIP 尺寸，列表边距连续变化。保留松手后的正确布局。

优先采用同线程、可防重入的模态循环刷新方案。WM_ENTERSIZEMOVE 开始，WM_SIZE 只合并最新有效客户区，必要时由模态循环内定时消息触发受控刷新，WM_EXITSIZEMOVE 停表并提交最终尺寸。仅向被阻塞的外层循环投递普通事件不足以解决问题。先核实 MoonBit FFI 回调生命周期，禁止悬挂 GC 引用、递归泵消息或跨线程操作 GPU。若无法安全回调，先做最小可运行验证并记录阻塞，不引入第二套渲染器。按约 16 ms 合并，尺寸不变跳过，resize 前释放后缓冲引用，避免重建设备。覆盖最小化、恢复、DPI 变化、拖动中关闭和连续反向缩放。静止时停表。

自动验证尺寸序列、末帧对齐、布局边距、无重复重建和空闲不出帧。实际拖动需在松手前观察多次不同尺寸的布局与呈现，单次程序 resize 不算。请用户集中复测滚轮、拖动中字体比例、按钮命中和列表边距。没有人工结果时标待验，不阻塞独立的 R3 开发。

### R2.1 交接

按第 0 节复测，900×680、同 DPI 和供电下三轮 10 秒滚动及 2 秒空闲，报告布局、绘制、Present、work 的 P50/P95/P99、超预算率、空闲帧与进程 CPU、最终队列账目。R2 复测 work P95 约 16.8 ms，Present 占主要时间。不能将其换算为屏幕实际帧率。保留原桌面入口，记录最后通过的 SHA。自动回归通过后在同一分支直接进入 R3，未解决的可靠性失败先修复。

## R3 · 可复用 UI 与测量工作表原型

本轮建议范围为验证 Cairn-Measure 迁移所需的最小交互闭环。只在 cairn-ui 内实现通用 UI、独立示例和本地测试适配器。保持网页验收路线及现有业务项目不变。禁止访问相邻仓库、复制业务内核、引入跨目录依赖或宣称完成正式迁移。

### 1 · 拆出演示场景依赖

盘点 DesktopRuntime 对固定按钮、测试纹理、Scene、输入和统计的依赖。抽出最小场景接口或组合层，共用窗口、GPU、资源恢复、输入、布局和计时。保留 examples/desktop 作为回归参照。新增 examples/worksheet，先让空工作表可启动、缩放、恢复和关闭。禁止复制整套 runtime。两个入口分别构建、测试。

### 2 · 文本编辑与焦点

先实现可单测的文本模型，再连接 Win32 文本事件和 DirectWrite 命中测量。支持光标、选区、替换、退格、删除、方向键、Home/End、换行、复制粘贴、撤销重做。处理中文 IME 预编辑、提交、取消、候选位置和 UTF-16 代理对，避免按键与字符消息重复插入。组合中不抢 Enter 和 Space，失焦清理状态。测试中英文混排、emoji、跨行粘贴、不同 DPI 点击定位及删除边界。真实输入法单列人工验收。

### 3 · 工作表和滚动

实现稳定块 ID、新建、删除、切换焦点、块内多行编辑。暂定 Ctrl+Enter 在当前块后新建并聚焦，Enter 换行，Ctrl+D 复制当前块，快捷键集中配置并写入说明。结果在右侧灰色显示，窄窗空间不足时移到下方，不能盖住源码。默认字号先用 16 DIP，可调。支持窗口最大化及恢复。滚轮默认滚动工作表，图形占位区不能截走普通滚轮。仅重排受影响块，保持光标可见和滚动锚点。测试连续增删、首末块、长行、窄窗、失焦与恢复。

### 4 · 求值接口与独立样例

定义块 ID、文档修订号、源文本、结果文本、诊断范围和错误状态的接口。若有前序依赖，按文档顺序刷新受影响结果。拒绝旧修订、已删除块和乱序回包。提供明确标为 Demo 的本地适配器，至少支持数值赋值、变量引用和简单加法，未知输入明确报错，不伪造单位、拟合或不确定度。示例输入 x = 2，下一块 x + 3 显示 5，将 2 改为 4 后显示 7，输入错误再修正能恢复。业务语法兼容性与真实内核接入留待后续。通用组件不得导入示例求值器。

### 5 · 交付与验收

提供 moon run --target native --release examples/worksheet 和带超时的 --smoke 包装脚本。自动复现新增块、编辑、更新、错误恢复、滚动、缩放、设备重建、关闭。断言文本、结果、焦点和几何位置，选取稳定色块做像素验证。用 100 与 1000 块记录可见块数、布局复用、滚动耗时和空闲行为，和桌面简单场景分开报告。复跑第 0 节，检查公共接口、命名及 git status，更新 README 与 docs/R3.md，写明 Demo 限制、快捷键、启动命令和后续业务接入点。

最终一次交接给用户，列出两阶段提交、自动结果、已知问题和最短人工复测步骤。人工重点为滚轮与实时缩放、中文候选框和编辑、连续新建块及结果对齐。保留当前分支和全部现场，等待用户验收。

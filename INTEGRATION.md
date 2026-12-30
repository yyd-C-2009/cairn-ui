# Cairn UI 第一次集成 · MoonBit365 父会话执行指南

用户授权你在独立集成工作树做跨模块接线、语义重命名、测试和本地提交。本阶段取代 AGENTS.md 中仅限单模块和禁止接线的 R1 分工规则。保留 CONTRACTS.md 的所有权约定、测试要求及禁止推送的边界。不改 main、任务分支、Cairn-Measure 或外部依赖。不要重新执行 MOON365.md 或 DSH.md。全程由父会话单独写集成树，子会话只做只读审查。

## 1. 锁定输入

从主目录读取 R2.lock，每行为旧目录名、完整提交 SHA、新包名。此清单只证明提交存在，不代表功能通过。用 git worktree list、git status、git diff、git diff --cached 和未跟踪文件清单核对各来源，记录分支相对锁定提交的差异。已知任务工作树存在未提交删除，禁止 restore、reset、clean、stash 或复制工作目录。使用锁定版本做独立集成，另列尚未纳入的修改。若有新修复或明确撤回的实现，标为待决，不擅自覆盖或宣称最终验收。

在主仓库执行以下 PowerShell，首次使用专用分支。若目录或分支已存在，核实路径、分支和阶段提交后续跑，不要重复创建。旧 integration/r1 指向早期基线，保留不动。

```powershell
git worktree add -b integration/desktop ../cairn-ui-desktop HEAD
if ($LASTEXITCODE) { throw "worktree creation failed" }
Set-Location ../cairn-ui-desktop
git branch --show-current
```

如果宿主自动分叉超时，直接在终端执行上述 git 命令。每次命令显式指定集成目录，先确认分支和工作树根。开始前创建 docs/integration.md，持续记录来源、阶段、测试、未测项和下一步。以下批次仅首次运行，失败后先检查 git status 和 git log，续跑时跳过已经是 HEAD 祖先的 SHA。

```powershell
if ((git branch --show-current) -ne 'integration/desktop') { throw 'wrong branch' }
foreach ($line in Get-Content R2.lock) {
  $id,$sha,$name = $line -split ' '
  git merge-base --is-ancestor r0-base $sha
  if ($LASTEXITCODE) { throw $id }
  $paths = git diff --name-only r0-base $sha
  if ($LASTEXITCODE -or !$paths -or ($paths | Where-Object { $_ -notlike "modules/$id/*" })) { throw $id }
  git merge-base --is-ancestor $sha HEAD
  if ($LASTEXITCODE -eq 0) { continue }
  if ($LASTEXITCODE -ne 1 -or (git status --porcelain)) { throw $id }
  git merge --no-ff --no-edit $sha
  if ($LASTEXITCODE) { throw $id }
}
```

先读各 REPORT.md、moon.pkg 和真实源码，列出接口、失效路径与已知缺口。运行 moon check --target native、moon build --target native、moon test --target native，逐包记录测试数。保留原始失败证据，必要的兼容修复独立提交。未完成这步不开始改名。

## 2. 清理所有工程自有命名

按 R2.lock 第三列用 git mv 将 modules 下的旧包迁到同级语义包名。先枚举调用者，再按符号重命名。同步源文件名、模块路径、导入别名、类型、函数、参数、局部变量、字段、常量、宏、测试夹具、示例、构建脚本、C/C++ 导出和 MoonBit extern 字符串。公共头文件与定义、调用必须成组修改。用 moon info --target native 重新生成接口并审查差异，禁止手工修改生成结果。

例如 a01_hwnd 改为 window_handle，b02_result 改为 layout_result，r1_render_frame 改为 render_frame，C 导出用 cairn_window_、cairn_dxgi_ 等唯一前缀。不得把缩写机械删除造成重名。保留具有业务意义的 SDK 常量、外部 ABI、历史说明、任务清单、R2.lock 和 Git 历史。旧任务文档仅作历史记录，更新 README 的实际使用路径。运行下面两项扫描，对每个命中做语义复核，覆盖大小写和嵌入式命名。第二项用来检查路径。额外检查生成的 mbti 与链接符号。项目自有代码不保留任务编号别名。

```powershell
git grep -niE '(a0[1-6]|b0[1-8]|r1)' -- '*.mbt' '*.mbti' '*.mbtx' '*.c' '*.cpp' '*.h' '*.hpp' '*/moon.pkg' '*.ps1'
git ls-files modules | Select-String -Pattern 'a0[1-6]|b0[1-8]|r1'
```

改名与行为变更分开提交。复跑基线三条命令，比较测试数和失败清单。各阶段只暂存明确路径，检查 git diff --cached --check，禁止 git add . 。

## 3. 按能看到结果的顺序接线

每步写一个可独立复现的测试，上一阶段通过才接入下一层。组合代码放 runtime，演示入口放 examples/desktop，避免模块互相导入。以下名称为改名前的查找线索。

1. 窗口与设备。主线程创建 Win32Window、泵消息，借出 hwnd()，按客户区物理像素创建 Device。记录设备、LUID、特性级、交换链格式和实际回退原因。先清屏与 Present，确认颜色和窗口尺寸随 resize 正确变化。最小化暂停，恢复重建，硬件与显式 WARP 分开测试。
2. 绘制到屏幕。对照 Renderer::new 和 Device::borrowed_device_ptr。仅拿到设备不足以证明画面进入交换链。核对离屏目标，显式绑定 borrowed_swapchain_ptr 对应 back buffer 或做 GPU 到 GPU 复制，核对像素格式、尺寸和 alpha。完成 EndDraw 后才 present，每帧一次。用不对称色块、裁剪和偏移验证真实输出，禁止用全帧 CPU 回读作日常呈现。resize 前解绑并释放所有后缓冲引用。
3. 文字与纹理。DirectWrite 的测量和绘制共享字号、边界与换行策略。实际打通 DrawOp.Text 和 Image，验证中文、英文、代理对和半透明图片。TexturePool 使用同一设备，验证过期 ResourceId 被拒绝。设备丢失后重建资源，禁止复用旧句柄。不可静默跳过不支持的指令。
4. 交互。窗口事件转换为 DIP，空间索引命中后沿组件树捕获、冒泡，更新响应式状态。由脏标记触发布局、生成 DisplayList 和不可变快照。滚轮只移动已有内容时复用布局，动画按单调时间采样。验证点击变色、滚动、裁剪、DPI 变化、焦点与节点移除。静止时不忙轮询。
5. 调度。先跑通同步参照，再把渲染资源集中到单一所有者线程，在该线程创建、使用及释放。DirectWrite 若绑定主线程则只传测量结果或在渲染线程另建实例。TaskQueue::submit 接收 Bytes，先验证帧编码往返、边界及取消。不得假定通用队列已是持久渲染线程。只传原生自有数据，禁止跨线程传 MoonBit GC 指针。只替换尚未消费的旧画面，不丢输入、资源释放或关窗指令。关窗先停生产、唤醒并退出消费者、释放设备资源，再销毁窗口，避免相互等待。
6. 统计。记录输入、布局、绘制、提交和呈现的时间及帧序号，区分排队、CPU 和 GPU 耗时。按实际可观测数据报告，不能将 Present 返回间隔或 DWM 曲线称为应用显示帧率。无法采集的指标写未测。

## 4. 交接条件

运行 native 检查、完整测试、Debug 与 Release 构建。确保 moon run --target native --release examples/desktop 可交互启动，无默认退出计时。另做有超时的自动冒烟测试，连续三次启动、滚动、缩放窗口、最小化恢复和关闭，记录退出码及图像校验结果。验证至少一次受控设备重建。没有真实桌面或硬件时只报告已通过的层级，保留可复制复测命令。性能试验按相同尺寸、DPI、数据和供电模式重复三次十秒滚动，记录 P50/P95/P99、超预算比例与停止后的负载。不同场景不与 Cairn-Measure 原 ETL 直接比较。

最终返回集成目录、分支、阶段 SHA、14 包接入表、命名扫描残留及理由、测试数、运行命令、硬件证据、未解决问题。保持独立分支，等待用户验收。不发布、不合回 main、不删除工作树。

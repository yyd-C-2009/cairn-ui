# R5 问题记录

每条包含触发输入、实际结果、预期、归属与下一步。

## 1. 主仓 Release 构建链接被用户手动进程占用（环境阻塞）

- **触发**：`cd cairnui\cairn-ui && moon build --target native --release`。
- **实际**：`LINK : fatal error LNK1104: 无法打开文件
  C:\workspace\Projects\cairnui\cairn-ui\_build\native\release\build\examples\desktop\desktop.exe`。
  该文件正被 PID 29852 占用：`desktop.exe --math-test`，Session 1，2026-12-31 17:43:14
  由 `explorer.exe` 启动（用户手动窗口）。同次构建中 7 个 `bench-*` Release exe 已成功
  链接（19:07）；主仓 `moon check/build/test --target native --release` 的 check 与
  test 均通过（test 515/515）。
- **预期**：主仓 Release 全量构建链接成功。
- **归属**：环境/现场（非代码缺陷）。
- **下一步**：用户关闭该 `desktop.exe --math-test` 窗口后重跑
  `moon build --target native --release`，再跑 `scripts/smoke.ps1` 与 `scripts/perf.ps1`。
  按约束未强杀进程。

## 2. `desktop.exe` 的 `--smoke` / `--perf` 复跑被同一占用阻塞（环境阻塞）

- **触发**：`scripts/smoke.ps1` / `scripts/perf.ps1` 需要主仓 Release `desktop.exe`
  及其 `--smoke` / `--perf` 开关；当前磁盘上的 release exe 为 17:42 构建产物，无法被本次
  Release 重链接刷新，且用户进程正运行其中。
- **实际**：本轮未复跑主仓 `smoke.ps1` / `perf.ps1`；新应用自身的可见窗口烟测、隔离
  smoke、回放对照与真实负载测量已完成（见 PERFORMANCE.md）。
- **预期**：解除占用后重跑并保留日志。
- **归属**：环境/现场。
- **下一步**：解占用后重跑；不要以旧 exe 结果冒充新构建结论。

## 3. 内核 CSV 导入拒绝 `V` 单位（上游行为）

- **触发**：导入表头 `signal [V]` 的 CSV。
- **实际**：内核 `import_preview` 返回未知/不支持单位错误，应用原样显示内核错误并阻止
  映射应用；改为无单位表头或内核支持的单位（如 `s`、`m`）后成功。
- **预期**：按内核真实语义处理；应用不得自行发明单位。
- **归属**：`cairn-measure` 内核（单位表/解析）。
- **下一步**：与内核维护者确认是否将 `V` 加入单位表并新增验收；应用继续忠实转发错误。

## 4. 内核 `fitnl` 响应 JSON 无 `initial` 字段（上游字段缺口）

- **触发**：`fitnl.cmeasure`、`nist-misra1a.cmeasure` 的拟合结果摘要要求显示初值。
- **实际**：内核响应 `params` 中不含 `initial`（白盒夹具才带），应用从当前块源码
  `fitnl[...] {…}` / `peakfit[...] "init=…"` 提取初值并以“初值(来源单元格)”显示；无法
  提取时明确显示“未显式提供”。未伪造初值。
- **预期**：内核在响应中返回每个参数的实际初值/边界来源最佳。
- **归属**：`cairn-measure` 内核协议。
- **下一步**：上游协议补充 `initial`（可选），应用优先使用响应字段，源码提取作为回退。

## 5. 内核图表 JSON/导出字段的约定

- **触发**：`--export-svg/tikz/report`。
- **实际**：导出前要求结果为真实 scatter 图表（`result_kind == "scatter"`），避免把非图表
  块当空图表；TikZ 要求内核输出含 `\begin{tikzpicture}`，报告要求含 `\begin{document}`；
  不满足时返回明确错误。隐藏系列在导出模型层过滤（`r5_chart_doc_with_hidden` 同步散点）。
- **归属**：设计约定（非缺陷）。
- **下一步**：若内核协议调整导出字段，同步更新 `app_export.mbt` 校验。

## 6. 中文 IME 组合光标跟随暂缓（按 spec）

- **触发**：微软拼音组合过程中移动光标/候选窗。
- **实际**：组合输入提交、候选、撤销均工作；组合过程中的光标位置跟随未实现（spec 明确
  暂缓）。
- **归属**：应用 IME 集成。
- **下一步**：后续版本接入组合光标矩形；本轮保留人工项 B1。

## 7. 人工桌面项尚未签字

- **触发**：R5 要求的人工输入法、系统剪贴板、Win+V、原生对话框、多屏/DPI。
- **实际**：自动化仅使用隔离 provider 与隐藏窗口；真实桌面复验需用户执行。
- **归属**：人工验收。
- **下一步**：按 `docs/R5/MANUAL-CHECKLIST.md` 逐项签字。

## 8. 旧前端与根文档迁移保持原样（范围边界）

- **触发**：仓库中既有 `DSH.md`/`MOON365*.md` 删除与 `docs/` 下未跟踪副本。
- **实际**：全部保留不提交、不恢复；Web 端、`native-ui/app/main.mbt`、共享内核均未修改。
- **归属**：他方在途修改。
- **下一步**：R6 决策前不动。

## 9. 自动化边界说明

- `--set`/`set_cell_source_for_test` 在源码与当前完全相同（含未变更）时返回 false 并提示
  “自动化编辑失败：找不到或内容未变”，因此自动化脚本应使用与原文不同的源码（已据此修正
  `r5-automation-smoke.ps1` 对 `pendulum.cmeasure` 的断言：原文件 `t1a = 25.30` → 改为
  `24.30`，结果 `(24.30 ± 0.10) s`）。
- 自动模式下自动保存/转储在启动后 450ms 且无待执行命令、无待处理公式/MathJax 异步、
  计算空闲时触发，因此 `r5-bench-app.ps1` 的“启动到结果就绪”对极快场景存在 450ms 下限。

## 10. 新应用默认 Release 输出被用户运行中的实例占用（环境阻塞）

- **触发**：`cd apps\cairn-measure && moon build --target native --release .`。
- **实际**：`LNK1104: 无法打开文件 ...\_build\native\release\build\yyd-C-2009\cairn-measure-app\cairn-measure-app.exe`。
  该 exe 正被 PID 32024 占用：`cairn-measure-app.exe`（无参数，用户从 Windows Terminal →
  powershell 于 2026-12-31 19:15:52/55 启动的交互窗口）。`moon check` 与 `moon test`
  （Debug/Release 各 12/12）正常；最新 Release 通过
  `moon build --target native --release --target-dir _build\r5-verify .` 构建并通过
  smoke/replay/app-bench/打包验证。
- **预期**：默认 Release 输出刷新为最新源码。
- **归属**：环境/现场（用户手动窗口）。
- **下一步**：用户关闭该窗口后运行 `scripts/r5-build-release.ps1`；不结束用户进程。

## 11. 性能未达标（既有缺口，跟踪中）

- **触发**：`scripts/bench-r4.ps1 -WarmupSeconds 10 -SampleSeconds 60 -Repeats 3`。
- **实际**：`bench-mixed` 硬件 3 轮 wall P95 = 16880 / 16883 / 16894 µs（门槛 16667 µs），
  `wall_gate_ok=false`、display evidence 缺失（`display_events=0`）、`self_check_ok=false`、
  状态 FAIL 退出码 1；WARP 1 轮 wall P95 = 18080 µs，CPU/work 各 4/5 帧超预算，同 FAIL。
  scroll/editor/chart/layout 3 轮 `ok=true`。
- **预期**：wall P95 ≤ 16 667 µs 且具备 GPU 可见合成/显示证据。
- **归属**：既有 R4 渲染/呈现性能问题（非本轮引入）。
- **下一步**：按 R4/性能专项继续定位 present/wall 差距与显示证据采集；不得降低门槛或
  用 Present 返回冒充显示帧。详见 `docs/R5/PERFORMANCE.md`。

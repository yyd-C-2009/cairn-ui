# Cairn UI

面向 Windows 的 MoonBit 原生桌面 UI 框架，包含窗口、布局、文本编辑、图表与渲染模块。[Cairn Measure R5](apps/cairn-measure) 是基于该框架的实验数据工作区。

## 运行 Cairn Measure R5

准备 Git、MoonBit 原生工具链、Windows SDK、C/C++ 编译环境和 Node.js 24。以下 PowerShell 命令从同一工作目录取得两个项目。请保留目录层级，应用通过 moon.work 引用本地计算内核。

~~~powershell
git clone https://github.com/yyd-C-2009/cairn-measure.git
git clone https://github.com/yyd-C-2009/cairn-ui.git cairnui/cairn-ui
cd cairnui/cairn-ui
./scripts/setup-mathjax.ps1
cd apps/cairn-measure
moon run --target native --release . -- --open mathjax-demo.cmeasure
~~~

[单摆演示](apps/cairn-measure/mathjax-demo.cmeasure)包含公式和图表。打开「帮助 → 补全/帮助」浏览语言目录，输入函数名筛选，按 Esc 关闭。[基础使用指南](https://github.com/yyd-C-2009/cairn-measure/blob/main/docs/GETTING-STARTED.md)介绍测量量与计算公式。[MathJax 依赖说明](tools/mathjax/THIRD_PARTY_NOTICES.md)列出第三方组件。

仅开发框架时，在仓库根目录运行 `moon check --target native` 和 `moon test --target native`。框架示例见 [examples/desktop](examples/desktop)。

## Module packages

Semantic packages under `modules/`: `win32_window`, `dxgi_device`,
`d2d_renderer`, `directwrite`, `texture_pool`, `task_queue`, `reactive`,
`layout`, `widget_tree`, `input`, `display_list`, `animation`, `spatial_index`,
`frame_stats`. Shared contracts live in `contracts/`, local mocks in `mocks/`,
composition in `runtime/`, and the desktop entry point in `examples/desktop/`.

## Build and test

```powershell
moon check --target native
moon build --target native
moon build --target native --release
moon test --target native
moon test --target native --release
```

## Run the desktop demo

```powershell
# Interactive window (no exit timer; close the window to exit)
moon run --target native --release examples/desktop

# Explicit WARP instead of hardware adapter selection
moon run --target native --release examples/desktop -- --warp

# Scripted smoke mode (startup, scroll, resize, minimize/restore, rebuild, close)
moon run --target native --release examples/desktop -- --smoke

# 10-second scroll performance run + 2-second idle measurement
moon run --target native --release examples/desktop -- --perf

# Reusable timed scripts (run after release build)
powershell -NoProfile -ExecutionPolicy Bypass -File scripts/smoke.ps1
powershell -NoProfile -ExecutionPolicy Bypass -File scripts/perf.ps1
```

## R3 upper-layer packages

`docs/R3-contracts.md` freezes the shared R3 contracts (`contracts/r3.mbt`),
mock providers (`mocks/r3_mocks.mbt`), fixtures (`fixtures/`) and the
per-package acceptance script `scripts/check-r3.ps1`. The 16 independent
packages live under `modules/`: `controls`, `containers`, `virtual_list`,
`scrolling`, `text_buffer`, `editor`, `theme`, `charts`, `downsampling`,
`math_layout`, `ime`, `system_services`, `accessibility`, `canvas`,
`compositor`, `tracing`. They are not wired into `runtime` in R3; see
`docs/R3.md` for per-package status, commits, test counts, R4 wiring list,
untested backends and manual verification steps.

```powershell
# Run all R3 package checks (mapping, same-round import guard, Debug/Release tests, reports)
powershell -NoProfile -ExecutionPolicy Bypass -File scripts/check-r3.ps1 -Package ALL

# Single package
powershell -NoProfile -ExecutionPolicy Bypass -File scripts/check-r3.ps1 -Package C01
```

## R4.4 MathJax 4 数学排版（运行说明）

- 依赖：本机 Node.js 20+；首次或切换依赖后执行：
  ```powershell
  powershell -NoProfile -ExecutionPolicy Bypass -File scripts/setup-mathjax.ps1
  powershell -NoProfile -ExecutionPolicy Bypass -File scripts/check-mathjax.ps1
  ```
- 构建并启动数学测试页（EXE 可从任意当前目录启动）：
  ```powershell
  moon build --target native --release examples/desktop
  & "C:\workspace\Projects\cairnui\cairn-ui\_build\native\release\build\examples\desktop\desktop.exe" --math-test
  # 原生引擎对照
  & "C:\workspace\Projects\cairnui\cairn-ui\_build\native\release\build\examples\desktop\desktop.exe" --math-test --math-engine=native
  ```
- 数学页操作：顶部按钮 `Theme / Font - / Font + / Reset / Baseline / Math Axis / Bounds`；`Ctrl+T` 主题，`Ctrl+=`/`Ctrl+-`/`Ctrl+0` 字号；普通字母/空格/LaTeX 字符输入到 `R4EditorSession` 源码编辑器（上限 4000 UTF-16），支持鼠标定位/选区/复制粘贴/撤销/重做/多行与中文 Unicode；错误源码保留上次有效预览并标记 `stale=true`。
- 诊断状态：`engine=MathJax4 font=NewComputerModern worker=ready fallback=false`；状态栏与启动输出 `R4_MATH_ENGINE` 均显示。
- 文档：`docs/MATHJAX-INTEGRATION.md`、`docs/R4.4.md`、`docs/R4.4-MANUAL.md`；worker 说明见 `tools/mathjax/README.md`。

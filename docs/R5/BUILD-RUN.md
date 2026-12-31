# R5 构建与运行说明

## 1. 现场版本

| 项 | 值 |
| --- | --- |
| 主仓库 `cairnui/cairn-ui` | 分支 `work/desktop-r5`，基线 `4e12403` + 本轮工作树改动（未提交） |
| 关联仓库 `cairn-measure` | HEAD `ce6a706a2260538f344855019b3a3158c46f58c7`；本轮未修改其源码 |
| MoonBit 工具链 | `moon 0.1.20261218 (6ec65ea 2026-12-18)` |
| Node.js | `v24.24.0`（系统已安装依赖，随 PATH 或 `CAIRN_NODE` 指定） |
| 目标平台 | Windows x64，native 目标；MSVC 链接器（`yyd-C-2009` 工具链前缀） |

## 2. 本地依赖解析位置

- 新应用模块：`apps/cairn-measure/moon.mod`（`yyd-C-2009/cairn-measure-app@0.1.0`）
- 本地 workspace：`apps/cairn-measure/moon.work`

```text
members = [
  ".",
  "../..",
  "../../../../cairn-measure",
]
```

即相对路径解析：`.` = 新应用自身；`../..` = `cairnui/cairn-ui`（Cairn UI 基础库，
`yyd-C-2009/cairn-ui@0.0.1`）；`../../../../cairn-measure` = 关联业务内核
（`yyd-C-2009/cairn-measure@0.1.0`）。没有复制内核、没有修改全局 moon 缓存、仓库内没有
个人绝对路径。主仓库 `moon.mod`/`moon.pkg` 不反向依赖业务内核。

新应用 `moon.pkg` 直接导入：

- `yyd-C-2009/cairn-ui/runtime`、`contracts`、`modules/win32_window`、`modules/directwrite`、
  `modules/display_list`、`modules/vector_graphics`、`modules/math_typeset`、
  `modules/mathjax`、`modules/chart_adapter`、`modules/charts`、`modules/downsampling`、
  `modules/system_services`、`modules/ime`、`modules/accessibility`、`modules/tracing`
- `yyd-C-2009/cairn-measure/src/core/protocol`（`@protocol.handle_request`）
- `moonbitlang/core/{json,math,encoding/utf8,env,string}`；native stub `r5_stub.c`

## 3. 构建

```powershell
cd C:\workspace\Projects\cairnui\cairn-ui\apps\cairn-measure
moon check --target native .
moon build --target native .            # Debug
moon build --target native --release .  # Release
moon test  --target native .            # 12 项
```

或从主仓库任意位置运行脚本：

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File scripts/r5-check.ps1 -Mode all
powershell -NoProfile -ExecutionPolicy Bypass -File scripts/r5-build-release.ps1
```

主仓库检查/测试：

```powershell
cd C:\workspace\Projects\cairnui\cairn-ui
moon check --target native
moon test  --target native            # 515/515（Debug）
moon test  --target native --release  # 515/515（Release）
moon build --target native --release  # 见下方环境阻塞
```

注意：应用命令应带末尾 `.`（只构建应用模块）；不带 `.` 会解析整个 workspace。

### 当前主仓 Release 构建阻塞

`moon build --target native --release` 在链接
`_build\native\release\build\examples\desktop\desktop.exe` 时失败：
`LINK : fatal error LNK1104: 无法打开文件 ...\desktop.exe`。原因是该 Release exe 正被
用户从资源管理器手动启动的 `desktop.exe --math-test` 进程占用（PID 29852，Session 1，
父进程 `explorer.exe`，启动于 2026-12-31 17:43:14）。按 R5 约束不得强杀他方/用户进程；
同一次构建中 7 个 `bench-*` Release 可执行文件均已成功链接（时间戳 19:07）。关闭该窗口后
重跑 `moon build --target native --release` 即可。

## 4. Release 可执行文件与从任意目录启动

已构建的 Release 应用：

```text
C:\workspace\Projects\cairnui\cairn-ui\apps\cairn-measure\_build\native\release\build\yyd-C-2009\cairn-measure-app\cairn-measure-app.exe
```

从任意目录启动（Win+R 或资源管理器地址栏；资源按 exe 目录向上 10 层、再按当前目录向上
10 层查找）：

```text
"C:\workspace\Projects\cairnui\cairn-ui\apps\cairn-measure\_build\native\release\build\yyd-C-2009\cairn-measure-app\cairn-measure-app.exe" "C:\workspace\Projects\cairnui\cairn-ui\apps\cairn-measure\manual\pendulum-r5a.cmeasure"
```

打包目录（`scripts/r5-package.ps1`，默认输出
`apps\cairn-measure\_build\r5-package\CairnMeasureR5\`）：

```text
cairn-measure-app.exe
cairn-measure\src\web\config\language-catalog.json   # 外部语言目录（补全/帮助）
tools\mathjax\worker.mjs                             # MathJax 4 常驻 worker 脚本
tools\mathjax\package.json                           # 存在时复制
tools\mathjax\node_modules\                          # 存在时复制（含 mathjax 依赖）
```

- **打包内容**：Release exe、`language-catalog.json`、`tools/mathjax/worker.mjs`（及若存在
  的 `package.json`/`node_modules`）。
- **已安装依赖（不打包）**：Node.js（`CAIRN_NODE` 可覆盖路径；缺失时公式显式降级为原生
  引擎并保留错误提示）；Windows 系统 DLL（D3D11/D2D1/DirectWrite/DXGI/Win32）。
- 环境变量：`CAIRN_NODE`（Node 路径）、`CAIRN_MATHJAX_WORKER`（worker 脚本覆盖）、
  `CAIRN_R5_DEBUG`（非空时才写诊断日志到 `%LOCALAPPDATA%\CairnMeasureR5\`）。
- `--isolated` 禁用真实剪贴板/系统对话框，并禁用 `%LOCALAPPDATA%\CairnMeasureR5` 读写
  （自动化专用）；交互运行设置写入 `%LOCALAPPDATA%\CairnMeasureR5`。

## 5. 常用运行/自动化参数

```text
cairn-measure-app.exe [文档.cmeasure]
  --open <文档> [--warp] [--isolated] [--native-math] [--hidden] [--async-compute]
  [--set <cellId> <源码>]... [--set-at <ms> <cellId> <源码>]...
  [--cmd <自动化命令>]... [--cmd-at <ms> <命令>]...
  [--import <csv/tsv>] [--focus <cellId>] [--resize <w> <h>]
  [--export-svg <图.svg>] [--export-tikz <图.tex>] [--export-report <报告.tex>]
  [--export-cell <cellId>] [--save-as <副本.cmeasure>] [--dump <summary.json>]
  [--quit-ms <ms>] [--headless-replay <文档> --out <result.json>]
```

自动化命令见 `cairn-measure-app.exe --help` 与 `apps/cairn-measure/main.mbt`。
自动模式默认关闭异步内核（`--async-compute` 显式开启）；可见交互窗口默认启用后台内核
worker 子进程。

## 6. 可复现脚本

| 脚本 | 用途 | 依赖 |
| --- | --- | --- |
| `scripts/r5-check.ps1` | `app-debug/app-release/main-debug/main-release/all` check+build+test | moon |
| `scripts/r5-build-release.ps1` | 应用 Release 构建并打印 `R5_RELEASE_EXE=...` | moon |
| `scripts/r5-automation-smoke.ps1` | 6 组隔离隐藏窗口冒烟（打开/公式/降级/导入/导出/异步/小窗） | Release exe、关联仓 examples |
| `scripts/r5-replay-compare.ps1` / `.mjs` | 15 docs 桌面 headless replay vs 浏览器 `kernel.js` 原始 JSON 逐字段对比 | Release exe、Node、关联仓 `kernel.js` 与 `examples` |
| `scripts/r5-bench-app.ps1` | 真实应用负载测量，输出 `_build/r5-app-bench` CSV/JSON/日志 | Release exe、关联仓 examples、PowerShell |
| `scripts/r5-package.ps1` | 打包 Release exe + catalog + MathJax worker | Release exe、关联仓 catalog |
| `scripts/bench-r4.ps1` | 原五项短压测（scroll/editor/chart/layout/mixed）10/60/3 | 主仓 Release bench exe |
| `scripts/smoke.ps1` / `scripts/perf.ps1` | 主仓 `desktop.exe --smoke` / `--perf` 三轮 | 主仓 Release `desktop.exe`（当前被用户进程占用，见阻塞） |

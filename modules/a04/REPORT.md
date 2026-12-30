# A04 DirectWrite 报告

## 范围与文件

仅创建/修改 `modules/a04/` 下文件，未改公共契约、`mocks/`、其他模块，未接线、未提交：

- `modules/a04/moon.pkg`：导入 `contracts` 与 `moonbitlang/core/encoding/utf8`，声明 `native-stub: ["dwrite_stub.c"]`。
- `modules/a04/a04.mbt`：`TextEngine`、生成校验布局句柄表、`@c.Measure` 实现。
- `modules/a04/dwrite_stub.c`：DirectWrite C11 FFI 桩（最小 COM vtable 声明，不依赖 C++ 运行时/额外第三方库）。
- `modules/a04/a04_test.mbt`：独立黑盒测试。
- `modules/a04/pkg.generated.mbti`：`moon check` 生成并更新到当前公开接口。
- `modules/a04/REPORT.md`：本报告。

## 实现要点

- 通过 `DWriteCreateFactory(DWRITE_FACTORY_TYPE_SHARED)` 创建共享 `IDWriteFactory`，用 `CreateTextFormat` + `SetWordWrapping` + `CreateTextLayout` 布局，读取 `DWRITE_TEXT_METRICS` 与首行 `DWRITE_LINE_METRICS.baseline`。
- 字体回退依赖 DirectWrite 文本布局的系统字体回退；中英文混排与 Arial 下中文均获得正宽度。
- FFI 遵循固定宽度整数与不透明句柄：MoonBit 侧将字符串经 `@utf8.encode` 转为 UTF-8 `Bytes` 并传字节长度，C 侧按 UTF-8 解码为 UTF-16（4 字节序列生成代理对，非法序列替换为 U+FFFD），借入句柄仅本次调用有效，C 不保存 MoonBit GC 指针。
- `max_width <= 0`（含 NaN）视为无界单行测量；正有限宽度使用 `DWRITE_WORD_WRAPPING_EMERGENCY_BREAK` 约束换行。
- 空串统一归一化为 `{width:0, height:0, baseline:0, lines:0}`，不访问字体，结果确定。
- 引擎构造时预先校验字体族/区域；HRESULT 失败保留阶段名与原始 32 位 HRESULT 数值（如 `measure failed: HRESULT -2147024809`）。
- 手动声明 `dwrite.h` 的最小 COM vtable 槽位（Windows SDK 10.0.26100 `dwrite.h` 布局）：工厂 `CreateTextFormat=15`、`CreateTextLayout=18`、格式 `SetWordWrapping=5`、布局 `GetLineMetrics=59`、`GetMetrics=60`；通过 `#pragma comment(lib, "dwrite.lib")` 链接系统 DirectWrite，MSVC C11 编译通过。

## 公开接口（`pkg.generated.mbti`）

- `type TextEngine`（不透明）
  - `TextEngine::new() -> Result[TextEngine, String]`：默认 `Segoe UI` / `en-US`
  - `TextEngine::with_font(String, String) -> Result[TextEngine, String]`
  - `TextEngine::close(Self) -> Unit`：幂等，释放全部存活布局与工厂
  - `TextEngine::is_closed(Self) -> Bool`
  - `TextEngine::try_measure(Self, String, Double, Double) -> Result[@c.TextLayout, String]`
  - `TextEngine::create_layout(Self, String, Double, Double) -> Result[LayoutHandle, String]`
  - `TextEngine::layout_metrics(Self, LayoutHandle) -> Result[@c.TextLayout, String]`
  - `TextEngine::release_layout(Self, LayoutHandle) -> Result[Unit, String]`
  - `TextEngine::stats(Self) -> Result[EngineStats, String]`
  - `pub impl @c.Measure for TextEngine`（trait `measure` 无错误通道，失败/已关闭时返回零布局；需要错误诊断用 `try_measure`）
- `pub(all) struct LayoutHandle { slot : Int32; generation : Int32 }`
- `pub(all) struct EngineStats { live_layouts, created_layouts, released_layouts, measure_calls, measure_failures : Int32 }`

## 资源释放与生命周期

- `TextEngine` 持有 C 引擎上下文（`IDWriteFactory*`、字体族/区域 UTF-16 副本、布局槽表、计数器）；MoonBit 侧用共享 `Ref[Int64]` 保存不透明句柄，复制 `TextEngine` 共享关闭状态。
- `close()` 先清零句柄再调用 C 销毁，重复调用安全；销毁时释放所有槽中存活 `IDWriteTextLayout`、`IDWriteFactory`、字符串与槽表内存。
- `create_layout` 将 COM 布局存入槽并返回 `{slot, generation}`；`release_layout` 调用 COM `Release` 并递增 generation。已释放槽即使复用也因 generation 不同而拒绝旧句柄；越界/负槽/伪造句柄在校验阶段返回 HRESULT 错误，不解引用空/释放后指针。
- `measure`/`try_measure` 每次创建临时格式与布局，所有成功/失败路径均立即释放 COM 对象；不占用布局槽（统计中 `live_layouts` 不增长）。
- FFI 借入的 UTF-8 `Bytes`/`FixedArray` 仅在单次调用内有效；C 侧复制/解码为自有内存，不保留 MoonBit GC 指针。
- 未实现自动 finalizer：调用方必须在退出时显式调用 `TextEngine::close()` 配对释放。

## 验证命令与真实结果

工作目录：`C:/workspace/Projects/cairnui/cairn-ui-tasks/A04`（分支 `task/a04`，基线 `27fb2de956103fc324a2572f29ad4dbb710750cd`）。

1. `moon check --target native`：退出码 0；最终验证输出：`Finished. moon: ran 3 tasks, now up to date`（0 errors, 0 warnings）。
2. `moon test --target native modules/a04`：退出码 0；`Total tests: 7, passed: 7, failed: 0.`
   - 实际测量值（测试运行时打印，仅作观测，不作为固定像素断言）：
     - English `Hello`: width=36.8515625 height=21.28125 baseline=17.265625 lines=1
     - English `Hello World`: width=83.7890625 height=21.28125 baseline=17.265625 lines=1
     - Chinese: `中` width=16, `中文测试` width=64 height=21.3359375 baseline=17.265625 lines=1
     - Fallback mixed: `Hello` width=36.8515625, `Hello 世界` width=73.234375 lines=1
     - Arial fallback Chinese: width=36 height=23.94140625 baseline=19.423828125（若环境缺 Arial 会打印跳过，不使测试失败）
     - Wrap English: wide(100000) w=1295.7421875 h=21.28125 l=1；narrow(120) w=117.2265625 h=255.375 l=12；narrower(64) w=63.0625 h=595.875 l=28
     - Wrap CJK: width=96 height=149.3515625 lines=7
     - Explicit newlines: `line1` height=21.28125；`line1\nline2\nline3` lines=3 height=63.84375
     - Empty: 三种 max_width 均为 width=0 height=0 baseline=0 lines=0
     - Surrogate: `😀` width=21.96875 height=21.28125 baseline=17.265625 lines=1；`AB` width=19.4921875；`A😀B` width=41.4609375 lines=1
     - Handle metrics Alpha: width=40.796875 height=21.28125 baseline=17.265625 lines=1；与 measure 一致
     - Reused handle: old(slot=1,gen=1) -> new(slot=1,gen=2)
3. `moon test --target native`（整仓）：退出码 0；`Total tests: 8, passed: 8, failed: 0.`（公共 mocks 1 项 + 本模块 7 项）。
4. `moon fmt`：退出码 0，仅格式化 `modules/a04` 内文件；`git status --short --untracked-files=all` 仅显示 `modules/a04/` 改动。

测试覆盖：中英文与混排、换行（英文/CJK/显式换行/不同宽度/无界 max_width）、空串、代理对（UTF-16 码元 2 个 + 正宽度）、字体回退、`@c.Measure` 契约调用、布局句柄创建/读取/单次释放/重复释放/槽复用 generation 失效/伪造句柄/关闭引擎释放存活布局与句柄失效、measure 失败计数与零布局回退。所有断言均为不变量（正尺寸、换行宽度约束、行数关系、基线不超过高度、句柄有效性、统计计数），不依赖固定字体像素宽度。

## 未测项

- 实际文本绘制/字形光栅化/D2D 互操作（A03 集成后验证），未实现 `Draw`。
- DPI 缩放、pixelsPerDip、裁剪溢出、文本 trimming、对齐方式对绘制结果的影响。
- 复杂文本整形：RTL/Bidi、组合字符、连字、Emoji 彩色字形、超长文本性能/内存压力。
- 非 `Segoe UI`/`Arial` 字体族的缺失/自定义字体集合、可下载字体、字体回退具体命中的字体名。
- 非 Windows 平台（`dwrite_stub.c` 非 Win32 分支仅返回错误，未验证）；跨线程使用（假定主线程所有权，无线程安全保证）。
- GC finalizer 自动释放（当前要求显式 `close()`）。

## 接线要求

- 父会话集成时导入 `yyd-C-2009/cairn-ui/modules/a04`，用 `@a04.TextEngine::new()` 或 `with_font` 创建，并以 `&@c.Measure` 传给消费方；退出/重建时配对调用 `close()`。
- 若需要错误码/阶段，使用 `try_measure`/`create_layout`/`layout_metrics`/`release_layout` 的 `Result`；trait `measure` 保持零布局降级。
- 需在 Windows 原生构建环境（MSVC C11 编译器 + Windows SDK 头/库）下构建；本模块仅使用系统 `dwrite.lib`，未引入第三方依赖，未改动任何共享文件，未接线。

## 阻塞项

无契约阻塞。设计约定需在集成时知晓：空串返回全零布局；`max_width <= 0`/NaN 表示无界单行；`TextEngine` 非线程安全且必须显式 `close()`；默认字体族为 `Segoe UI`（`en-US`），缺字体时由 DirectWrite 系统回退。

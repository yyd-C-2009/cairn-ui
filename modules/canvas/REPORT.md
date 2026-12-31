# D04 高性能 Canvas 报告（R3.1 整改）

- 模块：`modules/canvas`（仅本目录；未改公共契约/其他模块/脚本）。
- 负责人：MoonBit365 子会话（R3.1 D04 整改）。
- 冻结 SHA：`2fa23bacc398c75a440c3190b589c951e350d116`。
- 工作目录：`C:/workspace/Projects/cairnui/.r311-workers/canvas`（R3.1 原工作目录 `worktrees/r31-d04-canvas`）。
- 状态：SUBMITTED（R3.1 D04 真实 D3D11 离屏硬件/WARP 宿主、像素比对与资源释放均已在本机实测；R3.1.1 D04 静态算术/溢出加固与纯函数边界测试已补齐）。

## 变更文件

| 文件 | 说明 |
|---|---|
| `modules/canvas/moon.pkg` | 增加 `native-stub: ["canvas_stub.cpp"]`、`max_concurrent_tests = 1`、core `buffer`/`encoding/utf8` 导入（仅依赖 `contracts` 与 core，无同轮模块导入）。 |
| `modules/canvas/canvas.mbt` | 保留全部原 planner API；新增 `CanvasBlock`、`CanvasCacheKey`、`CanvasCommand::DrawBlocks`、`Canvas::build_commands_ex`；线分批按连续段/断点切分；缓存键含资源代际+数据版本；`CanvasStats` 增加 `blocks/line_runs/data_version`。 |
| `modules/canvas/canvas_gpu.mbt`（新增/扩展） | 真实 D3D11 离屏宿主 MoonBit 包装与 FFI：`CanvasGpuHost`、`CanvasGpuKind`、`CanvasGpuFormat`、`CanvasReadback`、上传/绘制/回读/模拟重建/释放/诊断计数；R3.1.1 增加 checked 尺寸/RowPitch/pixel offset 入口（`canvas_checked_mul_positive`、`canvas_gpu_packed_size_bytes`、`canvas_gpu_validate_dimensions`、`canvas_gpu_validate_readback`、`CanvasReadback::validate`、`pixel_offset_checked`），创建与回读/像素解码内部改走 checked 路径。 |
| `modules/canvas/canvas_stub.cpp`（新增/扩展） | Windows D3D11 离屏宿主实现：分别显式创建 HARDWARE/WARP，查询真实 DXGI 适配器名，离屏 BGRA8/RGBA8 目标纹理+staging 回读，运行时加载 `d3dcompiler_47.dll` 编译最小 HLSL，缓存 dynamic vertex buffer，按 `(resource_generation, data_version, content_hash)` 判定上传/命中，释放配对计数；无窗口/swapchain/弹窗，不重置系统显卡；非 Windows 返回 `E_NOTIMPL`。R3.1.1 在原生创建/回读前增加正数、16384 设备上限、除法上界、Int32/size_t 缓冲校验。 |
| `modules/canvas/canvas_r31_test.mbt`（新增） | 5 个 planner/回读测试：连续线段分批与断点、零宽缺测断开、缓存键（代际+数据版本）、合成 RowPitch 填充+BGRA/RGBA 解码、旧 `build_commands` 内容变化重传。 |
| `modules/canvas/canvas_gpu_wbtest.mbt`（新增） | 3 个白盒测试：非法创建参数/关闭宿主拒绝；硬件宿主（BGRA8+RGBA8）；WARP 宿主（BGRA8+RGBA8）。每配置跑完整像素/缓存/改数据/模拟重建/旧句柄拒绝/资源释放流程。 |
| `modules/canvas/canvas_size_test.mbt`（R3.1.1 新增） | 5 个纯尺寸/溢出边界测试：46340/46341、65536²、宽×4×高、负数、设备上限、过短缓冲、RowPitch 除法上界、checked pixel offset、超限创建不触碰原生分配计数；不分配巨大纹理。 |
| `modules/canvas/canvas_test.mbt` | 仅 `moon fmt modules/canvas` 重新排版；原 2 个断言与接口未改。 |
| `modules/canvas/pkg.generated.mbti` | 由构建生成，包含新公开接口（含 R3.1.1 checked 入口与常量）。 |
| `modules/canvas/REPORT.md` | 本报告。 |

## 公开接口

原 planner 接口全部保留：`CanvasPoint`、`CanvasLine`、`CanvasTransform`、`CanvasCommand`、`CanvasStats`、`CanvasBatchConfig`、`Canvas`（`new`/`set_transform`/`set_clip`/`invalidate_resources`/`build_commands`/`generation`/`force_stale_for_test`/`transform`/`hit_point`）。

新增/扩展：

- `CanvasBlock { x, y, w, h, color }`；`CanvasCommand::DrawBlocks(Array[CanvasBlock])`。
- `CanvasCacheKey { resource_generation: Int32, data_version: Int64 }`（`#derive(Eq, Debug)`）。
- `Canvas::build_commands_ex(points, lines, blocks, resource_generation, data_version) -> Result[(Array[CanvasCommand], CanvasStats), String]`。
- `CanvasStats` 新增 `blocks`、`line_runs`、`data_version`；`uploads`/`cache_hits` 现在按 `(resource_generation, data_version)` + 命令内容变化实际统计。
- `CanvasGpuKind`：`Hardware | Warp`；`CanvasGpuFormat`：`Bgra8 | Rgba8`。
- `CanvasGpuHost`：
  - `create(kind, width, height, format) -> Result[CanvasGpuHost, String]`（宽高必须为正；失败含 stage/hresult）。
  - `upload(commands, resource_generation, data_version) -> Result[CanvasGpuUpload, String]`；缓存命中返回同一 `@c.ResourceId` 句柄，未命中推进句柄代际。
  - `draw(handle, clear_argb) -> Result[CanvasGpuDraw, String]`；旧句柄/代际由 native active token 拒绝并计数。
  - `readback() -> Result[CanvasReadback, String]`、`read_pixel(x, y) -> Result[UInt32, String]`。
  - `simulate_device_rebuild() -> Result[Int32, String]`：释放宿主自有 device/纹理/缓冲并新建，资源代际 +1，清空缓存与句柄；不强制/重置系统 GPU。
  - `close()`（幂等，无 GC finalizer，调用方显式释放）；`stats()`、`generation()`、`current_handle()`、`is_closed()`、`adapter_name()`、`adapter_is_software()`、`vendor_id()`、`device_id()`、`feature_level()`、`luid_low()`、`luid_high()`、`kind()`、`format()`、`width()`、`height()`。
- `CanvasReadback { width, height, row_pitch, format, bytes }`，`pixel_offset(x, y)` 按 `row_pitch` 计算，`pixel_argb(x, y)` 按 `Bgra8`/`Rgba8` 通道顺序解码。
- 原生诊断计数：`canvas_native_live_hosts/live_devices/live_textures/live_buffers/created_textures/destroyed_textures/created_buffers/destroyed_buffers`（单渲染线程，测试 `max_concurrent_tests = 1`）。

## 语义实现要点

### 1) 连续线段分批与断点（`canvas.mbt`）

- 线按输入顺序扫描；以下情况开启新 run/新批，**不跨断点合并**：
  - `group` 改变；
  - 相邻线段端点不连续（`next.x1 != prev.x2 || next.y1 != prev.y2`，变换后精确比较）；
  - 非有限坐标/宽度或 `width <= 0` 的缺测行（不写入命令，但充当断点）；
  - 被裁剪排除的线（同样断点）。
- 每批最多 `max_lines_per_batch` 条；同一 run 超限时拆批但 `line_runs` 不重复计数；不同 run 绝不置于同一 `DrawLines` 批。无空批。
- 原 `build_commands` 未传 `blocks` 时 `blocks=[]`，自动数据版本按生成命令内容变化递增；原 2 个 planner 测试保持通过。

### 2) 缓存键与上传统计（`canvas.mbt`）

- 键为 `(resource_generation, data_version)`，另加生成命令内容比对防止同版本内容陈旧。
- 相同键且命令内容一致 -> `cache_hits++`、不增加 `uploads`；数据版本/代际/内容变化 -> `uploads++` 并保存新缓存。
- `invalidate_resources(true)` 递增代际、重置 uploads、清空缓存键/缓存命令；旧代际请求拒绝并 `rejected_stale++`。
- 原 `build_commands` 也参与缓存（内容版本自动递增）；`build_commands_ex` 使用调用方数据版本。

### 3) 真实 D3D11 离屏宿主（`canvas_stub.cpp` / `canvas_gpu.mbt`）

- 设备创建显式指定 `D3D_DRIVER_TYPE_HARDWARE` 或 `D3D_DRIVER_TYPE_WARP`（无静默回退），带 `D3D11_CREATE_DEVICE_BGRA_SUPPORT`；创建后 `IDXGIDevice -> IDXGIAdapter(1) -> GetDesc1/GetDesc` 记录真实适配器名、software 标志、vendor/device id、LUID、feature level。
- 离屏目标纹理 `DXGI_FORMAT_B8G8R8A8_UNORM` 或 `DXGI_FORMAT_R8G8B8A8_UNORM`，`D3D11_USAGE_DEFAULT` + RTV；staging 纹理 `D3D11_USAGE_STAGING` + `CPU_ACCESS_READ`，创建时清成透明黑。
- 运行时 `LoadLibraryW("d3dcompiler_47.dll")` + `GetProcAddress("D3DCompile")`，编译最小 `vs_4_0`/`ps_4_0`（顶点位置+颜色，预乘 alpha 源覆盖混合），无额外 import lib。
- 命令流：MoonBit 侧把 `CanvasCommand` 序列化为小端定长字节流（magic `0x43414E56`，SetClip/DrawPoints/DrawLines/DrawBlocks），`#borrow(data)` 仅在本次调用借出，不跨 FFI 保存 MoonBit 指针。
- 上传缓存：native 用 FNV-1a 64 计算内容哈希；命中条件为 `cache_valid && generation == resource_generation && data_version == cached_data_version && hash == cached_hash` -> 返回 1（不 Map/不拷贝），否则解析命令、CPU 生成三角形、在需要时扩容 dynamic vertex buffer 并 `Map(WRITE_DISCARD)` 上传 -> 返回 2，并推进原生 handle token。缓存键显式包含资源代际与数据版本，哈希仅作内容防陈旧附加校验。
- 绘制：每帧 `ClearRenderTargetView`（支持 `clear_argb`，预乘颜色），设置 viewport/RS/blend/VB/topology 后一次 `Draw`；不创建窗口、swapchain 或 Present。
- 几何：色块为轴对齐矩形裁剪到当前 clip 后转两三角形；点为 1×1 像素方块（`[x,x+1)x[y,y+1)`）；线为水平/垂直线宽矩形（按中心线±width/2），裁剪到 clip；一般斜线先 Liang-Barsky 裁剪中心线再展开定向四边形（斜线在 clip 角部为近似，见未测项）。每个 `CanvasLine` 独立成矩形，不连接相邻段，因此 gap/breakpoint 处不会桥接。
- 回读：`CopyResource(staging, target)` -> `Map(READ)` -> 按 `mapped.RowPitch` 逐行拷贝 `width*4` 字节到 `row_pitch*height` 的 `moonbit_bytes_t`（padding 位置清零），`Unmap`；记录实际 `RowPitch` 返回给 MoonBit。MoonBit 端 `pixel_offset`/`pixel_argb` 用 `row_pitch` 寻址并区分 BGRA/RGBA 通道顺序（BGRA: 字节序 B,G,R,A；RGBA: R,G,B,A；逻辑 ARGB 输出一致）。
- `simulate_device_rebuild`：先 `ClearState/Flush` 释放宿主自有 VB/RTV/staging/target/shaders/layout/raster/blend/context/device，再用相同 kind/尺寸/格式重新创建；`resource_generation++`、清空 cache/handle token（token 计数器保持单调），不调用任何系统 GPU 重置接口。
- 错误：全局 `g_last_hresult` + `g_last_stage`，MoonBit 映射阶段名并输出 `stage=... hresult=... (0x...)`；失败路径释放已建 COM 对象并保持计数平衡。

## R3.1.1 D04 静态算术与溢出边界整改

### 问题与改动

- 原 `canvas_gpu.mbt` 回读校验 `row_pitch < self.width * 4 || bytes.length() < row_pitch * self.height` 会先在 Int32 内做宽乘法，存在 `width * 4`、`row_pitch * height` 溢出回绕后误判的风险。
- 原 `CanvasReadback::pixel_offset` 为未检查快速路径：`y * row_pitch + x * 4`（含乘法与加法）无溢出/边界/缓冲校验；`pixel_argb` 虽先检查 x/y 范围，但 `off + 4` 也可能溢出。
- 原 `CanvasGpuHost::create` 只检查宽高 > 0，未校验 D3D11 2D 纹理设备上限，也未在原生侧先做尺寸/字节校验；原生回读用 `pitch * height` 的 Int64 连乘后才判 `<= 0x7FFFFFFF`。
- R3.1.1 增加纯尺寸函数与 checked 入口，迁移内部使用者，并把旧 API 的失败行为明确记录如下。

### 公式、校验顺序与上界

- 设备上限：`CANVAS_GPU_MAX_DIMENSION = 16384`（`D3D11_REQ_TEXTURE2D_U_OR_V_DIMENSION`），MoonBit `CanvasGpuHost::create` 与原生 `cairn_canvas_host_create` 均在创建任何纹理/设备前拒绝 `width/height <= 0` 或 `> 16384`。
- 行字节：`row_bytes = width * 4`。先校验 `width > 0`、`width <= 16384`，并用除法上界 `width <= INT32_MAX / 4` 证明安全后再乘；`canvas_gpu_packed_size_bytes` 明确将设备上限与 Int32 边界分开，便于纯函数直接测 46340/46341、65536²。
- 打包字节：`total_bytes = row_bytes * height`。先校验 `height > 0`，用除法上界 `row_bytes <= INT32_MAX / height` 后再乘，并检查结果 `> 0 && <= INT32_MAX`；原生侧还用 `total <= SIZE_MAX` 后才分配 `moonbit_make_bytes((int32_t)total)`。
- 回读几何（`canvas_gpu_validate_readback`）：依次校验 1) `width/height` 正数、设备上限 16384、`width*4` checked；2) `row_pitch > 0` 且 `row_pitch >= row_bytes`（允许 staging padding）；3) `bytes_len > 0`，且先用除法上界 `row_pitch <= bytes_len / height` 证明乘积安全；4) 再算 `required = row_pitch * height`，校验 `required > 0 && required <= bytes_len`；`bytes_len` 为 MoonBit 实际 `bytes.length()` / 原生实际总字节。
- 像素偏移（`CanvasReadback::pixel_offset_checked`）：先 `validate()`；再校验 `0 <= x < width`、`0 <= y < height`；用非负 checked 乘法（除法上界后乘）算 `row_off = y * row_pitch`、`col_off = x * 4`；加法前检查 `row_off <= INT32_MAX - col_off`；最后按实际缓冲检查 `len >= 4 && off <= len - 4`，避免 `off + 4` 溢出。
- 原生回读同步改为：`width/height` 正数且 `<= 16384`，`row_bytes = width * 4`，`pitch > 0 && pitch >= row_bytes`，先用 `pitch <= INT32_MAX / height` 再算 `total = pitch * height`，并校验 `total > 0 && <= INT32_MAX && <= SIZE_MAX` 后才分配/拷贝；`last_row_pitch` 转回 Int32 前已被上界约束。

### 溢出边界（纯函数实测，无巨大分配）

| 输入/公式 | 结果 | 说明 |
|---|---|---|
| `46340 * 46340` | `Ok(2147395600)` | `<= INT32_MAX (2147483647)` |
| `46341 * 46341` | `Err` | 2147488281 > INT32_MAX，除法上界先拒绝 |
| `65536 * 65536` | `Err` | 4294967296 溢出 |
| `65536 * 32768` / `65536 * 32767` | `Err` / `Ok(2147418112)` | 2^31 拒绝，2^31-65536 接受 |
| `packed(23170,23170)` / `packed(23171,23171)` | `Ok(2147395600)` / `Err` | `width*4*height` 字节边界 |
| `packed(65536,8192)` / `packed(65536,8191)` | `Err` / `Ok(2147221504)` | `width*4*height` 在 2^31 处拒绝 |
| `validate_dimensions(16384,16384)` / `(16385,1)` / `(65536,65536)` / `(46341,46341)` | `Ok` / `Err(limit)` / `Err(limit)` / `Err(limit)` | 设备上限 16384，纯校验不分配纹理 |
| `validate_readback(3,2,20,40)` / `(3,2,20,39)` | `Ok(40)` / `Err(short)` | padding RowPitch 接受，过短缓冲拒绝 |
| `validate_readback(3,2,11,40)` / 负宽高 / 负 RowPitch / 负缓冲长度 | `Err` | 先校验正数/下限 |
| `validate_readback(1,16384,2147483647,2147483647)` | `Err(short)` | `row_pitch*height` 未乘先由 `bytes_len/height` 拒绝，避免 Int64 连乘溢出 |
| `validate_readback(1,2,1073741823,2147483646)` / 一过界 `1073741824` | `Ok(2147483646)` / `Err` | 可表示边界与越界 |
| `CanvasReadback` 合成 `65536x65536`/负尺寸/短缓冲 | `validate` 与 `pixel_offset_checked` 均 `Err` | 仅用小 Bytes 构造，不分配巨大纹理 |
| `CanvasGpuHost::create` 65536²/46341²/16385×1/1×16385 | 全部 `Err(limit)`，原生 live/created/destroyed 计数不变 | 验证在触及任何设备/纹理分配前拒绝 |

### 旧 API 失败行为与 checked 入口

- 保留 `CanvasReadback::pixel_offset(x, y) -> Int32` 旧签名和原表达式 `y * row_pitch + x * 4`（兼容既有调用/断言）：它不校验尺寸、RowPitch、坐标、缓冲长度或溢出；负数/越界/过短缓冲/溢出时返回原始 Int32 位移（溢出按二补码回绕），可能指向错误位置。调用方必须先使用 checked 入口。
- 新增 checked 入口：`canvas_checked_mul_positive`、`canvas_gpu_packed_size_bytes`、`canvas_gpu_validate_dimensions`、`canvas_gpu_validate_readback`、`CanvasReadback::validate`、`CanvasReadback::pixel_offset_checked`。`pixel_argb`、`read_pixel`、`CanvasGpuHost::readback`、`CanvasGpuHost::create` 已迁移到 checked 路径；`pixel_argb`/`pixel_offset_checked` 在非法几何、越界、溢出或短缓冲时统一 `Err`，不再回绕。
- `CanvasReadback` 字段仍 `pub(all)`（测试/调用方可构造合成回读）；直接构造时不会自动校验，使用前调用 `validate` / `pixel_offset_checked`。旧 `CanvasGpuHost::create` 失败均返回 `Err(stage/hresult)`，R3.1.1 后尺寸非正返回含 `positive` 的 `Err`、超 16384 返回含 `limit` 的 `Err`，不创建原生宿主。

### 验证结果

- `moon check --target native` -> 0 errors（既有 warning 保留，本包 warning 数量未新增新类别）。
- `moon test --target native modules/canvas` -> exit 0，`Total tests: 15, passed: 15, failed: 0.`（10 旧测试 + 5 R3.1.1 纯尺寸测试；旧断言未删改）。
- `moon test --target native --release modules/canvas` -> exit 0，`Total tests: 15, passed: 15, failed: 0.`；真实 D3D11 测试输出与 Debug 一致：HARDWARE `Intel(R) Arc(TM) B390 GPU` / WARP `Microsoft Basic Render Driver`，`row_pitch=68 bytes=884`，每个配置 221 像素×6 次回读精确一致，`uploads=4 cache_hits=2 rejected_stale=6 draw_calls=6 rebuilds=1`，释放计数回零。本机未出现 GPU/环境 BLOCKED。
- 纯边界测试全部通过，且未实际创建巨大纹理/主机；超限创建用例断言原生 live/created/destroyed 计数不变化。

### 未测项（R3.1.1 范围）

- 未实际分配 16384×16384 或更大纹理（按任务约束只做纯尺寸校验与超限拒绝测试）；因此未测真实 1 GiB 级离屏分配、OOM 回滚路径及原生长时间 staging 拷贝性能。
- 未在 32 位 `size_t` 目标上实测 `SIZE_MAX` 分支（当前宿主为 64 位 Windows）；该分支为编译期/运行期防御检查，逻辑上先于分配校验。
- 未注入 D3D 驱动返回异常 `mapped.RowPitch`（真实驱动本机仍为紧凑 68）；非紧凑 RowPitch 由合成 `row_pitch=20` 与纯函数边界覆盖。
- 设备上限按 D3D11 2D 纹理通用上限 16384 预校验；若运行在仅支持更低 feature level 的旧设备上，仍由 D3D11 `CreateTexture2D` 返回的 HRESULT 报告，不会静默回退。

### R4 接入点（R3.1.1 补充）

- R4 纹理池/显示列表接入时复用 `canvas_gpu_validate_dimensions` 与 `canvas_gpu_validate_readback` 作为分配/回读前统一入口；所有外部 staging 数据在包装为 `CanvasReadback` 前调用 `CanvasReadback::validate` 或 `pixel_offset_checked`，不要依赖旧 `pixel_offset` 的未检查行为。
- 设备重建/资源代际与尺寸校验需保持顺序：先校验请求尺寸与缓冲上界，再向 R2 纹理池申请；读回像素用 `pixel_argb`/`pixel_offset_checked`。
- 其它模块接入 `pixel_offset` 的旧调用点应迁移到 checked 入口；已保留旧 API 仅为兼容既有测试/接口。

## 真实宿主路径、构建与启动命令、参数、结果

- 宿主源码路径：`C:/workspace/Projects/cairnui/worktrees/r31-d04-canvas/modules/canvas/canvas_stub.cpp`（由 `modules/canvas/moon.pkg` 的 `native-stub` 编入 `modules/canvas` 测试可执行文件）。
- 工作目录：`C:/workspace/Projects/cairnui/worktrees/r31-d04-canvas`。
- 构建/复现命令（`moon` 子进程，无弹窗，无交互）：
  - `moon fmt modules/canvas` -> exit 0（只格式化本包）。
  - `moon check --target native` -> exit 0，0 errors（仓库既有 warning 保留；本包新增 `CanvasGpuHost` private-fields warning 1 条）。
  - `moon test --target native modules/canvas` -> exit 0，`Total tests: 15, passed: 15, failed: 0.`（Debug，含 R3.1.1 新增 5 条）。
  - `moon test --target native --release modules/canvas` -> exit 0，`Total tests: 15, passed: 15, failed: 0.`（Release，含 R3.1.1 新增 5 条）。
  - 证据输出命令：`moon test --target native modules/canvas -v`（打印 `[canvas][gpu]` 适配器/像素/上传/释放日志；release 同）。
- 参数：宿主测试固定离屏 `17x13`，`CanvasGpuFormat::Bgra8` 与 `Rgba8`，`CanvasGpuKind::Hardware` 与 `Warp` 各测一遍（4 个独立配置，分别创建并关闭宿主）；场景裁剪 `[2,15) x [2,11)`，无窗口/无 swapchain/无弹窗。
- 实测适配器（本机真实运行，Debug/Release 输出一致）：
  - HARDWARE：`adapter='Intel(R) Arc(TM) B390 GPU'`，`software=false`，`vendor=0x8086`，`device=0xb080`，`feature_level=0xb100`（D3D_FEATURE_LEVEL_11_1），`luid=76904/0`。
  - WARP：`adapter='Microsoft Basic Render Driver'`，`software=true`，`vendor=0x1414`，`device=0x8c`，`feature_level=0xb100`，`luid=77951/0`。
  - 测试断言硬件请求必须 `software=false`、WARP 请求必须 `software=true`，不会静默把硬件换成 WARP；两者本次均成功，无 BLOCKED。若某设备不可用，测试打印 `[canvas][gpu] BLOCKED <config>: <stage/hresult>` 并仅跳过该配置（不回退替代）。
- 上传次数/缓存统计（每个配置均相同，Debug/Release 相同）：
  - 初始帧 `(gen=1, data_version=7)`：cache miss，`uploads=1`；`vertices=72, triangles=24`。
  - 重复帧 `(gen=1, data_version=7)`：cache hit，`uploads=1, cache_hits=1`，句柄代际不变。
  - 同内容新数据版本 `(gen=1, data_version=8)`：重传 `uploads=2`，旧句柄被拒绝。
  - 修改数据（去掉色块 A、改变 D 颜色）`(gen=1, data_version=9)`：重传 `uploads=3`，旧句柄被拒绝。
  - 错误代际上传 `gen=99`：拒绝，`rejected_stale` 增加。
  - 模拟设备重建 `gen 1 -> 2`：旧句柄拒绝、旧代际 `gen=1` 上传拒绝；`(gen=2, data_version=9)` 重传 `uploads=4`；再重复帧 `(gen=2, data_version=9)` cache hit `cache_hits=2`。
  - 最终每配置统计：`uploads=4, cache_hits=2, rejected_stale=6, draw_calls=6, rebuilds=1, resource_generation=2`。
- 像素证据（每次回读都做全图逐像素精确比较，0 容差）：
  - 场景包含非对称色块（A 红 `0xFFFF0000`、B 绿 `0xFF00FF00`、C 蓝 `0xFF0000FF`、D 通道敏感 `0xFF336699`、E 被裁剪 `0xFFFF8800`）、两条被裁剪水平线（`0xFFFFCC00`/`0xFFCC33FF`，整条 x[0,16)，裁剪后仅 x[2,14] 可见）、同组断线 gap x∈{7,8,9} 行 6 保持透明、断点/端点 point 标记（行 7 与 (14,10)）、裁剪外点被丢弃。
  - `17x13 = 221` 像素全图比较，每配置 6 次回读（首帧、重复帧、版本变化、改数据、重建后、重建后重复）共 1326 像素次比较，4 个配置共 5304 次比较全部精确一致；日志 `exact_pixels=221`。
  - 通道顺序：D 块 `0xFF336699` 在 BGRA8 原始字节 `[0x99,0x66,0x33,0xFF]`，在 RGBA8 原始字节 `[0x33,0x66,0x99,0xFF]`，经 `pixel_argb` 均解码为 `0xFF336699`；`read_pixel(2,5)` 同样精确命中。
  - RowPitch：本机两者/两格式 staging 实测 `row_pitch=68`（宽 17×4=68，驱动未插入 padding），回读字节数 `884 = 68*13`，`pixel_offset` 使用实际 `row_pitch`；另加合成填充测试（宽 3、`row_pitch=20`，每行 12 数据字节 + 8 个 0xEE padding）验证第 2 行从偏移 20 而非 12 读取、BGRA/RGBA 解码与 padding 未被改写。
- 资源释放：
  - 每配置：创建宿主=1 device+2 textures（target/staging）；首次上传=1 dynamic VB；重建先释放旧 device/2 textures/VB 再创建新 device/2 textures（累计 created_textures=4，destroyed_textures=4，live 保持 +2）；`close()` 释放余下 2 textures+VB+shaders/states/context/device，`close()` 幂等，关闭后 readback/upload/draw/simulate_device_rebuild 全部返回 Err。
  - 日志每个配置 `released live_hosts=0 live_devices=0 live_textures=0 live_buffers=0 created_textures=4 destroyed_textures=4`；相对基线断言宿主/设备/纹理/缓冲计数全部回到基线。
  - FFI：仅传固定宽度整数/不透明 `UInt64` 句柄；适配器名由 native `moonbit_make_bytes` 返回 UTF-8 Bytes 后在 MoonBit `decode_lossy`；上传 `Bytes` 仅本次调用借用；回读返回新分配的 owned Bytes；无 MoonBit GC 指针跨线程或跨调用保存；创建/释放成对。
- 复杂度：planner 每帧 O(点数+线数+块数+批数)（缓存内容比较 O(命令数)）；GPU 上传未命中时 O(命令/几何三角化+VB 拷贝)，命中时仅缓存判定+一次 GPU Draw；回读 O(width×height×4) 拷贝；统计 O(1)。

## 未测项 / 限制

- 斜线在裁剪边缘采用中心线裁剪+定向四边形，角部可能超出 clip 半个线宽；精确像素断言只覆盖水平/垂直线、轴对齐色块与整数/半整数坐标。斜线未做逐像素期望断言。
- 无抗锯齿（像素中心 aliased 三角形）；预乘 source-over 混合状态已建立，但测试只用不透明色与透明清屏，未做半透明混合精确像素断言。
- 仅单线程使用；未测试多线程/跨线程。真实驱动设备丢失（DXGI_ERROR_DEVICE_REMOVED）未注入，仅测试宿主自有资源的模拟重建/释放重建（按约束不强制重置系统显卡）。
- 运行时依赖系统 `d3dcompiler_47.dll`（Windows 11 本机存在）；若缺失会以 `LoadD3DCompiler` 阶段失败。非 Windows 仅提供 `E_NOTIMPL` 符号。
- 仅离屏渲染与 staging 回读，不创建 swapchain/窗口/Present，不覆盖真实桌面合成/弹窗路径；未测大尺寸/大量批次性能；未接入 `d2d_renderer`/`texture_pool`（R4 接线）。R3.1.1 未实际分配超大纹理（纯尺寸测试，见上节未测项）。
- 本机 D3D11 staging 未产生非紧凑 RowPitch（实测 68=17×4），padding 路径只由合成的 `row_pitch=20` 解码测试覆盖，而不是驱动真实 padding。
- 硬件/WARP 结果来自本机 Intel Arc B390 GPU 与 Microsoft Basic Render Driver；其他 GPU/驱动未测。

## R4 接入要求

- 将 `Canvas` 的 `CanvasCommand`（点/线/块/SetClip）接到 R2 `d2d_renderer` 或直接复用本模块 `CanvasGpuHost`/等价离屏后端；保持 `Canvas::set_transform`/`set_clip` 在 planner 中完成 DIP→物理像素变换与裁剪，显示列表/后端按数组顺序执行。
- 缓存键 `(resource_generation, data_version)` 与设备丢失恢复代际、`texture_pool` 的 slot/generation 对齐：设备重建时递增代际、清空上传缓存、拒绝旧 `@c.ResourceId`；数据变化必须推进 `data_version`（或走内容变化检测）以触发重传。
- 本模块 `CanvasGpuHost` 可作独立离屏验收/测试宿主；生产接线优先转成 `@c.DisplayList`/R2 渲染器目标，把 staging `readback` 留给验收测试，不要在生产每帧回读。
- 图表 C08/C09 的缺测分段在转 `CanvasLine` 时应保持 `group`/端点不连续或插入非有限缺测行，planner 会按断点拆批且不桥接；R4 不应绕过 planner 直接拼接跨段线。
- 保持现有 planner API 与测试不变；本包未修改公共契约，无需冻结接口变更。R3.1.1 新增的纯尺寸/checked 入口保持向后兼容：旧 `pixel_offset` 仍在，但 R4 新代码应使用 `validate`/`pixel_offset_checked`/`pixel_argb`，并在任何纹理池分配前复用 `canvas_gpu_validate_dimensions`/`canvas_gpu_validate_readback`。

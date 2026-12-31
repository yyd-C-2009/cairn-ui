# D05 图层合成报告（R3.1 整改）

- 模块：`modules/compositor`（仅本目录改动）。
- 任务：R3.1 D05 compositor rectification（滚动纹理复用、暴露条带局部更新、对角角区不重复、全量回退、真实硬件/WARP 离屏像素与重绘面积证据）。
- 状态：SUBMITTED（硬件 + WARP 离屏 D3D11 纹理复制/局部更新/回读已实机验证；桌面整合留给 R4）。
- R3 冻结基线：`2fa23bacc398c75a440c3190b589c951e350d116`。
- 实际并发方式：独立 worktree 单包实现，未运行 Git 写操作，未提交。

## 变更文件

- `modules/compositor/compositor.mbt`
  - 修正软件暴露条带方向：正 `dy` 暴露底部条带（`y = h - |dy|`），正 `dx` 暴露右侧条带（`x = w - |dx|`）；反向与混合符号对称；水平条带排除竖直条带覆盖带，对角角区只重绘一次。
  - 新增半透明叠层回退（`0 < alpha < 1` 或 NaN → `redraw_area = w*h`，reason `transparent overlay`）；补 NaN/Inf 位移、非有限视口和 `scale` 非有限保护。
  - 新增 `MockTexturePool::contains`；新增严格驻留计划 `plan_scroll_resident` 与图层树计划 `plan_frame_scroll`（检查所有图层的 scale/generation/透明度/驻留；缺失/淘汰纹理回退全量）。保留兼容入口 `plan_scroll`（原软件测试语义：首次计划会登记纹理）。
  - 新增 `render_region`（按条带紧密打包渲染）与 `compare_pixels`/`PixelDiff::describe`（报告首个差异坐标、索引、预期 ARGB、实测 ARGB、差异计数）。
  - R3.1.1：`render_region`/`render_full`/`render_incremental` 的宽高、像素数、字节数、区域宽高差和 `prev` 长度改为先校验再计算；新增 `render_region_checked`/`render_full_checked`/`render_incremental_checked` 返回 `Result[..., String]`。旧入口调用 checked 版本，失败时 `abort` 并带出校验消息，不再先乘后转宽或尝试超大分配；`render_incremental` 在全量回退路径仍不要求 `prev`。
- `modules/compositor/compositor_sizes.mbt`（新增，R3.1.1）
  - 仅做纯算术/布局校验、不分配缓冲：`COMPOSITOR_MAX_TEXTURE_DIMENSION = 16384`、`CompositorLayout`、`checked_pixel_count`、`checked_rgba8_bytes`、`checked_texture_layout`、`checked_readback_layout`、`checked_previous_buffer_length`。顺序为正值 → 设备 16384 上限 → 除法上界 → 宽乘法 → 目标 Int32 逐项回检 → 实际缓冲/`RowPitch` 校验；避免先乘后转宽和 Int64 连乘再次溢出。
- `modules/compositor/gpu_compositor.mbt`（新增）
  - 固定宽度 FFI 声明与 `GpuDevice`/`GpuTexture` API：创建硬件/WARP 设备、查询真实适配器、创建/释放纹理、全量上传、GPU 区域复制、区域条带更新、staging 回读、按设备统计 GPU 操作与资源计数、错误保留 HRESULT 和阶段字符串。
  - `gpu_render_full` 与 `gpu_render_incremental`：复用计划时用 `CopySubresourceRegion` 复制交集矩形、仅用 `UpdateSubresource` 区域盒上传暴露条带；全量回退时上传完整帧；返回真实设备计数器差值和重绘面积。
  - R3.1.1：`create_texture` 在 FFI 前校验正值/设备上限；`upload_full`/`update_region`/`readback` 用 checked 布局核对像素数、字节数、`RowPitch` 与实际数组/`Bytes` 长度，`copy_region`/`update_region` 边界改用减法避免 `x + width` 溢出；`gpu_render_full`/`gpu_render_incremental` 迁移到 checked 渲染与 scroll delta 校验。
- `modules/compositor/compositor_stub.cpp`（新增）
  - 独立离屏 D3D11 纹理宿主（未导入其他 R3/R2 模块）：`D3D11CreateDevice(HARDWARE/WARP)`、`DXGI_FORMAT_B8G8R8A8_UNORM` 默认纹理、`ID3D11DeviceContext::CopySubresourceRegion`、`UpdateSubresource`（全量及 `D3D11_BOX` 区域）、临时 STAGING 纹理 `CopyResource` + `Map` 回读（逐行按 `Mapped.RowPitch` 复制）、设备/纹理/暂存/上传/复制/更新/回读计数。
  - 不创建窗口/交换链/弹窗；不强制重置系统显卡；`#pragma comment(lib, "d3d11.lib")` + `"dxgi.lib"`；只传固定宽度整数/不透明 `UInt64` 句柄；像素经 `Bytes` 借用或 `moonbit_make_bytes` 当次返回；非 Windows 分支返回 `E_NOTIMPL` 符号。
  - R3.1.1：C++ 侧新增 `checked_packed_layout`（正值、16384 上限、除法上界、宽乘法、Int32/size_t 目标）；上传/区域更新按布局核对 `data_len`，回读在分配和逐行复制前校验 `RowPitch >= row_bytes`、`RowPitch * height` 的 size_t 上界以及输出长度。
- `modules/compositor/moon.pkg`：注册 `"native-stub": [ "compositor_stub.cpp" ]`，增加 `moonbitlang/core/encoding/utf8`（仅核心包）。
- `modules/compositor/compositor_rectification_wbtest.mbt`（新增，5 个原生测试）
- `modules/compositor/compositor_size_wbtest.mbt`（新增，3 个纯函数/尺寸测试，不分配大纹理）
- `modules/compositor/compositor_test.mbt`：保留原有 2 个软件测试；仅修正 `p1`/`p2` 的暴露条带位置断言（原断言把正滚动的底部暴露条带写成了顶部，属于本次整改的规划缺陷；测试用例本身保留）。
- `modules/compositor/pkg.generated.mbti`：由 `moon check/test` 自动更新为新公开接口。
- `modules/compositor/REPORT.md`：本报告。

## 公开接口

原有接口保留：`Layer`、`CompositorPlan`、`PoolStats`、`MockTexturePool`（`new`/`ensure`/`device_lost`/`stats`/新增 `contains`）、`plan_scroll`、`render_full`、`render_incremental`。

新增接口：
- 规划/软件：`plan_scroll_resident`、`plan_frame_scroll`、`render_region`、`compare_pixels`、`PixelDiff`（`describe`）。
- R3.1.1 checked/尺寸：`COMPOSITOR_MAX_TEXTURE_DIMENSION`、`CompositorLayout`、`checked_pixel_count`、`checked_rgba8_bytes`、`checked_texture_layout`、`checked_readback_layout`、`checked_previous_buffer_length`、`render_region_checked`、`render_full_checked`、`render_incremental_checked`。
- 原生 GPU：`CompositorAdapter`（`CompositorHardware`/`CompositorWarp`）、`CompositorGpuError`（`hresult`/`stage`/`to_string`）、`GpuAdapterInfo`、`GpuCompositorStats`、`GpuDevice`（`create_hardware`/`create_warp`/`kind`/`raw_handle`/`is_released`/`adapter_info`/`device_removed_reason`/`stats`/`create_texture`/`release_texture`/`release`/`upload_full`/`copy_region`/`update_region`/`readback`）、`GpuTexture`（`width`/`height`/`is_released`）、`GpuIncrementalReport`、`gpu_render_full`、`gpu_render_incremental`、`gpu_live_device_count`、`gpu_live_texture_count`。

### 旧 API 失败行为（R3.1.1 明确记录）

- `render_full`/`render_incremental`/`render_region`：内部先走 checked 校验；宽高非正、超过设备上限 16384、像素/字节数超出 Int32、区域坐标非有限/越界、`prev` 过短或 scroll delta 非有限/越界时，以 `abort("render_*: <校验消息>")` 失败（不返回伪造结果、不再溢出回绕或尝试巨大分配）。全量回退的 `render_incremental` 仍不访问 `prev`。
- `GpuDevice::create_texture`/`upload_full`/`copy_region`/`update_region`/`readback` 与 `gpu_render_full`/`gpu_render_incremental` 原本返回 `Result[..., CompositorGpuError]`；失败时继续返回 `hresult = 0x80070057`（-2147024809）的参数错误并保留 `stage` 前缀（如 `create_texture`/`update_region`/`gpu_render_incremental`），不会调用 FFI 或分配巨大缓冲。GPU 原生调用失败仍保留真实 HRESULT/阶段。

## 语义与回退

- 整数位移：目标交集 `[0, w-|dx|) x [0, h-|dy|)` 由前缓冲 GPU 复制；暴露条带与交集面积之和严格等于 `w*h`，条带两两不重叠。
- 对角滚动：重绘面积 `|dy|*w + |dx|*(h-|dy|)`，角区只计一次且只更新一次；对照朴素公式 `|dy|*w + |dx|*h` 节省 `|dx|*|dy|`。
- 全量回退原因：`fractional/large scroll`（分数/非有限/`|d| >= viewport`）、`scale changed`、`transparent overlay`（半透明叠层或 alpha NaN）、`device generation`（层代际或池代际不匹配/`device_lost`）、`texture missing/evicted`（严格驻留入口发现缺失/淘汰）、`zero viewport`。
- 严格入口 `plan_scroll_resident`/`plan_frame_scroll` 在纹理缺失时不登记新纹理直接全量回退；旧 `plan_scroll` 保留软件兼容行为。
- 尺寸/溢出校验顺序（R3.1.1）：(1) `width/height > 0`；(2) 不超过 D3D11 设备上限 16384；(3) 除法上界 `width > max_pixels / height`、`pixels > max_bytes / 4`；(4) 再做 Int64 宽乘法；(5) 校验并回检目标 Int32 像素/行字节/总字节；(6) 校验实际数组/`Bytes` 长度（`prev` 过短拒绝，GPU 像素/字节数精确匹配）；(7) 回读校验 `RowPitch >= row_bytes`、`RowPitch * height` 不超 64 位 size_t 后才逐行复制。所有校验均为纯整数运算，测试不分配任何大纹理。

## 复现命令与实测结果

在工作树根目录执行：

- `moon check --target native`：exit 0，0 errors（仓库既有 warning 保留；本包未增加 error）。
- `moon fmt modules/compositor`：exit 0。
- `moon test --target native modules/compositor`：exit 0，`Total tests: 10, passed: 10, failed: 0.`
- `moon test --target native --release modules/compositor`：exit 0，`Total tests: 10, passed: 10, failed: 0.`

测试组成：原有软件规划/离屏测试 2 项保留；原有 5 项原生测试保留；R3.1.1 新增 3 项纯函数/尺寸测试（均不分配大纹理）：
1. `rectified strips, diagonal corner and transparent overlay fallback`
2. `strict residency, eviction and generation invalidation`
3. `software incremental equals full on nonuniform diagonal/reverse scrolls`
4. `gpu hardware/WARP offscreen copy/readback matches full and reports redraw area`
5. `gpu hardware/WARP fallback cases full-redraw and match reference`
6. `pure size checks: Int32 boundary, device limit, bytes and negatives`（46340/46341、46340*46341 接受、46340*46342/46341^2/65536^2 拒绝、16384^2 纯布局、Int32 字节边界 536870911/536870912、负数/零/超限）
7. `pure RowPitch and short-buffer checks`（紧凑/填充 RowPitch、RowPitch 过小、负数、过短/过长缓冲、`prev` 长度）
8. `checked render entries reject huge, negative and short buffers without allocating`（`render_full_checked`/`render_incremental_checked`/`render_region_checked` 的 65536^2、46341^2、负数、区域 NaN/超限/空区域、过短 `prev`，以及小尺寸与旧结果一致）

## 实际适配器与 GPU 像素证据

实际设备（`GpuDevice::adapter_info`，`device_removed_reason = 0`）：
- HARDWARE：`kind=HARDWARE name="Intel(R) Arc(TM) B390 GPU" vendor=0x8086 device=0xb080 dedicated_mib=128 feature_level=0xb000`
- WARP：`kind=WARP name="Microsoft Basic Render Driver" vendor=0x1414 device=0x8c dedicated_mib=0 feature_level=0xb000`

整数滚动套件（视口 32×24 = 768 px，5 个非均匀不透明图层，13 步正/反/对角滚动；每个适配器独立执行）：
- 每步 GPU 复制 + 条带更新 + 回读，`incremental != full` 与 `GPU != CPU full` 均为 `diff=identical`（首个差异为无）。
- 重绘面积序列（硬件与 WARP 相同）：`96, 96, 96, 48, 128, 120, 64, 48, 128, 120, 160, 188, 217`，合计 `1509` px（全量 13×768 = 9984 px）；增量路径 `upload_calls=0`。
- GPU 计数器（每个适配器，13 步 + 初始帧）：`upload=14/10752px`（仅初始帧与 13 次全量参考），`copy=13/8475px`，`update=15 calls/1509px`（2 个对角步各 2 条带，其余 1 条带），`readback=27`，`staging=27 created/27 released`。
- 对角样例：`(0,1) -> (3,5)`（dx=3,dy=4）`redraw_area=188`，`copy=580px`，`update=188px`，`strips=2`，朴素双算角区为 `4*32+3*24=200`（少重算 12 px）；`(3,5) -> (0,0)`（dx=-3,dy=-5）`redraw_area=217`，`copy=551px`，`update=217px`，朴素为 `232`（少重算 15 px）。
- 硬件 vs WARP：比较 14 帧 × 768 = `10752` 像素全部相同，`first_diff=none`；13 步重绘面积逐项相等（total hw=1509, warp=1509）。

全量回退套件（视口 24×16 = 384 px，每个适配器）：
- 分数位移、大位移、缩放、半透明叠层、设备代际失效、纹理淘汰 6 种情况均产生 `full_redraw=true`、`redraw_area=384`、`upload=384px`、`copy=0`、`update=0`，GPU 结果与全量参考及 CPU 全量渲染 `diff=identical`。
- 计数器：`upload=13/4992px`（初始 1 + 6 次全量结果 + 6 次全量参考）、`copy=0/0`、`update=0/0`、`readback=12`、`staging=12/12`、释放后 `live_textures=0`。

`compare_pixels` 的差异报告路径由独立单元断言覆盖：构造索引 2/4 两处差异时输出 `first diff at (2,0) index=2 expected=0x3 actual=0xaa mismatches=2`；无差异输出 `identical`。

## 资源释放

- 设备/纹理显式配对释放：`GpuDevice::release_texture` 释放 COM 纹理引用并清零句柄；`GpuDevice::release` 在仍有存活纹理时拒绝并返回保留 HRESULT/阶段的错误（测试中验证 `hresult != 0` 且 stage 含 `release device`），纹理全部释放后成功释放 context/device；释放后 `global_live_devices`/`global_live_textures` 均回到 0。
- 每次回读临时创建 staging 纹理并在返回前 `Unmap`/`Release`；实测 `staging_created == staging_released`（27/27、12/12）。
- 查询适配器时临时 `IDXGIDevice`/`IDXGIAdapter` 立即 Release；非 Windows 分支保持同名符号返回 `E_NOTIMPL`。
- 错误路径：非法纹理尺寸返回 `create_texture hresult=0x80070057`（-2147024809），不静默成功；未测试路径不伪造成功。
- FFI 只传固定宽度整数和不透明 `UInt64` 句柄；`Bytes` 仅在当次调用借用或由 stub 当次分配返回；未跨线程传递 MoonBit GC 指针；未存储 GC 指针。

## 未测项与限制

- 未接 R2 `texture_pool`/`d2d_renderer`（按允许项改用独立离屏 D3D11 纹理）；未实现 swapchain/Present/窗口合成，R4 前不代表桌面端到端验收。
- 未做真实设备移除/重建（禁止强制重置系统显卡）；代际失效用 `MockTexturePool::device_lost` 模拟，GPU 侧以全量上传覆盖并清理池驻留验证。
- 合成像素的图层混合仍在 CPU 的 `render_full`/`render_region` 中完成，再上传 GPU；GPU 验证的是真实纹理 `CopySubresourceRegion`、区域 `UpdateSubresource`、staging 回读及硬件/WARP 一致性，不是 shader/D2D 绘制管线。
- `Layer.scale != 1.0` 只触发全量回退；软件/GPU 全量渲染未实现缩放采样（沿用原模型）。
- 半透明叠层仅保守回退全量，未尝试可证明正确的局部透明合成优化。
- 仅在当前机器（Intel Arc B390 + Microsoft Basic Render Driver WARP）验证；其他 GPU/驱动未测。未测异常 HRESULT（如设备丢失）下的恢复流程。

## R4 接入要求

1. 用 `plan_frame_scroll`/`plan_scroll_resident` 替换兼容 `plan_scroll`，把图层缓存与 `texture_pool` 的 `ResourceId(slot, generation)` 对齐；计划前确认驻留，淘汰/重置/rebind 时以 `device generation` 或 `texture missing/evicted` 触发全量。
2. 将 `gpu_render_incremental` 的复制/条带区域更新映射到真实合成目标纹理：交集用 GPU `CopySubresourceRegion`（或等价拷贝），暴露条带用当前图层树/D2D/Canvas 绘制命令直接渲染到目标区域，避免整帧 CPU 重绘；保留对角条带不相交分区。
3. 保留透明叠层、分数位移、缩放、非有限位移和代际失效的全量回退；设备丢失钩子清空纹理缓存并在新代际重建（不要调用强制重置）。
4. 对每次复用/回退记录 `redraw_area`、复制/更新像素与 GPU 统计；使用 `compare_pixels` 在硬件/WARP 或离屏参考对比时报告首个差异坐标、预期值和实测值。
5. 资源生命周期：纹理按设备持有、成对释放；设备释放前检查纹理存活；回读 staging 临时创建释放；不跨线程传 MoonBit GC 指针。

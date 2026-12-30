# D04 高性能 Canvas 报告

- 模块：`modules/canvas`（仅本目录）。
- 负责人：MoonBit365 父会话（逐包执行）。
- 冻结 SHA：`2fa23bacc398c75a440c3190b589c951e350d116`。
- 状态：SUBMITTED（批处理/裁剪/变换/代际模型与模拟设备测试已通过；独立硬件与 WARP 真实像素上传未实施，明确未验）。
- 公开接口：`CanvasPoint`、`CanvasLine`、`CanvasTransform`、`CanvasCommand`、`CanvasStats`、`CanvasBatchConfig`、`Canvas`（`new`/`set_transform`/`set_clip`/`invalidate_resources`/`build_commands`/`generation`/`force_stale_for_test`）、`Canvas::hit_point`。
- 模拟输入：4 点（含越界点）、2 条不分组线、2×2 批上限、变换 (2x,+10,+5)、裁剪矩形、资源代际 1→2、设备丢失失效。
- 已验证：点/线按上限分批、越界点裁剪、空输入不产生空批、线批不跨组连接（保序分组字段）、变换应用到点/线/命中、裁剪命令首条输出、旧代际拒绝并计数、设备丢失后上传计数重置与新一代上传成功、命中测试使用变换后坐标。
- 复现：`moon test --target native modules/canvas`、`--release`。
- 复杂度：O(点数+线数+批数)；统计 O(1)。
- 资源释放：纯值/数组，无 GPU 句柄。
- 未测项/缺口：未创建 D3D11/D2D 真实点线批次与纹理上传，未做硬件/WARP 非对称像素验证、真实设备重建后重新上传次数测量；这些需在 R4 接入 R2 渲染器并用真实设备验收，当前不声称已实机验证。
- R4 接入要求：将 `CanvasCommand` 转为 R2 `d2d_renderer` 绘制/纹理上传；资源代际与 `texture_pool` slot/generation 对齐；设备丢失后递增代际并拒绝旧缓存；硬件与 WARP 分开测试像素与上传次数。

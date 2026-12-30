# D05 图层合成报告

- 模块：`modules/compositor`（仅本目录）。
- 负责人：MoonBit365 父会话（逐包执行）。
- 冻结 SHA：`2fa23bacc398c75a440c3190b589c951e350d116`。
- 状态：SUBMITTED（复用计划、模拟纹理池、软件离屏局部/全量对比已验证；真实 GPU 纹理合成未接入）。
- 公开接口：`Layer`、`CompositorPlan`、`PoolStats`、`MockTexturePool`（`new`/`ensure`/`device_lost`/`stats`）、`plan_scroll`、`render_full`、`render_incremental`。
- 模拟输入：8×8 视口双层（含半透明叠层）、正/反向/对角/分数滚动、缩放变化、设备代际变化、容量 2 池淘汰、局部与全量像素比较。
- 已验证：整数正向/反向/对角滚动复用纹理并只重绘暴露条带（面积公式）；分数位移、缩放、代际变化与纹理缺失回退全量；池容量淘汰与命中/分配计数；设备丢失递增代际并清空；软件离屏局部更新像素与全量渲染逐像素一致且重绘面积小于全量。
- 复现：`moon test --target native modules/compositor`、`--release`。
- 复杂度：计划 O(1)/层；软件渲染 O(w*h*层数)；增量平移 O(w*h)+条带。
- 资源释放：模拟池仅记录条目，无真实 GPU 句柄。
- 未测项/缺口：未用真实 D3D 纹理实现 GPU 合成与纹理复制，透明叠层仅用软件近似混合；未测设备丢失后的真实离屏结果；需 R4 接 R2 `texture_pool`/`d2d_renderer` 并硬件+WARP 验证。
- R4 接入要求：把 `Layer`/滚动位移映射为纹理条目与 `texture_pool` ResourceId（generation 对齐）；暴露条带用 GPU copy/绘制局部更新；设备重建清空缓存并在新代际重建。

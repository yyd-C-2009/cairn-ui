# C08 图表逻辑报告

- 模块：`modules/charts`（仅本目录）。
- 负责人：MoonBit365 父会话（逐包执行）。
- 冻结 SHA：`2fa23bacc398c75a440c3190b589c951e350d116`。
- 状态：SUBMITTED。
- 公开接口：`ChartPoint`、`ChartDomain`、`ChartViewport`、`Tick`、`ChartTransform`（`new`/`map_x`/`map_y`/`map_point`/`inverse_x`/`inverse_y`/`zoom_at`/`pan_pixels`）、`domain_from_points`、`compute_ticks`、`map_points`。
- 模拟输入：固定点列（含负值/缺测/非有限值/常数域/极小跨度）、假测量 `mocks.FixedMeasure`、固定视口。
- 已验证：空集与全非有限拒绝；常数域扩展保持可逆；极小跨度输出有限；映射与逆映射往返误差；缩放锚点像素不漂移；零缩放因子拒绝；平移往返回原；线性 nice 刻度与标签按测量宽度/高度避免重叠且不越出视口；缺测点跳过不伪造坐标。
- 复现：`moon test --target native modules/charts`、`--release`。
- 复杂度：点域 O(n)；映射/逆映射 O(1)；刻度 O(k)（k 为刻度数，上限 256 防异常）。
- 资源释放：纯值类型，无资源。
- 未测项：未接真实 Canvas/GPU 渲染；未实现对数轴/时间轴；标签格式极简（仅测试用途）；未做交互命中测试（R4 接 D04/D05）。
- R4 接入要求：与 C09 降采样联动（按可视域裁剪后映射）；把 `Tick` 与 `map_points` 转成 D04 Canvas 命令；高 DPI 下用 `r3_dip_to_px` 转换。

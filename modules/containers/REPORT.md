# C02 容器组件报告

- 模块：`modules/containers`（仅本目录）。
- 负责人：MoonBit365 父会话（逐包执行）。
- 冻结 SHA：`2fa23bacc398c75a440c3190b589c951e350d116`。
- 状态：SUBMITTED。
- 公开接口：`ContainerKind`、`ChildSpec`（`fixed`/`bounded`/`with_flex`/`with_margin`/`with_z`/`with_span`）、`ContainerSpec`（构造与 `with_gap`/`with_padding`/`with_columns`/`add`）、`PlacedChild`、`ContainerLayout`（`child` 查询）、`layout_container`、`ContainerCache`（局部失效计数）。
- 模拟输入：固定尺寸假节点与 `@c.Constraints`。
- 已验证：Row 最小/最大约束、间距与内边距、窄窗收缩并报告溢出；Column 与空容器；Stack 按 z 稳定重叠顺序；Grid 跨列/跨行与换行；重复/非法子项拒绝；缓存命中 `recomputed=0` 与单子项变化 `recomputed=1`。
- 复现：`moon test --target native modules/containers`、`--release`。
- 复杂度：布局 O(n)（Grid 顺序放置，Stack 排序 O(n^2) 小规模；R4 可按需优化），缓存 O(n) 比较。
- 资源释放：无原生资源。
- 未测项：未做真实 D2D 渲染与文本测量；Grid 行高按整行估算，未处理跨行高度分配细节；未与现有 `modules/layout` 逐节点合并（语义兼容，R4 接线时统一）。
- R4 接入要求：由 R4 将 `@c.Measure` 的结果转换为 `ChildSpec`，接入现有布局缓存/损伤，并补齐跨行高度与基线对齐策略。

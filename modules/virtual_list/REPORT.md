# C03 虚拟列表报告

- 模块：`modules/virtual_list`（仅本目录）。
- 负责人：MoonBit365 父会话（逐包执行）。
- 冻结 SHA：`2fa23bacc398c75a440c3190b589c951e350d116`。
- 状态：SUBMITTED。
- 公开接口：`VisibleRange`、`ReusePlan`、`VirtualList`、`new`、`set_count`、`append`、`insert`、`remove`/`remove_key`、`set_height`、`height_of`、`key_at`、`index_of_key`、`prefix_height`、`visible_range`、`reuse_plan`、`offset_of_key`、`anchored_offset`、`scroll_to_end`、计数器接口。
- 模拟输入：十万行估高 20 DIP、确定种子高度变化、随机跳转、稳定键集合。
- 已验证：十万行 Fenwick 前缀与朴素前缀一致；20 次随机跳转可见区间（含上下 2 行缓冲）与朴素扫描一致；节点预算 ≤ 视口行数+6；每次可见计算前缀查询 ≤80（不用逐帧全表扫描）；末尾定位到末行；插删与高度变化后模型一致；锚点行高度变化前后位移等于高度差；稳定键复用/创建/释放计划正确；重复键与越界参数拒绝。
- 复现：`moon test --target native modules/virtual_list`、`--release`。
- 复杂度：稳态前缀/可见区间/高度更新 O(log n)；结构插删 O(n) 重建索引；内存 O(n)。
- 资源释放：纯 MoonBit 值/数组，无原生句柄。
- 未测项：R4 尚未接入真实滚动容器与节点池；未测真实 D2D 绘制；可见区间仅按行高，不含粘性分组头。
- R4 接入要求：将 `visible_range` 与 `reuse_plan` 绑定到滚动系统（C04）和图形占位节点池；结构插删如超大规模需改成分块/树状索引。

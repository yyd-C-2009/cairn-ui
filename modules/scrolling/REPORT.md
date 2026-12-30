# C04 滚动系统报告

- 模块：`modules/scrolling`（仅本目录）。
- 负责人：MoonBit365 父会话（逐包执行）。
- 冻结 SHA：`2fa23bacc398c75a440c3190b589c951e350d116`。
- 状态：SUBMITTED。
- 公开接口：`ScrollConfig`（`direct`/`default`/`legacy_24`/`with_smooth`/`with_inertia`/`with_friction`/`validate`）、`ScrollOutput`、`ScrollTick`、`ScrollState`（`apply_wheel`/`tick`/`set_bounds`/`set_offset`/`stop` 等）、`apply_wheel_chain`。
- 模拟输入：假单调微秒时钟、滚轮刻度序列（1、-1、0.25×4、多格、边界反向）、嵌套父子状态。
- 已验证：默认直接滚动 48 DIP/刻度，24 可回退；拒绝 0/负/NaN/Inf 配置；四分之一格四次累计等于一格；顶部/底部钳制与 residual 回传；父子链 20+28=48 守恒；平滑模式不瞬移、反向重定向、停止后不再请求帧；惯性衰减到停止且停止后不出帧；时钟倒退被标记不造成回滚。
- 复现：`moon test --target native modules/scrolling`、`--release`。
- 复杂度：单次 `apply_wheel`/`tick` O(1)，嵌套链 O(depth)。
- 资源释放：纯值类型，无资源句柄。
- 未测项：R2.1 默认桌面场景尚未接入本模块（当前直接滚动仍在旧 runtime，R4 再接线）；真实输入频率与手感留待人工。
- R4 接入要求：将直接滚动配置与 R2.1 runtime 的 48/24 配置对齐，接入输入事件和动画帧请求；嵌套列表按 `apply_wheel_chain` 传播 residual。

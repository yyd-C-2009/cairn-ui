# C07 主题系统报告

- 模块：`modules/theme`（仅本目录）。
- 负责人：MoonBit365 父会话（逐包执行）。
- 冻结 SHA：`2fa23bacc398c75a440c3190b589c951e350d116`。
- 状态：SUBMITTED。
- 公开接口：`ThemeMode`、`ControlVisualState`、`TokenValue`、`Invalidation`、`ResolvedStyle`、`Theme`（`new`/`set_mode`/`mode`/`set_token`/`token`/`add_node`/`set_parent`/`resolve`）、`theme_diff`。
- 模拟输入：假样式节点树、局部覆盖、状态切换、缺失/类型错误令牌、循环父链。
- 已验证：继承优先级（节点状态 > 节点基础 > 祖先 > 主题令牌 > 内置回退）；Hover 切换与父节点状态覆盖；Disabled 不泄漏 Hover；缺失/非法类型令牌报告并回退；self/后代父链循环与未知父节点拒绝；浅/深模式差异与运行时切换；颜色变更仅重绘、字号/间距/边框宽度变更触发重排、相同样式无失效。
- 复现：`moon test --target native modules/theme`、`--release`。
- 复杂度：解析 O(链深度 + 覆盖令牌数)，失效分类 O(1)。
- 资源释放：纯值/Map，无原生资源。
- 未测项：未接入真实控件绘制与 D2D 颜色；未解析外部主题文件（fixtures 仅作固定参考）；未实现透明度/渐变令牌。
- R4 接入要求：将 `ResolvedStyle` 映射到 C01 控件绘制与字体测量；主题切换按 `theme_diff` 决定仅重绘或重排；缺失令牌应记录到诊断。

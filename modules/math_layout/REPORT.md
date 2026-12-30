# C10 数学公式显示报告

- 模块：`modules/math_layout`（仅本目录）。
- 负责人：MoonBit365 父会话（逐包执行）。
- 冻结 SHA：`2fa23bacc398c75a440c3190b589c951e350d116`。
- 状态：SUBMITTED。
- 公开接口：`MathExpr`（Empty/Glyph/Row/Fraction/Sup/Sub）、`MathBox`、`MATH_MAX_DEPTH`、`layout_math`。
- 模拟输入：固定字宽度量 `mocks.FixedMeasure`、字号 16、缩放 1/2。
- 已验证：分式宽高/基线/分数线位置与居中；上标缩小 0.7 与上移；下标下移且基线保持；行内基线对齐与嵌套；空节点零盒；深度 34 拒绝、深度 5 通过；DPI 2× 几何线性缩放；非法字号拒绝；每个盒输出可复现 `DrawOp`（Text/Line）。
- 复现：`moon test --target native modules/math_layout`、`--release`。
- 复杂度：每个节点 O(1) 布局/命令生成，整体 O(节点数)。
- 资源释放：纯值/数组，无原生资源。
- 未测项：未接 DirectWrite 真实字形与抗锯齿；未实现根号/括号/矩阵；字体度量只是模拟。
- R4 接入要求：用真实 `@c.Measure` 替换模拟度量；将 `commands` 并入 display list 并按基线定位到文本行；超深公式应截断显示错误占位。

# C10 数学公式显示报告（R3.1.1 整改）

## R3.1.1 整改摘要（父会话）

- 输入规模与硬上限：公式树节点数受内存限制；递归深度上限 `MATH_MAX_DEPTH = 32`（超过返回错误）；字号/缩放必须有限且 >0；测量源为注入 `@c.Measure`（测试使用计数固定度量）。
- 调用频率与稳定性：纯函数，无缓存；输出命令顺序确定（Row 子项顺序、Fraction 为分子→分数线→分母、Sup/Sub 基线→上/下标）。同一输入重复布局几何与命令一致。
- 算法与数据结构：两阶段布局。第一阶段自底向上只测量并构建逻辑节点（`MathNode` / `MathChild` / `FractionData` / `ScriptData`）：每个字形只调用一次 `measure`；Row 先求 `A=max(child.baseline)`、`D=max(child.height-child.baseline)`，行基线 `A`、高 `A+D`，子偏移 `(累计宽度, A-child.baseline)`；Fraction/Sup/Sub 按既有比例/间距/基线规则计算子偏移。第二阶段自顶向下用累计平移把每个逻辑节点直接写入单个 `commands` 数组，不复制子树命令数组。Sup 若理想上移会越过 y=0，则钳制顶偏移并报告实际包围高度，确保逻辑盒在父盒内；Sub 同样纳入高度。
- 复杂度：时间 O(节点数 + 输出命令数 + 字形测量成本)，每字形恰测一次；空间 O(节点数 + 输出命令数)；递归深度受 32 限制。
- 溢出/边界：字号*缩放检查 `r3_is_finite`；空节点/空行零盒；深度 34 拒绝、深度 5 通过；DPI 2× 几何线性；测试覆盖正反行顺序、混合上下标嵌套、分式、空行、边界包围与基线对齐（校验所有 Text/Line 逻辑盒在 `[0,width]×[0,height]` 内）。
- 缓存失效：无缓存。
- 反例修复：修复前 `Row([Glyph("a"), Fraction(a,a)])` 首项命令 y=-16（先发命令后确定行基线）；修复后基线先算再发命令，首项 y=6.5≥0；`audit row` 通过。另新增命令计数/测量计数测试：8 个字形恰 8 次测量、8 条 Text + 1 条分数线。
- 验证命令：`moon test --target native modules/math_layout`、`moon test --target native --release modules/math_layout`。4/4（Debug/Release）通过。
- 状态：SUBMITTED（R3.1.1 复核用）。R4 接入：用真实 `@c.Measure` 替换模拟度量；将 `commands` 并入 display list 并按基线定位到文本行；超深公式应截断显示错误占位。

---

# C10 数学公式显示报告（R3）

- 模块：`modules/math_layout`（仅本目录）。
- 负责人：MoonBit365 父会话（逐包执行）。
- 冻结 SHA：`2fa23bacc398c75a440c3190b589c951e350d116`。
- 公开接口：`MathExpr`（Empty/Glyph/Row/Fraction/Sup/Sub）、`MathBox`、`MATH_MAX_DEPTH`、`layout_math`。
- 模拟输入：固定字宽度量 `mocks.FixedMeasure`、字号 16、缩放 1/2。
- 已验证：分式宽高/基线/分数线位置与居中；上标缩小 0.7 与上移；下标下移且基线保持；行内基线对齐与嵌套；空节点零盒；深度 34 拒绝、深度 5 通过；DPI 2× 几何线性缩放；非法字号拒绝；每个盒输出可复现 `DrawOp`（Text/Line）。
- 复现：`moon test --target native modules/math_layout`、`--release`。
- 资源释放：纯值/数组，无原生资源。
- 未测项：未接 DirectWrite 真实字形与抗锯齿；未实现根号/括号/矩阵；字体度量只是模拟。
- R4 接入要求：用真实 `@c.Measure` 替换模拟度量；将 `commands` 并入 display list 并按基线定位到文本行；超深公式应截断显示错误占位。

# C05 文本数据结构报告（R3.1.1 整改）

## R3.1.1 整改摘要（父会话/契约联动）

- 输入规模与硬上限：文档长度受内存限制（UTF-16 code unit 偏移 `Int32`）；叶块约 1024 UTF-16 单元；测试覆盖 100,000 行十万行级首/中/尾插删与跨叶 CRLF；深度保护导致随机编辑树高 ≤48（实际 ≤40）。单次操作频率为编辑/查询热路径，不能在每次按键/测光标时导出全文。
- 调用频率与顺序稳定性：范围/行读取只访问受影响叶；行内容范围不含 CR、LF、CRLF；行定位按前缀摘要下行 O(log n + 叶长)；线接口顺序与既有一致；撤销/重做恢复对应根，分支失效清空 redo。
- 算法与数据结构：平衡 Rope 节点缓存 UTF-16 长度、换行数、首字符是否 LF、尾字符是否 CR、高度、叶数；跨节点 CRLF 合并时减 1。新增契约接口 `TextStore` 行索引/范围读：`line_count/line_start/line_end/line_of_offset/read_range/read_line`（无全文导出，不修改 `ExportStats`），`TextBuffer` 与 `MockTextStore` 同步实现并保持原调用兼容。父会话同时完成单遍有限状态字素扫描（见 contracts）。
- 复杂度：编辑 O(log n + 叶扫描 ≤1024)；行/范围查询 O(log n + 叶长)；`text()` 显式全文导出 O(n) 并单独计入 `ExportStats`；内存 O(n) 持久化（不可变节点共享，旧根由 GC 回收）。十万行实测 `C05_METRICS copied_max=1025 p95_visits=41 export_nodes=1853 leaves=927`。
- 溢出/边界：范围负数/越界/颠倒返回 `OutOfRange`；代理对切分拒绝 `SurrogateBoundary` 且不修改文本；跨叶 CRLF/CRCRLF 与字符串参考逐偏移对照；固定种子 250 次随机编辑对照；跨叶 flag（1 个区域指示符对）字素边界与删除测试。
- 缓存失效：行缓存/前缀摘要随根更新仅在分裂/连接/旋转路径重建；撤销/重做直接恢复旧根摘要；无外部可变索引。范围读与 `snapshot` 的导出计量分离。
- 反例/回归：`audit flag`/`audit click`/`audit crlf` 由父会话在 editor 中回归；C05 新增跨叶 flag 与 range/line 接口测试；未删除/弱化任何旧断言。
- 验证命令：`moon test --target native modules/text_buffer`、`moon test --target native --release modules/text_buffer`；Debug/Release 8/8 通过（原 7 + 新增 1）。
- 状态：SUBMITTED（R3.1.1 复核用）。R4 接入：编辑器通过 `@c.TextStore` 行接口读取；全文导出仅在需要时调用 `text()`/`snapshot()` 并使用 `last_export_stats()` 观察成本；真实 Win32/DirectWrite 联合未测。

---

# C05 文本数据结构报告（R3.1）

- 模块：`modules/text_buffer`（仅本目录）。
- 负责人：MoonBit365 父会话（逐包执行）。
- R3.1 基线：`b9e863ca546b31889e9a30d4270ab3a4c9cbac3a`（`work/desktop-r21-r3`）。

## 公开接口

- 保留：`TextBuffer`（`new`、`replace`、`undo`、`redo`、`text`、`utf16_len`、`revision`、`snapshot`、`line_count`/`line_start`/`line_end`/`line_of_offset`/`line_text`、`last_edit_stats`、`can_undo`/`can_redo`、`root_depth`/`leaf_count`）、`BufferSnapshot`、`EditStats` 及 `@c.TextStore` 实现。
- R3.1.1 新增：`TextBuffer::read_range/read_line`（以及 trait 对应方法）；`ExportStats { chars_exported, node_visits, leaves_visited }`、`TextBuffer::last_export_stats()`。全文导出（`text()` / `snapshot()`）单独计入 `ExportStats`，不修改编辑统计；行查询/范围读不触发全文导出。

## R3.1 实现

- Rope 每个叶/分支节点缓存：UTF-16 长度、换行终止符数、首字符是否 LF、尾字符是否 CR、高度、叶数；合并分支时若左尾 CR 且右首 LF，换行数减 1（跨节点 CRLF 合并）。
- 行定位完全按前缀摘要下行（无惰性全量行索引、无 `line_of_offset` 线性扫描、无 `line_text` 整串导出）：`line_count` O(1)；`line_start`/`line_end`/`line_of_offset`/`line_text` 沿树下降并在叶内扫描（叶上限 1024 UTF-16 单元）。CR 与 LF 之间偏移按字符串参考实现归属上一行。
- `line_end` 返回行内容结束偏移（不含 CR/LF/CRLF）；`line_text` 仅切片该行区间。
- 编辑仅在分裂/连接/旋转路径新建节点并更新缓存；撤销/重做直接恢复对应根；编辑统计记录分裂拷贝单元、创建节点数、访问节点数与树高。插入文本被切成 <=1024 单元叶并计数。

## 前后指标与测试

- 修复前（pre-r31-baseline 在 HEAD b9e863c 上运行同类十万行 20 次单字符插删测试）：
  `C05_BEFORE copied_max=1024 p95_visits=39 min_visits=12 max_visits=41`；但旧实现 `EditStats` 未计入 `rope_len`/`rope_height` 的整树递归访问，且每次编辑清空惰性行索引，下一次行查询重建 O(n) 整篇扫描；`line_of_offset`/`line_text` 线性或整串导出。
- 修复后（十万行 60 次首/中/尾单字符插删，双模式）：
  `C05_METRICS copied_max=1025 p95_visits=41 export_nodes=1853 leaves=927`；单次编辑访问节点 P95=41、最大复制单元 1025（<=4096），树高 <=40；行查询前后不改变编辑统计或导出统计；显式 `text()` 导出遍历 1853 节点/927 叶、字符数等于 utf16 长度。
- 覆盖：跨叶 CRLF 拆合/偏移/撤销/分支失效；固定种子 250 次随机编辑（混合 ASCII/中文/emoji/组合字符/CR/LF/CRLF）与字符串参考逐字符、逐行、逐偏移对照；代理对切分拒绝且不改文本；撤销重做/分支失效；十万行首中尾插删统计与导出单独计量；CRLF/孤立 CR/LF/尾随换行行索引；R3.1.1 追加范围读/行读与跨叶 flag 测试。

## 复杂度与资源

- 分裂/连接/旋转 O(log n)（叶内扫描上限 1024 UTF-16）；行查询 O(log n + 叶大小)；`line_count`/`utf16_len`/`root_depth` O(1)；全文导出 O(n)。
- 纯值/不可变树节点，无原生句柄，旧根由 GC 回收；旧快照不持有可变索引。
- 未测项：未做多线程；未与 C06 做真实 Win32/DirectWrite 联合；`line_text` 跨多个叶时字符串拼接仍为顺序拼接。
- R4 接入要求：编辑器经 `@c.TextStore` 使用；行号/列映射可直接调用缓存接口；全文导出仅在需要时调用 `text()`/`snapshot()` 并读取 `last_export_stats()` 观察成本。

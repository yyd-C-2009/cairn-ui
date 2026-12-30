# C05 文本数据结构报告（R3.1）

- 模块：`modules/text_buffer`（仅本目录）。
- 负责人：MoonBit365 父会话（逐包执行）。
- R3.1 基线：`b9e863ca546b31889e9a30d4270ab3a4c9cbac3a`（`work/desktop-r21-r3`）。
- 状态：SUBMITTED（R3.1 缓存摘要与行定位重写完成，待独立复核）。

## 公开接口

- 保留：`TextBuffer`（`new`、`replace`、`undo`、`redo`、`text`、`utf16_len`、`revision`、`snapshot`、`line_count`/`line_start`/`line_end`/`line_of_offset`/`line_text`、`last_edit_stats`、`can_undo`/`can_redo`、`root_depth`/`leaf_count`）、`BufferSnapshot`、`EditStats` 及 `@c.TextStore` 实现。
- 新增：`ExportStats { chars_exported, node_visits, leaves_visited }`、`TextBuffer::last_export_stats()`。全文导出（`text()` / `snapshot()`）单独计入 `ExportStats`，不修改编辑统计；行查询不触发全文导出。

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
- 测试数：Debug 7/7，Release 7/7，均 `failed: 0`。
- 复现：`moon test --target native modules/text_buffer`；`moon test --target native --release modules/text_buffer`。
- 覆盖：跨叶 CRLF 拆合/偏移/撤销/分支失效；固定种子 250 次随机编辑（混合 ASCII/中文/emoji/组合字符/CR/LF/CRLF）与字符串参考逐字符、逐行、逐偏移对照；代理对切分拒绝且不改文本；撤销重做/分支失效；十万行首中尾插删统计与导出单独计量；CRLF/孤立 CR/LF/尾随换行行索引。

## 复杂度与资源

- 分裂/连接/旋转 O(log n)（叶内扫描上限 1024 UTF-16）；行查询 O(log n + 叶大小)；`line_count`/`utf16_len`/`root_depth` O(1)；全文导出 O(n)。
- 纯值/不可变树节点，无原生句柄，旧根由 GC 回收；旧快照不持有可变索引。
- 未测项：未做多线程；未与 C06 做真实 Win32/DirectWrite 联合；`line_text` 跨多个叶时字符串拼接仍为顺序拼接。
- R4 接入要求：编辑器经 `@c.TextStore` 使用；行号/列映射可直接调用缓存接口；全文导出仅在需要时调用 `text()`/`snapshot()` 并读取 `last_export_stats()` 观察成本。

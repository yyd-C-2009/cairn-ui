# C05 文本数据结构报告

- 模块：`modules/text_buffer`（仅本目录）。
- 负责人：MoonBit365 父会话（逐包执行）。
- 冻结 SHA：`2fa23bacc398c75a440c3190b589c951e350d116`。
- 状态：SUBMITTED。
- 公开接口：`TextBuffer`（`new`、`replace`、`undo`、`redo`、`text`、`utf16_len`、`revision`、`snapshot`、`line_count`/`line_start`/`line_end`/`line_of_offset`/`line_text`、`last_edit_stats`、`can_undo`/`can_redo`、`root_depth`/`leaf_count`）并实现 `@c.TextStore`；`BufferSnapshot`、`EditStats`。
- 模拟输入：混合 ASCII/中文/emoji/组合字符/CRLF 字符串、确定随机范围编辑、十万行文本首/中/尾插入删除。
- 已验证：UTF-16 范围与代理对切分拒绝（不改文本）；越界拒绝；跨行替换；撤销重做与分支失效、修订号单调；CRLF/孤立 CR/LF/尾随换行行索引与偏移；十万行首/中/尾编辑 `chars_copied <= 4096`、访问节点数有界且树高 <=40。
- 复现：`moon test --target native modules/text_buffer`、`--release`。
- 复杂度：Rope 平衡树 O(log n) 分裂/连接（批量建树 O(n)）；行索引首次惰性 O(n) 生成，之后 O(log n) 定位（当前 `line_of_offset` 线性扫描起点数组，R4 可二分）；快照生成整串 O(n)。
- 复制量/访问计数：见 `EditStats`（分裂叶拷贝字符数、新建节点数、访问节点数）；十万行首/中/尾编辑 chars_copied <=4096。
- 资源释放：纯值/不可变树节点，无原生句柄；旧快照由 GC 回收。
- 未测项：未与 C06 编辑器联合做真实输入；行索引缓存每次编辑后整体重建（十万行编辑测试未单独计时）；未做多线程。
- R4 接入要求：编辑器/文档层用 `@c.TextStore` 接口复用；若需要持久分支快照，`TextBuffer::snapshot` 目前复制整串，可增加共享根句柄接口；行号查询改二分。
